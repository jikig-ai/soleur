---
title: Egress credential injection is a property of the hop, decided apart from the isolation runtime
status: adopting
date: 2026-11-10
---

# ADR-325: Egress credential injection is a property of the hop, decided apart from the isolation runtime

## Context

Issue #12517 re-opened the agent runtime question: keep the bwrap sandbox and the egress gateway (ADR-278), or move agent sessions to a managed sandbox platform. The operator's deciding criterion is whether one mechanism covers every HTTPS-credentialed tool (`gh`, `git`, any HTTPS-API CLI) without per-tool code on our side. Today an agent in an entitled session cannot push: ADR-311 found that the SDK's credential `mask` mode does not substitute on our proxy carrier and ruled (Decision 4) that any network-layer credential path is rejected unless every vend is gated by an unconsumed ADR-309 approval row. The per-verb alternative (#12467) adds one gated tool at a time.

The brainstorm (`knowledge-base/project/brainstorms/archive/20261110-211546-2026-11-09-agent-runtime-sandbox-eval-brainstorm.md`) found that the criterion does not depend on the isolation substrate: session-to-tenant identity already exists at the hop (ADR-278 Decision 3), so injection can be specified against the hop and measured on today's runtime, and the work carries into the gVisor path (#9842).

## Considered Options

Ranked first on the operator's criterion, then on cost, residency and reversibility.

| Option | One mechanism, no per-tool code | Isolation | EU posture | Cost and effort |
|---|---|---|---|---|
| A. Keep bwrap, add a self-run injector on the hop | Yes if measured (measured by this ADR's spike: yes) | Unchanged | Unchanged | Lowest; no new vendor |
| C. gVisor per session (#9842) plus the same injector | Yes; A's hop interface carries into C (Decision 1) | Best self-run | Unchanged | High; 15 open spike issues (S0 #9859 to S13 #10536) |
| B. Cloudflare Sandbox (programmable outbound handler) | Yes per vendor documentation, untested by us | Firecracker microVM, per-sandbox CA | US importer, no stated hard EU guarantee | Additive spend plus loop and tool remoting and a legal rewrite |
| B'. Vercel Sandbox | Declarative injection; the programmable route forwards to our own proxy | Firecracker microVM, per-sandbox CA | DPA: primary processing in the US | As B |
| D. Kata plus OpenSandbox Credential Vault | Yes at README level | Hardware boundary | Unchanged | Needs a KVM node; does not run under gVisor |
| F. Daytona, E2B | Daytona: cloud only. E2B: host-keyed only | Mixed | US importers | Rejected in the brainstorm |
| E. Status quo plus per-verb tools (#12467) | No: #12188 added one gated write verb in 36 files (9 source), and #12465 a read tool in 42 (measured with `gh pr view --json files`) | Unchanged | Unchanged | Linear per verb |

A, B, C and D tie on the criterion and E fails it. The tiebreak goes to A: the runtime has no dedicated host (it shares web-1), there are no external hosted users, only GitHub demand is evidenced, and A's hop interface carries into C. What does not carry unchanged is listed in Decision 1. The rejected candidates and their reasons are listed in the brainstorm's "Rejected or set aside" table.

## Decision

1. **Injection is a property of the hop.** Credential injection is specified and built against the egress hop, apart from the isolation runtime. The independence claim covers the interface only: a CONNECT proxy with per-session authentication that the runtime's network path dials. The carrier (the SDK sandbox runtime chaining from the sandbox's network namespace to a container-loopback proxy) is tied to the runtime (ADR-278 measurement 1), and so are criteria 1, 5 and 6 of the measurement: they rest on bwrap's masked paths, `canUseTool`'s file-tool containment and the Read tool's own refusals. #9842 must re-measure the carrier and those three criteria.
2. **Approach A is measured first; the managed platform is the contingency.** A self-run, digest-pinned injector (iron-proxy v0.56.0) was measured with the production run tuple's flags on a GitHub-hosted runner (not on the production host) behind a per-session CONNECT router, with an approval hook calling the ADR-309 RPCs. The Cloudflare trial is a sibling PR under #9859 Arm D (brainstorm Decision 9); it keeps its own spec directory.
3. **The EU-only promise is negotiable for a clear gain, not a hard constraint** (brainstorm Decision 3, an operator ruling). "Clear gain" means any one flip fact below holds, the Cloudflare trial has passed, and the CLO's gates are met.
4. **CA scope** (brainstorm Decision 6): one ephemeral CA per session, name-constrained to the inject hosts, its key held outside the sandbox and deleted at session end. A DNS constraint on `github.com` also permits every subdomain (RFC 5280), so the effective scope is the four inject hosts plus `*.github.com`.
5. **Fold into #9842, do not replace it** (brainstorm Decision 9): S3 (#9845) is widened to generic per-host injection with approval attachment, and S0 Arm D (#9859) from paperwork to the Cloudflare trial.
6. **ADR-311.** Decision 4 is cited here, not restated: every vend is gated by an ADR-309 row. The measured hook satisfies it for writes and vends allowlisted reads without a row (brainstorm Decision 5). Decision 4 is therefore amended only by the merge-conditioned addendum on ADR-311 that records this measurement, worded "on merge of PR #12518". ADR-311 Decision 6 stays frozen as narrowed: no public or legal wording changes until a measured production control exists (brainstorm Decision 10).

**Flip facts** (when a managed platform becomes the primary path):

- **F1.** The self-run injector fails criterion 2 or 5 on our carrier.
- **F2.** The loop and tools prove remotable (S4 #9846 passes) and gVisor fails its file-I/O gate (S1a #9843).
- **F3.** The hosted-concurrency trigger (roadmap row 4.6, "5+ concurrent users") fires before #9842 Stage 1 is ready.
- **F4.** A cross-tenant isolation incident, or a vulnerability in bwrap or the SDK sandbox (ADR-315's first triggers).

**CLO gates**, quoted verbatim:

> "CLO gates for any managed platform: a signed DPA that names the product; an EEA contracting entity or a transfer mechanism covering that product; an acceptable sub-processor list; a transfer impact assessment and DPIA; a successor to the T-1 location gate with fresh operator acknowledgement; published documents changed before any tenant data moves."

The mapping from the T-1 location gate to #5274 is unverified: the compliance posture register carries it ("T-1 EU-location pin + CI gate | #5274"), and #5274's own body does not mention a location gate.

**Production gate.** DPIA trigger t3 (#9853) gates the first PR that puts TLS termination on a tenant-serving hop (#9845, #11637). The ePrivacy question on terminating tenant traffic is parked for outside counsel before that PR.

## Consequences

- **#11637 owns adoption.** The measured mechanism needs production changes this PR does not make (each measured with the change applied in the harness only): removing the inject hosts from `NO_PROXY` (production sends GitHub traffic direct today), an explicit `SandboxNetworkAccess` arm in `createCanUseTool` (#12585; production denies it as an unknown tool, entitled sessions included), a sanctioned `gh` placeholder token, `NODE_USE_ENV_PROXY=1` for Node fetch, a migration adding the vend tool name to `approval_request`'s `tool_name` CHECK, and a hook deadline or watchdog. #11637 is blocked by #12585. It also inherits these preconditions from the review of this PR (rulings R36 to R40 in the spec's decision record):
  - per-session installation tokens minted with `repositories` set to the session allowlist (`generateInstallationToken` already takes it), because GraphQL queries and mutations are not repository-scoped by the hook; GraphQL refused in production until then; a GraphQL mutation's approval card names the repository, resolved server-side, or the mutation is refused (R38). A scoped token is not the whole boundary for reads: it can still read public repositories over GraphQL (inferred from GitHub's token model, not measured), which the REST allowlist refuses, so GraphQL stays refused until the hook checks the repository a query targets;
  - the injector's request-body cap stated as a product limit: iron-proxy cuts bodies above `max_request_body_bytes` with no error, so the hook refuses at the cap, and pushes above it cannot be approved (R39, R40). A refused over-cap push hung its client until the harness timeout, with no row for the owner to see, so a refused over-cap body must fail fast with a reason the client shows and the owner sees. The cap cannot rise above about 4 MiB without changing the hook's gRPC receive limit;
  - the `secrets` rules' method list generated from the policy, and the hook's SNI and tunnel checks kept (R36, R37);
  - action hashing through `server/approval/canonical.ts`, not the spike's recipe;
  - a git-visible pending-approval signal (git shows only a bare 403 for every refusal reason), and pending or refused vends shown to the owner, not only mirrored for operators;
  - `consumed` recorded as "approval spent", not "write delivered": an RPC abort after the server commits spends the approval with nothing sent (ADR-311 Decision 5);
  - correcting the `agent-env.ts` comment that the SDK's API path transits the proxy (ADR-278 addendum, 2026-11-10).
- **Forwarder-first ordering is the alternative #11637 must weigh.** In the measured ordering a dead injector stops only inject-host traffic; the CLI's own Messages API traffic goes direct under production `NO_PROXY` and kept streaming with the injector killed (CTO R17, R33; this reverses ADR-278 measurement 4 for SDK 0.3.311, recorded in an ADR-278 addendum). A forwarder-first chain would put the injector in front of everything.
- **Hook key custody is part of the blast radius.** One hook process holds the service-role and HMAC keys for every session, as the dispatcher does.
- **Tracer facts that bind any production design (CTO R24 to R27).** iron-proxy v0.56.0 terminates every tunnel, so selective termination needs a router (this router, forwarder-first, or an upstream passthrough). A frozen hook meets no iron-proxy deadline. The plain-HTTP, HTTPS and metrics listeners cannot be switched off and default to all interfaces. The hook channel is authenticated by mutual TLS. The spike adds the measured guard that every non-CONNECT request must arrive on a tunnel to its own host (R28).
- **Reads vend without a row**, so the confused-deputy residual is recorded, not removed: an agent can read any allowlisted repository over REST and git, and any repository the token reaches over GraphQL, without a human seeing each read (R38).
- **The results go stale at merge** until #11637 owns the job; the re-measure trigger is in the results note.
- #12467 (per-verb tools) closes on the merge of a GO, superseded by #11637 as the home of approval-gated writes. It reopens if #11637 is closed as not planned or drops the injector, if a re-run of the spike job under #11637 records NO-GO or fails criterion 2, 3 or 5, or if #11637 has no merged PR at the next `soleur:product-roadmap` review of Phase 4 (CTO R42).
- **Status.** This record stays `adopting` on merge, becomes `accepted` when #11637 ships the injector with the spike job green, and `superseded` if a #12467 reopen trigger fires or #9859 picks a managed platform (CTO R42).
- Nothing here offers credential injection to users, treats vendor documentation as a control, asserts that Cloudflare's DPA covers Sandbox or Containers, or claims EU placement for any managed platform.

## Cost Impacts

None from this ADR. The spike runs on GitHub-hosted runners with no secrets and no paid vendor. The Cloudflare trial (USD 50 over 14 days, synthetic data only; brainstorm Decision 8) is approved and lands, with its expense row, in the sibling PR.

## NFR Impacts

Assessed against the NFR register with `soleur:architecture assess` (affected: agent runtime, egress hop, approval store). No NFR changes status in this PR, which ships test-path code only.

- **NFR-024 Attack Prevention, NFR-038 Least Privilege Container Images (applied here to credential custody):** the measured design keeps the credential out of the sandbox and out of the agent's file tools (criterion 1) and scopes each session's CA (criterion 9). Adoption under #11637 would move these for the agent runtime.
- **NFR-026 Encryption In-Transit:** TLS is terminated at the injector for the four inject hosts only and re-established to GitHub with verification on; every other host stays tunnelled end to end (criterion 2). The termination is the DPIA t3 trigger above.
- **NFR-001 Logging, NFR-033 Unified Logging Format:** the hook emits `SOLEUR_EGRESS_VEND`, `SOLEUR_EGRESS_VEND_REFUSED` and `SOLEUR_EGRESS_CONNECT` with ids and classes only; no log carried a secret or a body (criterion 6). Mirroring refusals to Sentry is #11637's.
- **NFR-007 Circuit Breaker:** a dead or stalled hook fails closed within the client's bound, but a frozen hook has no iron-proxy deadline; a watchdog is a #11637 precondition (criterion 8).
- **NFR-034 Stable Dependency Versioning:** iron-proxy is pinned by digest; mirroring it into our registry and a bus-factor review are preconditions for adoption.

## Principle Alignment

- **AP-011 ADRs for architecture decisions:** aligned (this record).
- **AP-012 New vendor checklist:** aligned in scope. iron-proxy runs only in a test path here; the checklist applies before #11637 adopts it.
- **AP-020 Untrusted input at the agent boundary:** aligned. The hook decides on request bytes the agent controls, so it normalises the canonical path and refuses unparseable or ambiguous requests before matching or hashing.
- **AP-001, AP-008:** not applicable. No infrastructure or secret changes; every spike secret is a generated decoy.

## Diagram

The C4 model gains no element in this PR. An `egressInjector` container (the per-session injector and its approval hook, between the agent runtime and the egress forwarder) is a pending change assigned to #11637, added when the injector reaches a production topology.

## Measured outcome — injector

GO: on run [42883871262](https://github.com/jikig-ai/soleur/actions/runs/42883871262), the production run tuple's flags on a GitHub-hosted runner, all nine criteria passed. Record: [injector-spike-results.md](../../../project/specs/archive/20261110-211546-feat-agent-runtime-sandbox-eval/injector-spike-results.md), raw JSON beside it. An earlier GO (run 42823659776) was withdrawn by the PR review (CTO R40): one criterion was reported pass with required items unmeasured, and several checks could not fail.

The verdict carries two limits: GraphQL is not repository-scoped by the hook (R38), and request bodies of 3 MiB or more are refused (R40). Flip fact F1 does not hold. What was measured, what was not, and the defects the measurement and its review found and fixed are in the results note; the production changes #11637 needs are listed in Consequences above, and the `SandboxNetworkAccess` denial is filed as #12585.

> **Note 2026-11-18 (#12585):** three items Consequences assigns to #11637 are delivered by #12585: the explicit `SandboxNetworkAccess` arm in `createCanUseTool` (shipped deny-all: the SDK caches per-host allows, ADR-278's 2026-11-18 addendum; the allow is #12906), the `agent-env.ts` measurement-4 comment fix, and the 0.3.321 re-measure of measurements 3 and 4. #11637's injector adoption now also needs #12906, since the arm denies every entitled host.

> **Amendment 2026-12-01 (#11637, PR-2):** gate A-5's records for the iron-proxy image. The production pin (image index digest, source tag and commit, licence) lives only in `apps/web-platform/infra/iron-proxy-image.provenance.md`; the NFR-034 bus-factor review, the AP-012 checklist and the single list of PR-3 obligations are in `knowledge-base/engineering/audits/2026-12-01-iron-proxy-dependency-review.md` (bus factor 1, accepted for dark adoption only). `.github/workflows/iron-proxy-image-mirror.yml` copies the index into GHCR (private) and zot; the copy waits for an operator-approved run, and no production configuration references the image until PR-3. The C4 model gains an external `dockerHub` system and the CI mirror's read edge; `egressInjector` stays with PR-3. Status stays adopting.

> **Amendment 2026-12-06 (#11637, PR-3a0):** the mirrored iron-proxy index is signed, closing obligation 8 of the dependency review. A second production signing identity exists: `.github/workflows/iron-proxy-image-mirror.yml` on `refs/heads/main`, accepted under both orgs of the ADR-340 transfer. Its `mirror-ghcr` job is the only job with `id-token: write` and runs no registry bridge; it signs once at GHCR, only while no signature verifies, so each successful first signing writes one public transparency-log entry: its certificate names the GitHub repository, the workflow, its ref and the run; the entry is expected to hold a hash of the signed payload rather than the payload or the package name (to be confirmed on the first entry). The signature is carried to zot before the image, both copied by the digest just verified, and verified offline at both registries against the trusted root `ci-deploy.sh` uses. PR-3b must resolve the image only by the pinned digest and verify this signature at build time (CTO F49). Rulings F36-F50: `knowledge-base/project/specs/archive/20261206-184125-feat-credential-broker-pr3a0-11637/decision-challenges.md`.

> **Amendment 2026-12-09 (#11637, PR-3b1) — Decision 1, the adapter contract.** The interception point is an adapter over one transport-neutral core. The core is `apps/web-platform/server/credential-broker/intercept.ts` (`createInterceptor(deps, session, carrier).decide(req)`), behind the types in `intercept-contract.ts`; an adapter imports only `@/server/credential-broker/intercept`, turns its carrier's request into an `InterceptedRequest`, and turns the `BrokerVerdict` (`passthrough`, `inject`, `deny`, `pending`) back into its own wire. No carrier type, gRPC shape or vendor name enters `server/credential-broker/` or `server/approval/`; a blocking import-closure test (`test/credential-broker/transport-boundary.test.ts`) enforces it. The contract's executable half is the shared conformance table in `apps/web-platform/test/credential-broker/conformance/` (`cases.ts`; the fake world and the `HarnessObservation` type in `world.ts`; how to add a harness at the top of `run.test.ts`). A later adapter adds one `harness-*.ts` file and runs the same table; the core and the table do not change for it. The first adapter is iron-proxy's gRPC transform hook (`server/egress-adapters/iron-proxy/`), exercised only in tests in PR-3b1. Read/write policy and action hashing are shared by every adapter: `classify.ts` and `egress-policy.ts` over `isVendRestEndpoint`, and `computeActionHashWithKey` in `server/approval/canonical.ts` (the environment read moved to `server/approval/hash-key.ts`). Cloudflare Sandbox is named only as a possible later interception point, untested, owned by #9859 Arm D.
>
> **Does not carry to Cloudflare.** These parts are specific to iron-proxy and stay in its adapter or in infra:
>
> - The per-session CA: its minting, its name constraints and its destruction (B-10).
> - The proxy environment edits: `NO_PROXY`, `NODE_USE_ENV_PROXY`, `HTTPS_PROXY`, `NODE_EXTRA_CA_CERTS`, `GIT_SSL_CAINFO`.
> - The CONNECT router, its router-only credential and the router-credential check on a CONNECT through the transform pipeline (R26, R36).
> - The gRPC `transform.v1.TransformService` protocol, the mTLS hook server and client roots and the per-session unix socket.
> - The grpc-js receive limit (`grpc.max_receive_message_length`, default about 4 MiB) and iron-proxy's `max_request_body_bytes` cut (set to `VEND_BODY_CAP_BYTES + 1`).
> - The hook-before-secrets transform ordering and the secrets rules' method list (R36, R37).
> - The injector-upstream-is-the-forwarder-only rule (B-9).
> - The dispatcher socketpair's closed request set and the r9 custody of memo section 15.
> - The socketpair and ppid watchdogs, the hook's 5 s overall deadline and `chain-dead`.
> - The scoped token's delivery through the injector's secrets config.
> - The image bake, digest pin, mirror, signing, the build-time `cosign verify` and the restore pin (obligation 7).
> - The B-3 journald scrub of the injector's output.
> - The `SandboxNetworkAccess` arm's `brokerLive` (runtime-tied).

*Reader's note (added 2026-12-10 after counsel note N1; the quoted amendment above is unchanged):* its sentence "A later adapter adds one `harness-*.ts` file and runs the same table; the core and the table do not change for it." is superseded by item 1 of the amendment of 2026-12-10 (PR #13848 review) below.

## Amendment — 2026-12-10 (PR #13848 review)

Ruled on the review of PR #13848 (PR-3b1 of #11637): CTO agent rulings R1, R2 and R3, and CLO agent condition 3 of the 8.1 diff re-screen, all 2026-12-10. Appended; the dated text above is not edited. Rulings: `knowledge-base/project/specs/archive/20261210-132822-feat-credential-broker-pr3b-11637/decision-challenges.md`.

1. **The adapter sentence (CLO condition 3, CTO R2).** The 2026-12-09 amendment's sentence "A later adapter adds one `harness-*.ts` file and runs the same table; the core and the table do not change for it." is superseded by: "A later adapter adds one `harness-*.ts` file and one `HARNESSES` entry in `test/credential-broker/conformance/run.test.ts`, and runs the same table. Rows its carrier cannot express are tagged with the capability it lacks: a `CarrierCapabilities` name, or a test-side capability name defined in the conformance directory (`rawTarget`, `rawMethod`, `rawAuthority`, `rawHeaderNames`, and `connectRoutesBySni`, the routing capability of row 12g), which never enters `intercept-contract.ts`. Whether a later carrier passes the rest is unmeasured." The core harness declares every test-side name and the iron-proxy harness every one but `connectRoutesBySni`, so their executed row counts do not change apart from row 12g, which the core harness runs and the iron-proxy harness does not. A row a harness excludes through a test-side name it declares false must really fail through that harness (`run.test.ts` runs it and checks). Rows 1-7 are never tagged.
2. **Node built-ins the core relies on, unverified for workerd (CTO R2).** `zlib`'s `{ info: true }` option and the `engine.bytesWritten` field it exposes (`classify.ts`, the gzip member decode; `fast-forward.ts`, the pack object inflate), and `zlib.crc32` (`classify.ts`, the gzip trailer check), are UNVERIFIED on workerd (Cloudflare's runtime). A later adapter on that runtime must measure them. Today a missing or changed one fails closed: the gzip decode denies the request, and the fast-forward read reports `unknown`, never `yes`. That must stay true.
3. **A carrier that routes on the CONNECT target alone (CTO R3).** A carrier that routes on the CONNECT target alone cannot enforce F84 on the tunnels it forwards: a CONNECT to a non-inject target whose `Host` and SNI name an inject host goes to the forwarder, and the core never sees it. Those tunnels carry no credential, only the agent's own stand-in. iron-proxy's router is such a carrier (`route("example.com:443")` is `"forwarder"`, pinned by an adapter test); conformance row 12g is tagged with the test-side capability `connectRoutesBySni`, which iron-proxy does not declare (the core harness does). The ruling flips if PR-3b2 shows the router can read SNI before TLS.
4. **Git-visible refusals (CTO R1).** On github.com, a refusal of `POST …/git-receive-pack` or `POST …/git-upload-pack` renders a git-protocol `200` reply instead of a bare 403: for receive-pack, `application/x-git-receive-pack-result` with the text on side-band 2, then `unpack ok` and `ng <ref> <reason>` for each parsed update (side-band 3 when the updates were not parsed); for upload-pack, `application/x-git-upload-pack-result` with a pkt-line `ERR <text>`. Side-band is used only when the request asked for `side-band-64k` or `side-band`, and `ng` lines only when it asked for `report-status` or `report-status-v2`; a request whose parsed capabilities lack these keeps today's 403 `text/plain`, and one whose capabilities could not be parsed gets git's defaults (side-band 3). The verdict's outcome, reason, subreason, approval id, audit lines and hash are unchanged; the `200` never counts as forwarded. `GET …/info/refs` keeps 403 `text/plain` and api.github.com keeps JSON. This partly discharges, in the core, the Consequences precondition "a git-visible pending-approval signal (git shows only a bare 403 for every refusal reason)". Real git through iron-proxy against a pending row is still unmeasured; PR-3b2 measures it. The ruling flips if PR-3b2 measures iron-proxy rewriting or dropping a REJECT with status 200.

## Amendment — 2026-12-10 (PR #13848 fix round 2)

Ruled on the fix-round review of PR #13848: CTO agent rulings T1–T4, 2026-12-10, and two inline fixes of that review (quality P3-7 for item 4, security FR-S2 for item 5). Appended; the dated text above, including the amendment just above, is not edited. Rulings: `knowledge-base/project/specs/archive/20261210-132822-feat-credential-broker-pr3b-11637/decision-challenges.md`.

1. **Which pushes get which reply (CTO T2, amends item 4 above).** Item 4's sentence "a request whose parsed capabilities lack these keeps today's 403 `text/plain`" is made precise: a receive-pack request that asked for `report-status` without side-band gets a plain report-status reply (`unpack ok`, `ng` lines and a flush, no band byte); one that asked for side-band without `report-status`, or for neither, keeps the 403, because with no status report git treats a band-3 reply as success and moves the remote-tracking ref (measured with git 2.56.1 against a local server and a named remote); a refusal of more than 100 updates is one band-3 message when the push asked for side-band (the 403 when it did not), not one `ng` line per ref (CTO T4).
2. **The adapter's own fault reply (CTO T3).** When `decide()` throws, the adapter's reply uses the same git-leg test as the core, so a fault on a git POST is a git-protocol reply too; a request whose method or target the adapter could not read keeps the 403.
3. **Which injects send the scanned bytes (CTO T1).** The iron-proxy adapter sends `modified_request` with the body the core scanned on every `rest` and `git-push` inject and on every inject whose body is not empty, which includes upload-pack read POSTs, so the bytes forwarded are the bytes the stand-in scan saw. The cap-sized round trip is measured in PR-3b2.
4. **Item 3 above, scope of the claim.** "Those tunnels carry no credential" rests on the forwarder having no secrets stage. PR-3b1 shows it only in the test harness's model of the forwarder; PR-3b2 measures it on the running proxy (the same condition as item 3's flip).
5. **Accepted risk: fork objects read by SHA.** GitHub serves an object from any fork in a repository's network under the parent repository's path (`compare/<base>...<sha>`, `commits/<sha>`, blobs, codeload archives, an upload-pack `want <sha>`). A read the core injects for an allowlisted repository can therefore return a fork's object. It is a read, never a write, and the cross-repository `owner:` spellings of compare are refused. PR-3b2 measures whether the repository-scoped installation token limits it.
