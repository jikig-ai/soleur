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

## Enhancement Summary

**Deepened on:** 2026-12-10
**Sections enhanced:** Proposed Solution, Phases 1, 1.5, 3, 4, 5, 6, Encryption Posture, Task Design, Guards 5, 6, 7, 11,
12, Scope Check, Acceptance Criteria (AC-B28, AC-B30, AC-B32, AC-L17, AC-L20), memo item 11, the Cloudflare list.
**Agents used:** a verify-the-negative and stale-reference sweep (general-purpose, standard tier per ADR-053),
`soleur:engineering:review:architecture-strategist`, the CTO agent (rulings R18-R22) and the CLO agent (ruling L19). The
plan had already been through a seven-reviewer panel, so the pass targeted only the post-review topology (R1-R17) rather
than a full agent fan-out.

### Key Improvements

1. The injector's own upstream CONNECT no longer loops back into the inject route. A per-chain upstream-only credential
   always routes to the gateway (R18).
2. The spawn order is linear. The forwarder starts as today and is armed by one stdin line once the chain is up. The
   credentials never enter argv or env. The pre-clean cannot dispose a chain that was just spawned (R19, CLO L19).
3. The chain registry is a `globalThis` symbol, so web-off from the separate Next route bundle disposes the chain (R20).
4. Dispose kills the injector even after the hook (the group leader) died. The latch fires on any connect error to
   `tunnel_listen` (R21; a TCP loopback listener, since v0.56.0 refuses a unix socket: Phase 1.5, 2026-12-11).
5. Guard 11 now matches the existing code's identity-guarded deletes. The release fetch step is observable through
   `SOLEUR_IRON_PROXY_FETCH_FAILED` (R22).
6. The Scope Check was rewritten into the gate schema (verbatim asks, provenance, split assessment).

### New Considerations Discovered

- `ci.yml`'s draft-light gate (`CI_DRAFT_LIGHT=on`) skips the heavy suites only on a draft `pull_request` run. A
  `workflow_dispatch` run gets the full battery, which supports R15.
- The GHCR package `jikig-ai/iron-proxy` is private and linked to `jikig-ai/soleur` (visibility check only). Token readability is proven by verify run 47901194358 (main, 2026-12-07, `packages: read`, `github.token`): its log shows `IRON_PROXY_VISIBILITY ... visibility=private` and `IRON_PROXY_MIRROR_SIGNED target=ghcr.io/jikig-ai/iron-proxy@sha256:727da0cc...` (CTO, 2026-12-10). The release-mode path still runs once pre-merge (AC-R17-preflight).
- Measured in Phase 1.5 (2026-12-11, `premise-probe-measurements.md`): iron-proxy v0.56.0 refuses a unix-socket
  `tunnel_listen`, so R21's fallback applies (TCP loopback); a bwrap sandbox built in the SDK's argument order does not see
  the host `/dev/shm` (R9's dedicated tmpfs is not needed; AC-L6 still probes it in Phase 10).

## Overview

PR-3b2 of the credential broker (#11637, epic #9842, ADR-325 Decision 1) builds the carrier that makes the sandboxed
agent's `git` and `gh` traffic to the four GitHub inject hosts actually reach the transport-neutral core merged in PR-3b1
(#13848, 87db69acd1): a per-session chain of session CA, baked iron-proxy injector and a transform-hook process, reached
through a new inject route in the existing per-session egress forwarder (plan-review ruling R1), with a repository-scoped
installation token delivered only to the injector. It ships dark: the `credential-broker` flag stays off in dev and prd.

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
  production CONNECT routing for the inject hosts, hook or injector module, an iron-proxy Dockerfile stage, the three Sentry rules, the
  `credential-vend-refused` runbook, a flag-off approve refusal (code, copy row, frame), `APPROVAL_OPS.vendFlagReadFailed`, an esbuild metafile anywhere.
- **Stale in the chain plan.** "Frame 26 of `credential-vend-approval.pen`" is frame `03 Approve refused - card out of date
  (reload)`; `26-...png` is its screenshot name. The signed A-5 pair the chain plan waits on already ran: mirror
  47706845678 (2026-12-06 21:55Z, `mirror-ghcr` + `mirror-zot` green) and verify 47725888587 (2026-12-07 00:58Z, about 3 h
  later, green), plus verify 47901194358 (2026-12-07 19:35Z); the provenance file does not record them yet. No new signing
  run is owed for A-5; PR-3b2 records the pair.
- **Merged-code deltas the chain plan predates** (the plan is a hypothesis where these differ): `MAX_REQUEST_TARGET_CHARS` is
  16 KiB (`egress-policy.ts`); header-named query keys and the upload-pack `Content-Type` are refused; the `_method` check has
  three readings with `decodePercentRunsLegacy` as the floor (CLO counsel C1, `classify.ts` `isMethodOverrideQuery`); git POST
  refusals are git-protocol 200 replies (CTO R1, T2); the adapter sends `modified_request` on every non-empty inject body (T1);
  `route()` sends a missing CONNECT target to the injector (F105), so the forwarder's inject route must refuse an unparseable head
  first; `handler.ts`'s catch is silent and must mirror to Sentry here (F103).

### Property List (Phase 0.6b)

1. **P1 routes.** With the flag on and the chain live, an entitled session's sandboxed `git`/`gh` request to one of the four
   inject hosts reaches the PR-3b1 core through iron-proxy and is forwarded, refused or held exactly as the core's verdict says.
2. **P2 custody.** The credential iron-proxy attaches is an installation token scoped to the session's repository allowlist;
   only the injector can read it (not the sandbox env or argv, the hook, the forwarder, or the same-uid file tools).
3. **P3 parity.** With the flag off, unresolvable or the session unentitled, the session's env and process set are byte-equal
   to today (A-1).
4. **P4 fail closed.** No request leaves with a credential unless the hook decided `inject` (B-9); a dead chain refuses every
   inject-host request for the rest of the session and never respawns.
5. **P5 alerts.** Every alerted vend refusal, every chain death and every unshown-hash approve reaches the on-call inbox as a
   Sentry issue alert that cites a runbook.
6. **P6 off switch.** With the flag off, no vend approval can be approved on any surface, and the refusal says why.
7. **P7 logs.** Injector output carries no inject-host path, query or body into journald or Better Stack (B-3).
8. **P8 supply chain.** The injector binary in the image is the pinned digest, cosign-verified and sha256-checked before the
   build and sha256-checked again inside it (R17).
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
  `egress-chain-measure.yml` drives the production hook bundle and reuses the spike's `lib/` by path; no new pull credential.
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
  `connect-router.mjs` is reference only: its CONNECT logic is re-implemented as the inject route in
  `infra/egress-forwarder.mjs` (R1).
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
  `test-scripts-heavy`, `shard-totality-mutations` do not run on a light draft. The PR stays draft until Phase 11 and
  pushes at phase boundaries (CTO R15).

### Institutional learnings applied

- `2026-11-09-an-egress-injector-plan-must-read-the-env-the-rpc-and-the-auth-scheme-before-the-topology.md`: prod
  `NO_PROXY` lists the GitHub hosts (they must leave it); git sends Basic `x-access-token:` via `GIT_ASKPASS`, so the
  whole `Authorization` header is replaced, never substituted; same-uid `Read`/`WebFetch` run outside bwrap (AC-L6 probes).
- `2026-12-10-a-census-over-the-server-tree-stayed-red-through-every-review-round-because-no-local-gate-selected-it.md` and
  `2026-11-11-a-deferred-battery-and-a-draft-light-ci-left-the-repo-wide-guards-for-the-ready-run.md`: read `gh pr checks`
  at the reviewed head; the CI-only battery runs at every phase boundary through a dispatched `ci.yml` (the draft-light
  gate, `CI_DRAFT_LIGHT=on`, skips it on a draft `pull_request` run but not on `workflow_dispatch`), and the PR stays draft
  until Phase 11 (R15).
- `2026-12-03-a-new-host-artifact-is-enumerated-by-repo-census-guards-its-own-suites-never-run.md`: new fixtures and
  scripts trip `fixture-env-adoption`, `grep-q-pipe-guard`, `credential-persist-home-guard`.
- `2026-12-02-a-token-guard-spelled-outside-every-census-reproduced-the-9972-class-a-third-time.md`: key any new token
  variable on its subject (`*INSTALLATION_TOKEN`, `GH*_TOKEN`), so the bearer censuses see the broker token.
- `2026-12-06-key-custody-is-every-copy-not-the-disk.md`: enumerate every copy of the CA key, hook roots and token (tmpfs,
  env, argv, `/proc/<pid>/environ`, logs) against the adversary matrix.
- `2026-12-10-test-all-watchdog-simultaneous-death-race-and-snapshot-identity.md` and
  `2026-05-12-pgid-inheritance-and-bash-trap-defer-on-foreground-commands.md`: kill chain children by tracked pid and a
  process group the chain created itself; check identity before signalling (pid reuse).
- The 2026-06-01 silence-detector learning (`knowledge-base/project/learnings/2026-06-01-silence-detector-needs-*-liveness-signal.md`, glob-verified): the chain watchdog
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
| Secrets rules by host and method | iron-proxy rules also take `paths` (`hostmatch/rule.go`) | Host and method only; the token's `repositories` scope and B-9 bound it (G16 revoked by R13; path scoping returns with G1(b) in #13946) |
| AC-B10b: `chain-dead` reaches git as `text/plain` on every leg | A refusal before TLS carries no core-rendered body; the spike router sends `Content-Length: 0` | The forwarder's latched inject route answers 503 with a best-effort `text/plain` body (R1), plus the F1 notice |
| AC-B2: the arm denies after the chain dies | The SDK caches a per-host allow for the CLI session (`sandbox-network-access.ts` header) | Kept as defence in depth; the forwarder's dead-route latch and B-9 are load-bearing (G15) |
| A separate CONNECT router process in front of the forwarder | A router death would take all of the session's web egress with it, against ADR-278's "never a dead proxy" | The inject route folds into the existing forwarder, armed by one stdin line (R1, R19) |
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
until PR-3c) and the scoped mint succeeds, the dispatcher spawns one chain at cold dispatch (plan-review rulings R1-R17
revised the topology; see `decision-challenges.md`):

```text
sandboxed git/gh
  -> SDK Sandbox Runtime in-netns proxy
  -> per-session egress forwarder (HTTP(S)_PROXY, unchanged ADR-278 process; one stdin arm line adds one route, R1, R19)
       inject host :443 -> iron-proxy injector (tunnel_listen on TCP loopback, since v0.56.0 refuses a unix socket
                           (Phase 1.5); router-only credential held by the forwarder after arming, checked by the hook
                           on the synthetic CONNECT; R21, CTO 2026-12-11 Q3)
                              transforms: grpc hook -> allowlist -> secrets (host + method, Authorization replaced; R13)
                              hook: mTLS over a per-session unix socket -> core (intercept.ts) -> fd-3 channel -> dispatcher
                              upstream_proxy -> forwarder (upstream-only credential, always to the gateway, R18)
                                                -> egress gateway -> GitHub
       any other host     -> egress gateway, exactly as today
       inject host after the chain died -> 503 with the constant chain-dead text (a latched route; R1)
```

- **Dispatcher side** (`server/egress-chain.ts`): CA and root minting, the scoped mint, config rendering, spawn, the channel
  handler (G13, schemas in `server/egress-chain/protocol.ts`, R7), the watchdog, `markChainDead` (which then disposes, R3),
  dispose and revoke, the reaper, and the registry.
- **Hook process** (`infra/egress-hook.mjs`, built from `server/egress-adapters/iron-proxy/main.ts`): the core plus the
  adapter; every core dependency is a channel request; no Sentry, no service-role key, no token. It is spawned detached as
  its own process-group leader and spawns the injector into that group; its ppid watchdog kills the group (R10).
- **Forwarder** (`infra/egress-forwarder.mjs`, ADR-278): spawned exactly as today, with stdin `ignore` when no broker chain
  is attempted (byte-identical behaviour and env, A-1, P3). When a chain is attempted, stdin is `pipe`; until armed, the
  inject hosts get 403 and never the gateway. After the chain is up the dispatcher writes one JSON arm line
  `{routerCredential, upstreamCredential, tunnelPath, injectHosts, deadText}` (`tunnelPath` is the loopback `host:port` of
  `tunnel_listen`, Phase 1.5) (`injectHosts` from `inject-hosts.ts`); the
  forwarder accepts it once, refuses a second, and prints `egress-forwarder-armed`; the chain is live only after that
  acknowledgement, and the SDK query starts after it (R19). The credentials travel only on stdin, never in argv or env
  (`/proc/<pid>/environ`). Once armed: the target is lowercased and one trailing dot stripped; an unparseable head gets
  400/405 first (F105); a CONNECT carrying the router-only credential to an inject host on :443 goes to `tunnel_listen`, on
  any other port gets 403; a CONNECT carrying the upstream-only credential (present only in the injector config) always
  goes to the gateway, never the inject route (R18); the session credential works as today for every other host. Any
  connect error to `tunnel_listen` latches that route dead, and inject hosts then get 503 with the arm line's `deadText`
  (R21). Non-GitHub egress never depends on the chain, so ADR-278's "never a dead proxy" holds (R1).
- **Injector**: the iron-proxy v0.56.0 binary, fetched by digest from the private GHCR mirror and cosign-verified in a
  release-workflow step before `docker build`, sha256-checked against a committed constant, passed as a named build context
  and re-checked in the Dockerfile, at `/app/bin/egress-injector` (R17).
- **Env** (`buildAgentEnv`, flag-on row only): `HTTP(S)_PROXY` stays the forwarder; the four inject hosts leave `NO_PROXY`
  (one per-session `NO_PROXY` value feeds both the env and the arm, R6); `NODE_EXTRA_CA_CERTS` and `GIT_SSL_CAINFO` = the
  session CA certificate; the placeholder stand-in travels in a new `brokerPlaceholder` field into the fixed-body askpass and
  `GH_TOKEN` / `GIT_INSTALLATION_TOKEN`, wired as `InterceptSession.credentialStandIn` (F95); `ghToken` stays undefined
  (R6). The broker posture is resolved once, before the session-env mint block, and a flag-on session skips that mint.
- **Alerts**: three Sentry issue alerts beside their emitters (G9), one runbook.
- **Off switch on the human side (AC-B16)**: a vend approve is refused with a thrown `ApprovalBrokerOffError` mapped to 403
  `{outcome: "broker_off"}` on every surface while the flag is off for the row's workspace (G10, R8).
- **#13871**: refusal sets unchanged; three agent texts that name the cause (G1-G3).
- **Cause notice (F1, R11)**: a fail-open hook on PostToolUse(Bash) and PostToolUseFailure(Bash) in the dispatcher,
  registered only when a chain was attempted, captures (conversationId, generation) at registration and injects the chain's
  terminal cause once per (generation, agent_id ?? "main").

With the flag off, unresolvable or the session unentitled, the session's env and process set are byte-equal to today
(A-1). With the flag on but no chain (B-1 refusing - every session until PR-3c - an empty scope, a failed scoped mint or a
failed spawn), the session takes today's mint-failed posture exactly: no GitHub credential in the sandbox and sandbox GitHub
egress closed, never the unscoped token (CTO F2, counsel AC-L15); the dispatcher-side platform tools keep working, and the
agent gets one `refused` notice (F1).

### Chain end causes and notices (F1, F3, R2, R3, R5, R11)

| Cause | Source | `egress-chain-dead` event | Agent notice (once per generation and agent) |
|---|---|---|---|
| `chain-dead` (stage `probe-timeout`, `hook-exit`, `injector-exit`, `forwarder-exit`) | watchdog or exit handler finding `live` | yes, then dispose | P-d chain-dead notice |
| `token-expiry` | watchdog at `expiresAt - 60s` | no (info log and breadcrumb) | CPO Q3 token-expiry notice |
| `web-off` | `teardownEgressForwardersForWorkspace`; `reResolveWarmWebEgress` resolving web access off; the revoked-path defence in `spawnEgressForwarder` (toggle-off during spawn) | no | session-restart-required / web-off, session sentence |
| `flag-off` | `reResolveWarmWebEgress` resolving the broker flag off (F5) | no | session-restart-required / flag-off, session sentence |
| `warm-reresolve` | warm re-resolve that re-scopes | no | session-restart-required, session sentence |
| `refused` | no chain spawned (F2) | no (`chain-refused` op instead) | P-h refused notice, variant (b) for `scope-empty` |
| `session-end`, `factory-throw`, `reaper` | teardown sites | no | none |
| `superseded` | only the `spawnEgressForwarder` pre-clean (R22) | no | none |

`teardownEgressForwarder(conversationId, cause)` takes the cause as a required literal at every site, and
`disposeEgressChain` is its first statement, before the existing early return (R5). The forwarder's unexpected-exit handler
calls `markChainDead(stage: forwarder-exit)` inside its existing `?.proc === proc` identity guard; a forwarder that exits
before its bind yields `spawn-failed`, not `chain-dead` (R22). The chain registry lives at
`globalThis[Symbol.for("soleur.egressChains")]`, because the web-egress route runs in a separate Next bundle with its own
module copies (#12585 precedent); hook and bundle paths use the `join(/* turbopackIgnore: true */ process.cwd(), ...)`
pattern (R20). Imports run one way: `egress-forwarder.ts` imports `egress-chain.ts`, never the
reverse (test). A dead or disposed chain keeps a secret-free tombstone until `session-end`.

## Technical Approach

### Implementation Phases

One PR, one merge hold, twelve ordered phases (0-11; CTO G4) plus the Phase 1.5 premise probe (advisor, CTO F6, R4). Each
phase starts with its failing tests (cq-write-failing-tests-before), then the code, then the phase's affected suites by name.
**The PR stays draft until Phase 11 and is pushed at phase boundaries (R15).** If `ci.yml` skips the heavy suites on drafts
(draft-light), each boundary dispatches `gh workflow run ci.yml --ref feat-credential-broker-pr3b2-11637` and cites the run
URL in the PR body; whether a dispatched run appears in `gh pr checks` is unverified, so the run URL is the evidence. Marking
ready at Phase 11 does not arm auto-merge: the merge hold (Operator Holds) overrides
`wg-after-marking-a-pr-ready-run-gh-pr-merge` for this PR. No local full battery and no `npm ci` under load: node_modules is
hard-linked from a worktree with the same `package-lock.json`.

**Phase 0 - Preconditions (blocking ship item).** Before PR-3b2 ships, the chain plan's PR-3c section is committed as its own
plan on a new branch `feat-credential-broker-pr3c-11637` cut from `main`, with a draft PR whose body says `Ref #11637`
(the F93 precedent: `archive-kb` archives every plan this branch adds or modifies, so the PR-3c text must not live only
here). The chain plan gets a one-line "Superseded for PR-3b2 by `2026-12-10-...-carrier-plan.md`; PR-3c moved to
`<new path>`" note. The pre-flag-on follow-up issue is #13946 (filed at plan time, milestoned with #13871: obligations 9 and
11, ruled flag-on conditions by CLO L2; the G1(b) uncredentialed-read verdict, which brings path scoping back (R13); the G2
LFS download rule; FR-S2 if no dev credential; the CPO P-h public-clone regression; the `chain-refused` mint/spawn rule).

**Phase 1 - Bake, pin, A-5 record (R17).**
- Tests first: `test/infra/iron-proxy-image-pin.test.ts` parses the new `apps/web-platform/infra/iron-proxy-cosign.env`
  (plain `KEY=value`: `IRON_PROXY_COSIGN_IDENTITIES` exact, no regexp; `IRON_PROXY_COSIGN_ISSUER`;
  `IRON_PROXY_TRUSTED_ROOT`) in place of its local `COSIGN_IDENTITIES` / `TRUSTED_ROOT`; rows for
  `apps/web-platform/infra/fetch-iron-proxy-binary.sh` (pull by digest from the private GHCR mirror with `crane`, `cosign
  verify --offline` with the env file's values, binary extraction, sha256 against a committed constant, never a tag and
  never docker.io in release mode); the Dockerfile stage `COPY --from=egress-injector` then `sha256sum -c` before
  `/app/bin/egress-injector`, a build without the context failing; the runner stage gains no other file from it; Guard 5 rows.
- Code: `fetch-iron-proxy-binary.sh`; `reusable-release.yml` runs it after the ghcr.io login and before
  `docker/build-push-action` as a step with an `id`, installing a pinned `crane` itself (today `crane` is installed only in
  the later mirror step) and with the `cosign-installer` step moved ahead and re-gated (today it is gated on
  `steps.docker_build.outcome == 'success'`); on failure it emits `SOLEUR_IRON_PROXY_FETCH_FAILED
  stage=login|pull|verify|extract|sha256`, which the failure email and Slack steps name, a `verify` failure labelled a
  possible tamper (R22); it passes `build-contexts: egress-injector=<dir>`. Precondition, read 2026-12-10: the GHCR package
  `jikig-ai/iron-proxy` is `private` and linked to repository `jikig-ai/soleur` (`gh api
  orgs/jikig-ai/packages/container/iron-proxy`) - a visibility check only; that a workflow `github.token` can read it is proven by verify run 47901194358 (`IRON_PROXY_VISIBILITY ... visibility=private`, `IRON_PROXY_MIRROR_SIGNED target=ghcr.io/jikig-ai/iron-proxy@sha256:727da0cc...`, read through `ghcr_login` in `scripts/iron-proxy-image-mirror.sh`), and the release-mode blob path runs pre-merge under AC-R17-preflight; the Dockerfile stage; `iron-proxy-cosign.env`; `iron-proxy-image.provenance.md` records runs
  47706845678, 47725888587 and 47901194358 in the fields the CLO names (L4). `ci-deploy.sh`'s `COSIGN_IDENTITY_REGEXP` (a
  different signer) is unchanged.
- Also: the restore-refuses-unsigned test with the restore pin set named, the restore path (the release fetch, per the
  CTO's AC-L8 ruling) reading the env file (AC-L8, obligation 7); the spawn-path and no-`warn`-config tests (AC-L9); the dependency-review addenda for obligations 2, 9, 10
  and 11 (`knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md`, CLO L2/L7/L13); the image-pin
  test's Guard 3 admits exactly the new files (AC-L16).
- The first slice of `.github/workflows/egress-chain-measure.yml` lands here: it runs `fetch-iron-proxy-binary.sh` in test
  mode (docker.io by the same digest, no cosign, the same sha256 check, so the bytes are identical), then `docker build
  --target runner` with no push and checks `/app/bin/egress-injector` (R15, R17; `ci.yml` builds only the `builder` and
  `cli-tools` targets, so nothing else builds the runner before main).
- Check: diff the runner stage before and after (the multistage-esbuild learning); `cron-egress-firewall.test.sh` and the
  inject-host census by name.

**Phase 1.5 - Premise probe (advisor consult; CTO F6, R4).** Before any code builds on iron-proxy behaviour,
`egress-chain-measure.yml` runs the Phase 1 runner build's injector with a test-only stub gRPC hook and real `git` and `gh`
traffic against a stub upstream, on every push of the draft PR (its own `pull_request` paths, not the draft-light battery).
Rows, each asserting no credentialed request reaches upstream where a failure is involved: hook `TRANSFORM_ACTION_UNSPECIFIED`
with an empty reply; gRPC `INTERNAL`, `UNAVAILABLE` and `DEADLINE_EXCEEDED`; a mid-call stream reset; an mTLS handshake
failure; an oversize reply; a never-answering stub (record the client-observed outcome and duration, since iron-proxy sets no
deadline); the status the caller returns on a transform error (502 expected, unverified); REJECT with status 0 gives 403;
`modified_request` drops any omitted header; cut at `VEND_BODY_CAP_BYTES + 1`; `Host` vs `req.Host` inside a tunnel (G8); the
URIs `git` and `gh` emit (recorded for G1(b) later); `type: file` re-read (G7); no secrets stage on the forwarder (ADR-325 item
4); `upstream_proxy` carrying the forwarder's upstream-only basic-auth credential (R18); a unix-socket `tunnel_listen` (R21;
fallback: TCP loopback if v0.56.0 refuses it); the SNI readable before TLS (R3 flip); injector RSS; what
`git` prints while a hung hook is not yet marked dead (R12; recorded, and noted in the copy deck as the known pre-detection
window, with no new agent text). A unit row in Phase 3 asserts the adapter never emits `UNSPECIFIED`.
**Fallbacks, decided now:** any hook failure that forwards with a credential -> PR-3b2 merges with chain spawn refused by a
constant (besides B-1) and B-9 reopens as an ADR-325 item (F6; per-session marker substitution rejected, R4); `Host` present
in the header map -> G8's synthesis never fires, no change; `type: file` not re-read -> no change (G7 never refreshes).
Phases 3-5 start only after this probe is green or its fallback is applied.

**Phase 1.5 result (2026-12-11; rows and evidence in `knowledge-base/project/specs/feat-credential-broker-pr3b2-11637/premise-probe-measurements.md`;
rulings in `decision-challenges.md`).** The probe is `apps/web-platform/test/infra/egress-chain/measure.test.sh` (the
`premise-probe` job of `egress-chain-measure.yml`), 25 rows against the pinned binary, all matching their recorded
expectation. B-9 holds: every hook transport failure (INTERNAL, UNAVAILABLE, DEADLINE_EXCEEDED, mid-call reset, mTLS on
either side, oversize reply, a never-answering stream) reaches no upstream, so F6's fallback does not fire. Consequences
for later phases:
- UNSPECIFIED with an empty reply forwards with the credential (`grpc.go` reads any non-REJECT as CONTINUE). CTO Q1: a
  hook decision, not a failure; Phase 3 adds a serialization guard in `main.ts` (only CONTINUE or REJECT is written, else
  REJECT with `internalReply` and a fault notice) on top of R4's unit row.
- An EMPTY `modified_request` header map keeps the ORIGINAL headers, so a request whose only header is a stripped one
  would forward it with the credential. CTO Q2: Phase 3 `withoutHeaders` refuses (REJECT `internalReply`) when a strip
  leaves zero header values; the iron-proxy harness models the keep-original behaviour; a Phase 10 real-chain row.
- The synthetic CONNECT reaches the hook (`host` `h:443`, `url` `//h:443`, `sni` `h`, no tunnel, the client's
  `Proxy-Authorization` verbatim) and the core has no CONNECT row. With `tunnel_listen` on TCP loopback (R21 fallback,
  applied) the hook's CONNECT check is the only gate on the listener. CTO Q3: Phase 3 `egress-adapters/iron-proxy/connect.ts`
  CONTINUEs only on one `Proxy-Authorization` whose sha256 equals a router-credential verifier delivered in the
  handshake (Phase 3 schema, Phase 5 dispatcher, Phase 4 forwarder sends exactly that value), an inject host on :443, `url`
  `//<host>`, `sni` the host, no tunnel, no body; else REJECT `internalReply`. CLO ruling on memo items 2/3, 8, 11:
  `decision-challenges.md`.
- The SNI is readable in plaintext from the client's first tunnel bytes, so R3 flips (CTO Q4): Phase 4's armed forwarder
  holds client-to-gateway bytes on a non-inject CONNECT until the first record and closes both sides when the ClientHello
  SNI normalizes to an inject host (or is malformed or incomplete within 16 KiB / 5 s); non-TLS first bytes pass; stdin
  `ignore` stays byte-identical.
- `Host` is never in the header map (HTTP/1.1 and HTTP/2): G8's synthesis fires on every request. `Host: github.com` inside
  an api.github.com tunnel is refused by the injector with 400 before the hook (CTO Q5; AC-B23's CI row amended).
- The injector exits 0 on a fatal start error, and `HTTPS_PROXY` in its environment overrides `upstream_proxy`. CTO Q6:
  Phase 5 decides spawn-failed by readiness (alive, `tunnel_listen` accepts, the listening socket's inode belongs to the
  injector pid), never by exit code; the hook and injector get an allowlisted environment with no proxy variable.
- The hook must answer `TransformResponse` (called after every forwarded request; an error gives 502). CTO Q7: `main.ts`
  answers a constant CONTINUE locally; a clone over 16 MiB succeeds through the chain (row `large-response`).
- `type: file` with no `ttl` is read once per process: G7's fallback applies (no change). The body is cut at cap + 1 and the
  cut copy is what a CONTINUE forwards (F71 holds). REJECT with status 0 or no response gives 403; a transform error gives
  502 on a request and 403 on the CONNECT. R18's upstream-only credential arrives as one `Proxy-Authorization: Basic`;
  the forwarder leg sees only a CONNECT head and TLS bytes. Injector RSS: about 25 MiB idle, under 70 MiB peak at the
  probe's load (R16 input). The injector writes one INFO audit line per request with host and path (B-3 scrubber needed).
- R12 (recorded for the copy deck): while a hook hangs, `git` prints nothing and waits with no timeout of its own; the
  chain watchdog's probe timeout is the only detector.

**Phase 2 - Scoped mint and session scope.**
- Tests first: `test/github-app-scoped-mint.test.ts` (fails closed on `repository_selection !== "selected"`, on any repo
  outside the allowlist, on any permission above `BROKER_TOKEN_PERMISSIONS`, on an empty allowlist; never reads or writes
  `tokenCache`; returns `{token, expiresAt: number /* epoch ms from Date.parse; NaN fails closed */, repositorySelection:
  "selected", repositories: {id, fullName}[], permissions: Readonly<Partial<Record<BrokerPermission, "read" | "write">>>}`,
  the GitHub response parsed with zod, the excess check made against the `permissions` argument so `github-app.ts` imports
  nothing from `credential-broker/`; `BROKER_TOKEN_PERMISSIONS` declared `as const satisfies`); `session-scope.test.ts` rows
  for `tokenRepositoryNames` and the frozen `BROKER_TOKEN_PERMISSIONS` map (F4, CLO L11); a manifest test that the map is
  a subset of `infra/github-app-manifest.json` `default_permissions`; `a1-env-parity.test.ts` unchanged and green.
- Code: `mintScopedInstallationToken` in `server/github-app.ts`; `revokeInstallationToken` (best-effort
  `DELETE /installation/token`, Sentry on failure); `session-scope.ts` extension. `generateInstallationToken` byte-equal.

**Phase 3 - Channel protocol, hook entry, build script, closure scan.**
- Tests first: `test/egress-chain/protocol.test.ts` (each G13 message validates; an unknown type, an extra field or a schema
  miss closes the channel and the dispatcher marks the chain dead; `createVend` carries only `{kind, host, fields,
  bodyBytes}`; `audit.*` re-validated by `safeVendFields`; `fault{op}` carries no error text; `fault{op: "uncaught"}` exists,
  R16); `test/egress-adapters/iron-proxy/hook-closure.test.ts` (AC-L13b: esbuild with `metafile: true, write: false` from the
  same options object the script exports; walks `metafile.inputs`; fails on any input under `server/` outside an allowlist
  of files keyed by path (the core files the hook closure reaches today, listed with their exact count, plus the adapter files
  and `server/egress-chain/protocol.ts`), never by directory, on `github-app.ts`, `observability.ts`, `@sentry/*`,
  `supabase`, `flagsmith`; a Dockerfile-pins-the-script row); `handler.test.ts` rows for F103 (the catch sends
  `fault{op: "handler-catch"}`) and for never emitting `UNSPECIFIED` (R4); `transport-boundary.test.ts` gains exactly
  `server/egress-chain.ts` in `ADMITTED_IMPORTERS` (a Guard 8 amendment, R7); a boot test runs the built hook bundle with
  `node --max-old-space-size=128` and expects the gRPC server to listen.
- Code: `server/egress-chain/protocol.ts` (zod/v4 plus type-only imports from `intercept-contract`; neither core nor
  adapter, R7), `server/egress-adapters/iron-proxy/main.ts` (gRPC server over mTLS on the per-session socket; spawns the
  injector by the absolute constant `/app/bin/egress-injector` into its own process group; ppid watchdog comparing the live
  `process.ppid` with the value captured at start (R21); best-effort `fault{op: "uncaught"}` before exit), `scripts/build-egress-bundles.mjs`
  (one bundle: `infra/egress-hook.mjs`), Dockerfile builder-stage call. Mechanics (TypeScript review):
  - The channel is `stdio[3] = "pipe"` at spawn and `new net.Socket({ fd: 3 })` in the hook (Node has no socketpair API),
    newline-delimited JSON with a maximum frame size (over it: mark the chain dead); schemas are
    `z.discriminatedUnion("type", [z.strictObject(...)])` with a `v` literal, so an extra field fails (zod strips by default).
  - The ESM bundle carries `banner: { js: 'import { createRequire } from "node:module"; const require = createRequire(import.meta.url);' }`
    (grpc-js is CommonJS and `require`s `http2`), or emits `format: "cjs"` to `.cjs`.
  - The proto is embedded with esbuild's `text` loader, parsed by `protobufjs.parse` and loaded through
    `protoLoader.fromJSON(root.toJSON())` (proto-loader has no load-from-string API), or as a build-time JSON descriptor.
  - The build script exports its options from a side-effect-free module (the build runs only under a main-module check), and
    the options set `absWorkingDir`, so `metafile.inputs` keys match between the test and the Dockerfile. The built
    `infra/egress-hook.mjs` is a build output (`.gitignore`); the forwarder's `.mjs` stays committed source.

**Phase 4 - Forwarder inject route (R1).**
- Tests first: `test/egress-forwarder-inject-route.test.ts` (with stdin `ignore` the forwarder's behaviour and env are
  byte-identical: an existing-behaviour golden over CONNECT heads; with stdin piped and unarmed: inject hosts get 403; the
  arm line accepted once, a second refused, `egress-forwarder-armed` printed; once armed: unparseable head 400/405 before
  the 407 check, F105; target lowercased and one trailing dot stripped; inject host :443 with the router-only credential
  to `tunnel_listen`, on another port 403; an inject-host CONNECT with the upstream-only credential reaches the gateway
  stub, never `tunnel_listen` (R18); every other host exactly as today; no fallback route for an inject host; any connect
  error to `tunnel_listen` (refused, including after dispose, or timeout; a TCP loopback listener, Phase 1.5) latches the route dead and every later
  inject-host CONNECT gets 503 with the arm line's chain-dead text as `text/plain`; non-inject hosts keep working after
  the latch; the router-only credential never appears in a reply or a log line); a test pins the forwarder's inject-host
  list to `inject-hosts.ts` (Guard 6).
- Code: `infra/egress-forwarder.mjs` (the stdin arm line and the route), `server/egress-forwarder.ts` (stdin `pipe` only
  when a chain is attempted; an `armEgressForwarder(conversationId, armLine)` that writes the line and awaits the
  acknowledgement, called only from `egress-chain.ts`).

**Phase 5 - Chain lifecycle (`server/egress-chain.ts`).**
- Tests first: `test/egress-chain.test.ts`: spawn order (dir, CA, roots, mint, render, hook as group leader, injector inside
  the group, handshake, probe, forwarder arm and its acknowledgement; env and options built only after the outcome is known,
  R19) and fail-closed at each step with nothing left behind; the root is
  `/dev/shm/soleur-egress-chain/<chainId>` (0700, files 0600) and spawn refuses unless statfs reports tmpfs (R9); config
  renders `max_request_body_bytes = VEND_BODY_CAP_BYTES + 1`, transforms in the order grpc -> allowlist -> secrets, secrets
  rules by host and method only (R13), CA name constraints and every host set from `inject-hosts.ts` (Guard 6);
  `disposeEgressChain(conversationId, cause)` idempotent and generation-guarded: sets `state = "disposing"` and the cause
  before any signal, kills `-pgid` when any live process has `/proc/<pid>/stat` pgrp equal to the recorded pgid and a
  cmdline that is one of the constant spawn paths (so an injector outlives a dead leader for no longer than dispose, R21),
  revokes the token (`void revoke(...).catch(report)`),
  removes the dir, keeps a secret-free tombstone; watchdog (G6) marks dead on probe timeout or any child exit, and disposes
  with cause `token-expiry` at `expiresAt - 60s` with no alert (R2); `markChainDead` emits then disposes with cause
  `chain-dead` (R3); the end-cause table's rows (web-off: zero chain-dead, one notice; a live crash: exactly one; dispose
  racing exit: zero; token-expiry: zero chain-dead, one notice; superseded: no notice); `chain-refused` rows (Sentry for
  `b1-refused`, `mint-failed`, `spawn-failed`; `scope-empty` is a pino line only, R14);
  the registry is the `globalThis` symbol, not a module-level Map (R20);
  `test/egress-chain-teardown-sites.test.ts` (Guard 11: every call of `teardownEgressForwarder` passes a literal cause;
  `disposeEgressChain` runs before the early return; the forwarder's exit handler calls `markChainDead(forwarder-exit)`; the
  import direction is one-way); reaper rows (`/proc` cmdline match on the constant spawn paths; unregistered dirs removed,
  token revoked first). `vend-agent-text.test.ts`'s `chain-dead` absence assertion flips to a presence row.
- Code: `server/egress-chain.ts`; `teardownEgressForwarder(conversationId, cause)` with `disposeEgressChain` first and every
  call site updated (`cc-dispatcher.ts` sites, `reResolveWarmWebEgress` passing `web-off` or `flag-off`,
  `teardownEgressForwardersForWorkspace` passing `web-off` (the web-egress route reaches it), the revoked-path defence in
  `spawnEgressForwarder` passing `web-off`, the pre-clean passing `superseded`); `reapOrphanEgressForwarders` calls `reapOrphanEgressChains()`;
  `chain-dead` joins `VEND_REASONS` (three-pattern grep, cq-union-widening-grep-three-patterns) and is excluded from
  `BrokerDenyReason` (the core never decides it); its `VEND_AGENT_TEXT` entry is the P-d 503 text, and the notices are
  separate constants. `markChainDead` and `SilentFallbackOptions.fingerprint?` (with the cross-consumer grep) land here, not
  in Phase 7, because this phase's watchdog rows call them (CTO devex review); Phase 7 keeps the rules, the op-contract tests
  and the runbook.
- `markChainDead` also emits the log line `SOLEUR_EGRESS_CHAIN_DEAD session=<conversationId> reason=<stage>` (memo item 4
  names it; test row), and the `egress-chain-dead` extra carries `{conversationId, last_ok_ms, pid_alive, exit_code, signal,
  uptime_ms, rss_kb_last}` (R16). Scrubbed injector log lines carry `{conversationId, generation, proc}` (R16).
- Per-chain memory budget (R16): the plan derives N MiB = (host memory reserved for sessions) / (maximum concurrent sessions)
  from the infra values at write time and records the arithmetic in the PR body; the hook runs with
  `--max-old-space-size=128`; a CI row asserts hook plus injector RSS within N.
- Test mechanics (CTO devex review): `egress-chain.ts` takes an injected `spawn` and clock; the watchdog, expiry and
  dispose-versus-exit rows run under `vi.useFakeTimers()`; real processes run only in the measure workflow, whose
  `measure.test.sh --rows <subset>` also runs locally with only docker for focused reruns.

**Phase 6 - Env, flag, arm, `brokerLive`, B-1 seam, B-3 scrub, notice hook.**
- Tests first: `a1-env-parity.test.ts` gains the flag-on row (the changed-env set exactly: the four inject hosts out of
  `NO_PROXY`, `NODE_EXTRA_CA_CERTS`, `GIT_SSL_CAINFO`, the placeholder askpass set from `brokerPlaceholder`; `HTTP(S)_PROXY`
  unchanged; `NODE_USE_ENV_PROXY` not set, R6) and the F2 rows (B-1 refused, scope empty, mint failed, spawn failed: the
  existing mint-failed env shape, `ghToken` undefined, `brokerLive` false, the session-env `generateInstallationToken` call
  made zero times, `mintScopedInstallationToken` at most once; platform tools still mint at call time); the broker posture is
  resolved once, before the session-env mint block, and zero times during option build (R6); `allowedDomains` rows (chain
  live: the four inject hosts via the brokerLive path; chain refused: no GitHub); one per-session `NO_PROXY` value feeds
  both the env and the arm's `no-proxy-match` (Guard 6 equality row); the F1 notice hook rows in
  `agent-runner-query-options.test.ts` (flag off: no extra PostToolUse or PostToolUseFailure entry; live chain: nothing
  injected; dead chain: exactly one injection across two Bash calls, including a non-zero-exit call through
  PostToolUseFailure; a subagent call then a main-agent call: one injection each; a superseded generation: none; a throw: no
  output; never sets `updatedToolOutput`), and the ADR-287 Decision 7 hook-enumeration test gains the new hook; F5 warm
  re-resolve rows (off to on: zero spawns, identical env; on to off: dispose with cause `flag-off`, one notice, zero
  chain-dead); `agent-runner-sandbox-config` census rows for the chain root in `denyRead`; the B-1 seam test (the production
  seam refuses every session, and a source scan finds no production caller of the spawn function except through the seam,
  Guard 12, R14); B-3 scrub test (injector stdout/stderr passes through a line scrubber that drops path, query and body before
  the dispatcher logs it; no raw child output at any level).
- Code: `cc-dispatcher.ts` (posture resolved before the mint block; `brokerLive` = flag on AND entitled AND B-1 admits AND
  chain live, where live means armed and acknowledged by the forwarder; env and options are built after that outcome, R19), `agent-env.ts` flag-on row and `brokerPlaceholder`, `agent-runner-query-options.ts` (`brokerLive` plumbing,
  the notice hook registration), `server/egress-chain-notice-hook.ts`, `server/credential-broker/b1-seam.ts`, the scrubber in
  `egress-chain.ts`.

**Phase 7 - Sentry rules, runbook.**
- Tests first: three op-contract tests (`test/sentry-credential-vend-refused-alert-op-contract.test.ts`,
  `test/sentry-egress-chain-dead-alert-op-contract.test.ts`, `test/sentry-approval-vend-unshown-alert-op-contract.test.ts`)
  binding each emitter's tags and fingerprint to its rule; Guard 3 rows (`VEND_RPC_CODES` generates the (b1) `in` list).
- Code: `vend-audit.ts` fingerprint; `approval/ops.ts` `fingerprintBy`; `issue-alerts.tf` three resources (49, 50, 51) and the
  header count; `alert-reference.json` regenerated by the gate's projection jq; runbook
  `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md` (one section per alert, plus `chain-refused`
  and `fault`; the Better Stack query keyed on `{conversationId, generation, proc}`; Sentry-only triage, no SSH step; a flag
  flip takes effect at each conversation's next session (F5); the 1-hour token-expiry end (R2)).

**Phase 8 - AC-B16 (flag-off approve).**
- Step 0: run `soleur:marketing:copywriter` on the P-e human rows (.1, .2, .6 with the Q1 sentence) with their meaning
  fixed (CPO P-g); the exact-string tests are written after, so they pin the final text once.
- Precondition: frames 03C, 03C-L, 03D and 03E (CPO P-f, Q6) are drawn in `credential-vend-approval.pen` beside frame 03 by
  `soleur:product:design:ux-design-lead` before any `components/**` edit, each at 375 px and desktop width: on `broker_off`
  focus moves to Deny and the `role=alert` node (title and body together) announces once; the alert takes the `vend-stale`
  slot below the title live region with the same amber tokens; Deny stays outlined, never gold, full width at `min-h-12` on
  the landing page; 03E's title replaces the h3, its line fills the info slot with the amber warn icon, the badge `Approved ·
  one use` stays, the revoke hint and button sit below with no countdown (the Q1 sentence carries the time); 03B is
  annotated for an older bundle (locked until the reply timeout, then `decideFailed` with Approve re-enabled; each retry is
  refused); 03C notes that after a reload Deny is reached from the request page. The copy-deck rows land in the same commit
  as the strings.
- Tests first: `decide.test.ts` rows (vend approve with flag off -> `ApprovalBrokerOffError` before the RPC, mapped to 403
  `{outcome: "broker_off"}` in the route and to a pending status frame over WebSocket, no DECIDED log and no waiter wake;
  flag read failure -> the same plus `vendFlagReadFailed`; non-vend approve unaffected; deny and revoke ungated; not-found
  keeps 404); route and WS rows; `wire-parity.test.ts` (`broker_off` in `APPROVAL_WIRE_DECIDE_OUTCOMES`, kept out of
  `DECIDE_OUTCOMES` and `RPC_OUTCOMES`, R8); `reattach.test.ts` (vend rows skipped with the flag off; zero flag reads with no
  live vend row); landing and card render tests (Approve absent when `canApprove` is false; Deny present; 403 `broker_off`
  on click handled by `onDecide`).
- `vendGate: (workspaceId: string) => Promise<BrokerFlag>` reuses `BrokerFlag` from `flag.ts`; `vendFlagReadFailed` fires
  on subreason `read-failed` or `fell-back` and on a throw. A failed read on the landing page sets `canApprove = false` and
  shows the P-e pending note; in reattach it skips vend rows; both report `vendFlagReadFailed` (spec-flow review). Existing
  callers in `decide.test.ts` and `decide-boundary.test.ts` are updated.
- Code: `decide.ts` (`vendGate` required parameter, `ApprovalBrokerOffError`), `app/api/approvals/[id]/decide/route.ts`,
  `ws-handler.ts` `case "approval_decide"`, `reattach.ts`, `app/(dashboard)/dashboard/approvals/[id]/page.tsx`,
  `components/approvals/approval-landing.tsx`, `components/chat/approval-request-card.tsx`, `lib/approval-wire.ts`,
  `lib/approval-card-state.ts`, `server/approval/ops.ts` (`vendFlagReadFailed`), copy deck.

**Phase 9 - #13871 text folds.**
- Tests first: `vend-agent-text.test.ts` rows for `no-repository`, the `method-override` read and write texts and the
  read-specific `unclassified` text (exact strings from the copy deck; no request byte interpolated);
  `intercept.test.ts` row that every refusal's `textCtx` carries `read` from `st.method`; conformance rows (both harnesses)
  for `/user`, `/search/code?q=payment_method`, `/repos/o/r/archive/main.tar.gz`, with the verdict columns byte-equal to
  87db69acd1 (CLO L1); `SUBREASONS` three-pattern grep.
- Phase 5 resolves the product's real name for the connect-repository action for P-h variant (b), or ends (b) at "...not
  connected to a GitHub repository." (CPO Q5).
- Code: `vend-agent-text.ts` (`VendAgentTextContext.read?` is defined there; `"no-repository"` joins
  `VEND_INTERCEPT_SUBREASONS`, which feeds the private `SUBREASONS` set), `intercept.ts` `textCtx`, `classify.ts` (the
  `unresolved` route returns subreason `no-repository`; the refusal set is unchanged), copy deck.

**Phase 10 - CI measurement, end to end.**
- `egress-chain-measure.yml` and `apps/web-platform/test/infra/egress-chain/measure.test.sh` (G11) gain the rows that need
  the production hook bundle, the forwarder and `egress-chain.ts`: AC-B3, AC-L5b, AC-L6 (probed from inside bwrap, R9), AC-B11, recorded
  `TransformRequestRequest`, C15, F95, `modified_request` echo, the forwarder's dead-route latch and non-GitHub egress after
  it, per-chain RSS against the budget, and the CPO P-c route rows (`gh api repos/{o}/{r}/tarball/<ref>` and `gh release
  download` against an own repository, each through its redirect hop; a failing row removes its sentence from the read
  `unclassified` text before merge). The harness calls the chain spawn function directly (R14). A cheap first job compares a
  hash of the Dockerfile iron-proxy stage and the fetch script and skips the docker.io pull when they are unchanged (CTO
  devex review). The workflow reuses the spike's `lib/` by path; the spike's retirement is recorded on #13946. The green run
  on the reviewed head is cited in the PR body.
- FR-S2 once against the dev GitHub App installation with a real scoped token (CLO L9 conditions), recorded in the PR body.
  GitHub cannot dispatch a workflow that is not yet on the default branch, so pre-merge FR-S2 runs only in a `pull_request`
  job (never `pull_request_target`, so it can never run a fork's code; CTO 2026-12-10) gated on a same-repo head and a named environment; `workflow_dispatch` re-entry is post-merge only. If neither is
  feasible, FR-S2 moves to #13946. **Phase 10 (CTO 2026-12-11): FR-S2 moved to #13946** as a pre-flag-on blocker (a
  pre-merge run cannot meet CLO L9: no Terraform-applied protected environment, no dev-App-only key path).

**Phase 11 - ADR, C4, memo, legal record, ready.**
- ADR-325 amendment and ADR-278 addendum; C4 edits including the flag-on dynamic view; memo section 15 with the CLO's final
  text and the `addendum_2026_12_05` frontmatter key; the PR body's "Does not carry to Cloudflare" list (AC-L14b);
  `c4-code-syntax`, `c4-render`, `c4-count-parity` by name.
- Mark the PR ready (no auto-merge), read `gh pr checks` at the reviewed head, then the CLO's L-i diff re-screen on that
  head, then the merge block (Operator Holds).

### Files to Create

- `apps/web-platform/server/egress-chain.ts`
- `apps/web-platform/server/egress-chain/protocol.ts`
- `apps/web-platform/server/credential-broker/b1-seam.ts`
- `apps/web-platform/server/egress-chain-notice-hook.ts`
- `apps/web-platform/server/egress-adapters/iron-proxy/main.ts`
- `apps/web-platform/scripts/build-egress-bundles.mjs`
- `apps/web-platform/infra/fetch-iron-proxy-binary.sh`
- `apps/web-platform/infra/iron-proxy-cosign.env`
- `.github/workflows/egress-chain-measure.yml`
- `apps/web-platform/test/infra/egress-chain/measure.test.sh`
- `apps/web-platform/test/egress-chain.test.ts`
- `apps/web-platform/test/egress-chain-teardown-sites.test.ts`
- `apps/web-platform/test/egress-chain/protocol.test.ts`
- `apps/web-platform/test/egress-forwarder-inject-route.test.ts`
- `apps/web-platform/test/github-app-scoped-mint.test.ts`
- `apps/web-platform/test/egress-adapters/iron-proxy/hook-closure.test.ts`
- `apps/web-platform/test/sentry-credential-vend-refused-alert-op-contract.test.ts`
- `apps/web-platform/test/sentry-egress-chain-dead-alert-op-contract.test.ts`
- `apps/web-platform/test/sentry-approval-vend-unshown-alert-op-contract.test.ts`
- `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md`
- `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3b2.md` (written by the CLO at the L-i re-screen)
- `knowledge-base/project/plans/<date>-feat-credential-broker-pr3c-plan.md` (on the PR-3c branch, Phase 0)

### Files to Edit

- `apps/web-platform/Dockerfile` (the `egress-injector` named-context stage with `sha256sum -c`; builder calls the bundle
  script; runner COPYs the binary and the hook bundle)
- `.github/workflows/reusable-release.yml` (fetch-and-verify step before the build, `cosign-installer` moved ahead of it,
  `build-contexts`)
- `apps/web-platform/infra/iron-proxy-image.provenance.md`
- `apps/web-platform/infra/egress-forwarder.mjs` (the brokerLive inject route and dead-route latch, R1)
- `apps/web-platform/server/github-app.ts`
- `apps/web-platform/server/credential-broker/session-scope.ts`
- `apps/web-platform/server/credential-broker/intercept.ts`, `classify.ts`, `vend-agent-text.ts`, `vend-audit.ts`,
  `vend-audit-keys.ts`
- `apps/web-platform/server/egress-adapters/iron-proxy/handler.ts` (F103 fault notice), `translate.ts` (G8)
- `apps/web-platform/server/egress-forwarder.ts` (`teardownEgressForwarder(conversationId, cause)`, the exit handler, the
  stdin `pipe` when a chain is attempted, `armEgressForwarder`, the reaper call into the chain module)
- `apps/web-platform/server/cc-dispatcher.ts` (posture before the mint block; call sites)
- `apps/web-platform/app/api/workspace/web-egress/route.ts` (teardown cause literal)
- `apps/web-platform/server/agent-env.ts`, `agent-runner-sandbox-config.ts`, `agent-runner-query-options.ts`
- `apps/web-platform/server/observability.ts` (`fingerprint?`)
- `apps/web-platform/server/approval/decide.ts`, `reattach.ts`, `ops.ts` (`APPROVAL_OPS.vendFlagReadFailed`, `fingerprintBy`)
- `apps/web-platform/server/ws-handler.ts` (`case "approval_decide"` only)
- `apps/web-platform/app/api/approvals/[id]/decide/route.ts`
- `apps/web-platform/app/(dashboard)/dashboard/approvals/[id]/page.tsx`
- `apps/web-platform/components/approvals/approval-landing.tsx`, `components/chat/approval-request-card.tsx`
- `apps/web-platform/lib/approval-wire.ts`, `apps/web-platform/lib/approval-card-state.ts` (`broker_off`, R8)
- `apps/web-platform/infra/sentry/issue-alerts.tf`, `apps/web-platform/infra/sentry/alert-reference.json`
- `apps/web-platform/test/credential-broker/a1-env-parity.test.ts`, `vend-agent-text.test.ts`, `intercept.test.ts`,
  `transport-boundary.test.ts` (Guard 8 amendment, R7), `conformance/cases.ts`, `test/infra/iron-proxy-image-pin.test.ts`,
  `test/egress-adapters/iron-proxy/handler.test.ts`, `translate.test.ts`, the approval decide/reattach/landing/card tests,
  `wire-parity.test.ts`, `agent-runner-query-options.test.ts`, the ADR-287 Decision 7 hook-enumeration test,
  `test/approval-guard1-mutation.test.sh` (`DECLARED_TOTAL` and arms, if a mutant row is added), `test/repo-wide-suites.ts`
  (tests that read the copy deck, memo or provenance), `test/census-git-push-sites.test.ts` (only if a push literal is added)
- `knowledge-base/product/design/approvals/credential-vend-copy-deck.md`, `credential-vend-approval.pen` (ux-design-lead)
- `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md` (section 14 item 3 note, section 15,
  frontmatter)
- `knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md` (dated addenda under obligations 2, 9, 10, 11)
- `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`,
  `ADR-278-*` (addendum)
- `knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`
- `knowledge-base/project/plans/2026-12-09-feat-credential-broker-pr3b2-chain-plan.md` (supersession note only)
- `scripts/pr-fanout-ledger.txt` (a row for `egress-chain-measure.yml`: not required, no cancel of a running measurement,
  superseded runs reaped by `cancel-superseded-pr-runs.yml`, mirroring the `egress-injector-spike.yml` row)

## Alternatives Considered

| Alternative | Why not |
|---|---|
| Split PR-3b2 into carrier and infra PRs | Changes the operator's single merge hold and doubles the CLO re-screen (G4) |
| Forward off-allowlist reads uncredentialed now (G1 b) | Needs path-scoped secrets and forwards more than today; a second CLO subject ahead of PR-3c, which already blocks users |
| Path-scoped secrets rules now (G16) | The token is already scoped to the allowlist and reaches only the four hosts; the globs added little and brought casing 404s (R13) |
| A separate CONNECT router process | Its death would kill all web egress, not only GitHub (ADR-278); one more process and bundle (R1) |
| Narrow the `_method` refusal to keys on GET/HEAD | Refuses less; reopens counsel C1 and C2 (G3) |
| Widen `generateInstallationToken` with the readback | Touches A-1; its cache shares one token across sessions (G7) |
| The forwarder terminates TLS to deliver `chain-dead` | Puts the CA key in an agent-facing process (G14) |
| The inject route in the hook process | An agent-facing parser beside the action-hash subkey (G5) |
| A B-1 stub in production code for the CI harness | Any reachable stub is a production bypass; the harness calls spawn directly (R14) |
| Zot pull inside `docker build` (BuildKit secret) | The bridge listens on the runner's loopback, which buildx does not share, and it puts registry credentials in the build (R17) |
| `--packages=external` with gRPC as dependencies | Promotes devDependencies into the runner image; the closure scan would not see the shipped bytes (G5) |
| `duplicateHeaders: false` | Drops conformance rows 18b, 39f, 40b, 44f, including a second `Authorization` carrying the stand-in (G8) |
| 409 for the flag-off approve | 409 already means `stale` to clients (G10) |
| Respawn a dead chain | The sandbox env is fixed at CLI start; a respawned chain would need a new CA the CLI does not trust (G6) |

## User-Brand Impact

**If this lands broken, the user experiences:** for the chain, nothing while dark - no session gets a chain until PR-3c and
the flag flip. AC-B16 is live at merge: if the approve pre-read regresses, every user's non-vend approve fails with 404 or
403. The pre-read runs on approve only. Rows in AC-B16 pin non-vend approve, deny and revoke as unchanged. If the dark
boundary leaks, an agent's `git push` or `gh` call is refused with a text that names a cause, or (worst case) a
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
- With the broker off, vend cards leave the chat on reload; deny and revoke stay available from the request page the inbox
  opens. A card already on screen keeps its approved text until reload.
- Turning the flag on before PR-3c takes CLI GitHub access away from every session: with the flag on, a refused session
  loses public `git clone` from the sandbox, which works with the flag off (P2, #13871). The flag must not go on in dev or prd
  before PR-3c and #13946 item 5.

**Review outcomes (2026-12-11, PR #13857 review):**
- Closed vector (CTO R1, D1): with the flag on, a repository-lifecycle session whose Owner turned web access off, whose
  web-access read blipped, or whose flag read failed or fell back while the env mirror `FLAG_CREDENTIAL_BROKER` reads 1
  is refused (`web-off`, `flag-unreadable`) and never gets today's unscoped token. While the mirror reads 0, a read that
  fails or falls back resolves off and the session gets today's token, so the flag-0 env stays byte-identical (CTO
  fix-round R1). A fallen-back read is the usual result of a Flagsmith outage, so this exception is memo section 15
  item 14 (CLO L29), and #13946 D1(i) is a hard flag-on gate: no prd workspace is flipped on while the mirror reads 0.
  The `flag-unreadable` refusal does not depend on the workspace's own flag, which a failed or fallen-back read does not
  return. While the mirror reads 1, every session that runs the repository lifecycle and is cold-dispatched while reads
  fail or fall back is refused at stage `flag-unreadable`, in every production workspace. That includes workspaces whose
  flag is off and workspaces outside gate B-1's per-org list. Such a session gets no GitHub token in its sandbox. A
  session already running keeps the posture of its cold dispatch, and the dispatcher-side GitHub tools keep their own
  token. The effect is on availability only (CLO fix-round-2 L32).
  An unreadable flag is reported to Sentry (`op:flag-unreadable`, tags `mirror` and `subreason`) once per process per mirror value per subreason per 5-minute window: error level while the mirror reads 1, a warning for a failed read while it reads 0, nothing for a fallen-back read at mirror 0 (CTO fix-round R2).
- Live at merge (flag 0): the system prompt of every Command Center session with no GitHub token changes. A session with no
  connected repository is told that the workspace owner selects Set Up Project in the Project section of Workspace settings
  and then the user starts a new conversation (was: Workspace settings → Connect repository). A session whose repository is
  connected but has no token (for example the token mint failed), or whose repository read failed, is no longer told that
  no repository is connected; it is told GitHub access is unavailable in this session. No other flag-0 prompt text changes.
  (CPO P5)
- Live at merge (flag 0): one extra Flagsmith read per repository-lifecycle cold dispatch, run in parallel with the existing
  reads (CTO R3); the session env is unchanged. When Flagsmith is slow the read is hidden only up to the slowest other
  read: about 1.1 s more per timed-out attempt, up to about 3.7 s (measured in the fix-round performance review), per
  cold dispatch whose workspace snapshot is not cached, including each dispatch that starts while a slow read is pending
  (CTO fix-round-2 R5).
- Live at merge (flag 0): the askpass helper is written with a no-follow, create-exclusive write and a rename (review B2).
  A `.git` that is a symlink or a file now gets no askpass and a Sentry `askpass-write` event.
- A broker chain's GitHub access ends at token expiry (about 1 hour per session); the agent is told by a notice, and the
  live-session prompt says so (CPO P6).
- Releases depend on the GHCR iron-proxy mirror: if it breaks, the release fetch fails closed and no image ships
  (design-architecture P3; runbook credential-broker-alerts.md, "Release: the injector binary fetch failed").

requires_cpo_signoff: true

## Observability

```yaml
liveness_signal:
  what: per-chain watchdog probe over the socketpair (dispatcher -> hook `probe`, hook answers), in-surface; plus the egress-chain-dead Sentry issue on any miss
  cadence: every 5 s per live chain; dead after 3 consecutive misses or any child exit; disposed quietly (cause token-expiry, no alert) at expiresAt minus 60 s
  alert_target: Sentry issue alert egress-chain-dead (frequency_minutes 51) -> on-call email route of the existing issue alerts
  configured_in: apps/web-platform/server/egress-chain.ts (watchdog, markChainDead); apps/web-platform/infra/sentry/issue-alerts.tf
error_reporting:
  destination: Sentry (reportSilentFallback / warnSilentFallback / reportVendRefusal, dispatcher process only; the hook has no Sentry and sends audit and fault notices over the socketpair)
  fail_loud: true
failure_modes:
  - mode: hook, injector or forwarder process exits or stops answering
    layer: Sentry (egress-chain-dead) and Better Stack (SOLEUR_EGRESS_CHAIN_DEAD warn line)
    detection: in-surface watchdog probe and exit handlers; event fields session(conversationId in extra), last_ok_ms, pid_alive, exit_code, signal, uptime_ms, rss_kb_last, stage (probe-timeout | hook-exit | injector-exit | forwarder-exit | route-latched) discriminate which process and why in one event (R16); markChainDead then disposes (R3); scrubbed hook and injector lines carry {session, generation, stream, child_level, host, status, method} for the Better Stack follow-up
    alert_route: egress-chain-dead issue alert, fingerprint [egress-chain-dead, stage]
  - mode: flag on but no chain (B-1 refused, empty scope, web access off, flag unreadable at mirror 1, scoped mint fails closed, spawn fails)
    layer: Sentry (chain-refused) and Better Stack (its mirrored pino line); scope-empty, web-off and flag-unreadable are per-session pino info lines only
    detection: reportSilentFallback feature egress-chain op chain-refused, tag stage (b1-refused | mint-failed | spawn-failed), ids in extra; scope-empty, web-off and flag-unreadable are pino info lines only (R14, CTO R1); the session takes the mint-failed posture (F2)
    alert_route: Sentry issue; no rule while B-1 refuses every chain (CTO F2), the mint-failed/spawn-failed rule lands with PR-3c, tracked in #13946
  - mode: vend refused for an alerted reason (approval-unavailable, internal, consume-failed rpc_error*/unknown, flag-off read-failed)
    layer: Sentry (credential-vend-refused) and Better Stack (its mirrored pino line)
    detection: reportVendRefusal dispatcher-side from the hook's audit.refused notice, fingerprint [credential-vend-refused, reason, subreason]
    alert_route: credential-vend-refused issue alert (frequency_minutes 49, four disjoint filter groups)
  - mode: approve carries a hash the user was not shown
    layer: Sentry (approval-vend-unshown) and Better Stack (its mirrored pino warn line)
    detection: APPROVAL_OPS.vendUnshown via warnSilentFallback, fingerprint [approval-vend-unshown, approvalId]
    alert_route: approval-vend-unshown issue alert (frequency_minutes 50)
  - mode: handler catch or uncaught exception inside the hook (F103, R16)
    layer: Sentry (hook-fault, at most once per 5 min per op per chain) and Better Stack (suppressed counts on the chain's warn end line)
    detection: fault{op: handler-catch | uncaught} notice (no message, no stack) -> reportSilentFallback dispatcher-side
    alert_route: Sentry issue under feature egress-chain
  - mode: token revoke fails at dispose or reap
    layer: Sentry
    detection: revokeInstallationToken's own report, feature github-app op revoke-installation-token (token-revoke-failed only for a revoke that throws)
    alert_route: Sentry issue (the token still expires within 60 min)
  - mode: flag read fails at approve (AC-B16)
    layer: Sentry and Better Stack (mirrored pino line)
    detection: APPROVAL_OPS.vendFlagReadFailed
    alert_route: credential-vend-refused group (c) does not cover it; Sentry issue under feature approval-queue
  - mode: the broker flag cannot be read at cold dispatch (Flagsmith outage, no Flagsmith client, or a read that throws)
    layer: Sentry and Better Stack
    detection: reportBrokerFlagUnreadable in b1-seam.ts, feature egress-chain op flag-unreadable, extra {subreason, flagsmith_configured}; error level while the env mirror reads 1 (every repository session in every workspace then gets the no-token posture until a read answers), warning level for a failed read at mirror 0, nothing for a fell-back read at mirror 0; tags mirror and subreason; once per process per mirror value per subreason per 5-minute window: error level while the mirror reads 1, a warning for a failed read while it reads 0, nothing for a fallen-back read at mirror 0 (CTO fix-round R2, fix-round-2 R2)
    alert_route: Sentry issue; the issue alert is a #13946 flag-on condition (D1 flag-unreadable)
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
    trigger: pull_request on its paths (the hook bundle sources, egress-chain.ts, egress-forwarder.mjs, the adapter, the Dockerfile iron-proxy stage, fetch-iron-proxy-binary.sh, the spike lib/) and workflow_dispatch
    services: reads the repo at the PR head and the pinned iron-proxy digest from docker.io anonymously (test mode of fetch-iron-proxy-binary.sh, same sha256 as release); builds --target runner with no push (R15, R17); writes only the job log (decoy credentials, no secrets, contents read)
    next: nothing; the green run on the reviewed head is cited in the PR body
    human_reentry: re-run or cancel from the Actions UI; workflow_dispatch on a branch
    dedupe: one run per head SHA by the pull_request event; the job is read-only and idempotent, and its output is keyed on the head SHA cited in the PR body
    source_dedupe: not a ticket source
  - task: egress-chain watchdog (in-process setInterval per live chain)
    trigger: every 5 s while the chain is registered
    services: reads the chain registry entry and the hook's probe answer over the socketpair; writes the chain state and one egress-chain-dead Sentry event
    next: markChainDead then dispose (R3) -> the forwarder's latched inject route answers 503; token-expiry disposes with no alert (R2); nothing respawns
    human_reentry: the user starts a new conversation (new chain at the next cold dispatch); teardown sites stop it
    dedupe: markChainDead is a one-way state transition guarded by the chain generation; a second miss on a dead chain emits nothing
    source_dedupe: not a ticket source
  - task: hook ppid watchdog (in-process setInterval inside the hook process, R10)
    trigger: every 5 s while the hook runs (ported from the forwarder's ppid watchdog)
    services: reads process.ppid; writes nothing except a kill of its own process group (hook and injector) when the parent changes
    next: the dispatcher's exit handler sees the hook exit and calls markChainDead (stage hook-exit) if the chain was live
    human_reentry: none needed; the chain ends and the user starts a new conversation; dispose and the reaper stop it from the dispatcher side
    dedupe: the group kill runs once and the process exits; the recorded pgid is checked by identity before any dispatcher-side kill
    source_dedupe: not a ticket source
```

## Encryption Posture

```yaml
at_rest:
  - store: per-session chain directory (session CA key and cert, leaf keys, hook server and client root keys, the hook client key, the injector's secrets file holding the scoped installation token, the rendered iron-proxy config, which holds the upstream-only credential (R22; the router-only credential is in no file: it is in the forwarder's memory after arming, and the hook holds only its verifier, CLO L20)); root /dev/shm/soleur-egress-chain/<chainId> on Docker's default /dev/shm tmpfs (R9), in sandbox denyRead; the registry tombstone left after dispose holds no secret (CTO F3)
    mechanism: plaintext-exception
    evidence: the chain module's directory creation (mode 0700 dir, 0600 files, owner the app user) and dispose(); the B-10 destruction test (AC-B5) and the AC-L6 probe that the same-uid Read/Grep/Glob/LS tools cannot reach the path
    defends_against: persistence past the session (tmpfs, removed on every teardown site and by the reaper); reads from inside the bwrap sandbox (path not mounted and masked for the file tools)
    does_not_defend: a compromise of the app container's process user during the session, which can read the directory; a container restart or kill that skips dispose and the reaper's revoke: the token file is lost with the tmpfs, but the token stays valid at GitHub for at most 60 minutes after mint, for the allowlisted repositories and the six permissions only, usable only by a process that copied it before the restart (R10, CLO L18)
    disclosed_as: not-publicly-claimed
    live_verification: "unavailable: in-container tmpfs with no network surface; the B-10 destruction test and the AC-L6 CI probe are the controls"
in_transit:
  - connection: sandboxed client -> Sandbox Runtime proxy -> egress forwarder (loopback, the forwarder's per-session proxy credential, as today)
    enforced_at: infra/egress-forwarder.mjs (407 without its session credential) and buildAgentEnv's HTTPS_PROXY URL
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
  - connection: egress forwarder -> injector `tunnel_listen` (TCP on 127.0.0.1; v0.56.0 refuses a unix socket, Phase 1.5)
    enforced_at: the hook's CONNECT check (`egress-adapters/iron-proxy/connect.ts`, CTO Q3): exactly one `Proxy-Authorization` whose sha256 equals the router-credential verifier from the handshake, constant-time; every other CONNECT refused before any upstream connection (CLO L20)
    tls: none on the CONNECT head (loopback); the tunnelled bytes are the client's TLS
    cert_verification: on
    does_not_defend: an app-user process that reads the forwarder's memory
    disclosed_as: not-publicly-claimed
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
  - connection: forwarder -> injector tunnel_listen (inject hosts on :443 only, brokerLive sessions only; R1)
    enforced_at: infra/egress-forwarder.mjs holds the router-only injector credential, delivered in the one stdin arm line after spawn, never in argv or env (R19, stricter than CLO L14's env condition), never in the sandbox env; iron-proxy requires it inbound
    tls: none on the CONNECT head (loopback); the tunnelled bytes are the client's TLS to the injector
    cert_verification: on
    does_not_defend: another process of the app user that reads the forwarder's memory or environ during the session
    disclosed_as: not-publicly-claimed
  - connection: dispatcher -> forwarder (one JSON arm line on the forwarder's stdin pipe after the chain is up; R19, CLO L19)
    enforced_at: server/egress-forwarder.ts `armEgressForwarder` (stdin `pipe` only when a chain is attempted) and infra/egress-forwarder.mjs (accepts one line, refuses a second and any line outside chain mode, logs a constant on a parse failure, never the line)
    tls: none (an anonymous pipe inherited at spawn; no listening address)
    cert_verification: off
    does_not_defend: a compromised dispatcher, which writes the line
    disclosed_as: not-publicly-claimed
  - connection: injector -> forwarder -> egress gateway -> GitHub
    enforced_at: the rendered iron-proxy config (upstream_proxy = the forwarder only, with the per-chain upstream-only credential, R18); the forwarder routes that credential to the gateway only; iron-proxy's upstream TLS verification
    tls: TLS 1.2+ to GitHub through the CONNECT tunnel
    cert_verification: on
    does_not_defend: GitHub-side compromise
    disclosed_as: not-publicly-claimed
exception:
  justification: the chain's keys and the scoped token cannot be encrypted at rest with a key the same process does not also hold; the socketpair has no listening address to authenticate; tmpfs, file modes, per-session scope and destruction at teardown are the controls
  tracking_issue: "#11637"
  reevaluate_when: the chain moves off the session's host, any key outlives its session, or the token outlives it beyond GitHub's 60-minute expiry, or a second process is spawned with the socketpair descriptor (memo r9)
  expires_on: 2027-03-01
```

## Infrastructure (IaC)

### Terraform changes

`apps/web-platform/infra/sentry/issue-alerts.tf` (existing root, applied by the existing push-to-main
`apply-sentry-infra.yml`) gains three `sentry_alert` resources beside their emitters (CTO G9): `credential-vend-refused` (one resource,
`frequency_minutes = 49`, four disjoint `action_filters` groups each `logic_type = "all"`), `approval-vend-unshown`
(`frequency_minutes = 50`) and `egress-chain-dead` (`frequency_minutes = 51`). The values come from the resource-level free
set (8, 9, 49-59, 64-119 at 87db69acd1) and are re-derived by grep at write time. Each sets `trigger_conditions = []` (CTO G9; per the 2026-12-05 Sentry learning an empty trigger group pages on every
matching event, throttled per issue by `frequency_minutes`, whereas lifecycle-only triggers let an open issue swallow every
later event and would make P5's "every" false; never `event_frequency_count` alone) and `lifecycle { ignore_changes = [environment] }`, and gets its
`alert-reference.json` entry regenerated with the projection jq in the same commit. The file header's count is re-derived with `grep -c 'resource "sentry_alert"'` (60 today, 63 after this PR)
and `grep -c 'resource "sentry_issue_alert"'` (0), replacing the stale "28 + 2" prose. No new provider, no new variable, no new secret. No host change:
the binary and the hook bundle ride the existing app image.

### Apply path

Sentry: the existing push-to-main apply on PR-3b2's merge (three new rules, no changed rule). The merge also triggers
`apply-web-platform-infra.yml` (push paths `apps/web-platform/infra/**`, matched by the provenance file and `sentry/*`): a
targeted apply expected to plan no change; the merge commit carries no `[skip-web-platform-apply]` line unless that plan is
non-empty. It also triggers the paid `scheduled-real-sdk-ask-probe.yml` run (push paths include
`agent-runner-sandbox-config.ts` and `agent-runner-query-options.ts`). The PR body's first line states all four merge
effects (Sentry rules, image, host-root apply, SDK probe). Image: `reusable-release.yml` gains one step before the build
that fetches the injector binary by digest from the private GHCR mirror, cosign-verifies it offline and checks its sha256
(R17); the image then follows the existing release and `ci-deploy.sh` pull-from-zot path with cosign verify
(`IMAGE_VERIFY_MODE` default `enforce`). Any failure in the fetch step fails the release, with no fallback (CLO L13). No `terraform apply` on a host root and no downtime.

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

- Hold: `Operator-authorizes: merging PR-3b2`. The merge creates the `credential-vend-refused`, `egress-chain-dead` and `approval-vend-unshown` Sentry issue alerts (the push-to-main `apply-sentry-infra.yml` apply), runs the targeted `apply-web-platform-infra.yml` apply (expected no change) and the paid `scheduled-real-sdk-ask-probe.yml` run, and ships the baked injector binary and the hook bundle in the app image through the changed release workflow (the release and deploy that follow every merge to main; the new fetch step must pass for that release to build). The topology stays dark: `FLAG_CREDENTIAL_BROKER` is 0 in dev and prd and the B-1 seam refuses every chain until PR-3c. The pipeline stops at the arm step and shows the exact merge block (`gh pr merge 13857 --squash --auto` after `gh pr ready 13857`, with the head SHA it was reviewed at); it does not run it without the operator's typed go naming that command.
- Not owed: a signing mirror dispatch (the signed pair 47706845678 / 47725888587 already ran; Research Insights).
- Carried, not this PR's: `Operator-authorizes: merging PR-3c` (new personal-data stores reach prd), the Flagsmith flag flip, and Gate C-5.

Gate (CLO, L-i; scope extended by CLO L10 and L20): the PR-3b2 diff re-screen, written to `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3b2.md`, runs on the reviewed head before the merge block is shown. Scope: A-6; A-5 against runs 47706845678, 47725888587 and 47901194358, plus obligations 2, 6 and 7 and AC-L8; custody (memo items 2, 11); memo section 15 items 1-12 (items 1, 4, 10 and 11 as amended by CLO L14, L15, L17) and its section 7 Superseded markers; R1 (the forwarder's inject route, router-only credential via environment never argv, dead-route latch); R2 and R3 (disposal on token expiry and on chain death, against B-10); R9 (the `/dev/shm` root and the AC-L6 probe from inside bwrap); R10 (the process group and the 60-minute residual); R14 (no production bypass of the B-1 seam); R16's field sets against amended item 4; R17 and the L13 conditions; R18 and R19 with the CLO L19 conditions (no echo of a bad arm line, the line never logged, an arm line refused outside chain mode, no acknowledgement means no `brokerLive`); G7's readback, no-cache and revoke; F2 (zero `generateInstallationToken` calls with no chain); F4's exact permission pin; the G9, G13 and F2 field sets against amended item 4; G8 and G1-G3 leaving the conformance verdict columns unchanged; L8's constant-text condition; AC-B16; AC-L3; AC-L6; AC-L9; AC-L13b; AC-L14b; AC-L15; AC-B6; AC-L7's session-token clause; the obligation 9 and 11 addenda and the follow-up issue; the L9 conditions; CLO L20 (2026-12-11): a CONNECT to `tunnel_listen` refused with 403, zero upstream requests and no token attached when it carries no `Proxy-Authorization`, a wrong value, two headers, another chain's router credential or the upstream-only credential, and the correct credential admitted (positive control); the hook's comparison constant-time and every refusal an explicit REJECT; the handshake schema matching amended item 8; the rendered config binding `tunnel_listen` to 127.0.0.1 and holding no router-only credential; no chain-directory file holding it; no log or Sentry field carrying it or the verifier; CTO Q4's forwarder SNI check (L10 scope); G8's `Host` synthesis in `translate.ts` (CTO G8, Q5 and the 2026-12-11 fork E; task 4.3): `["Host", request.host]` appended only when iron-proxy's header map has no `host` key in any case and `request.host` is non-empty, `duplicateHeaders: true` kept, conformance rows 12h (adapter harness only), 12i, 12j and 12k, every existing row's verdict columns unchanged; the brokerLive-only exemption of `GH_TOKEN`, `GIT_ASKPASS`, `GIT_INSTALLATION_TOKEN`, `GIT_USERNAME` and `GIT_TERMINAL_PROMPT` from `WEB_EGRESS_ENV_DENY_CENSUS` (CTO and CLO Phase 6 fork 10, 2026-12-11) with the CLO's five conditions (brokerLive alone, a no-chain session denies all five, the stand-in random per session and never token-derived, no real token value in the sandboxed env, every other census name denied and flag-off byte-equal). A change after it that refuses less or injects more re-opens it (CLO C2).

## GDPR Gate (plan Phase 2.7, advisory)

**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

- No new personal-data store: the chain directory holds keys and a token for the session's lifetime only; approval rows are PA-38's (unchanged).
- B-3 / B-4: the injector's output is scrubbed of path, query and body before journald (AC-B6); Sentry events carry only B-4 fields (AC-L3); memo section 15 item 4 (amended, CLO L17) names every new B-4 field set, including R16's.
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
| 6 | Give the rule a lifecycle-only trigger group, so a second event in an open issue does not page | RED |

**Harness rows.** RED: the suite's parser is pointed at an empty `.tf` and must fail, not pass. Must-PASS: a reason
outside the alerted set (`no-row`) absent from the rule; the groups in a different order in the file.

### Guard 5 — image reference only in the reviewed file

**Property.** The iron-proxy image digest and the binary's sha256 are named in production configuration only in
`fetch-iron-proxy-binary.sh` (digest, release mode pulling the private GHCR mirror) and the Dockerfile stage (sha256); the
release workflow cannot select the test mode and names no docker.io reference; the measure workflow runs the same script and
the same sha256 (R17, CLO L13).

**Assembly.** `iron-proxy-image-pin.test.ts` Guard 3 (closed list by exact path of files that may name the digest or the
sha256: `iron-proxy-cosign.env`, the fetch script, the Dockerfile and the measure files; CLO L13; `reusable-release.yml` is
checked only for no docker.io reference and no test-mode selection), the cron-egress census, the
Dockerfile `sha256sum -c`, the G11 digest-equality test, and the hook `main.ts` spawn of the absolute constant
`/app/bin/egress-injector` (R10, R20).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Reference the image by tag in the fetch script | RED |
| 1b | `reusable-release.yml` passes the test-mode flag, or names `docker.io` | RED |
| 1c | Drop the Dockerfile's `sha256sum -c` | RED |
| 2 | Add a second production file naming the digest after the fetch script | RED |
| 3 | Name the GHCR path in `server/` | RED (census) |
| 4 | Change the digest or the sha256 in `egress-chain-measure.yml` only | RED |
| 4b | Spawn the injector by bare name through `PATH` | RED |
| 5 | The pin test's grep returns zero files | RED |

**Harness rows.** RED: the test's file walker skips `infra/`. Must-PASS: the digest in a comment of the provenance file.

**Anchor.** The pin equals the provenance digest and the recorded runs 47706845678 / 47725888587 / 47901194358; a weakening
must edit the provenance file (which records how the sha256 was derived from the cosign-verified GHCR copy, with command
and date; CLO L13), the pin test, the fetch script and the Dockerfile together, which CODEOWNERS on
`apps/web-platform/infra/` reviews.

### Guard 6 — one inject set (B-10)

**Property.** The forwarder's inject route (its host list arrives in the arm line, R22), the injector's `allowlist` and
`secrets` hosts, the CA name constraints, the per-session `NO_PROXY` exclusions and the arm's allow set are all generated
from `inject-hosts.ts` and equal the four hosts;
secrets rules carry no `paths` (R13).

**Assembly.** Every consumer reads the tuple; `egress-chain.test.ts` parses each rendered artifact.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `gist.github.com` to the arm line's `injectHosts` only, or hard-code a host list in `egress-forwarder.mjs` | RED |
| 2 | Hard-code the CA constraints | RED |
| 3 | Add a fifth host to the tuple | RED (four-host pin) |
| 4 | The env's `NO_PROXY` and the arm's `no-proxy-match` read different values | RED (R6) |
| 5 | The test finds zero rendered consumers | RED |

**Harness rows.** RED: the renderer is stubbed to return `{}`. Must-PASS: the hosts in a different order.

### Guard 7 — revocation bound

**Property.** After flag-off or web-access-off no vend is decided later than 35 s; after chain loss none is. The 35 s is
measured from the flag source answering off: 30 s flag cache + 0.2 s Flagsmith timeout + the 4.5 s revocation budget
(`VEND_REVOCATION_BUDGET_MS`, one per request, started when the gate's flag read starts) = 34.7 s. Web-off is bounded by
`readWebAccess` staleness + 4.5 s; PR-3c's production `readWebAccess` must be at most 30 s stale (CTO 2026-12-11, "Guard 7
revocation budget").

**Assembly.** Every vend decision passes the hook's per-vend flag and web-access re-read (one chokepoint in the adapter),
and every chain end goes through `disposeEgressChain` reached from the `globalThis` registry (R20, R22); the forwarder's
route table has no entry from an inject host to the gateway.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 2 | Raise the flag cache above 30 s | RED |
| 3 | Give the forwarder a fallback route for inject hosts (straight to the gateway) | RED |
| 3b | Reorder: the forwarder reads the latch after dialling `tunnel_listen` instead of before | RED (a CONNECT on a dead chain reaches the injector) |
| 3d | `markChainDead` emits without disposing | RED (the token stays live behind a dead hook; R3) |
| 3e | The chain registry is a module-level Map instead of the `globalThis` symbol | RED (web-off from the route bundle disposes nothing; R20) |
| 3f | An unarmed forwarder with stdin piped sends an inject host to the gateway | RED (R19) |
| 3c | Reorder: `disposeEgressChain` sets `state = "disposing"` after the kill instead of before | RED (a chain-dead event fires on an intentional teardown) |
| 5 | The budget + 200 ms Flagsmith timeout + the flag cache TTL exceeds 35 000 ms (raise any of them) | RED (static sum row) |
| 5a | Consume gets `VEND_CONSUME_DEADLINE_MS` instead of the time left | RED (budget row 1) |
| 5b | The budget starts at `decideVend`'s flag read instead of the gate's | RED (budget row 1) |
| 5c | The gate's web-access read ignores the budget | RED (budget row 3) |
| 5d | `createVend` is not wrapped in its hook-side deadline | RED (budget row 6, conformance row 29b) |

**Harness rows.** RED: the clock fake never advances. Must-PASS: a flag cache of exactly 30 s; a consume answering 1 ms
before the budget ends.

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

| 5 | An admitted file reads `process.env.SENTRY_DSN` | RED (env-read scan over admitted files) |

**Harness rows.** RED: the test builds the wrong entry point (any file other than `main.ts`). Must-PASS: a new pure helper
added to the path-keyed allowlist in the same commit (a new file under `server/credential-broker/` without the allowlist
entry is RED).

### Guard 11 — every teardown reaches the chain

**Property.** Every path that ends a forwarder ends the session's chain first, synchronously marking it `disposing` with a
literal cause; an unexpected forwarder exit marks the chain dead (R5).

**Assembly.** `teardownEgressForwarder(conversationId, cause)` (the one chokepoint; `disposeEgressChain` before its early
return), the forwarder's exit handler, the reaper; `egress-chain-teardown-sites.test.ts` enumerates the call sites of the
chokepoint by AST, not by a fixed list, and checks the one-way import direction.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | An `egressForwarders.delete` outside the chokepoint without a `?.proc === proc` identity guard | RED |
| 2 | `teardownEgressForwarder` calls `disposeEgressChain` after its own kill (reorder) | RED |
| 3 | The reaper skips chain directories after a compliant first | RED |
| 4 | The site enumeration finds zero sites | RED |
| 5 | A call site passes a variable instead of a literal cause, after compliant sites | RED |
| 6 | The forwarder's exit handler drops the `markChainDead(forwarder-exit)` call | RED |
| 7 | `disposeEgressChain` moves after the early return (no forwarder registered) | RED |
| 8 | A forwarder exit before its bind calls `markChainDead` | RED (it is `spawn-failed`; R22) |

**Harness rows.** RED: the AST walk is limited to `cc-dispatcher.ts`. Must-PASS: a teardown call inside a `finally` block.

### Guard 12 — the B-1 seam has no bypass (R14)

**Property.** Production's B-1 seam refuses every session until PR-3c, and no production caller reaches the chain spawn
function except through the seam. There is no B-1 stub anywhere; the CI harness calls the spawn function directly from
`test/**`.

**Assembly.** `b1-seam.ts`, the spawn function's export in `egress-chain.ts`, a source scan of its callers in every
tracked file outside `test/**` (R22).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | The seam returns admit for one workspace | RED |
| 2 | A second production call of the spawn function, after the seam-guarded one, skips the seam | RED |
| 3 | The seam reads an env var the production image can set | RED |
| 4 | The caller scan finds zero call sites | RED |

**Harness rows.** RED: the scan is limited to `cc-dispatcher.ts`. Must-PASS: a call of the spawn function from `test/**`.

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

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "rebase or merge origin/main first, then re-read the plan against what actually merged" | Research Reconciliation; Premise Validation (branch rebased on 87db69acd1) | mapped |
| 2 | "spawn the per-session iron-proxy transform hook as a real process over the per-session socket, with the dispatcher socketpair's closed request set" | Phase 3 (`main.ts`, `server/egress-chain/protocol.ts`), Phase 5 (`egress-chain.ts`), AC-B13 | mapped |
| 3 | "mint the per-session GitHub installation token scoped to the session's repo allowlist (`tokenRepositoryNames`, `BROKER_TOKEN_PERMISSIONS`, manifest test; constraint 4's token half, AC-L15) and deliver it only through the injector's secrets config" | Phase 2, Phase 5 config render, AC-B20b, AC-L15, Guard 13 | mapped |
| 4 | "the per-session CA, NO_PROXY/HTTPS_PROXY/NODE_EXTRA_CA_CERTS/GIT_SSL_CAINFO wiring and the CONNECT router" | Phases 4-6; the CONNECT router is the forwarder's inject route (CTO R1), `HTTPS_PROXY` stays the forwarder (R6); AC-B1, AC-B28 | mapped |
| 5 | "the watchdogs and `chain-dead`" | Phase 5 (watchdog, `markChainDead`, end-cause table), AC-A10c, AC-B10b | mapped |
| 6 | "the Sentry issue alerts credential-vend-refused, egress-chain-dead and approval-vend-unshown, created beside their emitters with alert-reference.json entries" | Phase 7, `issue-alerts.tf`, `alert-reference.json`, AC-A10a-c, Guard 3 | mapped |
| 7 | "the B-3 journald scrub" | Phase 6 scrubber, AC-B6 | mapped |
| 8 | "the image bake/digest pin" | Phase 1 (fetch script, release step, Dockerfile stage), AC-B8, AC-B22, Guard 5 | mapped |
| 9 | "AC-B16, AC-L13b, AC-L14b, AC-L15 and memo section 15 (CLO L-g/L-h wording)" | Phase 8 (AC-B16), Phase 3 (AC-L13b, Guard 10), Phase 11 (AC-L14b, memo appendix), Phase 2 (AC-L15) | mapped |
| 10 | "the adapter stays thin, no iron-proxy or gRPC type enters server/credential-broker/ or server/approval/, both adapters share one policy, and the conformance table still runs through both harnesses" | Phase 3 (Guard 8 amendment by exactly one importer, R7), Phase 9 conformance rows through both harnesses | mapped |
| 11 | "Fold in before the flag can go on: #13871 (off-allowlist and unruled GitHub reads, plus the `_method`-in-value read refusal recorded there; give method-override on GET/HEAD its own agent text naming the cause)" | Phase 9, AC-13871a-d, copy appendix; G1(b) and LFS moved to #13946 as flag-on conditions | mapped |
| 12 | "Route each fork to the CTO (technical), CLO (legal) or CPO (product text), never to me." | `decision-challenges.md` (G, F, R, L, P, Q rows) | mapped |
| 13 | "Narrowing any refusal refuses less and reopens the CLO 8.1 re-screen." | AC-13871a (verdict columns byte-equal), Phase 9 conformance rows, Operator Holds gate clause | mapped |
| 14 | "PR-3b2 needs its own CLO diff re-screen before merge (L-i)." | Phase 11, AC-L-i, Operator Holds gate | mapped |
| 15 | "Ships dark: FLAG_CREDENTIAL_BROKER stays 0 in dev and prd, and no change to public or legal wording (ADR-311 Decision 6)." | AC-Dark; B-1 seam refuses every session (Guard 12) | mapped |
| 16 | "The plan records `Operator-authorizes: merging PR-3b2` (the merge creates the three Sentry rules and ships the baked binary in the app image): stop at the arm step and show me the exact merge block." | Operator Holds, Phase 11 step 6 | mapped |
| 17 | "Ref #11637, never Closes." | Frontmatter `closes: none`; Phase 0 PR-3c body; Operator Holds | mapped |
| 18 | "Mark the PR ready early, or run the CI-only suites locally" | Phase intro: draft until Phase 11 with a dispatched `ci.yml` run per phase boundary (CTO R15; local runs ruled out by ask 19); CI-only suites list in Research Insights; AC-CI | mapped |
| 19 | "prefer CI over local full batteries, and never npm ci under load" | Phase intro (affected suites by name, hard-linked node_modules), measure workflow | mapped |

Note on ask 4: "the CONNECT router" is delivered as a route inside the existing forwarder rather than a separate process
(CTO R1); the behaviour the ask names (CONNECT routing of the inject hosts) is unchanged.

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phases 2-6, 8, 9 and their Files-to-Create/Edit entries | asks 2-11 | asked |
| Phase 1 fetch script, `iron-proxy-cosign.env`, `reusable-release.yml` step | ask 8 ("the image bake/digest pin") | asked |
| Phase 7 rules, op-contract tests, runbook | ask 6 | asked |
| Phase 11 memo, ADR-325 amendment, counsel review | asks 9, 14 | asked |
| Phase 0 (PR-3c moved to its own branch) | — | inferred — justification: `archive-kb` archives every plan this branch modifies, so the PR-3c text would be lost with the chain plan (F93 precedent) |
| Phase 1.5 premise probe and `egress-chain-measure.yml` | — | inferred — justification: CTO G11/F6 and the advisor; B-9 rests on iron-proxy failing closed, which only a run of the real binary proves |
| F1 notice hook (`egress-chain-notice-hook.ts`) | — | inferred — justification: CTO F1; without it no chain-death cause reaches the agent (a pre-TLS 503 carries no core text) |
| `chain-refused` op and the F2 flag-on-no-chain posture | — | inferred — justification: CTO F2 and counsel AC-L15; the flag-on session without a chain must never fall back to the unscoped token |
| `revokeInstallationToken` and the reaper | — | inferred — justification: CTO G7 and memo item 10; a scoped token must not outlive its chain |
| `teardownEgressForwarder(conversationId, cause)` and the forwarder exit handler | — | inferred — justification: CTO R5; a forwarder exit currently leaks the chain |
| ADR-278 addendum and the C4 dynamic view | — | inferred — justification: CTO R16; the forwarder's contract changes (ask 4 via R1) |
| `pr-fanout-ledger.txt` row | — | inferred — justification: the fan-out ledger lint requires a row for every new `pull_request` workflow |
| Copy-deck rows and `.pen` frames | ask 11 ("its own agent text naming the cause"), ask 9 (AC-B16) | asked |

### Split Assessment

- Subsystems touched: 4 — `apps/web-platform`, `.github`, `knowledge-base`, `scripts`
- Planned files: 50 list entries (about 70 files) | Estimated changed lines: about 5,000
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — over all three thresholds; a split was weighed and rejected by CTO G4 because the operator
  holds one merge and the CLO re-screens one diff (Alternatives). If reopened, the seam is Phase 1 plus Phase 7 (bake and
  alert rules, inert while dark) ahead of Phases 2-6 and 8-11.
- Moved out to #13946 (milestoned with #13871): obligations 9 and 11 (CLO L2), G1(b) with path scoping (R13), the G2 LFS
  rule, FR-S2 if no dev credential, the P-h public-clone regression, the `chain-refused` mint/spawn rule.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-325 (no new ADR; status stays `adopting`): `## Decision` gains the PR-3b2 carrier shape - the forwarder stays
`HTTP(S)_PROXY` and gains an inject route armed by one stdin line after the chain is up (R1, R19); one chain per session spawned only at cold dispatch
and never respawned; the hook as the only interception point running the core, as a process-group leader holding the
injector; host-and-method secrets rules (R13); the scoped, uncached, revoked-at-dispose token; the flag-on-no-chain posture
(F2); the cause notice (F1). The ADR's single-hook Consequence is marked superseded by this shape (R16). Amendment item 4
("does the forwarder have a secrets stage") is answered by the G11 CI row. `## Alternatives Considered` gains the rows of
this plan's Alternatives table that are architectural (split, separate router, path-scoped secrets, TLS termination in the
forwarder, inject route in the hook, respawn, B-1 stub).

ADR-278 gains a dated addendum (R16): in brokerLive sessions the forwarder carries one more route and one more credential,
the route latches dead with a 503 when the chain dies, and non-GitHub egress is unaffected, so "never a dead proxy" still
holds.

### C4 views

Read: `model.c4` (the `webapp` system, `api` container, `egressForwarder` component, `engine.claude`, `infra.egressGw`,
`github`, `sentry`), `views.c4` (the GAP note that the egress path renders in no view), `spec.c4` (element kinds). Changes:

- `model.c4`: two components under `webapp` - `egressInjector` ("Per-Session iron-proxy Injector", baked digest) and
  `egressHook` ("Per-Session Transform Hook", runs the broker core; process-group leader). Edges: `egressForwarder ->
  egressInjector` (inject hosts on :443, brokerLive only), `egressInjector -> egressHook` (gRPC over mTLS, unix socket),
  `egressHook -> api` (fd-3 channel: flag, web-access, list-live, consume, create-vend, audit, fault), `egressInjector ->
  egressForwarder` (upstream). The `engine.claude -> egressForwarder` edge is unchanged. The `egressForwarder` description
  notes the brokerLive inject route and its dead-route 503. The `api` container's hook list gains "a PostToolUse(Bash) and
  PostToolUseFailure(Bash) egress-chain cause notice registered only when a chain was attempted".
- `views.c4`: one dynamic view of the flag-on request path (sandboxed git -> forwarder -> injector -> hook -> dispatcher ->
  injector -> forwarder -> gateway -> GitHub), R16; the existing GAP note extends to the two new components.
- Validation: `apps/web-platform/test/c4-code-syntax.test.ts`, `c4-render.test.ts`, `plugins/soleur/test/c4-count-parity.test.sh`,
  and the `c4-model-freshness` gate if a view changes.

## Acceptance Criteria

IDs are the chain plan's, updated by this plan's rulings (G*, F*, L*, P* in `decision-challenges.md`); new IDs continue
the series. "CI row" means a row of `egress-chain-measure.yml` (G11).

### Pre-merge (PR)

- [ ] AC-P0 The PR-3c section lives on `feat-credential-broker-pr3c-11637` with a draft PR (`Ref #11637`); the chain plan
  carries the supersession note; the pre-flag-on follow-up issue #13946 (milestone "Phase 4: Validate + Scale", as #13871)
  holds obligations 9 and 11, G1(b) with path scoping (R13), the G2 LFS rule, the P-h regression, the `chain-refused`
  mint/spawn rule, the spike's retirement, and FR-S2 if it moved (CLO L2).
- [ ] AC-A10a `approval-vend-unshown` is in `issue-alerts.tf` (`frequency_minutes = 50`) and `alert-reference.json`, counted
  per row: `SilentFallbackOptions.fingerprint` set through `ApprovalOp.fingerprintBy: "approvalId"` gives
  `["approval-vend-unshown", approvalId]`; the reference gate and the op-contract test pass.
- [ ] AC-A10b `credential-vend-refused` is one rule (`frequency_minutes = 49`) with G9's four disjoint `action_filters`
  groups, (b1) generated from `VEND_RPC_CODES` (Guard 3); `reportVendRefusal` fingerprints per (reason, subreason); the
  runbook maps every alerted (reason, subreason) to an action.
- [ ] AC-A10c `egress-chain-dead` is in `issue-alerts.tf` (`frequency_minutes = 51`) with fingerprint
  `["egress-chain-dead", stage]` and its runbook section; it fires only from the watchdog or an exit handler that finds the
  chain `live` (F3). Every new rule sets `trigger_conditions = []` (G9; never `event_frequency_count` alone) and
  `lifecycle { ignore_changes = [environment] }`; the file header's count is re-derived by grep (63 `sentry_alert` after
  this PR, 0 `sentry_issue_alert`), replacing the stale "28 + 2".
- [ ] AC-B1 A-1 rows (off, unresolvable, unentitled) are byte-equal to the literal golden. The flag-on row with a live chain
  changes exactly `NO_PROXY` (the four inject hosts removed; one per-session value shared with the arm), the `GH_TOKEN`
  placeholder and placeholder askpass set (from the new `brokerPlaceholder` field, wired as
  `InterceptSession.credentialStandIn`, F95) and the CA vars (Guard 4); `HTTP(S)_PROXY` stays the forwarder and
  `NODE_USE_ENV_PROXY` is not set (R1, R6); asserted on the env sandboxed commands receive after
  `WEB_EGRESS_ENV_DENY_CENSUS`, with `GIT_INSTALLATION_TOKEN` named. The flag-on row with no chain (B-1 refused, scope
  empty, mint failed, spawn failed) equals the existing mint-failed shape; the session-env `generateInstallationToken` call
  is made zero times and `mintScopedInstallationToken` at most once (F2). The broker posture is resolved once, before the
  session-env mint block, and never during option build (R6).
- [ ] AC-B2 Arm: with the flag on and the chain live it allows only the four hosts; with the flag off, unresolvable or the
  chain not live it allows none; unentitled is denied. Defence in depth only (G15); AC-B10b and B-9 are load-bearing.
- [ ] AC-B3 Session-level CI rows (memo s13.5 bullets 2-3; Guard 7) plus G11's rows: recorded `TransformRequestRequest`, no
  secrets stage on the forwarder (ADR-325 item 4), C15 (an agent `Authorization` arrives as exactly one injected decoy),
  F95 (the stand-in in a query or body arrives unsubstituted), `modified_request` echo, gRPC error and timeout,
  `type: file` re-read, per-chain RSS within the R16 budget, CPO P-c's two route rows.
- [ ] AC-B4 B-9: with the hook down, refusing or timed out, no request leaves with a credential; the injector opens no
  connection except through the forwarder; the hook's 5 s per-read deadline (flag and web-access re-reads; list, consume and
  create 3 s) answers first; iron-proxy sets no deadline on the transform call (Phase 1.5), so the hook's deadline is the
  only bound (CI row `channel-timeout`; CTO 2026-12-11, decision-challenges.md "AC-B4 hook deadline"). Inject decisions
  share one 4.5 s revocation budget started at the gate's flag read, and the create path is bounded at 5 s in the hook
  (CTO 2026-12-11, "Guard 7 revocation budget"). B-1 seam:
  with no PR-3c store the chain does not spawn, `chain-refused` (`stage = b1-refused`) mirrors to Sentry with only
  `workspace_id` and the condition name, and the session takes the mint-failed posture (F2, P14).
- [ ] AC-B5 B-10: Guard 6 and Guard 11 green; CA key, leaves, hook roots and the token file are absent after teardown on
  every teardown site, after a chain death (R3), after token expiry (R2) and after a reaper run; the token is revoked
  (failure mirrored); dispose sets `disposing` and the cause before any signal (F3) and kills the recorded process group
  after an identity check (R10).
- [ ] AC-B6 B-3/B-4: the injector's real output through the production log route carries no inject-host path, query or body
  to journald or Better Stack (synthesized marker in each).
- [ ] AC-B7 B-7: session A's channel with every request field naming session B uses A's binding and token.
- [ ] AC-B8 A-5: the provenance file records runs 47706845678, 47725888587 and 47901194358 with the CLO L4 fields (run id,
  mode and jobs, ref and head SHA, created/started/completed UTC, conclusion, digest at GHCR and zot with children,
  platforms and attestations, the signature tag's digest, the `DONE` line, the identity pair, visibility with phase), the
  mirror-to-verify gaps, and a measured, dated "no zot recut or replace" statement with its query (else one read-only
  `verify` dispatch becomes the verify of record), and how the binary sha256 constant was derived from the cosign-verified
  GHCR copy (command and date; CLO L13); Guard 5 green; the Dockerfile `sha256sum -c` green.
- [ ] AC-B9 ADR-325 amended (single-hook Consequence superseded, status `adopting`); ADR-278 addendum; C4 updated with the
  flag-on dynamic view; `c4-code-syntax`, `c4-render` and `c4-count-parity` green.
- [ ] AC-B10b On a dead chain the forwarder's latched inject route answers an inject-host CONNECT with 503 and the CPO P-d
  text as `text/plain` (best effort, G14), and non-GitHub CONNECTs keep working (R1); the F1 hook injects the P-d notice once
  per chain generation and agent at the next Bash call; hook-timeout refusals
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
  reads the flag only when a live vend row exists; non-vend approves, deny and revoke are unaffected; the card shows the
  P-e alert as `role=alert` with Deny only, focus moves to Deny, and no "Approve returns after a reload" footer renders; a
  client without `broker_off` shows `decideFailed`; the landing page drawn with Approve that is refused on click parses 403
  `{outcome: "broker_off"}`, shows the P-e alert, removes Approve and keeps Deny (frame 03C-L); the copy-deck rows and the
  `.pen` frames 03C, 03C-L, 03D and 03E land with the code.
- [ ] AC-B20b `session-scope.ts` gains `tokenRepositoryNames` and the frozen `BROKER_TOKEN_PERMISSIONS` = contents,
  pull_requests and issues write, metadata, actions and checks read (F4, CLO L11); each permission is in the manifest's
  `default_permissions` at or above that level (F89, F94); the classifier allowlist and the mint read the same call.
- [ ] AC-B22 Before `docker build`, `reusable-release.yml` runs `fetch-iron-proxy-binary.sh` in release mode: `crane pull`
  by digest from the private GHCR mirror, never by tag and never from docker.io; `cosign verify --offline` with the shared
  identity constant (`iron-proxy-cosign.env`, read by the script, the pin test and the restore path); the binary's sha256
  against the committed constant; the binary passed as the `egress-injector` named build context. The Dockerfile re-checks
  the sha256 and copies only the binary, not the Alpine userland (F49, CLO L2, L4, L13, obligation 2, R17). Any failure
  fails the release with no fallback; a test shows the release workflow cannot select the test mode.
- [ ] AC-B23 Translate synthesizes `Host` only when the header map has no `host` key and `request.host` is non-empty (G8);
  sub-rows 12i (present-unchanged), 12j (empty host -> `host-mismatch`) and 12k (a `host` key with no values ->
  `host-mismatch`) pass through both harnesses and 12h (synthesized) runs on the adapter harness only, synthesis being an
  adapter mapping as row 31 is (CTO 2026-12-11 fork E); CI row: `Host:
  github.com` inside an api.github.com tunnel gives 400 from the injector (SNI and Host mismatch) with one hook call (the
  synthetic CONNECT), zero for the inner request and nothing upstream (Phase 1.5 measurement; CTO Q5, 2026-12-11).
- [ ] AC-B24 Warm re-resolve: off to on never spawns and leaves the env identical; on to off disposes with cause `flag-off`,
  one notice, zero chain-dead (F5). Web-off disposes with cause `web-off`, one notice, zero chain-dead (F3).
- [ ] AC-B25 The F1 notice hook is registered on PostToolUse(Bash) and PostToolUseFailure(Bash) only when a chain was
  attempted (flag-off options byte-identical, pinned in `agent-runner-query-options.test.ts`; the ADR-287 Decision 7
  enumeration test names it); it captures (conversationId, generation) at registration and injects once per
  (generation, agent_id ?? "main") (R11); live chain: nothing injected; dead chain: exactly one injection across two Bash
  calls, one of them a non-zero exit; a throw: no output; it never sets `updatedToolOutput`.
- [ ] AC-B26 The rendered injector config has transforms grpc -> allowlist -> secrets, `upstream_proxy` = the forwarder
  only, and secrets rules by host and method with no `paths` (R13).
- [ ] AC-B28 Forwarder (R1, R18, R19, R21): with stdin `ignore` its behaviour and env equal today's golden (A-1, P3); with
  stdin piped and unarmed, inject hosts get 403; the arm line (credentials, `tunnelPath`, `injectHosts` from
  `inject-hosts.ts`, `deadText`) is accepted once, a second refused, and acknowledged with `egress-forwarder-armed` before
  the SDK query starts; no credential appears in argv or env; once armed an unparseable head gets 400/405 before the 407
  check (F105), targets are lowercased with one trailing dot stripped, the four inject hosts on :443 with the router-only
  credential go to `tunnel_listen` and on other ports get 403, the upstream-only credential always reaches the gateway,
  every other host goes out as today, and any connect error to `tunnel_listen` latches the route dead; the forwarder's
  unexpected exit marks the chain dead with stage `forwarder-exit` inside its identity guard, and an exit before bind gives
  `spawn-failed` (R5, R22).
- [ ] AC-B29 Token expiry (R2): at `expiresAt - 60s` the chain is disposed with cause `token-expiry`, no `egress-chain-dead`
  event, and the agent gets the CPO Q3 notice once.
- [ ] AC-B30 Process group (R10): the hook is spawned detached as a group leader and spawns the injector into its group;
  a ppid change against the value captured at start makes the hook kill the group; dispose kills `-pgid` when any live
  process has that pgrp and a constant spawn-path cmdline, including after the leader died (R21); the hook runs with `--max-old-space-size=128` (R16).
- [ ] AC-L20 Arm line (CLO L19): a malformed arm line yields a constant log message with no error text or input echo; no
  process logs the arm line at any level; a forwarder spawned with stdin `ignore` or outside chain mode refuses an arm line;
  no acknowledgement leaves `brokerLive` false and the session in the F2 posture.
- [ ] AC-B32 Release fetch (R22): `SOLEUR_IRON_PROXY_FETCH_FAILED stage=...` on any fetch failure, named in the failure
  email and Slack, `verify` labelled a possible tamper; the registry row (R20) and Guard 7 row 3e green.
- [ ] AC-B31 Chain-dead diagnostics (R16): the `egress-chain-dead` extra carries `exit_code`, `signal`, `uptime_ms` and
  `rss_kb_last`; the hook sends a best-effort `fault{op: "uncaught"}` with no message and no stack before exit (CLO L17);
  scrubbed injector lines carry `{conversationId, generation, proc}` only.
- [ ] AC-L3 The hook's env and argv hold no Flagsmith key, no `SENTRY_DSN` and no installation token; the hook has no Sentry
  (audit and fault cross the socketpair, re-validated by `safeVendFields`; F103's catch sends `fault{op}`). Sentry events
  carry only B-4 fields (amended memo item 4; CLO L6): no id in a tag, no error text in `fault`, `chain-dead` or
  `chain-refused`, no repository name, path, installation id or token prefix anywhere.
- [ ] AC-L4 The arm allows only an exact match on the normalised host from `inject-hosts.ts`, after the not-entitled,
  egress-not-running, malformed and loopback denies.
- [ ] AC-L5b Guard 7 measured end to end in the session-level CI rows.
- [ ] AC-L6 CI probes, from inside bwrap, Read/Grep/Glob/LS against `/dev/shm/soleur-egress-chain/` (the CA key, the hook
  roots, the token file) and the injector's `/proc/<pid>/environ`, and finds no credential (R9). If bwrap sees `/dev/shm`,
  a dedicated `--tmpfs` mount is added through an immutable redeploy before merge.
- [ ] AC-L7 (session-token clause) "The token must be the session token" means the scoped token minted for this session's
  chain (CLO L3); measured with AC-L15 and B-9.
- [ ] AC-L8 The provenance record meets AC-B8; restore refuses an unsigned or wrongly signed index (test; obligation 7, with
  the restore pin set named). Amended 2026-12-10 (CTO ruling, decision-challenges.md "AC-L8 restore path"): the injector's
  restore path is the release fetch, `fetch-iron-proxy-binary.sh --mode release`, which refuses an unsigned or wrongly
  signed index with the `iron-proxy-cosign.env` identities (tested); the restore pin set named is `REQUIRED_PINS` in
  `scripts/registry-pull-path-health.sh`, which holds `soleur-web-platform` (carrying the binary) and not the iron-proxy
  image (FLOOR stays 4); a premise-guard test fails if a host path starts pulling the image. CLO confirms the obligation 7
  addendum at the L-i re-screen.
- [ ] AC-L9 The spawn path cannot be overridden (test). The obligation-10 addendum in
  `knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md` and ADR-325 name the bake, the build-time
  cosign and digest check, `IMAGE_VERIFY_MODE` default `enforce`, the constant spawn path and the `warn` residual; a test
  shows no tracked production config sets `warn` (CLO L7).
- [ ] AC-L12 Memo section 15 carries items 1-12 (amendments to items 1, 4, 8 and 10; new 11 and 12; CLO L3, L14, L15,
  L17); section 14 item 3 gains "Met on the merge of PR #13857; see section 15 item 12."; the frontmatter
  `addendum_2026_12_05` value is the CLO L3 text, ending "Items 8-10 added 2026-12-09; items 11-12 and the amendments to
  items 1, 4, 8 and 10 added 2026-12-10."
- [ ] AC-L13b The AC-L13a scan also walks the hook entrypoint's closure over the esbuild metafile inputs from the options the
  Dockerfile uses (Guard 10); in the hook, every core dependency is a socketpair request.
- [ ] AC-L14b The PR body's "Does not carry to Cloudflare" list is the CLO L5 text verbatim (Appendix).
- [ ] AC-L15 `mintScopedInstallationToken` passes `repositories` from `session-scope.ts` and `BROKER_TOKEN_PERMISSIONS`; a
  test reads `repository_selection`, the repositories and the permissions back and fails closed on any excess; an empty or
  unresolved allowlist or a failed mint mints nothing and spawns no chain, with no unscoped mint and no cached token
  (Guard 13); the scoped token reaches only the injector.
- [ ] AC-L16 Obligation addenda: obligations 9 and 11 carry the CLO L2 addendum text in the dependency review; obligation 6:
  the image-pin test's Guard 3 admits exactly the new files by exact path (the release workflow, `iron-proxy-cosign.env`,
  the fetch script, the Dockerfile and the measure files; CLO L13); obligation 2 carries the CLO L13 addendum; the app
  image package and the GHCR iron-proxy mirror read `private` at the reviewed head.
- [ ] AC-B27 The F1 `refused` notice selects the no-connected-repository variant when the stage is `scope-empty` and the
  default text for every other stage, once per chain generation (CPO Q5).
- [ ] AC-L17 The 503 body and every F1 notice are constant copy-deck text: no request bytes, path, query, repository or token;
  the `refused` notice names no B-1 condition or member (CLO L8). The 503 text reaches the forwarder only in the arm line
  from `egress-chain.ts`, and stays the cause-neutral P-d text after every dispose cause; the F1 notice carries the cause.
- [ ] AC-L18 FR-S2 (if run; Phase 10: moved to #13946, CTO 2026-12-11, so not run in PR-3b2): dev GitHub App only; one named Jikigai-authored test repository; the token masked with
  `::add-mask::` first and revoked in an `always()` step; the real-token step only in a gated `pull_request` job (same-repo
  head, named environment) pre-merge, or on `workflow_dispatch` post-merge;
  no injector or hook log uploaded; the PR body records only outcomes, run id and date (CLO L9).
- [ ] AC-13871a `/user`, `/search/*`, `/rate_limit` and `/repositories/<id>` reads are refused with subreason
  `no-repository` and the P-b text; the conformance verdict columns (outcome, reason) are byte-equal to 87db69acd1 (CLO L1).
- [ ] AC-13871b A GET or HEAD with `_method` anywhere in the query, or a method-override header, is refused at step 3 as
  today (the `decodePercentRunsLegacy` floor intact) with the P-a read text; a write gets the P-a write text.
- [ ] AC-13871c A GET/HEAD `unclassified` refusal gets the P-c read text, each route sentence kept only if its CI row
  passed; a write gets the P-c write text; no request byte is interpolated.
- [ ] AC-13871d #11637 is `blocked_by` #13871 and #13946, read with
  `gh api repos/jikig-ai/soleur/issues/11637/dependencies/blocked_by` at the reviewed head; #13871 stays open; its flag-on items (1, 2, 3 as far as it rests on G3, the public-clone regression of P-h)
  link #13946.
- [ ] AC-CI Every CI-only suite named in Research Insights is green at the reviewed head (`gh pr checks`), including
  `approval-guard1-mutation` arm tiling if `DECLARED_TOTAL` moved, the census, the ESLint test-dirs ratchet, repo-wide
  containment and fixture-env adoption.
- [ ] AC-M A green `egress-chain-measure.yml` run on the reviewed head is cited in the PR body, with FR-S2 recorded or moved.
- [ ] AC-L-i The CLO's diff re-screen is written to `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3b2.md` on
  the reviewed head before the merge block is shown (scope in Operator Holds).
- [ ] AC-R17-preflight (CTO, 2026-12-10) Before ready, one CI run on the PR head runs `fetch-iron-proxy-binary.sh` in release
  mode (private GHCR, `cosign verify --offline`, sha256 against the committed constant) in a same-repo `pull_request` job with
  `packages: read`; the PR body cites its URL. The docker.io test-mode run in `egress-chain-measure.yml` does not count.
- [ ] AC-Dark `FLAG_CREDENTIAL_BROKER` reads 0 in dev and prd (read, not assumed); no public wording changed, and the only
  legal edits are memo sections 14-15, its frontmatter, the dependency-review addenda and the new counsel review.

### Post-merge (automated, soleur:ship / postmerge verification)

- [ ] The three Sentry rules exist after `apply-sentry-infra.yml` on the merge commit: a read-only Sentry rules API GET
  filtered by the three names (the `sentry-issue-read.md` runbook's token), not a dashboard.
- [ ] The release image carries `/app/bin/egress-injector` and the hook bundle: an image inspect of the deployed digest (the
  release workflow's output), and the `ci-deploy.sh` verify outcome (`IMAGE_VERIFY_MODE=enforce`) read from the deploy run.
- [ ] `apply-web-platform-infra.yml` on the merge commit planned no change.

## Test Scenarios

- Flag off: the A-1 golden is unchanged; no chain, no notice hook, zero flag reads during option build.
- Flag on, B-1 refuses (every session in this PR): mint-failed env, one `chain-refused` (`b1-refused`) event, one `refused`
  notice at the first Bash call, platform tools still push.
- Flag on, the CI harness spawns the chain directly (R14; no stub): a push to the allowlisted repo vends after approval; a push to another repo is refused with the
  not-allowlisted text; `gh api /user` gets `no-repository`; `gh search code payment_method` gets the read method-override
  text; a `/archive/` read gets the read `unclassified` text.
- Hook killed mid-session: one `egress-chain-dead` (`hook-exit`), the chain is disposed and the token revoked (R3), the
  forwarder answers 503 for the inject hosts while `npm install` from the registry still works, one notice at the next Bash
  call, no respawn.
- Forwarder killed mid-session: one `egress-chain-dead` (`forwarder-exit`) and the chain disposed (R5).
- Web access off mid-session: dispose with cause `web-off`, zero chain-dead, one notice.
- Token at `expiresAt - 60s`: dispose with cause `token-expiry`, zero chain-dead, one Q3 notice; a new conversation gets a
  new chain (R2).
- Approve a vend card with the flag off: `broker_off`, Approve absent on the landing page, deny still works.

## Dependencies & Risks

- **Dependencies.** PR-3b1 (merged); the pinned iron-proxy digest on zot (mirrored; the deploy path) and on the private GHCR mirror (the release fetch, R17); the dev GitHub App installation for
  FR-S2 (else moved); CTO R1-R17, CLO L1-L18 and CPO P-a..P-h and Q1-Q6 rulings (recorded in `decision-challenges.md`); the
  private GHCR mirror of the pinned digest for every release (R17).
- **Risk: iron-proxy behaviour differs from the source read** (hook failure, Host on the MITM path, real URI spellings,
  `type: file` re-read). Mitigation: the Phase 1.5 probe measures each before Phases 3-5 build on it, with each fallback
  decided in advance (F6; F7 moot after R13).
- **Risk: two more processes per session** (hook and injector, RSS). Mitigation: the R16 per-chain budget derived from the
  infra values, the hook's `--max-old-space-size=128`, a CI row; a budget breach reopens G5.
- **Risk: sessions longer than 60 min** lose GitHub via the chain at `token-expiry`, as today. Mitigation: a quiet dispose
  with its own notice (R2); documented in the runbook; a re-mint flips only on the CI `type: file` row.
- **Risk: bwrap sees `/dev/shm`** (R9). Mitigation: the AC-L6 probe from inside bwrap; if it sees the root, a dedicated
  `--tmpfs` mount through an immutable redeploy before merge.
- **Risk: GHCR availability gates every release** (R17). Mitigation: the release already logs in to GHCR and pulls from it;
  a failure blocks the release loudly rather than shipping without the injector.
- **Risk: CI-only suites red at ready time** (8 failures at PR-3b1). Mitigation: stay draft but dispatch `ci.yml` at each
  phase boundary if drafts skip the heavy suites, and cite the run URLs (R15); read `gh pr checks` after marking ready.
- **Risk: host contention.** No local full battery; affected suites by name; node_modules hard-linked.

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Rulings G1-G16, F1-F7, the plan-review rulings R1-R17 and the deepen rulings R18-R22 (2026-12-10) in `decision-challenges.md`; all
applied above. R1 (forwarder inject route), R13 (G16 revoked) and R14 (no B-1 stub) supersede earlier rulings.

### Legal (CLO)

**Status:** reviewed
**Assessment:** see the CLO rows (L1-L19) in `decision-challenges.md`, applied to Operator Holds, memo section 15, the
obligation 2 addendum, Encryption Posture, AC-L14b and the follow-up issue.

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
- The forwarder is ADR-278's shared egress path: with stdin `ignore` it must behave exactly as today (AC-B28), and the
  inject route must never fall through to the gateway for an inject host.
- The router-only and upstream-only credentials reach the forwarder only in the stdin arm line, never argv or env: the reaper
  matches `/proc` cmdline and `/proc/<pid>/environ` is readable by the same uid.
- The chain registry must be the `globalThis` symbol: a module-level Map in the Next route bundle is a different Map.
- `teardownEgressForwarder` takes a required cause literal; `disposeEgressChain` runs before its early return.
- A new `SUBREASONS`, `VEND_REASONS` or `DECIDE_OUTCOMES` member needs the three-pattern grep across consumers
  (cq-union-widening-grep-three-patterns), and a new `SilentFallbackOptions` field needs the cross-consumer grep.

## Appendix: memo section 15 text (CLO 2026-12-05; items 8-10 of 2026-12-09; L-g and L-h applied; CLO L3, L14, L15 and L17 of 2026-12-10 applied)

PR-3b2 adds this as section 15 of `knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`
and adds the frontmatter key `addendum_2026_12_05`, whose value ends "items 11-12 and the amendments to items 1, 4, 8 and
10 added 2026-12-10." (AC-L12). The text is the CLO's as carried from the PR-3b1 plan, with the CLO amendments of
2026-12-10 applied below: L3 (items 4, 8 and 10 amended, items 11 and 12 added), then L14 (items 1 and 11 rewritten for the
forwarder inject route, R1), L15 (item 10 rewritten for host-only secrets rules, R13), L17 (item 4 rewritten for R16's
fields) and L13 (item 12's last sentence, R17). Section 14 item 3 gains "**Met on the merge of PR #13857; see section 15 item 12.**" The
frontmatter value is (AC-L12):

`addendum_2026_12_05: "Hook placement and key custody (r9), conditioned on the merge of PR-3b2 of #11637 (PR #13857), which carries it, and describing production only from the first flag-on: one hook per session, holding only the derived action-hash subkey, its per-session mTLS server key and a verifier of the router-only credential, which is not a key; r9 does not fire; r3 re-screened, outcome unchanged; gate A-5's mirror limb met. Conclusion unchanged. See section 15. Items 8-10 added 2026-12-09; items 11-12 and the amendments to items 1, 4, 8 and 10 added 2026-12-10; items 2, 3, 8 and 11 amended 2026-12-11."`

Items 1 and 11 are checked against `egress-chain.ts`, `infra/egress-forwarder.mjs` and the hook's CONNECT check at the
re-screen. Item 11 is the CLO L19 text (R18 upstream-only credential, R19 one-time stdin arm line) as amended by CLO L20 on
2026-12-11 (tunnel listener on TCP loopback under R21's fallback; the hook's verifier check under CTO Q3). The injector
config carries no router-only credential and nothing that verifies it: the pinned injector's `tunnel_listen` has no
authentication (premise-probe-measurements, 2026-12-11). The hook verifies the router-only credential on each synthetic
CONNECT against the verifier from its handshake. The re-screen confirms item 11's custody list against the rendered config
(upstream-only credential only), the handshake schema and the arm line. This supersedes the router-only half of CTO R22
vii.

> ## 15. Addendum, 2026-12-05: hook placement and key custody (r9)
>
> Ruled by CLO agent, 2026-12-05. This addendum fires on the merge of PR-3b2 of #11637, the PR that carries it. It describes production only from the first flag-on.
>
> 1. **Placement** (amended 2026-12-10). There is one hook per session. The dispatcher spawns it in the app container on the session's host, beside that session's egress forwarder. The hook leads its own process group and spawns that session's injector into it. No hook, injector or forwarder is shared between sessions. The injector reaches the hook only by mTLS over that session's unix socket. The hook server and client roots are minted per session, separate from the session CA, and destroyed with it (B-10).
> 2. **Custody.** The hook holds no service-role key, no `SENTRY_USERID_PEPPER`, no Flagsmith key, no Sentry DSN and no installation token. It holds only (a) the action-hash subkey that the dispatcher derives with `deriveApprovalHashKey` and passes over the socketpair, and (b) its per-session mTLS server key. Beside (a) and (b) it holds the router-credential verifier of item 11: the SHA-256 of the exact `Proxy-Authorization` value the forwarder sends. The verifier is not a key. No component accepts it as a credential, and the credential it commits to is random and minted for one chain, so it cannot be recovered from the verifier. On each CONNECT through the tunnel listener the hook receives the router-only credential itself, compares its hash, and keeps neither that value nor any other `Proxy-Authorization` value after the comparison. It reaches the approval store only through create-vend, list-live and consume requests to the dispatcher. The dispatcher fills workspace, conversation and requester (B-7). Create-vend carries only the class, the host, the per-class B-5 fields and the body length in bytes. The dispatcher computes the action hash itself, and no hash or body crosses from the hook.
> 3. **r9 does not fire.** It fires if the hook gains any key beyond (a) and (b) (item 2's verifier is not one), serves more than one session, admits a tunnel without item 11's verifier check, or the dispatcher accepts a request outside that closed set. R1 narrows: a compromised hook exposes one session's plaintext, not the service-role key, the pepper or other sessions.
> 4. **r3, re-screened** (amended 2026-12-10). The B-4 list gains:
>    - `SOLEUR_EGRESS_CHAIN_DEAD` (`session`, `reason`);
>    - the Sentry event `egress-chain-dead` (`session`, `stage`, `last_ok_ms`, `pid_alive`, `exit_code`, `signal`, `uptime_ms`, `rss_kb_last`);
>    - the Sentry event `chain-refused` (`session`, `stage`, and for a B-1 refusal `workspace_id` and the failed condition's name);
>    - the log line for an empty scope (`session`, `stage`);
>    - the hook's fault notice (`op`);
>    - and, on each scrubbed injector line, `session`, `generation` and `proc`.
>
>    `stage`, `op`, `signal` and `proc` take values only from closed sets fixed in code; `generation` and the other added fields are numbers. `session` is the conversation id. No such event or line carries an error message or stack, a user id in any form, a repository name, a path or a token. The forwarder's inject-host route persists only the router-line fields. The outcome is unchanged.
> 5. **Push discovery** (shapes in AC-L7) is a read for section 2 and r8.
> 6. **B-8 timing.** The store activity of AC-L10 is written in PR-3c. The rest of B-8 stays after B-2.
> 7. Section 5, section 6 and the triggers stand. A Superseded marker naming this section goes under each of: the section 2 hook row, R1, section 6 ground 1's "one process shared by the host's sessions", and Q-1's placement parenthesis. Q-1 is re-derived from section 2 and this section before it is referred.
>
> 8. **Closed set** (added 2026-12-09; amended 2026-12-10 and 2026-12-11). The hook's socketpair requests are create-vend, list-live, consume, and the flag and web-access re-reads. Its one-way notices are the vend audit, the refusal audit, and a fault notice naming an operation from a closed set with no error text. The dispatcher sends the hook only the binding-and-subkey handshake, whose only fields beyond the binding are the action-hash subkey and the router-credential verifier (items 2 and 11), and the watchdog probe. Both audits carry only B-4 fields, re-checked by the dispatcher before it emits. Any other message, or one failing its schema, closes the channel and ends the chain. "That closed set" in item 3 means these.
>
> 9. **One core, one interception point.** PR-3b1 of #11637, which merges before PR-3b2, splits the vend decision into a core with no transport types and an iron-proxy adapter, checked against a shared conformance table. PR-3b2 runs that core in the per-session hook. This addendum covers only that adapter on the session's host. Running the core behind any other interception point fires r9 and needs a new re-screen. Passing the conformance table is evidence for no gate in this memo.
>
> 10. **Token scope (B-6)** (added 2026-12-09; amended 2026-12-10). The injector's installation token is minted once per chain, uncached, with `repositories` set to the session allowlist and `permissions` set to contents, pull requests and issues write, and metadata, actions and checks read. It has no admin, secrets or actions-write grant. The mint response is read back. The chain does not spawn unless the selection is `selected`, every repository is on the allowlist and no permission exceeds that set. The hook's repository check reads that allowlist from the same source. The injector attaches the token to a request to one of the four inject hosts only when the hook's verdict for that request is `inject` (B-9). Its secrets rules match host and method, not path, so the repository bound is the hook's check and the token's own scope. The token is revoked when the chain is disposed, dies or is reaped, and a failed revoke is mirrored to Sentry. A token that escapes revocation lapses at GitHub's expiry, at most 60 minutes after mint. An empty or unresolved allowlist, or a failed mint, mints no broker token. The session then gets no GitHub token in its sandbox: no unscoped mint and no cached token. With the flag off or unresolved, or the session unentitled, the installation token the session receives today is unchanged (A-1).
>
> 11. **Custody of the other chain processes** (added 2026-12-10; amended 2026-12-11). There is no separate router. In a session with a live chain, the session's egress forwarder sends CONNECTs for the four inject hosts on port 443 to the injector's tunnel listener, using a per-chain router-only credential. The tunnel listener is a TCP port bound only to the app container's loopback address, because the pinned injector refuses a unix socket there. It has no authentication of its own. The injector passes every CONNECT it receives to the hook with the client's `Proxy-Authorization` unchanged. The hook admits a tunnel only when the CONNECT carries exactly one `Proxy-Authorization` whose SHA-256 equals the chain's router-credential verifier in a constant-time comparison. It refuses every other CONNECT with an explicit refusal before any upstream connection, so no token is attached. The router-only credential is random, at least 128 bits, and minted for one chain. The dispatcher puts the credential only in the arm line and its verifier only in the hook's handshake, and writes neither to any file. A CONNECT carrying the chain's second, upstream-only credential always goes to the egress gateway, never to the injector. The injector alone uses that credential, for its own upstream connections. After the chain is up, the forwarder receives both credentials, the inject host set and the fixed dead-chain text in one line on its standard input. It accepts that line once, refuses any further line, and receives no other message. Neither credential is in its env or argv. It holds no installation token, no session CA key and no hook key, and it does not terminate TLS. Once a connection to the injector is refused, it answers the inject hosts with the fixed text, and its other egress is unchanged. For r9 and B-10, "router" means this route. The token and the upstream-only credential reach the injector only through mode-0600 files in the chain directory, on tmpfs, outside every sandbox mount and denied to the file tools. The token never passes through the env or argv of the hook or the injector, and the hook never reads it. The injector holds the session CA key, the token, the upstream-only credential and the hook client key; it holds neither the router-only credential nor its verifier. None of these is in the sandbox's env or argv. At dispose and at chain death, the hook and injector are killed, the token is revoked and the directory is removed (B-10). The forwarder outlives a dead chain.
>
> 12. **Gate A-5, mirror limb** (added 2026-12-10). Met on the merge of PR #13857, the first PR that references the image in production configuration. The provenance file records signing mirror run 47706845678 and verify runs 47725888587 (started 3 h 01 min after the mirror's last job ended) and 47901194358. Each shows the index digest equal to the pin at GHCR and zot, both signatures verifying with the pinned identity, and GHCR private. No zot recut or replace ran after the mirror run. The release workflow verifies the signature and the binary's sha256 before the build, and the Dockerfile checks the sha256 again.

## Appendix: copy rows (CPO P-a..P-h and Q1-Q6, 2026-12-10)

These land in `credential-vend-copy-deck.md` in Phases 5, 8 and 9 with the code that renders them, each marked
"copywriter sign-off owed (C4)". `{push / request}` is the deck's existing placeholder; `{owner}/{repo}` is literal (gh
fills it). No string interpolates request bytes. All ASCII (P7).

| Surface | Key | Text |
|---|---|---|
| Agent | invalid-action, method-override, read | This read has `_method` in its query, or a method-override header, and Soleur refuses both because they can turn a read into a write. `_method` counts anywhere in the query, including inside a value such as a search term, a branch name or a file path. The Owner's GitHub access was not used for this {push / request}. Do not retry it unchanged: it is refused the same way. Rephrase the query so it does not contain `_method`, or read from the checked-out repository with Grep or Read instead, for example after `git fetch`. |
| Agent | invalid-action, method-override, write | This request asks GitHub to treat it as a different method, through `_method` in its query or a method-override header. Soleur refuses method overrides. The Owner's GitHub access was not used for this {push / request}. Do not retry it unchanged. To open a pull request, use the `create_pull_request` platform tool; for a push, use the `github_push_branch` platform tool. Otherwise tell the user this change can't be made from here. |
| Agent | not-allowlisted, no-repository (write wording revised by CPO 2026-12-11) | This request does not name one of this conversation's repositories (for example a `/search`, `/user`, `/rate_limit` or `/repositories/<id>` address), and the Owner's GitHub access can be used only for those repositories. The Owner's GitHub access was not used for this {push / request}. Do not retry it unchanged, and do not retry it as a search limited with `repo:`: that is refused the same way. If it is about one of this conversation's repositories, name the repository in the address instead, for example `gh api repos/{owner}/{repo}/issues`, search the checked-out repository with Grep or Read, or use a platform tool such as `github_read_issue` or `github_list_pull_requests`. If you need something outside this conversation's repositories, such as creating a repository or a gist, tell the user it can't be done from here. |
| Agent | unclassified, read | Soleur has no rule for this kind of GitHub read, so it can't use the Owner's GitHub access. The Owner's GitHub access was not used for this {push / request}. Do not retry it unchanged. For a source archive, use `gh api repos/{owner}/{repo}/tarball/<ref>` instead of an `/archive/` URL. For a release file, use `gh release download` instead of a `releases/download` URL. Git LFS files can't be downloaded with the Owner's GitHub access yet; tell the user if you need them. For anything else, read the checked-out repository with Grep or Read, or use a platform tool such as `github_read_pr`. |
| Agent | unclassified, write (LFS sentence added by CPO G 2026-12-11) | Soleur could not tell what this GitHub request would change, so it can't use the Owner's GitHub access. The Owner's GitHub access was not used for this {push / request}. Do not retry it unchanged. Git LFS can't be used with the Owner's GitHub access yet, for downloads or uploads; if this was a Git LFS request, tell the user. For a push, use the `github_push_branch` platform tool; to open a pull request, use the `create_pull_request` platform tool. Otherwise tell the user this change can't be made from here. |
| Agent | chain-dead (dead-chain 503 body; supersedes the deck's Agent chain-dead row) | The connection this session uses to reach GitHub is down and does not come back in this session. The Owner's GitHub access was not used for this {push / request}. Do not retry in a loop. Tell the user that GitHub can't be reached with the Owner's GitHub access from this conversation right now. For a push, use the `github_push_branch` platform tool; to open a pull request, use the `create_pull_request` platform tool. If the user asks again later, retry the same command unchanged once: an approval the Owner already gave still covers it until 1 hour after it was requested. If that retry is refused the same way, suggest starting a new conversation; an approval the Owner gave in this conversation does not carry over to it. (CPO fix-round P5) |
| Agent notice | chain-dead (F1) | Soleur notice: the connection this session uses to reach GitHub is down and does not come back in this session. If a recent `git` or `gh` command failed with a proxy error or HTTP 503, this is why. From now on the Owner's GitHub access can't be used in this session, and `git` and `gh` commands that reach GitHub will fail here, including reads such as `git fetch`. Do not retry them in a loop or try to work around the failure. Tell the user GitHub can't be reached with the Owner's GitHub access from this conversation right now. Use the platform tools instead: `github_push_branch` for a push, `create_pull_request` to open a pull request, and `github_read_pr`, `github_read_issue`, `github_list_pull_requests` or `github_read_ci_status` to read. If the user asks again later, retry the same command unchanged once: an approval the Owner already gave still covers it until 1 hour after it was requested. If that retry fails the same way, suggest starting a new conversation; an approval the Owner gave in this conversation does not carry over to it. (CPO fix-round P5) |
| Agent notice | token-expiry (F1, R2, CPO Q3) | Soleur notice: this session has reached its limit of about 1 hour for using the Owner's GitHub access. If a recent `git` or `gh` command failed with a proxy error or HTTP 503, this is why. From now on the Owner's GitHub access can't be used in this session, and `git` and `gh` commands that reach GitHub will fail here, including reads such as `git fetch`. Do not retry them or try to work around the failure. Use the platform tools instead: `github_push_branch` for a push, `create_pull_request` to open a pull request, and `github_read_pr`, `github_read_issue`, `github_list_pull_requests` or `github_read_ci_status` to read. If the user needs `git` or `gh` with GitHub again, tell them about the 1-hour limit and suggest starting a new conversation. An approval the Owner gave in this conversation does not carry over to it. (CPO fix-round P5) |
| Agent notice | web-off, flag-off (F1) | The existing `session-restart-required` texts, with "The Owner's GitHub access was not used for this {push / request}." replaced by "From now on the Owner's GitHub access can't be used in this session." |
| Agent notice | refused, default (F1, F2) | Soleur notice: this session has no GitHub access for `git` or `gh`, so commands that reach GitHub will fail here, including reads such as `git clone`, `git fetch` and `gh api`. The Owner's GitHub access can't be used from the command line in this session. Do not retry those commands or try to work around the failure. Use the platform tools instead: `github_push_branch` for a push, `create_pull_request` to open a pull request, and `github_read_pr`, `github_read_issue`, `github_list_pull_requests` or `github_read_ci_status` to read. If the user's request needs something these tools can't do, tell the user it can't be done from this conversation right now; otherwise you do not need to mention this. |
| Agent notice | refused, no connected repository | Soleur notice: this conversation is not connected to a GitHub repository, so `git` and `gh` commands that reach GitHub will fail here, including reads such as `git clone` and `gh api`. The Owner's GitHub access can't be used in this session. Do not retry those commands or try to work around the failure. If the user's request needs GitHub, tell the user this conversation is not connected to a GitHub repository; to work on one, the workspace owner selects Set Up Project in the Project section of the workspace settings, and then the user starts a new conversation. |
| Human | broker_off alert title (card, landing; role=alert) | Your approval was not recorded |
| Human | broker_off alert body | Approving requests to use your GitHub access isn't available for this workspace right now. Your GitHub access was not used for this {push / request}. You can still deny it, or it expires on its own. |
| Human | landing pending note (Approve absent; replaces the info line; not role=alert) | Approving isn't available for this workspace right now, so this page shows only Deny. Your GitHub access was not used for this {push / request}. If you do nothing, the request expires on its own. |
| Human | landing approved-but-unavailable title | Approved. This {push / request} can't use your GitHub access right now. |
| Human | landing approved-but-unavailable line (replaces `approvedLine` / `approvedLateNeutral`) | Using your GitHub access isn't available for this workspace right now, so a retry by your agent would be refused. Your GitHub access has not been used for this {push / request}. If it becomes available again before this approval expires at {time}, your agent can still use it once. Revoke it to stop that. |

Notes (not shipped text): in `unclassified, read`, each route sentence stays only if its Phase 10 CI row passes (P-c); in
`refused, no connected repository`, use the product's real name for the connect action, or end the text at "...not connected
to a GitHub repository." (P-h; resolved in Phase 5 task 5.3 by CPO, 2026-12-11: "Set Up Project", owner-only, named above). Known pre-detection window (R12, recorded in the deck, no new agent text): while a hung
hook is not yet marked dead, `git` shows the output the Phase 1.5 row records; the chain-dead notice follows at the next Bash
call after detection.

Layout (P-e, P-f): the card shows Deny only (no Approve, no disabled Approve, no Reload, no footer hint); the landing drops
the "One-time ..." footer hint and keeps the countdown chip; the approved badge stays `Approved · one use` with the revoke
hint and button. The stale footer "Approve returns after a reload" never renders with `broker_off`. Older client bundles
get the existing `decideFailed` text (as frame 03B).

## Appendix: PR body "Does not carry to Cloudflare" list (CLO L5, replaced by CLO L16, one item added by CLO L20; AC-L14b)

> **Does not carry to Cloudflare**
> - The per-session chain: session CA, iron-proxy injector and transform-hook process. The hook leads a process group and spawns the injector into it.
> - The egress forwarder's inject-host route, dead-chain latch and 503 reply; the per-chain router-only and upstream-only credentials; and the one-time arm line that delivers them on standard input.
> - The injector's loopback tunnel listener and the hook's check of the router-only credential on each CONNECT.
> - mTLS between injector and hook over the per-session unix socket, with per-session hook server and client roots.
> - The socketpair between hook and dispatcher and its closed message set.
> - The rendered iron-proxy configuration: host-and-method secrets rules and `max_request_body_bytes`.
> - The scoped installation-token mint: `repositories` set to the session allowlist, the six-entry permission set, the readback, delivery through a mode-0600 file under `/dev/shm`, and revocation at dispose, at chain death and by the reaper.
> - The flag-on environment rows (`NODE_EXTRA_CA_CERTS`, `GIT_SSL_CAINFO`, the `GH_TOKEN` placeholder, `NO_PROXY`).
> - The process-group watchdog and the one-time cause notice.
> - The reaper's process match.
> - Removal of paths, queries and bodies from the injector's output before journald.
> - The release workflow's fetch of the injector binary (digest pull, offline signature check, sha256 check) and the build's re-check.
> - The CI measurement rows.
>
> Cloudflare Sandbox is a possible later interception point, untested, owned by #9859 Arm D. Whether any item above has a counterpart there is unmeasured.

## Appendix: dependency-review obligation 2 addendum (CLO L13, 2026-12-10)

Added under obligation 2 of `knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md` in Phase 1:

> **Addendum 2026-12-10 (PR-3b2, CTO R17, CLO L13):** the injector binary reaches production only inside the app image, which deploys from zot as before. Before `docker build`, the release workflow pulls the image by the pinned digest from the private GHCR mirror with `crane pull`. It then runs `cosign verify --offline` with the pinned identities, issuer and trusted root (`apps/web-platform/infra/iron-proxy-cosign.env`) and checks the binary's sha256 against the committed constant; the Dockerfile checks it again. GHCR is accepted as the build source because it holds the same signed index as zot under the same identity check. Any failure fails the build, with no fallback to a tag or to Docker Hub. The CI measurement's test mode pulls Docker Hub by the same digest without cosign and checks the same sha256. It is not production configuration, and the release workflow cannot select it.
