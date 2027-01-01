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
    > **Measured 2026-12-28 (#14892, PR #14903):** with the workflow's token, limited to one public repository, GraphQL read another public repository (`cli/cli`), and of a private one no name, title, address or content, only one bare count. Six kinds of linked items were not measured; three of them stay in PR 4's queries. See "Measured outcome — GraphQL token reach". For the App token the reach stays inferred until #13946 measures it.
    >
    > **Superseded 2026-12-29 (#14892; takes effect on the merge of PR #14894), as to "GraphQL refused in production until then" and "so GraphQL stays refused until the hook checks the repository a query targets":** the hook now makes that check for queries, so a query on the session's own repositories gets the token. Every mutation stays refused. See "Amendment — 2026-12-29 (#14892, PR #14894)".
  - the injector's request-body cap stated as a product limit: iron-proxy cuts bodies above `max_request_body_bytes` with no error, so the hook refuses at the cap, and pushes above it cannot be approved (R39, R40). A refused over-cap push hung its client until the harness timeout, with no row for the owner to see, so a refused over-cap body must fail fast with a reason the client shows and the owner sees. The cap cannot rise above about 4 MiB without changing the hook's gRPC receive limit;
    > **Superseded 2027-01-01 (#14436; takes effect on the merge of the v0.67.0 re-pin PR), as to "iron-proxy cuts bodies above `max_request_body_bytes`":** from `v0.67.0-soleur.1` on, the hook still receives at most `max_request_body_bytes` (cap + 1 byte), and the injector sends on the rest if a hook lets the request through without returning a body; our hook refuses at the cap and `guardRequestReply` refuses any over-cap CONTINUE. See "Amendment — 2027-01-01 (#14436)".
  - the `secrets` rules' method list generated from the policy, and the hook's SNI and tunnel checks kept (R36, R37);
  - action hashing through `server/approval/canonical.ts`, not the spike's recipe;
  - a git-visible pending-approval signal (git shows only a bare 403 for every refusal reason), and pending or refused vends shown to the owner, not only mirrored for operators;
  - `consumed` recorded as "approval spent", not "write delivered": an RPC abort after the server commits spends the approval with nothing sent (ADR-311 Decision 5);
  - correcting the `agent-env.ts` comment that the SDK's API path transits the proxy (ADR-278 addendum, 2026-11-10).
- **Forwarder-first ordering is the alternative #11637 must weigh.** In the measured ordering a dead injector stops only inject-host traffic; the CLI's own Messages API traffic goes direct under production `NO_PROXY` and kept streaming with the injector killed (CTO R17, R33; this reverses ADR-278 measurement 4 for SDK 0.3.311, recorded in an ADR-278 addendum). A forwarder-first chain would put the injector in front of everything.
- **Hook key custody is part of the blast radius.** One hook process holds the service-role and HMAC keys for every session, as the dispatcher does.

  > **Superseded 2026-12-11 (#11637, PR-3b2; takes effect on the merge of PR #13857):** there is one hook per session, not one per host. Its only secrets are the derived action-hash subkey and its per-session mTLS server key, beside the router-credential verifier (not a key). It reaches the approval store only through the dispatcher's closed request set and holds no service-role key, pepper or installation token. See item 3 of the amendment of 2026-12-11 below (CTO R16; memo section 15 items 1-3).
- **Tracer facts that bind any production design (CTO R24 to R27).** iron-proxy v0.56.0 terminates every tunnel, so selective termination needs a router (this router, forwarder-first, or an upstream passthrough). A frozen hook meets no iron-proxy deadline. The plain-HTTP, HTTPS and metrics listeners cannot be switched off and default to all interfaces. The hook channel is authenticated by mutual TLS. The spike adds the measured guard that every non-CONNECT request must arrive on a tunnel to its own host (R28).
- **Reads vend without a row**, so the confused-deputy residual is recorded, not removed: an agent can read any allowlisted repository over REST and git, and any repository the token reaches over GraphQL, without a human seeing each read (R38).
  > **Superseded 2026-12-29 (#14892; takes effect on the merge of PR #14894), as to "any repository the token reaches over GraphQL":** over GraphQL too, the hook lets an agent read only the session's own repositories, plus the references that their items make to others. See item 3 of the amendment of 2026-12-29 below.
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

> **Superseded 2026-12-11 (#11637, PR-3b2):** the model gains two components, not one container: `egressInjector` and `egressHook` under the web application, beside `egressForwarder`, and the dynamic view `egressChainFlagOn` shows the flag-on request path. See item 9 of the amendment of 2026-12-11 below.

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

## Amendment — 2026-12-11 (#11637, PR-3b2): the production carrier

Takes effect on the merge of PR #13857 (PR-3b2 of #11637). Appended; the dated text above is not edited. Rulings: `knowledge-base/project/specs/archive/20261211-192328-feat-credential-broker-pr3b2-11637/decision-challenges.md` (CTO G1-G16, R1-R22, the Phase 1.5 rulings Q1-Q7 and the Phase 6 and Phase 10 forks; CLO L1-L32); measurements: `premise-probe-measurements.md` beside it. It describes production only from the first flag-on. At merge the topology is dark: `FLAG_CREDENTIAL_BROKER` is 0 in dev and prd, and the B-1 seam refuses every chain until PR-3c. Status stays `adopting`.

**Decision 1 gains the carrier shape.**

1. **The forwarder stays the session's `HTTP(S)_PROXY`** (CTO R1, R19). There is no separate CONNECT router: a separate router's death would kill all web egress, against ADR-278's "never a dead proxy". The ADR-278 forwarder (`infra/egress-forwarder.mjs`) gains an inject route. A forwarder spawned for a chain has its stdin piped and is armed by one JSON line written after the chain is up. The line carries the per-chain router-only and upstream-only credentials, the inject host set and the fixed dead-chain text. The forwarder accepts it once, refuses any further line, and acknowledges it. The session counts as `brokerLive` only after the acknowledgement. Neither credential is in any process's env or argv. Armed, the forwarder sends a CONNECT for one of the four inject hosts on port 443 to the injector's tunnel listener, carrying the router-only credential. An inject host on any other port, or before arming, gets 403. Every other host goes to the gateway as before. A CONNECT that carries the upstream-only credential always goes to the gateway, never to the injector. No route sends an inject host with the session credential to the gateway.
2. **One chain per session, spawned only at cold dispatch and never respawned** (CTO G6, R19, R22). The chain is the session's name-constrained CA, the iron-proxy injector and the transform hook. It is spawned in order: a tmpfs chain directory (mode 0700, under `/dev/shm`), the CA and hook roots, the scoped mint, the rendered config, the hook, its handshake, the injector, readiness, the watchdog probe, then the forwarder's arm line and its acknowledgement. A failed step leaves nothing behind. A respawn would need a new CA that the already-started CLI does not trust. The injector exits 0 on a fatal start error, so no exit code decides anything. Readiness is the injector alive and its own file descriptor listening on `tunnel_listen` (CTO Q6). `tunnel_listen` is a TCP port bound to 127.0.0.1, because the pinned injector refuses a unix socket there (R21's fallback, measured).
   > **Superseded 2026-12-30 (#14436; takes effect on the merge of PR #15033), as to "never respawned" and "no exit code decides anything", until the first probe has passed only:** a start that ends with the injector's exit code 0 before its first probe has passed can be tried once more, under the conditions of item 4 in "Amendment — 2026-12-30 (#14436)". From then on, the arm step included, both stand.
3. **The hook is the only interception point running the core.** It runs as a process-group leader and spawns the session's injector into its group (CTO G6, R10). The injector calls the hook over gRPC with mutual TLS on a per-session unix socket, with per-session hook server and client roots destroyed with the chain. The hook runs `createInterceptor` from PR-3b1's core through the iron-proxy adapter (`server/egress-adapters/iron-proxy/`). Every core dependency is a request over its fd-3 socketpair to the dispatcher (flag and web-access re-reads, list-live, consume, create-vend), plus one-way audit and fault notices. That message set is closed, and a message outside it ends the chain (memo section 15 item 8). Before any request, the hook checks the synthetic CONNECT: exactly one `Proxy-Authorization`, whose SHA-256 equals the chain's router-credential verifier in a constant-time comparison. Every other CONNECT gets an explicit REJECT (CTO Q3, CLO L20). Its only secrets are the derived action-hash subkey and its mTLS server key, beside that verifier, which is not a key (memo section 15 item 2). It runs as the dispatcher's own OS user, so a compromise that runs code in the hook is not narrowed by this custody (memo section 8, R1 marker of 2026-12-11). This supersedes the single-hook Consequence above (CTO R16).
4. **Secrets rules match host and method, not path** (CTO R13). The rendered config runs the transforms in the order `grpc`, `allowlist`, `secrets`, so the hook decides before a credential exists. Its `secrets` rules attach the token on the four inject hosts for the policy's methods. `max_request_body_bytes` is the vend body cap plus one. The repository bound is the hook's check and the token's own scope. Path-scoped rules return with #13946 if uncredentialed reads are taken up.
5. **The token is scoped, uncached and revoked at dispose** (CTO G7, F4; memo section 15 item 10). It is minted once per chain with `repositories` set to the session allowlist and the six-entry permission set (contents, pull requests and issues write; metadata, actions and checks read). The mint response is read back, and the chain does not spawn unless the selection is `selected`, every repository is on the allowlist and no permission exceeds the set. The injector reads it from a mode-0600 `type: file` secret, once per process, and the chain never refreshes it (G7's fallback, measured). It is revoked when the chain is disposed, dies or is reaped, and a failed revoke is mirrored to Sentry. A token that escapes revocation lapses at GitHub's expiry, 60 minutes after mint.
6. **Flag on, no chain** (CTO F2). A B-1 refusal, an empty or unresolved scope, a failed scoped mint or a failed spawn gives the session today's mint-failed posture exactly: no GitHub token in the sandbox, sandbox GitHub egress closed, `brokerLive` false. There is no unscoped mint and no cached-token reuse. Sentry gets `op: chain-refused` with a closed-set `stage`. Platform tools keep their own dispatcher-side token.
7. **Chain end and the cause notice** (CTO F1, F3, R2, R3, R11). A dead hook or injector, a missed watchdog probe, token expiry, flag-off, web-access-off and session end all go through `disposeEgressChain`, reached through the `globalThis` registry (R20). Disposal kills the process group, revokes the token and removes the directory. The first refused connect to `tunnel_listen` latches the forwarder's inject route dead. From then on the inject hosts get a 503 with the fixed dead-chain text, and other egress is unchanged. A fail-open PostToolUse(Bash) and PostToolUseFailure(Bash) hook, registered only when a chain was attempted, gives the agent the terminal cause's constant text once (`server/egress-chain-notice-hook.ts`). It never sets `updatedToolOutput`.
8. **The image bake** (CTO R17, CLO L7, L13; dependency-review obligations 2 and 10). The injector reaches production only inside the app image. Before `docker build`, `reusable-release.yml` runs `fetch-iron-proxy-binary.sh` in release mode: `crane pull` by the pinned digest from the private GHCR mirror, `cosign verify --offline` with the identities, issuer and trusted root in `infra/iron-proxy-cosign.env`, and a sha256 check against the committed constant. The Dockerfile checks the sha256 again. Any failure fails the release, with no fallback to a tag or to Docker Hub. The app image is cosign-verified at deploy by `ci-deploy.sh` with `IMAGE_VERIFY_MODE` defaulting to `enforce`. The hook spawns the injector only by the constant path `/app/bin/egress-injector`. Residual: `IMAGE_VERIFY_MODE=warn` stays an explicit operator override outside the repository, and a test shows that no tracked production configuration sets it (AC-L9).
9. **C4.** `model.c4` gains the components `egressInjector` and `egressHook` and their edges; `views.c4` gains the dynamic view `egressChainFlagOn` (CTO R16).

**What PR-3b2 measured against the earlier amendments** (CI run [48781548366](https://github.com/jikig-ai/soleur/actions/runs/48781548366) and the Phase 1.5 probe):

- **The forwarder has no secrets stage** (item 4 of the 2026-12-10 fix-round amendment). The probe row `forwarder-sees-no-credential` measured this on the running proxy. The upstream-proxy leg saw only a CONNECT head and TLS bytes, never the decoy. "Those tunnels carry no credential" in item 3 of the PR #13848 review amendment now rests on a measurement.
- **R3 flips** (item 3 of the PR #13848 review amendment). The probe row `sni-before-tls` measured that a CONNECT router can read the client's plaintext ClientHello before choosing a destination, for curl, git and gh. Under CTO Q4 a forwarder in chain mode, armed or not, now holds a non-inject tunnel's first client bytes until the ClientHello. It closes the tunnel when the SNI normalizes to an inject host, or when the ClientHello is malformed or incomplete within 16 KiB or 5 s. F84 is therefore enforced for those tunnels in the forwarder, not the core. Conformance row 12g stays excluded from the iron-proxy harness, because the injector still routes on the CONNECT target alone.
- **A git-protocol refusal survives the real injector** (item 4 of the PR #13848 review amendment). In the CI row `push-approval`, a push against no approval row got rc 1 with the approval-card text on git's stderr. After approval the retry got rc 0 and a 2,098,278-byte pack arrived credentialed. The ruling does not flip.
- **The cap-sized round trip** (item 3 of the fix-round amendment). The injector cut at `max_request_body_bytes` (the hook received cap + 1 bytes), and the CI row `push-over-cap` refused both over-cap pushes with `body-too-large` and nothing upstream.
  > **Superseded 2027-01-01 (#14436; takes effect on the merge of the v0.67.0 re-pin PR), as to "The injector cut at `max_request_body_bytes`":** on `v0.67.0-soleur.1` the hook still receives cap + 1 bytes and refuses with `body-too-large`, while a hook that CONTINUEs without returning a body has every byte sent on (probe row `body-cap-plus-one`). See "Amendment — 2027-01-01 (#14436)".
- **Two iron-proxy behaviours the adapter now guards** (CTO Q1, Q2). A reply with an action other than CONTINUE or REJECT is forwarded credentialed, so the hook's encoder turns any such action into REJECT. A `modified_request` whose header map is empty makes iron-proxy keep the original headers, so a strip that leaves no header value is refused.
- **Not measured:** whether the repository-scoped token limits fork objects read by SHA (item 5 of the fix-round amendment). The measurement (FR-S2, with a real scoped token) moved to #13946, a pre-flag-on blocker.

**Alternatives considered (PR-3b2, architectural rows of the plan's table).**

| Alternative | Why not |
|---|---|
| Split PR-3b2 into carrier and infra PRs | Changes the operator's single merge hold and doubles the CLO re-screen (G4) |
| A separate CONNECT router process | Its death would kill all web egress, not only GitHub (ADR-278); one more process and bundle (R1) |
| Path-scoped secrets rules now (G16) | The token is already scoped to the allowlist and reaches only the four hosts; the globs added little and brought casing 404s (R13) |
| The forwarder terminates TLS to deliver `chain-dead` | Puts the CA key in an agent-facing process (G14) |
| The inject route in the hook process | An agent-facing parser beside the action-hash subkey (G5) |
| Respawn a dead chain | The sandbox env is fixed at CLI start; a respawned chain would need a new CA the CLI does not trust (G6) |
| A B-1 stub in production code for the CI harness | Any reachable stub is a production bypass; the harness calls spawn directly (R14) |

**Consequences.** Per-chain memory is budgeted at N = 256 MiB for the hook and injector peaks together. CI measured 179,900 kB (CTO R16 as ruled in Phase 10). The host-wide cap on concurrent brokered chains and the container's `memory.peak` with chains on are flag-on gates in #13946. The Consequences preconditions above are met as follows: the hook deadline by the watchdog and the core's per-read deadlines (AC-B4), the scoped token by item 5, and the secrets method list by item 4. GraphQL stays refused. The `SandboxNetworkAccess` arm allows only the four inject hosts, and only when `brokerLive`. The revocation bound (Guard 7) is 35 s. Each request gets one 4.5 s decision budget, which starts when the hook's flag read starts. Every later read or RPC before an inject runs inside it. So no inject is decided more than 34.7 s after the flag source answers off: the 30 s flag cache, plus Flagsmith's 0.2 s timeout, plus the 4.5 s budget. A create never injects and is bounded at 5 s (CTO 2026-12-11). Web-off rests on PR-3c keeping `readWebAccess` at most 30 s stale.

> **Superseded 2026-12-29 (#14892; takes effect on the merge of PR #14894), as to "GraphQL stays refused":** checked queries get the token; mutations stay refused. CI then measured 188,820 kB for the two peaks, after 400 queries at the limits (`egress-chain-measure.yml` run 52574945849, row `rss-budget`). See the amendment of 2026-12-29 below.

> **Superseded 2026-12-30 (#14436; takes effect on the merge of PR #15033), as to "N = 256 MiB" and its measurement:** N is 512 MiB for two chains at once; see item 5 of "Amendment — 2026-12-30 (#14436)".

**Review rulings (PR #13857 review and fix round 1, 2026-12-11).** Rulings: the same `decision-challenges.md`, sections "Review rulings" and "Fix round 1".

- **Two more no-chain stages** (CTO R1, fix-round R1). With the flag on, a repository-lifecycle session is also refused with today's mint-failed posture in two cases:
  - Its web access is off, or its web-access read failed (`web-off`).
  - Its flag read failed or fell back while the env mirror `FLAG_CREDENTIAL_BROKER` reads 1 (`flag-unreadable`). *(narrowed 2026-12-29, #13946: not when the B-1 store answers that the workspace is not listed; see the amendment of that date)*

  While the mirror reads 0, an unreadable flag resolves off, and the flag-0 env stays byte-identical. Both stages are per-session info lines. An unreadable flag is reported to Sentry (`op:flag-unreadable`, tags `mirror` and `subreason`) once per process per mirror value per subreason per 5-minute window: error level while the mirror reads 1 *(narrowed 2026-12-29, #13946: only for a refused session, and at server start as before)*, a warning for a failed read while it reads 0, nothing for a fallen-back read at mirror 0 (fix-round R2, fix-round-2 R2).
- **A `route-latched` chain death** (CTO R4). The forwarder's dead-route latch while the arming chain is live ends that chain at stage `route-latched`. A latch after the chain has already ended is an info line (fix-round R4).
- **The session trust bundle, and the trust keys reaching the CLI** (CTO R7, fix-round R7).
  - The brokerLive env sets `SSL_CERT_FILE`, `NODE_EXTRA_CA_CERTS` and `GIT_SSL_CAINFO` to one per-session file, `.soleur-session-ca-<random>.pem`. That file holds the system roots plus the session CA. It is written with a no-follow, create-exclusive write and removed when its session closes. A bundle left behind by a forced exit is removed by a later sweep once it is older than 2 hours (`server/broker-session-files.ts`).
  - The keys are in the env that the SDK passes to the Claude Code CLI process, so the CLI inherits them as well as its tool children. As long as the bundle is intact, the CLI's trust in its model endpoint is unchanged, because the bundle is the system roots.
  - The bundle sits in a directory the agent can write to. The directory belongs to the workspace, so if the agent tampers with the bundle it can make the model and git calls of its own session fail, and those of any other concurrent conversation in that workspace, including another member's (fix-round-2 R3). That adds nothing to the trust that already exists, since every member's agent can already rewrite the shared working tree and its `.git`, and no other workspace is reachable because the sweep's held check compares basenames. There is no path to a credential or to other sessions' data: the model API key stays in the CLI process, and non-inject hosts reach the gateway untouched.
  - This is accepted. Scoping the keys to sandboxed tool children only would mean splitting the SDK's env, which this PR does not own.
  - Unmeasured: whether the shipped CLI runtime honours `SSL_CERT_FILE`, and whether it reads the bundle only at startup. #13946 (D-trust) holds the pre-flag-on rows for both. If a truncated bundle breaks the next model call, the keys move to the sandboxed Bash environment only.
- **The hook runs under `prlimit --core=0`** (CTO R2), so its core-dump limit is 0. That protects against a core dump only while the host `core_pattern` is not a pipe; the piped case is tracked on #13946.
  > **Completed 2026-12-30 (#13946 Gate B-3, PR #14987):** the web hosts stop piping crash dumps; see "Amendment — 2026-12-30 (#13946 Gate B-3)".

## Amendment — 2026-12-15 (#11637, PR-3c): B-1/B-11 stores, production channel deps, and vend card emission

Takes effect on the merge of PR #13948 (PR-3c of #11637). Appended; the dated text above is not edited. Rulings: `knowledge-base/project/specs/feat-credential-broker-pr3c-11637/decision-challenges.md` (CTO T1-T7, Security S-3c-1 and S-3c-2, CLO L-3c-1 to L-3c-8, CPO P-3c-1 to P-3c-3). At merge the topology remains dark: `FLAG_CREDENTIAL_BROKER` is 0 in `soleur/dev` and `soleur/prd`, zero Flagsmith overrides are enabled, and migration 202 inserts zero seed rows. Status stays `adopting` until Gate B-2 production measurement passes (CTO T7).

1. **B-1 allowlists and B-11 notice record store (migration `202_credential_broker_b1_b11_stores.sql`, CTO T1, Security S-3c-1 and S-3c-2, CLO L-3c-1 to L-3c-4).** Three Postgres tables land with zero seed rows and inline `-- LAWFUL_BASIS: Art. 6(1)(f) GDPR` annotations on every column: `public.credential_broker_b1_workspaces` (`workspace_id` PK, `allowed_repositories` 1..64 validated by `IMMUTABLE` `credential_broker_repos_valid(text[])` matching `session-scope.ts`'s `REPOSITORY_RE`, zero table grants including `service_role`), `public.credential_broker_b1_personnel` (`user_id` PK `ON DELETE CASCADE`, `service_role` `SELECT` only), and `public.credential_broker_b11_notices` (`(user_id, workspace_id)` PK `ON DELETE CASCADE`, `notice_version` token matching `^b11-v[0-9]+(\.[0-9]+)?$`, `member_left_at`, `service_role` `SELECT` only). All three enable RLS (never `FORCE`) with zero policies and `REVOKE ALL FROM PUBLIC, anon, authenticated`. All writes and admission reads run through `SECURITY DEFINER SET search_path = public, pg_temp` RPCs restricted to `service_role` (`auth.uid() IS NOT NULL` rejected with `42501`):
   - `check_credential_broker_b1_admission` atomically verifies that the workspace is listed, has `>= 1` current member including `p_requester_user_id` (closing 0-member vacuous truth), every current member is in `credential_broker_b1_personnel`, every current member holds `notice_version = p_expected_notice_version` with `member_left_at IS NULL`, and every non-null session repository is in `allowed_repositories`.
   - B-11 retention (`Code du travail L.1471-1`: active membership in a listed workspace + 2 years) is maintained by trigger `credential_broker_b11_sync_membership` on `public.workspace_members`, de-list stamping in `remove_credential_broker_b1_workspace`, and daily `pg_cron` job `credential_broker_b11_retention_purge` (`0 4 * * *`) running 3-step reconciliation (`purge_credential_broker_b11_notices`, preserving active rejoins/re-lists and purging rows 2 years past `member_left_at`).
   - Art. 17 erasure runs explicitly in `server/account-delete.ts` step `5.17` via `erase_credential_broker_b1_b11_user` (deleting `b1_personnel`, `b11_notices`, and any memberless solo `b1_workspaces` row where `workspace_id = p_user_id`), backed by `ON DELETE CASCADE` on both `user_id` FKs.
   - Art. 15 self-serve DSAR export (`dsar-export-allowlist.ts` and `dsar-export.ts`) reads `credential_broker_b1_personnel` and `credential_broker_b11_notices` (`article: "15"`, per-row `.eq("user_id", expectedUserId)` + `assertReadScope`), while excluding `credential_broker_b1_workspaces` with rationale.
2. **Async B-1 seam, versioned internal notice, and Guard 12 / AC-L10 anti-stub pin (CTO T2, CLO L-3c-3).** `b1Admit` and `resolveBrokerPosture` in `server/credential-broker/b1-seam.ts` become async, delegating unconditionally to `readB1Admission` in `server/credential-broker/b1-store.ts` (`B1_ADMIT_DEADLINE_MS = 3_000`, added to `.service-role-allowlist`) with `B11_NOTICE_VERSION = "b11-v1"` *(superseded 2026-12-26, #13872: `b11-v2` on the merge of PR #14747)* *(superseded 2026-12-27, #11637: `b11-v3` on the merge of PR #14745; see item 12 of the PR-3e amendment)* (`server/credential-broker/b1-notice-version.ts`, CI-pinned to `knowledge-base/legal/notices/credential-broker-b11-internal-notice.md`, which delivers both `Code du travail L.1222-4` prior information and GDPR Art. 13 disclosures for both stores; Postgres holds only the version token). Zero DB reads occur when the broker flag or web access is off (Gate A-1) *(superseded 2026-12-29, #13946: one read also occurs when the flag is unreadable while the mirror reads 1, whatever the web access)*. Refusals return only the closed 7-member `B1_REFUSAL_CONDITIONS` (`store-absent`, `store-unreadable`, `workspace-not-listed`, `no-members`, `non-personnel-member`, `notice-missing`, `repo-not-allowlisted`); zero member `user_id`, email, repository name, or DB error text reaches Sentry. Full-tree TypeScript AST scans (`b1-seam.test.ts`, `b1-store.test.ts`) pin the single production `spawnEgressChain` chokepoint and prove no CI pass-stub is reachable from production.
3. **Production `channelDepsFactory`, vend approval card emission, and socketpair hardening (CTO T3 and T4, Security S-3c-2, CLO L28(b) and L31(a)-(c), CPO P-3c-2).**
   - `server/credential-broker/channel-deps.ts` (re-exported via `b1-seam.ts` so `cc-dispatcher.ts` keeps its single broker specifier; added to `.service-role-allowlist`) wires all five fd-3 socketpair requests bound to `BrokerChannelBinding` (B-7): `readFlag` (`resolveCredentialBrokerFlag`), `readWebAccess` (`resolveWebEgressStrict` — never `resolveWebEgress`, so transient DB blips reject cleanly without latching `web-off`), L28(b)-scoped `listLive` (`binding.conversationId`, `binding.workspaceId`, and `CREDENTIAL_VEND_TOOL` only, projected via `projectLiveApproval`), `consume` (UUID + 64-hex hash validated, emitting non-blocking `approval_status: "consumed"` on success), and `createVend` via `createVendApprovalRequestForDispatch` in `vend-create.ts` (re-canonicalizing on the dispatcher side, enforcing `admission.scope.repositories` before any RPC, and returning the exact hashed `(canonicalAction, actionSha256)`).
   - `server/approval/vend-card-emit.ts` (inside `server/approval/` with zero `ws-handler`/`decide`/`createServiceClient` imports, pinned by `render-sink-scan.test.ts` and `decide-boundary.test.ts`) renders the Owner's WS `approval_request` card from that exact canonical object (`agentWaiting: false`, fail-closed `viewerRole` -> `"member"`, `REQUESTER_SELF` behind `isVerifiedRequester`, bounded `notifyApprovalRequested` only on `created && notify`, zero cards on CTO R4 `status: "approved"` hash-divergence).
   - `audit.vended` and `audit.refused` unconditionally overwrite `session` from `binding.conversationId` before `safeVendFields` runs (CLO L31(a)). Non-timeout dep failures emit debounced closed-set Sentry `op: "channel-dep-failed"` (CTO fix-round R6); timeouts stay on `channel-dep-timeout`.
   - `server/egress-chain.ts` caps concurrent in-flight hook requests at `MAX_CHANNEL_IN_FLIGHT_REQUESTS = 64`, replying immediately with `{ v: 1, type: "error.res", id, code: "too_many_requests" }` (zero dep calls, zero extra timers, chain stays live), logging first hit per chain (`op: "channel-in-flight-cap"`), and recording `in_flight_cap_hits` on `endCounts`.
4. **Gate B-3 merge-condition verification (memo section 15 item 13(a) and 13(b), CTO T6, CLO L-3c-5).** Because PR-3c makes production chain spawn reachable once rows and the flag are enabled, both item 13(a) (`ROWS["b3-real-output-scrub"]` in `test/infra/egress-chain/session-rows.ts`, driving real `iron-proxy` allowlisted, refused, and upstream-error traffic with path/query sentinels through `pipeScrubbedLines` + `server/logger.ts`) and item 13(b) (`ROWS["core-dump-limits"]` plus unit pin in `test/egress-chain.test.ts` forbidding `--heapsnapshot-*`/`--report-*`/`--diagnostic-report*` argv flags and `NODE_OPTIONS` in `HOOK_ENV_KEYS`) are mandatory PR-3c merge conditions; host `/proc/sys/kernel/core_pattern` verification remains tracked on #13946 before Gate B-2.
   > **Completed 2026-12-30 (#13946 Gate B-3, PR #14987):** how the web hosts set and prove `core_pattern` is in "Amendment — 2026-12-30 (#13946 Gate B-3)".
5. **Sentry `egress-chain-refused` alert and runbook (#13946 item 6, CTO T5).** `reportEgressChainRefused` adds per-stage `fingerprint: ["egress-chain-refused", stage]` so non-paging `b1-refused` cannot share an issue or starve the throttle for `mint-failed`/`spawn-failed`; `sentry_alert.egress_chain_refused` (`frequency_minutes = 54`, `trigger_conditions = []`, `feature eq egress-chain`, `op eq chain-refused`, `stage in mint-failed,spawn-failed`) lands in `apps/web-platform/infra/sentry/issue-alerts.tf` with matching `alert-reference.json`, op-contract test, and `credential-broker-alerts.md` runbook section.
6. **Legal records and narrow Gate A-4 lockstep exception (CLO L-3c-1, L-3c-2, L-3c-6, L-3c-8).** Article 30 `PA-43` (conditioned in-cell on first row written, stores only) + Register Maintenance item 20, standalone Art. 6(1)(f) LIA, DPIA memo section 16 addendum (plus section 15 item 13 `Superseded` marker), and narrow lockstep updates across `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md`, Eleventy mirrors, `compliance-posture.md`, and `LEGAL_DOC_SHAS` (`TC_VERSION` stays `2.6.2`; stores only, conditioned on first row, zero broker-live claims; ADR-311 Decision 6 preserved).
7. **C4 (CTO T7).** `model.c4` retires stale `"until PR-3c"` prose on `egressForwarder`, `egressInjector`, `egressHook`, and updates `api -> supabase`, `egressHook -> api`, and `webapp -> approvalStore` for B-1/B-11 admission, Art. 15 DSAR reads, `MAX_CHANNEL_IN_FLIGHT_REQUESTS = 64`, and `vend-card-emit.ts`; `views.c4` updates `dynamic view egressChainFlagOn` with cold-dispatch B-1/B-11 admission and `createVend` card emission; `model.likec4.json` is regenerated.

**Alternatives considered (PR-3c).**

| Alternative | Why not |
|---|---|
| In-app B-11 notice acceptance UI/modal | State B is internal Jikigai personnel only; CLO-reviewed versioned markdown doc + guarded RPC satisfy L.1222-4/Art. 13 without adding UI surface (CPO P-3c-1, CLO L-3c-3) |
| WORM `no_delete` trigger on `credential_broker_b11_notices` | Conflicts with immediate Art. 17 `ON DELETE CASCADE` (AC-L10) and trips `check-tom4-rls-posture.sh` Assertion 17 (CTO T1, CLO L-3c-4) |
| Second `canonicalizeVendAction` call in `channel-deps.ts` | Risk of hash/card drift; returning `(canonicalAction, actionSha256)` from `createVendApprovalRequestForDispatch` guarantees single-object parity by construction (CLO L31(b), CTO T3) |
| New standalone ADR for PR-3c | Keeps the `#11637` credential-broker architecture ledger unified under ADR-325 (CTO T7) |

## Amendment — 2026-12-24 (#13946 item 4): fork-network admission at the scoped mint

Takes effect on the merge of PR #14634. Appended; the dated text above is not edited. Rulings: `knowledge-base/project/specs/archive/20261224-145522-feat-one-shot-13946-fork-network-admission/decision-challenges.md` (CTO main ruling, T1-T7 and the plan-review rulings; CLO Q1-Q3 and L9b; CPO). The broker stays off: Flagsmith turns it on per workspace, and `FLAG_CREDENTIAL_BROKER`, its environment mirror, stays 0 in dev and prd. Status stays `adopting`.

It amends item 5 (accepted risk: fork objects read by SHA) of "Amendment — 2026-12-10 (PR #13848 fix round 2)", and item 5 (readback conditions), item 6 (refused sessions) and the "Not measured" bullet of "Amendment — 2026-12-11 (#11637, PR-3b2)".

1. **Decision.** The scoped mint refuses, and revokes the token, when a repository in GitHub's reply is not explicitly public (`private: false`) and is a fork, has forks or allows forking. A missing or wrong-typed field on any repository that is not explicitly public also refuses. Public repositories pass, whatever the other fields say. The founder chose this check on 2026-12-24 in place of measuring a private repository pair. It discharges FR-S2 for State B only (Jikigai's own workspaces), by decision and control, not by measurement.
2. **Readback and stage.** The condition joins the readback list and runs last, so it cannot hide a refusal that pages. A policy refusal (`repository-fork-network`) ends the session's chain at the new `chain-refused` stage of the same name: a Sentry event that does not page, with an agent notice and a prompt section that name the cause. A missing or wrong-typed field (`repository-fork-fields-missing`) stays `mint-failed` and pages, because it can refuse every private repository at once: GitHub's reply changed, or a private reply never carried the field (residual 5).
3. **Basis.** GitHub documents that git data from any repository in a fork network "may be accessed" from any other repository in it ([about permissions and visibility of forks](https://docs.github.com/en/pull-requests/collaborating-with-pull-requests/working-with-forks/about-permissions-and-visibility-of-forks)). It does not say how a repository-scoped installation token behaves there, and Jikigai has not measured that on a private network. The public pair was measured (run [51468034918](https://github.com/jikig-ai/soleur/actions/runs/51468034918), `no_token_delta`, recorded on [#13946](https://github.com/jikig-ai/soleur/issues/13946#issuecomment-8026651732)); it validates the harness and cannot discharge FR-S2. The check assumes the read succeeds.
4. **Why not at the hop.** The core cannot tell whether a SHA is reachable from the allowed repository: it has no GitHub read of its own, and `rest-read` accepts any path tail and query except a compare that names another repository.
5. **What does not fail closed.** A present but wrong value, such as `forks_count: 0` on a repository that has forks, admits.
6. **Residuals, accepted for State B.** The CTO rules on them again before State C (customers).
   1. Objects of a deleted private fork may stay readable, and `forks_count` does not show them.
   2. Whether `forks_count` includes private forks the App cannot see is unverified, which is why `allow_forking: false` is also required. That setting stops new forks only: a fork made before forking was turned off is admitted if GitHub leaves it out of the count.
   3. The check runs once per mint. A fork made, or a setting changed, during the token's life of up to about 1 hour is not seen.
   4. The revoke of a refused token is one best-effort attempt. The token never reaches the sandbox, and it lapses at GitHub's expiry if the revoke fails.
   5. The reply shape for a private repository is inferred from a measured public one. GitHub's API description marks `allow_forking` optional. If the private reply lacks it, every private repository is refused and pages; #13946 requires one admitted dev session before the prd flag goes on.
   6. The check covers only the token a brokered session gets. With the flag off, or when the flag read fails while its environment mirror is 0, a session gets today's unscoped token, minted in `cc-dispatcher.ts`, without it. *(extended 2026-12-29, #13946: also when the read fails while the mirror is 1 and the B-1 store answers that the workspace is not listed)* In every session, a refused one included, the platform tools and host-side git keep their own unscoped token. Jikigai's cron, event and CI agents use tokens issued outside the broker, some narrowed to one repository, and none passes this check.
   7. The readback judges the repositories GitHub returns and does not compare them with the ones requested. A session requests one and an empty reply refuses, so nothing is missed today; a session with several repositories needs that comparison.
7. **Visibility assumptions, not measured.** A public repository passes because anyone can already read its network's public path without a token. GitHub is taken to report an organization's internal repositories as `private: true`; Jikigai has none on its current plan.
8. **State C.** Customers whose private repositories are forks, have forks or allow forking would be refused. Whether that stands, and how they are told before they connect, is a CPO question then.

**Alternatives considered (2026-12-24).**

| Alternative | Why not |
|---|---|
| Measure a private repository pair first | It needs private test repositories and a change to the organization's fork policy. The check assumes the worst answer, so it does not depend on the result (founder decision, CTO main ruling) |
| Read `GET /repos/{owner}/{repo}` when a field is missing | It returned the same values as the mint reply for the measured repository, so it would probably lack the field too (CTO T1) |
| Check when the repository is connected, or in the B-1 seam | Either needs its own GitHub read, and a check at connect time goes stale before the mint. The mint reply describes the repositories the token carries, and every injected token passes through it |

## Amendment — 2026-12-26 (#13872): create-vend carries the body text of a REST write

Takes effect on the merge of PR #14747; describes production only from the first flag-on. Appended; the dated text above is edited only by the marker in item 2 of "Amendment — 2026-12-15 (#11637, PR-3c)".

1. **From the hook to the dispatcher only.** For a REST write the per-class fields of `createVend` include `body`, the exact text of the request, at most 64 KiB. Nothing carries it back: list-live, consume and every reply hold ids, status and hashes. *(superseded 2026-12-27, #11637, on the merge of PR #14745, as to that list: a live approval row also holds the tool name and a request count, and the other replies also hold flags, counts, times and reason codes; none holds the body text)* The request set, its framing, the 64-request cap and the hook's keys are unchanged, so memo trigger r9 does not fire. The largest text, escaped, was driven through the real frame codec and the channel stays open.
2. **Why it must cross.** The dispatcher builds the row and the Owner's card from its own canonical action. Without the text the card could show only a fingerprint. The binding is ADR-309, addendum 2026-12-26.
3. **Refused in the hook.** A body the card cannot show whole is refused in the hook, before any approval read and before `createVend` (`body-over-card-cap`, `body-not-showable`). A REST write needs exactly one header named `Content-Type`, with the value `application/json` and at most `charset=utf-8`, because the card reads the body as UTF-8 JSON.
4. **Notice.** `B11_NOTICE_VERSION` is `b11-v2`. *(superseded 2026-12-27, #11637: `b11-v3` on the merge of PR #14745; see item 12 of the PR-3e amendment)*

## Measured outcome — Cloudflare trial

Appended 2026-12-25 after #9859 Arm D live probe run [51817699246](https://github.com/jikig-ai/soleur/actions/runs/51817699246) and verified teardown run [51847163688](https://github.com/jikig-ai/soleur/actions/runs/51847163688) (PRs #14585, #14652, #14666, #14688; zero edits to dated text above). Full record and raw JSON: [cf-trial-results.md](../../../project/specs/archive/20261110-211546-feat-agent-runtime-sandbox-eval/cf-trial-results.md) and [cf-trial-results.json](../../../project/specs/archive/20261110-211546-feat-agent-runtime-sandbox-eval/cf-trial-results.json).

**Verdict: core interception viable with measured residuals; Decision 3's "Cloudflare trial has passed" gate is NOT yet discharged, and no flip fact holds.** Approach A (self-run injector under #11637) remains the primary path, and this ADR's status stays `adopting`.

- **Measured criteria on synthetic data (`basic`, `max_instances: 2`, configured `jurisdiction: "eu"`, zero public routes):**
  - **C1 (pass):** Decoy credentials never appeared inside the container environment (`envKeyCount: 4`, `hasDecoyInEnv: false`, `hasDecoyInSelfEnviron: false`, `hasDecoyInPid1Environ: false`) or in the serialized probe report.
  - **C2 (partial):** Default OS trust stores failed closed across `curl`, `node`, `git`, and `gh` because Cloudflare mounts `/etc/cloudflare/certs/cloudflare-containers-ca.crt` without updating the OS store. With explicit CA flags/env (`curl --cacert`, `node` `NODE_EXTRA_CA_CERTS`, `git -c http.sslCAInfo=... ls-remote`, `gh` `SSL_CERT_FILE`), all four succeeded (`43–128 ms`), with decoy injection verified on `curl`/`node`/`gh` and placeholder replacement verified on `curl`/`gh`. Client-timed streaming (`https-node-stream`) delivered 4 chunks over `595 ms` (`[1, 196, 396, 596] ms`, non-buffered). Unmeasured: `CURL_CA_BUNDLE`/`GIT_SSL_CAINFO`, Bun, `git clone`/`fetch`/`push`, `gh` writes/GraphQL, `claude` CLI streaming, and non-intercepted HTTPS passthrough.
  - **C3 (partial):** `handleInterceptedFetch` read method, path, and exact 20-byte POST body SHA-256; in-bridge synchronous `HTTP 403` deny returned in `20 ms` without upstream dispatch; an intercepted `OutboundEgressBridge.fetch()` stayed open across a post-injection `10,000 ms` delay (`durationMs: 10020`, `200 OK`). Unmeasured: live external HTTPS approval-store RPC (`SYNTHETIC_APPROVAL_URL` unset; `decide()` short-circuited in-process on `trial-probe.internal`), pre-injection approval waits, and holds >10 s. Transport-neutral broker semantics are pinned offline by `apps/web-platform/server/egress-adapters/cloudflare/` and `test/credential-broker/conformance/harness-cloudflare.ts`.
  - **C5 (pass):** Concurrent `trial-slot-1` (`tenant-a`) and `trial-slot-2` (`tenant-b`) each received strictly their own decoy; duplicate start rejected `409`; third concurrent session rejected `429 max_instances_reached`.
- **`workerd` `node:zlib` parity verified (closes Amendment 2026-12-10 item 2):** Live deployed `workerd` (`compatibility_date: "2026-11-01"`, `compatibility_flags: ["nodejs_compat", "fetch_redirect_error"]`) passed `inflateRawSync`/`inflateSync` `{ info: true }` `bytesWritten`, `maxOutputLength` (`ERR_BUFFER_TOO_LARGE`), and `zlib.crc32` (`failClosedReady: true`, `errors: []`).
- **Cold start & ephemeral I/O baseline (`basic`):** First cold start `12.7 s` DO-side (`13.2 s` RPC; first exec `attempts: 1`, `269 ms`); second concurrent start `5.1 s` DO-side (`5.6 s` RPC); 16 MiB ephemeral write `136 ms` (~118 MiB/s), read `112 ms` (~143 MiB/s).
- **Measured residuals & unmeasured gaps that remain open before Decision 3 could ever be discharged:**
  1. **C9 Name Constraints fail (Decision 4 gap):** Per-container ephemeral CAs are unique per sandbox (`FA:E9:...` vs. `BE:42:...`, 30-day validity), **but `hasNameConstraints: false`** (`CN=Cloudflare TLS proxy-everything Intercept CA`, `keyUsage: null`). Decision 4's RFC 5280 Name Constraints property does not hold on Cloudflare's platform-generated CA.
  2. **EU placement & egress scope:** Entrypoint Worker ran in `ATL` (`US`, caller-nearest colo) before routing to the configured `eu`-jurisdiction DO (physical DO/container colo unverified), and container-side `egress-trace` (`https://1.1.1.1/cdn-cgi/trace`) returned `fetch failed` (`82 ms`).
  3. **Unmeasured sizing & protocol items:** Live external approval-store RPC (`SYNTHETIC_APPROVAL_URL`), Bun CA trust, `git`/`gh` writes, `claude` streaming, `sleep_after` sleep/resume, multi-GB workspace cold-start/resume, billed cost per session-hour / active-CPU / idle billing curves, and log-export residency.
- **Spend & clean teardown:** Deterministic worst-case cap `$36.88 <= $50.00`; total live execution used ~65 `basic` container-seconds inside the already-active Workers Paid included allowance (`$0.00` estimated incremental spend; `expenses.md` row flipped to `retired` with CFO invoice check `verify_by=2027-02-28`). Teardown run [51847163688](https://github.com/jikig-ai/soleur/actions/runs/51847163688) destroyed the Terraform resource (`1 destroyed`), deleted the Worker and DO-managed Container application via direct REST (`workerDeleted: true`, `deletedApplications: 1`), and verified `applicationsChecked: 0, activeCount: 0`. All CLO gates above remain unchanged before any tenant data could ever move to a managed platform.

## Amendment — 2026-12-26 (#11637, PR-3e): reads without a credential, and a token bounded by stand-in and path

Takes effect on the merge of PR #14745. Appended; the dated text above is edited only by the markers dated 2026-12-27 in item 2 of "Amendment — 2026-12-15 (#11637, PR-3c)" and in items 1 and 4 of "Amendment — 2026-12-26 (#13872)". Rulings: `rulings/` in `knowledge-base/project/specs/feat-one-shot-11637-pr3e-broker-read-surface/`, indexed in `decision-challenges.md` beside it (CTO E1-E17, N1-N13, O1-O6 and M1; CLO L1-L14 and K1-K13; CPO P1-P6 and Q1-Q12). A later round wins over an earlier one. This amendment describes the code at merge. Production holds it only from the first flag-on: the broker stays off, and status stays `adopting`.

**What it replaces.** In "Amendment — 2026-12-11 (#11637, PR-3b2)": item 4 (rules by host and method, not path; CTO R13) and its alternatives row "Path-scoped secrets rules now (G16)", through items 2 to 4 below; and "sandbox GitHub egress closed" in item 6 (CTO F2), through item 7 below.

1. **A third verdict, `forward`.** The core now answers `inject`, `forward` or a refusal. A `forward` sends a read on to GitHub without any credential, and writes no audit line, because nothing was vended or refused. It covers:
   - a GET or HEAD on `github.com`, `api.github.com` or `codeload.github.com` for a repository outside the session's, or, except on `codeload.github.com`, for no repository at all;
     > **Superseded 2026-12-28 (#14892; takes effect on the merge of PR #14898), as to "for no repository at all":** `/event-subscriptions` on `api.github.com` is refused. gh asks it in the background, to choose a hint. Only `gh event` needs the answer, and it cannot get one without a credential. Owner: `neverForwards` in `server/credential-broker/classify.ts`.
   - the POST of a `git fetch` or `git clone` of such a repository;
   - on the session's own repository, a compare that names another repository, and a `github.com` page, source archive or release file that no rule matches.

   Writes, pushes, push discovery and the Git LFS API never forward, also when the address is escaped or in other letter case, when it ends in a slash, or when a part of its path ends in an escaped blank or goes on after an escaped control character, `;`, `?` or `#`, and whether or not it names a readable repository: `forwardOr`, with `neverForwards`, decides it for every GET and HEAD. Deeper in a repository's pages, a file or folder that only has a pack or Git LFS endpoint's name is a page and still forwards. GraphQL is refused before that, in any spelling (`matchPolicy`). The one forwarded POST, a fetch, has its own checks (`readUploadPack`). A GET or HEAD with a body does not forward, and gets no token either. The adapter removes the headers by which GitHub accepts an identity, so a token the agent typed itself is dropped too; on an `inject` the client's cookie, proxy credential and one-time code go the same way, so no second identity travels beside the token. Owners: `classifyRequest`, `STRIPPED_HEADERS` and `FORWARD_STRIPPED_HEADERS` in `server/credential-broker/classify.ts` (CTO E1 to E4, O4, and the rulings on the review, `rulings/cto-review-ruling.md`).

   > **Superseded 2026-12-29 (#14892; takes effect on the merge of PR #14894), as to "GraphQL is refused before that, in any spelling":** `matchPolicy` still finds it in any spelling, and a GraphQL request still never forwards without a credential. A checked query, sent as a POST to exactly `/graphql`, gets the token. See the amendment of 2026-12-29 below.
2. **Primary control: the token replaces a stand-in.** The injector's `secrets` stage moves from `inject` mode to `replace` mode. It swaps the session's random stand-in for the token, in the `Authorization` header only. Only the hook's `inject` arm writes the stand-in there, after it drops the client's own `Authorization`. So the token follows the hook's decision, whatever the path, letter case or percent-encoding of the request. Both `inject` and `forward` always send the rewritten request, and the reply guard rejects one that is missing or has no header value. Owners: `renderInjectorConfig` in `server/egress-chain.ts`, `handleTransformRequest` and `guardRequestReply` in `server/egress-adapters/iron-proxy/` (CTO E7, N8).
3. **Second control: path rules return.** `secretsPathRules` in `server/egress-chain.ts` limits the same swap to paths of the session's own repositories. It holds every path the core can inject on; its bound is the repository, not the single route. `uploads.github.com` gets no rule. The injector reads a rule without paths as "every path", so an empty list throws. If a path the core injects on is missing here, GitHub receives the stand-in, not the token (CTO E5).
   > **Superseded 2026-12-29 (#14892; takes effect on the merge of PR #14894), as to "limits the same swap to paths of the session's own repositories" and "its bound is the repository":** there is one more path, `POST /graphql` on `api.github.com`. It names no repository, so there the hook's check and the token's own scope are the only two controls. See item 5 of the amendment of 2026-12-29 below.
4. **Target-case exception.** The carrier still forwards the request target exactly as sent, with one exception: on `inject` it lowercases the owner and repository segments, and nothing else. The path rules compare case-sensitively, so one spelling on both sides removes the casing 404s that ended G16. For a REST write this is the spelling its approval already hashes. Owner: `repositoryCaseTarget` in `server/credential-broker/egress-policy.ts` (CTO E6, N9).
5. **Reads by repository id.** GitHub addresses later pages of a list as `/repositories/<id>/...`. A GET or HEAD with an id of the session's own repositories injects. Any other id forwards, and other methods are refused. The ids come from the mint reply, which already refuses a repository outside the allowlist. They travel as 1 to 64 numbers, without names (CTO E8, N7).
6. **Git LFS downloads and the two file hosts.** The LFS batch POST of an own repository injects as a read, only when its body can only be a download (`isLfsDownloadBatch` in `classify.ts`; CTO E9, O3). Every other request on that API is refused, listing locks included: without a credential GitHub answers it 401 and git-lfs asks again without end. Files come from `github-cloud.githubusercontent.com` (Git LFS) and `release-assets.githubusercontent.com` (releases). A session that started with a live chain reaches both through the egress gateway, with the npm registry and the Actions log hosts, and keeps that reach after the chain ends, until web access or the session ends. Soleur decrypts none of them and adds no credential (`BROKER_LIVE_UNCREDENTIALED_DOMAINS` in `server/agent-runner-sandbox-config.ts`; CTO E10, E12; CLO L6). The image carries git-lfs outside PATH, for `infra/lfs-get.sh` only (CTO O1, O2).
7. **Refused sessions.** A session refused a chain keeps the hosts a flag-off session has, with no token from Soleur, when web access was read as on, its forwarder is live and a GitHub App installation is known. The stages `web-off` and `disposed` stay closed, and so does a session whose chain went live but whose session files then failed. This is access to hosts, not read-only access: a command that brings its own GitHub credential can write with it, and Soleur does not check, approve or record that (memo residual R8). Turning web access off does not end this access to `github.com` and `api.github.com` until the session closes (residual R9). Owner: `OPEN` and `uncredentialedGithubReads` in `server/cc-dispatcher.ts` (CTO E11, N5, N6; CLO K3, K7, K9).
8. **Upgrade requests are refused.** After one judged request, an injector that switches protocols relays later bytes without asking the hook. `framingFault` in `intercept.ts` refuses any request that asks for an upgrade (CTO M1).
9. **One new production signal.** The injector nests host, status and method in an `audit` object, which the line scrubber did not read. It now does, and a 401 from an inject host is logged at warn, at most once per host and method in 5 minutes for one chain, however long a client keeps trying. A 401 is a sign of a broken swap, not proof: an anonymous read of `/user` gets one too. A 403 or 429 from GitHub on a forwarded read has no production signal. Query: `credential-broker-alerts.md`, section "GitHub answered 401" (CTO N10; CLO K6, K8).
10. **The Cloudflare adapter rejects a `forward`.** `server/egress-adapters/cloudflare/handler.ts` answers one with a refusal and the fault `unsupported-outcome`. Only tests import that adapter. It needs a `forward` arm, and the conformance rows for it, before any production use (CTO O5; #9842).
11. **C4.** `model.c4` corrects how the injector attaches the token, names the uncredentialed reads on the injector's way to GitHub, and gains gateway edges for GitHub's two file hosts and the npm registry. `views.c4` corrects the verdict and token steps of `egressChainFlagOn`.
12. **Notice.** `B11_NOTICE_VERSION` becomes `b11-v3` on the merge of PR #14745, after the `b11-v2` of the amendment above.
    > **Superseded 2026-12-29 (#14892; takes effect on the merge of PR #14894):** it becomes `b11-v4`.

**Not proven yet.**

- The token swap has not been run on the injector version that #14436 brings. On the version pinned today every probe and session row passes (`egress-chain-measure.yml` run 52037938849, commit f584172264). A throwaway probe on the official v0.65.0 gave the same verdicts, which counts for no gate (CLO K4). The merge rests on the version pinned today. The probe and session rows must pass on any new pin before that pin merges, and on the re-pinned version before any flag-on in production (CTO E15, N12, as amended after the owner lifted the merge condition; CLO ruling of 2026-12-26 on L13). If a probe row for item 2 fails, the ruled fallback is `inject` mode plus an adapter check against `secretsPathRules` (CTO E7, flip).
- `lfs-get` ran through a live chain in the real sandbox against a stub, not against GitHub (row `lfs-get-through-chain`). The Git LFS storage host was measured for public repositories only. A private one is measured before flag-on (CTO N13; CLO K10).

**Alternatives considered (PR-3e).**

| Alternative | Why not |
|---|---|
| Path rules as the only control | The core reads the raw path and the injector matches the decoded one, so the two can disagree about a request (CTO E7) |
| A check in the core that models the injector's path matching | A second copy of the injector's rules, which can drift. The stand-in makes it unnecessary; it survives only as the fallback above (CTO E7) |
| Render two spellings of each path | Letter case has more than two spellings. Lowercasing the target gives one (CTO E6) |
| Look up repository ids with a separate GitHub read at the mint | The mint reply already carries them (CTO E8) |

## Amendment — 2026-12-27 (#14436): we build the injector image ourselves

Takes effect on the merge of PR #14790 for the build and publish path, and on the merge of the re-pin pull request for production. Until then the pin stays upstream's v0.56.0 image. Appended; the dated text above is not edited. Rulings: `knowledge-base/project/specs/archive/20261227-192300-feat-one-shot-14436-iron-proxy-self-build/decision-challenges.md` (CTO and CLO, 2026-12-27). The owner decided on 2026-12-27 to build now, which ends the CTO's hold until 2027-01-25. Status stays `adopting`; `FLAG_CREDENTIAL_BROKER` stays off.

**Why.** The bar for the image is a whole-image scan with no fixable critical, high or unknown finding. No upstream release meets it: v0.56.0 has 58 such findings and v0.65.0, the newest, has 23 (Grype 0.119.0, database of 2026-12-27). Our build from upstream commit `aa1d2c01`, three commits after v0.65.0, has none.

**Decision.**

1. **We publish the image; upstream still writes the code.** The source is an unmodified upstream commit, checked to be on upstream's main and after its release tag. We carry no patch and no fork.
2. **The reviewed recipe is the root of trust.** One file per tag under `apps/web-platform/infra/iron-proxy-build/` names the commit, the build images and the BuildKit by digest, and the expected sha256 of the binary and digest of the index. The build is reproducible: another machine must reach the same digest, or it stops. So what the owner approves is a digest that was built and tested before, not whatever a run happens to produce. A published recipe is never edited and a tag is never reused.
3. **Base image: distroless.** `gcr.io/distroless/static-debian13:nonroot`, by digest. It has no shell and no package manager, and it names its operating system, which the scan needs to be believed.
4. **Publishing has an owner gate and is split by privilege.** `approve` waits for the owner's click and checks that the gate is real. `publish-ghcr` builds, scans and pushes; it cannot sign. `sign-ghcr` signs; it builds nothing. `mirror-zot` copies. The signing identity is unchanged, so nothing that verifies has to change.
5. **Publishing and using are separate.** The pin file has a `candidate` row for what may be published and the pin for what releases read. Publishing never moves the pin.
6. **A clean scan must be proven.** The scanner has to find a planted vulnerable package first, name the system and list Go modules and system packages. The daily watcher and the build share one classifier.
7. **No separate build attestation now.** The reproducible digest and the signature carry the claim.

**Consequences.**

- Keeping the image free of known flaws is now our work. The rebuild times and steps are in `knowledge-base/engineering/operations/runbooks/iron-proxy-rebuild.md`. There is no automatic rebuild; that is looked at again at flag-on or after the third rebuild.
- The watcher also fails when an upstream release stays unreviewed too long, because our tag no longer follows upstream's.
- `mode=mirror` cannot restore the v0.56.0 pin any more. The runbook has the restore steps.
- A BuildKit rotation can make an unpublished recipe unpublishable; it then needs the next tag.
- The owner's click is a rule, not a wall: an agent session that holds the owner's login could approve through the API. No setting prevents that.
- The approval covers this workflow on `main`. Someone who can push a branch can also run a changed copy of a workflow there and push an image to our tag. So the claim is "no **signed** image without the approval", not "no image": the signing identity is this workflow on `main`, releases read by digest and check that signature, and a tag that holds other bytes stops the next publish.

**Alternatives considered.**

| Alternative | Why not |
|---|---|
| Upstream's newest image (v0.65.0) | 23 fixable critical, high or unknown findings |
| Upstream's main at `423f947` | Scans clean, but a tunnel our hook refuses answers 503 there instead of 403, and two probe rows fail |
| Alpine with `apk upgrade` | Reaches zero, but the result changes from day to day and cannot be reproduced |
| `scratch` | Names no operating system, so the scan cannot be believed |
| A second workflow for signing | A new signing identity that every verifier would have to accept |
| Hand the image to the signing job as an Actions artifact | An artifact of a public repository is a public copy (CLO ruling L3) |

## Measured outcome — GraphQL token reach

Measured 2026-12-28 for #14892 (PR #14903): dispatch run [52395251052](https://github.com/jikig-ai/soleur/actions/runs/52395251052) of
`apps/web-platform/test/infra/egress-chain/graphql-reach.mjs` at commit `0f712b7a00`. The token was the workflow's own, limited to this public
repository, so the result is **public only**: it says nothing about an own repository that is private. **No row is proven for the App
token.** Before the run, the script's `--confirm` mode showed that a login that may see the private targets of check 2 does see each of them.

| Check | Result |
|---|---|
| Controls. The token reads the own repository and another public one (`cli/cli`) | pass |
| 1. The default queries of ten gh 2.108.0 commands work on the own repository. An empty list counts as an answer. Not sent: project cards, and the `--json` fields | pass |
| 2. Nothing of a private repository: by name, address or node id, as an issue's parent, sub-issue, blocker or blocked issue, or in the owner's count of private repositories | no name, title, address or content; **one bare count** (below) |
| 3. Two organization settings (two-factor requirement, IP allow list) | pass |
| 4. Project cards | **not measured**. The hook will refuse `projectItems` |
| 5. Three forms of an issue query do not follow a transfer to another repository | pass |
| 6. A hidden linked item gives no `errors` entry | pass |
| 7. The checks query still shows commit statuses without the `statuses` permission | pass |
| 8. A repository's old name in `resource(url:)` gives null | pass |

**The gate passes; a bare sub-issue count does not stop it** (CTO and CLO, 2026-12-28). This was the second run. The first,
[52385909789](https://github.com/jikig-ai/soleur/actions/runs/52385909789), did not decide it: it failed on a sub-issue count without saying
which of the two it was, its script took a missing field for a hidden one, and nobody had confirmed that check 4's project is private. After the
second run, review made the script stricter about missing fields and unknown errors, mostly in check 1. The stricter form has run against a stub only.

- **Sub-issue counts.** For a public issue with a hidden private sub-issue, `subIssuesSummary` counted it. GitHub's page showed that count to a
  signed-out visitor too. `subIssues` gave no entry and a `totalCount` of 0 in this run. PR 4's hook drops both counts from the query, as ruled
  before this run: one reading of 0 does not show that the second count always hides the item. The counts of `blockedBy` and `blocking` stay: they
  read 0 in the second run, the first run flagged neither, and GitHub was not seen to count a hidden item there. If a later run flags one, it leaves too.
- **Project cards.** PR 4's hook will refuse every query with `projectItems`, with a text that gh is expected to ignore, so that the commands go on
  without board names. That is not measured here: PR 4 shows it with gh 2.108.0.
- **Not measured when the item is hidden:** `headRepository`, repository `parent` (name, ssh address, description), requested team (kept); `closingIssuesReferences`,
  `closedByPullRequestsReferences`, `templateRepository` (left out). The script prints this as `other-links`, `noted`. #13946 adds a check for each
  of the three that are kept, or they leave PR 4's table before any flag-on, dev included.
- **The App run (#13946)** must pass before any flag-on, dev included. It writes its own steps, which must meet these conditions:
  - the measured token has the broker's own permissions (`BROKER_TOKEN_PERMISSIONS`), or checks 1 and 7 say nothing about the broker's token;
  - the own repository is private and belongs to an organization; the script's control line must say `readable-private`. Give all of
    `own`, `ownPull`, `ownPullBranch` and `ownIssue` for that repository: with a branch that it does not have, check 1 still says `works`;
  - the installation also covers the private repository of check 2 and only the measured token is limited to the own one, or check 2 passes and
    tests nothing. A token of the same installation without that limit confirms the targets first;
  - the owner's count of private repositories is expected to include the own one, so 1 is the right answer. The script accepts only 0 today;
  - the issue of check 2 stays in the own repository and is therefore private; its links go to the private repository of check 2, and the
    signed-out look falls away.

## Amendment — 2026-12-29 (#13946, Ref #11637): an unreadable flag refuses only workspaces that may be enrolled

Takes effect on the merge of PR #14924; while `FLAG_CREDENTIAL_BROKER` reads 0, nothing changes. Appended; four sentences above carry a marker of PR #14924. Rulings: CTO Q8 as amended by the CTO rulings on the review, and CPO P-1, P-2, all of 2026-12-29, in `decision-challenges.md` in the spec directory of the branch `feat-broker-flag-on-prep-11637`.

**Why.** Flagsmith reads fail in production: 549 in the 30 days before this ruling, often the first read of a process. With the mirror at 1, each such failure would have refused GitHub access to the repository sessions that met it, enrolled or not.

**Decision.** When the flag is unreadable and the mirror reads 1, `resolveBrokerPosture` asks the B-1 store once, whatever the web access. Only the store's own answer `workspace-not-listed` gives today's session. Every other answer refuses at `flag-unreadable`: another failed condition, an admitting answer, an absent, unreadable or slow store. A malformed workspace id is refused without asking, because the store would call it not listed. The read can never admit a session to the broker.

**Switch-on order.** (1) List the workspace and read the list entry back: its id must be the id given to the script, because a wrong id leaves the workspace unlisted. (2) Run the flip script: it sets the mirror in Doppler, then the flag. Wait for exit code 0. (3) Start a new release that deploys both web hosts. A deploy that was already running does not count. (4) Count the broker as on only when the jobs `deploy` and `verify-peer-deploy` of that release are green and both hosts logged `broker_mirror_env_check status=ok flag_credential_broker=1`. The release is needed because a running container keeps its old mirror, and because a session that started with the flag off keeps its unscoped token until it ends. If the script ends with another code, or the release fails on a host or is superseded, the broker does not count as on: repeat or switch off. A superseded release ends with `deploy` green and `verify-peer-deploy` skipped; skipped is not green.

The release ends every customer's open session on both hosts. Flip just before a release that is due anyway, and start it after the flip; do not leave the flag on while waiting. A token issued before the swap can stay valid until it expires, at most one hour after issue.

*[2026-12-31, #13946, PR #15092: the steps with their commands are in the runbook `iron-proxy-rebuild.md`, "Switching the broker on". Ruled by CTO agent, 2026-12-31: after exit code 0, start the release by hand at once instead of waiting for one that is due. A release started by hand does not wait for CI, so the commit is checked right before the flip; if `main` has moved, the newer commit counts only when its CI run is green, otherwise the run is cancelled before `migrate` starts and the broker switched off; once `migrate` has started, only switched off. One repeat at most, with its own go and only for a named cause; otherwise switch off in full, the list included. For each run, `deploy` starts within 30 minutes of the run's creation and both jobs end within 60; otherwise switch off. If a newer release took over, it is judged instead, by the same two jobs and the same two log lines, if its `deploy` started after the flip. Before the flip, the admission function must also answer `admit` for every member of the workspace. While the flag is on, the newest log line of every web host is checked daily, and that no web host was created or replaced since; before the final switch an alert must do that.]*

**Switch-off order.** (1) Turn the flag off and confirm it: no workspace enabled by itself, the role off, the mirror 0 in both configs. If only one workspace leaves: the role is off, the others are still enabled and this one is not; the mirror stays 1. (2) Take the workspace off the list. No release is needed: a session on the broker ends its chain at the first turn that reads the flag off, and a failed flag read then gives today's session. The running mirror follows at the next deploy. In the wrong order, on or off, a failed read could give a session of a flag-on workspace the unscoped token.

*[2026-12-31, #13946, PR #15092: confirmed. Ruled by CTO agent, 2026-12-31: no release after switch-off, because a stale mirror can then only refuse, and only when Flagsmith and the database fail together, while a release ends every open session on both hosts. Exception: before migration 216, 203 or 202 is reversed, or `credential_broker_b1_workspaces` is truncated or rewritten, the flag must be off without an override and both hosts must run a release made after the mirror went to 0 (`migration-rollback.md`, "Credential-broker list check (216)"). Before the database is restored to an earlier time, the flag goes off for every workspace; after a restore, old entries come off the list, and if the restored time is before migration 216, one release applies it again.]*

**Before the mirror first reads 1 in production.** The store check must answer for a workspace that is not on the list without reading its members (CLO ruling of 2026-12-29). A new migration does that and is live before the flip script runs. *[2026-12-30, #13946, PR #15032: migration 216 does this from the moment it is applied in production. The evidence goes on #13946, and `verify/216_credential_broker_b1_admission_list_first.sql` runs against production again right before the flip script; do not flip unless every row reads `bad` = 0 (the command is in `apps/web-platform/docs/migration-rollback.md`, section "Credential-broker list check (216)"). That file also compares the whole live body with 216's. While the mirror reads 1, do not truncate or rewrite `credential_broker_b1_workspaces`: PostgreSQL lets a query that started earlier see such a table as empty, and a listed workspace would read as not listed. Ruled by CTO agent, 2026-12-30.]*

**Accepted.** If Flagsmith and the database fail together, workspaces that are not enrolled are refused too.

**Rejected.** Treating every unreadable read as off (it reopens the unscoped token for an enrolled workspace), and remembering the last good answer (the failing read is often the first of its process, so there may be none, and a remembered answer could be out of date).

## Amendment — 2026-12-29 (#14892, PR #14894): GraphQL reads are checked and rewritten

Takes effect on the merge of PR #14894. Appended; the text above is edited only by the markers dated 2026-12-29. Rulings:
`plan-rulings.md` in the archived spec directory `feat-broker-graphql-repo-check` (CTO, CLO, CPO). This amendment describes the code at merge.
Production holds it only from the first flag-on: the broker stays off, and status stays `adopting`. #14942 (Soleur's own skills read linked pull
requests, which the hook refuses) must close before any flag-on.

**What it replaces.** The refusal of every GraphQL request. R38 is met for queries. Mutations and subscriptions stay refused.

1. **The hook reads the query, and writes its own.** `rewriteGraphqlRead` in `server/credential-broker/graphql-read.ts` parses a POST to exactly
   `/graphql` with `graphql/language` (graphql 16.14.2) and walks it with a closed table of fields, `graphql-fields.ts`. What the table does not
   have is refused. The walk builds a new document, and only that is sent on. So GitHub never parses text that the hook read in another way.
2. **The verdict carries the body.** `inject` of class `graphql` has the new body; no other verdict has one. The stand-in scan reads the new body
   too, where the escapes of the client's text are gone. The iron-proxy adapter forwards exactly that body, and `guardRequestReply` refuses a
   reply in which it differs, is empty, or appears on another address. The Cloudflare adapter does the same and drops the client's `Content-Length`.
   A verdict without a body is refused by both on every address of the API host that starts with the word `graphql`, in any case or escape, or that
   cannot be read (`mayBeGraphql`). The trial worker refuses an API address that starts with the word, escaped at most once, or that cannot be decoded.
3. **What a query can reach.** Everything starts at a `repository` whose owner and name are on the session's list, or at the address of one of its
   issues or pull requests. The one exception is `__type(name:)` for three GitHub schema types, which gives field names only and no personal data.
   Items and repositories that an own item points to give references only: id, number, title, address, state, the repository's name, and a count of
   blocked and blocking issues; the owner of the repository a pull request comes from gives id, login and name. The `parent` of a fork also gives
   the settings that `gh repo clone` asks for. The owner of an own repository gives id and login. People on own items can give id, account number,
   login and name, and a comment or review also its author's association with the repository; a requested team gives name, slug and its organization's login. No `email` field is in the table. Free text,
   such as a body or an auto-merge commit message (`commitHeadline`, `commitBody`), comes back as it is and can hold names and email addresses.
4. **The closed list of rewrites** (CLO, confirmed 2026-12-29; anything more goes back to the CLO first):
   - `repository` gets `followRenames: false`, and its checked owner and name as literals;
   - `id` directly on an own issue or pull request becomes its address, so `--json id` prints an address. Other ids stay GitHub's own;
   - `node(id:)` becomes `resource(url:)`, and `isRequired(pullRequestId:)` becomes `isRequired(pullRequestNumber:)`, with checked values as literals;
   - left out: `autoMergeRequest.authorEmail`, an email address that gh asks for; and on own issues `subIssues.totalCount` and
     `subIssuesSummary`, in which GitHub counts private items;
   - fragments are written where they are used; unused variables and `operationName` are dropped.

   Client-chosen names, and argument and variable values that no rule checks, can still pass.
5. **Two controls on `/graphql`, not three.** `secretsPathRules` has the path, but a path rule cannot name a repository there. The hook's check
   and the token's own scope are the only two controls.
6. **Limits.** 16 KiB in, 1,000 tokens, depth 24, 2,000 selections counted after fragments are expanded, 64 KiB out, pages of at most 100. The
   query's size is counted before it is written, and the whole new body, variables included, is measured before it is sent. The hook and injector peaks stay within R16: 193,340 kB of 262,144 kB after 400 queries at the limits (run 52586638285).
7. **Refusals.** Reason `graphql-refused` has six subreasons: `graphql-write`, `graphql-search`, `graphql-repository`, `graphql-field`,
   `graphql-form` and `graphql-projects`. Each has its own text, with the next step.
   A fault of the hook's own is not one of them: it is refused as `internal`, which alerts. gh reads project cards with some of its views;
   it ignores the refusal of `graphql-projects`, whose text holds `Resource not accessible by`, and the command goes on without the cards (rows
   `sdk-graphql-stub` and `pc-graphql-reads`, gh 2.108.0).
8. **Residual: a reused name (accepted for state B).** The hook checks a repository's name, while the token is bound to its id. If a repository is
   renamed during a session and another one takes its old name, a public repository of that name can be read, as anyone can read it without a
   credential. It ends with the chain.
9. **Not measured with a hidden item.** `headRepository` (`id`, `name`, `nameWithOwner`), `headRepositoryOwner` (`id`, `login`, `name`), the
   `parent` of a repository, and the requested team. gh asks for `headRepositoryOwner` in `gh pr list`, `view`, `checks` and `checkout`; the measured
   outcome above did not name it. #13946 measures these four with the App token, or they leave the table before any flag-on, dev included.
10. **C4.** `model.c4` corrects the hook, which now writes a body, and the injector's path rules. `views.c4` corrects the verdict and token steps and
    the notice version of `egressChainFlagOn`. No element or edge is new.
11. **Notice.** `B11_NOTICE_VERSION` becomes `b11-v4`.

**Alternatives considered (#14892).**

| Alternative | Why not |
|---|---|
| Vendor GitHub's schema and check against it | Large, and stale as GitHub changes it. The table holds only what gh asks for |
| Allow any query and rely on the token's scope | Gate B-6 asks for a repository check, and the token reads other public repositories (measured above) |
| Allow gh's exact query texts | gh's version, and so its texts, can change at an image build |
| Check the client's query and forward it unchanged | GitHub could read duplicate JSON keys, comments or escapes in another way than the hook did |

## Amendment — 2026-12-29 (#14893, phase 1): pushes the broker never makes

Takes effect on the merge of the phase 1 pull request; describes production only from the first flag-on. Appended; the dated text above is not edited.
The broker keeps one approval per write. This amendment removes pushes that an approval could release until now.

1. **What is refused, whatever is approved.** A push to the default branch, `main` or `master`; to a ref outside `refs/heads/`; a delete; a
   push of more than one ref; and a push with any push option (until now only `fast_forward`). `pushRefusal` in
   `server/credential-broker/classify.ts` decides it before any pack walk, approval read or card. Names are compared byte for byte, as git does.
2. **The default branch comes from GitHub, once, at admission.** The dispatcher reads it after the B-1 seam and the scope check admitted the
   session, and the handshake carries it to the hook (`defaultBranch` of `ChannelSessionSchema`). With the flag off there is no such read.
3. **Unknown means refused.** When the read fails, the session keeps its reads and every push is refused as `default-branch-unknown`. There is
   no fallback to `main`: a wrong guess would leave the real default branch open. The same holds for a name the broker cannot use. It is the only
   one of these refusals that sends an email.
4. **Accepted:** a default branch renamed during a session stays writable, by an approved push, until the next admission.
5. **Not covered:** the approved push tool (`github_push_branch`) and its own checks are unchanged.
6. **One enforcer.** Only the hook applies these refusals. The dispatcher checks the repository of a `createVend` again, not its refs, so a
   hook whose classifier is wrong could file a card for such a push, and the approved card would release it.

## Amendment — 2026-12-28 (#14436): the pin moves to our own build, and every credential rule requires TLS

Takes effect on the merge of the re-pin pull request (#14883); void if it does not merge. Appended; the dated text above is not edited. Status stays `adopting`; `FLAG_CREDENTIAL_BROKER` stays off.

1. **The pin is `v0.65.0-soleur.1`.** No job reads upstream's v0.56.0 image any more. Its digest and sha256 stay in the provenance file under "Previous pin", for a rollback.
2. **`require_tls: true` on every `secrets` rule.** Plain HTTP is refused without it too: the injector answers 400 when the `Host` does not match the CONNECT target's port, and the hook answers 403 to the other forms measured (the row `plain-http-refused`, on the tunnel listener). With this key the injector's own rule also does not match a request that did not arrive inside TLS, so the credential stays out even if the hook is wrong. It does not stop the connection itself; that stays the hook's job. When a stub hook refuses a plain-HTTP request inside a CONNECT, the injector opens no connection to the target (the row `require-tls-plain-http` counts them). The other forms are not counted, and gate B-9 must cover plain HTTP on the production host. It is a literal line of the rendered config, not a field of the path rules.
3. **The measurement rebuilds the binary.** `runner-build`, `premise-probe` and `session-rows` build it from the pin's recipe and check the same sha256. So the rows can run before the image is published, and no job reads iron-proxy from Docker Hub. Release mode is unchanged: it reads only the signed copy at GHCR.

**Consequences.** The recipe, the pin, the fetch script and the Dockerfile must move together; the guard test holds them equal. v0.56.0 refuses the `require_tls` key, so a rollback reverts the code and the pin together. The measurement now needs, on every run: upstream's repository on GitHub, the Go module proxy and checksum database, the distroless base image from `gcr.io`, and the Go image and BuildKit from Google's registry mirror. If upstream deletes its repository or moves the base tag, the three measurement jobs go red; releases do not, because they read the finished image. The index digest is compared only when the running BuildKit is the recipe's, the binary sha256 always. The C4 model loses its Docker Hub element, which only iron-proxy used; other pulls from Docker Hub are still not drawn, for example the egress gateway host's ubuntu/squid (#13319).

## Amendment — 2026-12-30 (#14436): what the hook lets through, a second start, and the memory of a chain

Takes effect on the merge of PR #15033; describes production only from the first flag-on. Appended; the dated text above is edited only by the markers dated 2026-12-30 in item 2 and in the Consequences of "Amendment — 2026-12-11 (#11637, PR-3b2)". The pin does not move. Rulings: `rulings/cto-2026-12-30.md` in the spec directory of `feat-one-shot-iron-proxy-repin-v067`; numbers: `measurements.md` there.

1. **A request goes on with the body the hook read, or not at all.** `guardRequestReply` refuses every CONTINUE, except that of an admitted CONNECT, when the incoming body is over the 3 MiB cap, when a GraphQL body is not the one its verdict wrote, or when any other body is not, byte for byte, the one that came. The live pin stops a long body by itself; v0.67.0 of the injector would send on the rest that the hook never saw if a reply carried no body.
2. **`X-Idempotency-Key` is removed too.** Go's HTTP client sends a request again on a broken connection when it carries this header or `Idempotency-Key`. An approval covers one request.
3. **The injector's deny list has one source.** `UPSTREAM_DENY_CIDRS` holds 27 of the 29 ranges of `infra/egress-deny-cidrs.txt`: all except `127.0.0.0/8`, where the forwarder listens, and `::ffff:0:0/96`, which cannot match because the injector unmaps an address first. Until now it held six. For HTTPS it covers only the hop to the forwarder, and the gateway judges the destination. Plain HTTP would be dialled directly; the hook refuses it, and this list is the bound behind it.
4. **A chain start may be tried twice.** Another process can take one of the injector's four ports between the draw and the bind; the injector then ends with code 0, as it does when any of its listeners cannot start. The dispatcher starts the hook and the injector once more only after that exact end, before the first probe has passed, with the hook alive and at least 3 seconds of the shared 10 left, and only once the old process group is gone. An end during the arm step is refused without a second start. New ports; the same directory, CA, keys and token. The reason for "never respawned" does not apply yet: the CA stays, and no CLI has started. Ports are drawn from 20000 to 32767, below the range Linux hands out by itself, and readiness asks that the injector owns all four. The log line names the attempt and what was seen; code 0 does not prove that a port was taken.
5. **Memory: two chains at once, 512 MiB each.** With 11 bodies of 3,050,402 bytes held at the same time, one chain peaked over the old budget of 256 MiB on both binaries (431 MiB on the live pin). `MAX_CONCURRENT_EGRESS_CHAINS` goes from 4 to 2, so N = 1024 / 2 = 512 MiB, and the injector alone may take half. The injector runs with `GOMEMLIMIT=128MiB` and `GOGC=50`: they trim garbage and bound nothing. The first value was 64 MiB. That is less than the 99 MB v0.67.0 keeps live while the bodies are held, so the collector ran about five times as often for the same peak (CTO ruling of 2026-12-30 on finding PERF-1). After the release the live heap passes 128 MiB too, for a short time. On v0.65.0 the peak is about 15 MiB higher than with 64 MiB, and still under the limit. The hook starts through `choom -n 1000`, which the injector inherits, so the kernel is expected to end a chain before it ends the app. Accepted: a chain that did nothing wrong can end because another process, such as an agent's command or a cron job, fills the container. A row checks the setting; a real kill has not been tried, and belongs to the pull request with the hard limit.
   **Open, and it blocks the switch-on:** nothing limits how many bodies a session holds open, so 11 is a load and not a worst case. A hard limit for each chain is its own pull request.
6. **The row `concurrent-4-chains-cap` is now `concurrent-chains-cap`.**

**Alternatives considered.**

| Alternative | Why not |
|---|---|
| A second start after any exit | It would also repeat config errors that end with code 1, crashes and kills |
| Hold the ports open until the injector starts | The injector takes no open socket |
| One shared set of ports, or a second hand-written deny list | Both drift, and a shared set needs a lock across chains |
| A lower body cap | It breaks real pushes and leaves the number of bodies unlimited |
| Count bodies in the hook | The injector has buffered a body before it asks, and gives no reliable end signal |
| Keep four chains with 256 MiB | Both binaries are over it under the measured load |

**C4.** No element or edge changes. The comment above the injector says "never respawned once armed": a second start can come only before the first probe has passed.

## Amendment — 2026-12-30 (#13946 Gate B-3): the web hosts pipe no crash dumps

Status: adopting. In force once a comment on #13946 records both web hosts at `core_dump_posture_probe status=ok` on a deploy that started after the apply. Appended; two sentences above carry a marker of PR #14987. Rulings: CTO R1 to R4, R8, R11 and R14 to R24 of 2026-12-30, in `decision-challenges.md` in the spec directory of the branch `feat-one-shot-broker-host-prep-11637`.

**Why.** The hook and the injector run with a core limit of 0. The kernel ignores that limit when `kernel.core_pattern` starts with `|` or `@`, and Ubuntu's `apport` sets a pipe. Both web hosts read `core_pattern_piped=true` on every deploy, so a crash of either process could have written credentials to the host disk.

**Decision.** Every web host holds `kernel.core_pattern=/nonexistent/core`. `apps/web-platform/infra/core-pattern-harden.sh` stops and masks `apport`, applies the value from the drop-ins the next boot reads, and exits 0 only if the kernel holds exactly that value. The two running hosts get it through `terraform_data.core_pattern_harden` and its web-2 twin; a fresh host gets the same bytes from the image. At each deploy, `core_dump_posture_probe` prints `status=ok` only for exactly this value and two core limits of 0. This covers the web hosts only; the other hosts are tracked in #15007.

**It is host-wide.** All crash dumps on a web host are lost, not only the broker's. A crash there leaves its log lines and exit code, and nothing else.

**A fresh host only reports a failure.** The bootstrap sends a warning and goes on, because stopping the boot would cost availability while the broker is off. This flips before the flag first reads 1: from then on a host without a current `core_dump_posture_probe status=ok` must not run brokered sessions. A fresh host has no such line until its first deploy; before that, `doppler run -p soleur -c prd -- scripts/sentry-issue.sh --host-events <host_name> --stage core_pattern_harden --start <server created, UTC> --end <now>` reads what its bootstrap reported. A host name outlives a replaced server, so only a row newer than this server counts, and no such row means not measured.

**Residual.** If `/nonexistent` is ever created on a host or inside a container, a process with a non-zero core limit would write its dump there. The script refuses to run on a host where it exists.

If the script fails or is cut by its time limit after it stopped apport, the live value can stay `core` until a later successful run. The core limit then still protects the hook and the injector, until a reboot: if apport was not masked yet, the reboot restores the pipe and the limit protects nothing. Meanwhile another process could write a dump in its working folder, which the script does not count.

**Existing dumps.** This change deletes no existing dump; the apply log counts them. Upstream apport removes files in `/var/crash` after about 7 days and in its coredump folder after 3. This was not verified on our hosts, so do not rely on it.

**Undoing it** takes a forward change to the script. Reverting the pull request leaves the drop-in and the mask on the hosts. The broker must be off first. The change removes the drop-in, runs `/usr/lib/systemd/systemd-sysctl --prefix=kernel.core_pattern`, writes a named default if the value has not changed, unmasks apport and starts it where it is installed, and reads the value back. The two Terraform resources go in a later pull request, after both hosts read back.

**Rejected.**

| Value or design | Why not |
|---|---|
| `core` | A process without a limit writes a file |
| `\|/bin/false` | Still a pipe, so the limit stays ignored |
| `/dev/null` | The kernel can unlink the target |
| An empty value | The probe reads it as `unknown` |
| A unit that sets the value again after boot | It would hide a new writer |

## Amendment — 2027-01-01 (#14436): the pin moves to `v0.67.0-soleur.1`

Takes effect on the merge of PR #15142 (`feat-iron-proxy-pin-v067`); void if it does not merge; describes production only from the first flag-on. Appended; the dated text above is edited only by the two `Superseded 2027-01-01 (#14436)` markers on "cuts bodies above the cap". Status stays `adopting`; `FLAG_CREDENTIAL_BROKER` stays off in dev and prd.

1. **The pin is `v0.67.0-soleur.1`.** Built from the unmodified upstream commit `8c03328e7be5884f43b12afd72e83c7114ba8100` (tag `v0.67.0`) via `apps/web-platform/infra/iron-proxy-build/v0.67.0-soleur.1.env`. `v0.65.0-soleur.1` moves to "Previous pin" in `iron-proxy-image.provenance.md` (it is older than upstream v0.66.0, so it may never be live with the flag on); `v0.56.0` stays as history until its deletion under #14829.
2. **Bodies above the cap are no longer cut by the injector (upstream #307).** The hook still receives at most `VEND_BODY_CAP_BYTES + 1` bytes. If a hook lets a request through without returning a body, the injector sends every byte on (measured by probe row `body-cap-plus-one`, both declared-length and chunked). Our hook refuses every over-cap request with `body-too-large` (session row `bodies-over-cap`), backed by `guardRequestReply` (PR #15033).
3. **One failed hook call on CONNECT answers 503 with `Retry-After: 1` (upstream #251).** The injector no longer answers 403 on a tunnel transform error; its body is `proxy policy check unavailable\n` (probe rows `mtls-failure` and `transform-error-status`). The forwarder does not latch dead on a 503 response, the chain stays live at the same generation, the notice hook emits no dead-chain notice, and the next request succeeds (session row `failed-hook-call`).
4. **Wrong TLS server name fails in the handshake (upstream #348).** A CONNECT to an allowed host whose inner TLS ClientHello names a host outside the allowlist gets a TLS alert from the injector before any leaf certificate is minted and before the hook sees an inner request, with no injector log line at our log level (probe row `server-name-off-the-list`; CLO ruling L1: no replacement record).
5. **Replayable small bodies and HTTP/2 `REFUSED_STREAM` (upstream #333).** Up to 32 MiB of small request bodies are kept in flight so Go's HTTP/2 transport can resend on `REFUSED_STREAM` (session row `refused-stream`, with `INTERNAL_ERROR` control). Over HTTP/1.1 Go repeats a write only if `Idempotency-Key` or `X-Idempotency-Key` survives (probe row `replay-key-passes`); our hook strips both, so an approved write and an empty `git-upload-pack` POST arrive once (session row `replay-key-stripped`, with GET control).
6. **Memory.** Measured on `v0.67.0-soleur.1` with `GOMEMLIMIT=128MiB`, `GOGC=50`, `choom -n 1000`, and `MAX_CONCURRENT_EGRESS_CHAINS = 2` (budgets: 512 MiB for hook + injector together in `rss-budget`, 256 MiB for the injector alone in `injector-rss`). Hard per-chain limits remain a pre-flag-on blocker tracked in PR 3 (#13946).
7. **C4.** `model.c4` updates `egressInjector` technology to `v0.67.0-soleur.1` and the `github -> ghcr` edge to note that the package also holds the `v0.65.0-soleur.1` and `v0.56.0` copies; `model.likec4.json` is regenerated.
