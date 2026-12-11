# Tasks: credential broker PR-3b2, the iron-proxy carrier (#11637)

Plan: `knowledge-base/project/plans/2026-12-10-feat-credential-broker-pr3b2-iron-proxy-carrier-plan.md`.
Rulings: `decision-challenges.md` (G1-G16, F1-F7, R1-R17, L1-L18, P-a..P-h, Q1-Q6).
Every phase writes its failing tests first, then the code, then runs the phase's affected suites by name. No local full
battery and no `npm ci` under load. The PR stays draft until Phase 11 and is pushed at each phase boundary (R15).

## Phase 0: Preconditions

- [x] 0.1 Move the chain plan's PR-3c section to its own plan on branch `feat-credential-broker-pr3c-11637`, cut from main,
  with a draft PR whose body says `Ref #11637`.
- [x] 0.2 Add the supersession note to `2026-12-09-feat-credential-broker-pr3b2-chain-plan.md`.
- [x] 0.3 Update #13946 (filed before plan review) so it holds obligations 9 and 11, G1(b) with path scoping (R13), the G2 LFS rule, the P-h regression, the
  `chain-refused` mint/spawn rule, the spike retirement, and FR-S2 if it moves.

## Phase 1: Bake, pin, A-5 record (R17)

- [x] 1.1 Tests: `iron-proxy-image-pin.test.ts` parses `iron-proxy-cosign.env`; rows for `fetch-iron-proxy-binary.sh`
  (digest pull, offline cosign, sha256, no tag, no docker.io in release mode); the Dockerfile `sha256sum -c` stage; the
  release workflow cannot select the test mode; Guard 5 rows; Guard 3 admits exact paths (AC-L16).
- [x] 1.2 Code: `apps/web-platform/infra/iron-proxy-cosign.env`, `apps/web-platform/infra/fetch-iron-proxy-binary.sh`,
  the `reusable-release.yml` step before the build (step `id`, pinned `crane` installed in the step, `cosign-installer`
  moved ahead and re-gated, `build-contexts`, `SOLEUR_IRON_PROXY_FETCH_FAILED stage=...` named in the failure email and
  Slack; R22), the Dockerfile `egress-injector` stage.
- [x] 1.3 Provenance file: runs 47706845678, 47725888587 and 47901194358 with the CLO L4 fields, plus how the sha256 was
  derived (CLO L13).
- [x] 1.4 Dependency-review addenda under obligations 2 (CLO L13 text), 9, 10 and 11.
- [x] 1.5 Restore-refuses-unsigned test (AC-L8); spawn-path and no-`warn` tests (AC-L9).
- [x] 1.6 First slice of `egress-chain-measure.yml`: test-mode fetch, `docker build --target runner` with no push; ledger
  row in `scripts/pr-fanout-ledger.txt`.
- [x] 1.7 AC-R17-preflight (CTO 2026-12-10): a same-repo `pull_request` job with `packages: read` runs
  `fetch-iron-proxy-binary.sh` in release mode (private GHCR, `cosign verify --offline`, committed sha256) on the PR head;
  cite the run URL in the PR body. The FR-S2 job uses `pull_request`, never `pull_request_target`.

  Evidence: egress-chain-measure run https://github.com/jikig-ai/soleur/actions/runs/48672340139 on 6a49158274 (runner-build success, release-fetch-preflight success).
## Phase 1.5: Premise probe (F6, R4)

- [x] 1.5.1 Stub-hook rows: UNSPECIFIED/empty, INTERNAL, UNAVAILABLE, DEADLINE_EXCEEDED, mid-call reset, mTLS failure,
  oversize reply, never-answering stub, transform-error status, REJECT 0 -> 403, `modified_request` header drop, cap + 1,
  Host vs req.Host, measured URIs, `type: file` re-read, no forwarder secrets stage, `upstream_proxy` upstream-only
  credential (R18), unix-socket `tunnel_listen` (R21), SNI,
  RSS, hung-hook git output (R12). Done 2026-12-11: `test/infra/egress-chain/measure.test.sh` (25 rows, green against
  the pinned binary; the `premise-probe` job of `egress-chain-measure.yml`); results in `premise-probe-measurements.md`.
- [x] 1.5.2 Apply a decided fallback if any row fails; Phases 3-5 wait for green. Done 2026-12-11: R21 fallback (TCP
  loopback `tunnel_listen`), G7 fallback (no refresh); F6 fallback not fired (CTO Q1); the new obligations below come
  from CTO Q1-Q7 and CLO L20 (`decision-challenges.md`).

## Phase 2: Scoped mint and session scope

- [x] 2.1 Tests: `github-app-scoped-mint.test.ts`; `session-scope.test.ts` rows for `tokenRepositoryNames` and
  `BROKER_TOKEN_PERMISSIONS`; the manifest subset test.
- [x] 2.2 Code: `mintScopedInstallationToken`, `revokeInstallationToken`, the `session-scope.ts` extension.

## Phase 3: Channel protocol, hook entry, build script, closure scan

- [x] 3.1 Tests: `test/egress-chain/protocol.test.ts`, `hook-closure.test.ts` (path-keyed allowlist, Guard 10),
  `handler.test.ts` F103 and no-UNSPECIFIED rows, `transport-boundary.test.ts` Guard 8 amendment, a hook bundle boot test;
  Phase 1.5 additions: the `main.ts` reply-serialization guard (only CONTINUE or REJECT, else REJECT `internalReply`;
  encoder rows forcing 0, 7, absent; CTO Q1); `withoutHeaders` REJECT when a strip leaves zero header values, and
  `harness-iron-proxy.ts` modelling iron-proxy's keep-original-on-empty-map (CTO Q2); `connect.ts` CONNECT gate rows
  (router-credential verifier in the handshake schema, constant-time, exactly one header, inject host :443, `url`, `sni`,
  no tunnel, no body, refuse-all before the verifier arrives; CTO Q3, CLO L20); TransformResponse answered CONTINUE
  locally (CTO Q7).
- [x] 3.2 Code: `server/egress-chain/protocol.ts`, `server/egress-adapters/iron-proxy/main.ts` (process-group leader,
  ppid watchdog, `fault{op:"uncaught"}`), `scripts/build-egress-bundles.mjs`, the Dockerfile builder call.

## Phase 4: Forwarder inject route (R1, R18, R19, R21)

- [x] 4.1 Tests: `egress-forwarder-inject-route.test.ts` (stdin-`ignore` golden; unarmed 403; arm line once, second
  refused, acknowledgement; 400/405, 407; host normalisation; non-443 inject port 403; router-only credential to
  `tunnel_listen`; upstream-only credential always to the gateway; latch on any connect error; 503 text; non-GitHub after
  the latch; no credential in argv, env, a reply or a log); Phase 1.5 additions: `tunnel_listen` is a loopback
  `host:port`; the forwarder sends exactly the `Proxy-Authorization` value whose sha256 is the handshake verifier (a
  cross-phase contract test); R3 flip SNI check on armed non-inject CONNECTs (CTO Q4 rows: case, trailing dot, fullwidth,
  IP literal with SNI api.github.com, example.com with SNI github.com, server-first protocol, split ClientHello).
- [x] 4.2 Code: `infra/egress-forwarder.mjs` (arm line, route), `server/egress-forwarder.ts` (stdin `pipe` when a chain is
  attempted, `armEgressForwarder`).
- [x] 4.3 G8 (CTO G8, Q5, fork E): `translate.ts` appends `["Host", request.host]` only when the header map has no `host`
  key in any case and `request.host` is non-empty; `duplicateHeaders: true` kept; `translate.test.ts` rows; conformance rows
  12h (synthesized, adapter harness only), 12i (present-unchanged), 12j (empty host) and 12k (a `host` key with no values)
  through both harnesses with every existing verdict column unchanged; the L-i re-screen scope names the synthesis. The CI
  row (`Host: github.com` inside an api.github.com tunnel -> the injector's 400) is Phase 10's.

  Done 2026-12-11: `test/egress-forwarder-inject-route.test.ts` (75 rows) and
  `test/egress-adapters/iron-proxy/forwarder-connect-contract.test.ts` (the cross-phase contract through `admitsConnect`);
  forks A-E ruled by the CTO (`decision-challenges.md`). The 5 s connect-timeout latch is implemented but has no unit row
  (a loopback connect cannot be made to hang in a unit test); the refused-connect and after-dispose latch rows are unit-tested.

## Phase 5: Chain lifecycle

- [x] 5.1 Tests: `egress-chain.test.ts` (spawn order ending in the forwarder arm and its acknowledgement, `globalThis`
  registry (R20), pgid identity check that works after the leader died (R21), `/dev/shm` root and tmpfs check, rendered
  config with the upstream-only credential, dispose,
  watchdog, token-expiry, markChainDead disposes, end-cause table rows, `chain-refused` rows, RSS budget);
  `egress-chain-teardown-sites.test.ts` (Guard 11: identity-guarded deletes, literal causes including
  `reResolveWarmWebEgress` -> web-off/flag-off and the revoked-path defence -> web-off, forwarder-exit inside the identity
  guard, pre-bind exit = spawn-failed, import direction); reaper rows; Phase 1.5 additions (CTO Q6): readiness = alive,
  `tunnel_listen` accepts, listening inode owned by the injector pid; exit code never decides (0 on a fatal start);
  allowlisted spawn env with no proxy variable; rows: env keys within the allowlist, parent `HTTPS_PROXY` to a closed port
  still works, a squatter on the port gives `spawn-failed`; the dispatcher sends the verifier in the handshake.
- [x] 5.2 Code: `server/egress-chain.ts`; `teardownEgressForwarder(conversationId, cause)` and every call site;
  `chain-dead` in `VEND_REASONS`; `markChainDead`; `SilentFallbackOptions.fingerprint?`; the
  `SOLEUR_EGRESS_CHAIN_DEAD` log line.
- [x] 5.3 Resolve the connect-repository action name for P-h variant (b) (CPO Q5).

## Phase 6: Env, flag, arm, brokerLive, B-1 seam, B-3 scrub, notice hook

- [x] 6.1 Tests: `a1-env-parity.test.ts` flag-on and F2 rows; the shared `NO_PROXY` row; notice hook rows
  (PostToolUse and PostToolUseFailure, per generation and agent); ADR-287 hook enumeration; F5 rows; sandbox census;
  B-1 seam and Guard 12 caller scan; B-3 scrub.
- [x] 6.2 Code: `cc-dispatcher.ts` (posture before the mint block), `agent-env.ts` (`brokerPlaceholder`),
  `agent-runner-query-options.ts`, `server/egress-chain-notice-hook.ts`, `server/credential-broker/b1-seam.ts`, the scrubber.

## Phase 7: Sentry rules and runbook

- [x] 7.1 Tests: three op-contract tests; Guard 3 rows including the lifecycle-only trigger mutant.
- [x] 7.2 Code: `issue-alerts.tf` resources 49, 50 and 51 with `trigger_conditions = []`; the header count by grep;
  `alert-reference.json`; `fingerprintBy`; runbook `credential-broker-alerts.md`.

## Phase 8: AC-B16 (flag-off approve)

- [x] 8.1 Copywriter pass on the P-e human rows (with the Q1 sentence).
- [x] 8.2 Frames 03C, 03C-L, 03D, 03E (and the 03B annotation) by ux-design-lead, before any component edit.
- [x] 8.3 Tests: decide, route, WS, wire-parity, reattach, landing and card rows.
- [x] 8.4 Code: `ApprovalBrokerOffError`, `vendGate`, route, `ws-handler.ts`, `reattach.ts`, landing page, card,
  `approval-wire.ts`, `approval-card-state.ts`, `APPROVAL_OPS.vendFlagReadFailed`, copy deck.

## Phase 9: #13871 text folds

- [x] 9.1 Tests: `vend-agent-text.test.ts`, `intercept.test.ts` `textCtx.read`, conformance rows through both harnesses
  with the verdict columns byte-equal to 87db69acd1.
- [x] 9.2 Code: `vend-agent-text.ts`, `intercept.ts`, `classify.ts` (`no-repository`), copy deck.

## Phase 10: CI measurement, end to end

- [x] 10.1 Full `egress-chain-measure.yml` rows (AC-B3, AC-L5b, AC-L6 from inside bwrap, AC-B11, C15, F95, latch,
  RSS, P-c routes); the harness calls spawn directly; the cheap skip job; Phase 1.5 additions: the empty-header-map
  real-chain row (CTO Q2), the G8 row expecting the injector's 400 (CTO Q5, AC-B23), the CLO L20 `tunnel_listen`
  rejection rows and positive control.
- [x] 10.2 FR-S2 in a gated `pull_request` job, or move it to #13946. Moved to #13946 (CTO 2026-12-11).
- [x] 10.3 (merge-blocking, CPO 2026-12-11 Phase 9 ruling A) A P-c route row that fails (tarball via `gh api`, `gh release
  download`, each through its redirect hop) removes its sentence from the read `unclassified` text, the deck row and the
  anchor in `vend-agent-text.test.ts` before merge.

  Done 2026-12-11: the 21 session rows pass in run https://github.com/jikig-ai/soleur/actions/runs/48776155092
  (`premise-probe-measurements.md`, "CI run (Phase 10 session rows)"). Both P-c rows pass, so no sentence is removed.
  AC-B4 got a 5 s core read deadline (CTO ruling B); R16 N = 256 MiB, with a CI peak of 179,900 kB.

## Phase 11: ADR, C4, memo, legal record, ready

- [x] 11.1 ADR-325 amendment (single-hook Consequence superseded), ADR-278 addendum, C4 components and the dynamic view.
  Done 2026-12-11: `egressInjector`, `egressHook`, dynamic view `egressChainFlagOn`; ADR, markdown, C4 syntax/render/parity/freshness checks green.
- [x] 11.2 Memo section 15 (items 1-12 as amended by CLO L3, L14, L15, L17, L13, L20), section 14 item 3 note, frontmatter.
- [x] 11.3 PR body: the four effects of landing on the first line, the CLO L16 Cloudflare list (plus the L20 item), the measure run, the RSS
  budget arithmetic. Written to `pr-body.md` beside this file (the lead applies it).
- [ ] 11.4 Mark ready (no auto-merge), read `gh pr checks` at the reviewed head.
- [ ] 11.5 CLO L-i diff re-screen to `knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3b2.md`.
- [ ] 11.6 Stop at the arm step and show the operator the exact landing block with the reviewed head SHA (Operator Holds).
