Merging this PR has four effects: (1) `apply-sentry-infra.yml` creates three Sentry issue alerts (`credential-vend-refused`, `egress-chain-dead`, `approval-vend-unshown`); (2) the release workflow fetches and verifies the iron-proxy injector binary, and the app image ships it with the hook bundle; (3) `apply-web-platform-infra.yml` runs its targeted apply (expected: no change); (4) the paid `scheduled-real-sdk-ask-probe.yml` runs once.

Ref #11637

## Summary

PR-3b2 of the credential broker (ADR-325, epic #9842) adds the production carrier for the interception core that PR-3b1 (#13848) merged. **It ships dark.** `FLAG_CREDENTIAL_BROKER` stays `0` in dev and prd. The B-1 seam refuses every chain until PR-3c, so no production session gets a chain. No public or legal wording changes. Live at merge (flag 0):

- AC-B16: the approve route's pre-read, which runs on approve only. Its rows pin non-vend approve, deny and revoke as unchanged.
- One extra Flagsmith read per repository-lifecycle cold dispatch, run in parallel with the existing reads (CTO R3). The session env is unchanged. When Flagsmith is slow, the read can add about 1.1 s per timed-out attempt, up to about 3.7 s.
- The system prompt of every Command Center session with no GitHub token changes. A session with no connected repository is told that the workspace owner selects Set Up Project in the Project section of Workspace settings and then the user starts a new conversation (was: Workspace settings → Connect repository). A session whose repository is connected but has no token, or whose repository read failed, is told GitHub access is unavailable in this session (CPO P5).
- The askpass helper is written with a no-follow, create-exclusive write and a rename. A `.git` that is a symlink or a file now gets no askpass and a Sentry `askpass-write` event, where before the dispatch could fail or write through the link.

- **One chain per session** (`server/egress-chain.ts`). The chain is the session's name-constrained CA, the iron-proxy injector and the transform hook, in a tmpfs directory under `/dev/shm`. It is spawned only at cold dispatch and never respawned. Every failed step leaves nothing behind. Disposal kills the process group, revokes the token and removes the directory.
- **The hook** (`server/egress-adapters/iron-proxy/main.ts`, `hook-service.ts`, `channel-client.ts`, `connect.ts`) is the only interception point that runs the core. It leads its own process group and spawns the injector into it. The injector reaches it by gRPC over mTLS on a per-session unix socket. Every core dependency is a request on a closed fd-3 socketpair to the dispatcher. The hook admits a tunnel only when the CONNECT's router-only credential matches the chain's verifier in a constant-time comparison.
- **The forwarder's inject route** (`infra/egress-forwarder.mjs`). One stdin arm line, sent after the chain is up, carries both per-chain credentials. Armed, the forwarder sends the four GitHub inject hosts to the injector. It closes a non-inject tunnel whose SNI names an inject host. When the chain dies, the inject route latches to a fixed 503, and other egress is unchanged (ADR-278 addendum).
- **The scoped token** (`server/github-app.ts`). It is minted once per chain, with `repositories` set to the session allowlist and the six-entry permission set. The mint response is read back, and the token is never cached. It is revoked at dispose, at chain death and by the reaper. A session with the flag on but no chain gets today's mint-failed posture: no unscoped mint and no cached token (F2). That includes a repository session whose web access is off (`web-off`) and one whose flag read fell back or failed while the env mirror reads 1 (`flag-unreadable`) (CTO R1). With the mirror at 0, an unresolved read keeps today's posture (memo section 15 item 14).
- **The bake** (`infra/fetch-iron-proxy-binary.sh`, `reusable-release.yml`, Dockerfile). The release fetches the binary by digest from the private GHCR mirror. It runs `cosign verify --offline` and checks the sha256 against the committed constant, and the Dockerfile checks the sha256 again. Any failure fails the release, with no fallback.
- **Observability.** An unreadable broker flag is reported to Sentry (`op:flag-unreadable`, tags `mirror` and `subreason`) once per process per mirror value per subreason per 5-minute window: error level while the mirror reads 1, a warning for a failed read while it reads 0, nothing for a fallen-back read at mirror 0. Route events, dep timeouts and hook faults are logged once per kind and counted on the chain's or forwarder's end line, so an agent cannot flood Better Stack through those three sources (CTO fix-round R2, R4 to R6). The hook's and injector's own warn-level output lines are still logged per line, after the B-3 scrub. Three Sentry issue alerts. `chain-refused` and `egress-chain-dead` events carry closed-set stages. Injector output is scrubbed of paths, queries and bodies before journald. The agent gets a one-time cause notice (`server/egress-chain-notice-hook.ts`).
- **Guard 7, the revocation bound** (CTO 2026-12-11, Phase 11). Each request gets one 4.5 s decision budget, which starts when the gate's flag read starts. The web read, `decideVend`'s flag read, list and consume each get the smaller of their own deadline and the time left. The worst case is 30 s flag cache + 0.2 s Flagsmith timeout + 4.5 s = 34.7 s, under 35 s. Before this change a write could reach 36 s. The hook's create call is bounded at 5 s; before, only the 30 s channel timeout bounded it. The change only refuses sooner and uses existing reason codes. The budget rows in `vend-decision.test.ts` and `intercept.test.ts` pin it; a consume with under 1 s of budget left is refused without being called (CTO R5).
- **Agent text** (CPO fix-round P1 to P5). In a session whose broker posture is not off, the prompt no longer tells the agent that turning web access off restores `gh`, and the live addendum overrides the baseline's "never run `git push`" and the `gh` 403 directive's automatic-retry claim. The scope-empty notice names Set Up Project only when the prompt does (CTO R8), and no notice promises that a push in a new conversation needs approval. At flag 0 the prompt text is unchanged apart from the CPO P5 lines above.
- **Records.** ADR-325 amendment and ADR-278 addendum (2026-12-11). C4 gains the components `egressInjector` and `egressHook` and the dynamic view `egressChainFlagOn`. The DPIA re-screen memo gains section 15 (items 1-14), its item 7 Superseded markers, the section 14 item 3 note and the `addendum_2026_12_05` frontmatter. Item 13 records Gate B-3 as owed before the B-2 measurement run, not at merge; item 14 records what still reaches today's token (the mirror-0 fallback and the dispatcher-side tools) and the state-C condition it puts on gates C-3, C-4 and C-6. The dependency review gains addenda under obligations 2, 9, 10 and 11, including the AC-L16 read: on 2026-12-11 at head `7c3a5392`, `jikig-ai/iron-proxy` and `jikig-ai/soleur-web-platform` both read `private` (CLO L24). The CLO L-i re-screen read both again on 2026-12-11 at 18:07 UTC at head 07b18111be: both private (knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3b2.md).

The conformance verdict columns equal 87db69acd1 (`verdict-freeze.test.ts`, CLO L1). Every change refuses the same set or more.

## Evidence

- **Measure run** (`egress-chain-measure.yml`, head `fc86f87edd`): https://github.com/jikig-ai/soleur/actions/runs/49101854278. All 22 session rows passed, and the runner-bake and hook-boot rows passed on the `--entrypoint ""` form. The commit after it changes only comments, local names in `vend-agent-text.ts` (text pinned byte-identical), tests and records; the push of that commit re-runs this workflow. The stub rows ran against a decoy token. The P-c rows ran through the real GitHub hosts with the job's read-only `github.token`. Rows and values: `knowledge-base/project/specs/archive/20261211-192328-feat-credential-broker-pr3b2-11637/premise-probe-measurements.md`.
- **Release-mode preflight** (AC-R17-preflight; a same-repo `pull_request` run of `fetch-iron-proxy-binary.sh` in release mode, with private GHCR, `cosign verify --offline` and the committed sha256): https://github.com/jikig-ai/soleur/actions/runs/48672340139.
- **AC-B4**: with the dispatcher never answering, the CI row `channel-timeout` measured 403 `flag-off/read-failed` after 5,104 ms, with 0 credentialed requests and the chain still live.
- **FR-S2** (a real scoped token against the dev installation) moved to #13946 as a pre-flag-on blocker (CTO, 2026-12-11). No real-token run happened in this PR.

## RSS budget (CTO R16)

- Guaranteed child headroom per container: `PROD_MEMORY_CAP` 4096 MiB - `PROD_NODE_MAX_OLD_SPACE_MB` 3072 MiB = 1024 MiB.
- Divided by 4 concurrent brokered chains (the design point), that gives **N = 256 MiB = 262,144 kB per chain**, for the hook and injector peaks together.
- Measured on CI run 48781548366 (`rss-budget` row, VmHWM): hook 119,476 kB + injector 60,424 kB = **179,900 kB**, which is within N. The forwarder (70,704 kB VmRSS) falls outside the budget. The hook runs with `--max-old-space-size=128`.
- No code enforces a host-wide cap on concurrent brokered chains yet. Two things gate the flag-on in #13946: measuring the container's `memory.peak` with chains on, and capping concurrent brokered chains host-wide at 4 or fewer.

> **Does not carry to Cloudflare**
> - The per-session chain: session CA, iron-proxy injector and transform-hook process. The hook leads a process group and spawns the injector into it.
> - The egress forwarder's inject-host route, dead-chain latch and 503 reply; the per-chain router-only and upstream-only credentials; and the one-time arm line that delivers them on standard input.
> - The injector's loopback tunnel listener and the hook's check of the router-only credential on each CONNECT.
> - mTLS between injector and hook over the per-session unix socket, with per-session hook server and client roots.
> - The socketpair between hook and dispatcher and its closed message set.
> - The rendered iron-proxy configuration: host-and-method secrets rules and `max_request_body_bytes`.
> - The scoped installation-token mint: `repositories` set to the session allowlist, the six-entry permission set, the readback, delivery through a mode-0600 file under `/dev/shm`, and revocation at dispose, at chain death and by the reaper.
> - The flag-on environment rows (`SSL_CERT_FILE`, `NODE_EXTRA_CA_CERTS` and `GIT_SSL_CAINFO` pointing at the session's system-roots-plus-CA bundle, the `GH_TOKEN` placeholder, `NO_PROXY`).
> - The hook's spawn under `prlimit --core=0`.
> - The process-group watchdog and the one-time cause notice.
> - The reaper's process match.
> - Removal of paths, queries and bodies from the injector's output before journald.
> - The release workflow's fetch of the injector binary (digest pull, offline signature check, sha256 check) and the build's re-check.
> - The CI measurement rows.
>
> Cloudflare Sandbox is a possible later interception point, untested, owned by #9859 Arm D. Whether any item above has a counterpart there is unmeasured.

## Test Pyramid

No new e2e-layer test. New tests are unit and integration rows under `apps/web-platform/test/`; the CI session rows (`test/infra/egress-chain/session-rows.ts`, run by `egress-chain-measure.yml`) are the integration layer that runs the real injector binary and the real hook, which no unit test can.

## Operator hold

Operator-authorizes: merging PR-3b2 (the merge creates the three Sentry rules and ships the baked binary in the app image)

The topology stays dark after the merge: `FLAG_CREDENTIAL_BROKER` is 0 in dev and prd, and the B-1 seam refuses every chain until PR-3c. These stay with later work: `Operator-authorizes: merging PR-3c`, the Flagsmith flag flip and Gate C-5.

## Follow-ups

- #13946: pre-flag-on follow-ups from PR-3b2. It holds FR-S2 (whether a repository-scoped token can read fork objects by SHA), the host-wide chain concurrency cap and the `memory.peak` measurement, image monitoring (obligations 9 and 11), uncredentialed and path-scoped reads (G1(b)), and LFS.
- #13948: PR-3c, the B-1 and B-11 stores. It supplies the production channel dependencies. Its `readWebAccess` must be at most 30 s stale for Guard 7's web-off bound.
- #13955: the web-egress reaper SIGTERMs the broker-mechanism-spike forwarder when both test files run in one vitest invocation.
- #13871 stays open as a flag-on condition: off-allowlist and unruled GitHub reads.

## Changelog

- Credential broker (dark): each web-egress session with the broker on gets its own credential chain. The chain has a name-constrained CA, a pinned iron-proxy injector baked into the app image, and a transform hook that runs the PR-3b1 decision core. The flag stays off and the B-1 seam refuses every chain, so no session gets one yet.
- The GitHub installation token for a brokered session is scoped to the session's repositories and a six-permission set, read back after minting, never cached, and revoked when the chain ends.
- When a session's chain dies, its GitHub route answers a fixed 503, other web egress keeps working, and the agent is told the cause once.
- Three new Sentry alerts: refused vends, dead chains, and vend approval cards that were not shown.
- The release workflow verifies the injector binary's signature and sha256 before the build, with no fallback.

## Labels

Recommended: `semver:minor` (a new dark capability and a new step in the release workflow; no breaking change), with `type/feature`, `domain/engineering`, `app:web-platform` and `compliance/critical`, as on PR-3b1 (#13848).

🤖 Generated with [Claude Code](https://claude.com/claude-code)
