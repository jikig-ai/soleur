---
title: The credential-broker mechanism is measured before it is built
status: adopting
date: 2026-10-30
supersedes: none
issue: 9543
related: [9543, 9601, 4672, 9534, 11635, 11636, 11637, 11638]
related_adrs: [ADR-272, ADR-278, ADR-305, ADR-309]
tags: [egress, sandbox, credentials, security, agent-runtime, approval]
brand_survival_threshold: single-user incident
---

# ADR-311: The credential-broker mechanism is measured before it is built

## Status

Adopting, 2026-10-30. Describes the target state: no credential-bearing surface ships for web-egress-entitled sessions until the mechanism is measured and the approval gate exists in the path that runs those sessions. This ADR ships a measurement and a constraint. It ships no broker. Narrows the route ADR-278 Decision 5 names back to credentialed push (it is now the cc approval wiring #11635 then the push tool #11636, as well as the broker #11637) and records the outcome of the ADR-272 `mask` deferral where it could be measured.

## Context

ADR-278 Decision 5 denies every credential to the sandbox of an entitled session, so those sessions cannot `git push`, call `gh`, or use a connected provider in-sandbox. Issue #9543 asks for a broker that restores that without placing a reusable secret in the sandbox. ADR-272 deferred the SDK's `credentials` `mask` mode to this issue as the in-SDK candidate. Three mechanisms were on the table:

- **A** the SDK `mask` mode: the sandbox sees a sentinel and the host proxy swaps it for the real value on egress to `injectHosts` (HTTPS needs the experimental `network.tlsTerminate`).
- **B** a bespoke endpoint on the forwarder that mediates the credential use.
- **C** the existing approval-gated server-side tool `github_push_branch`.

Two facts on `main` shaped the decision. First, entitled sessions run in the cc dispatcher (forwarder spawn in `server/cc-dispatcher.ts`), while `buildGithubTools` (which registers `github_push_branch`) and the ADR-309 `ExecutionGrants` object are wired only in the legacy runner (`server/agent-runner.ts`), and the legacy runner never has web egress. Option C is therefore a build in the cc path, not a confirmation. Second, ADR-278 measurement 1 showed the sandboxed child's localhost is not the container loopback, and nothing established how a sandboxed caller would authenticate to a bespoke endpoint without holding a reusable secret.

## Decision

1. **No credential-bearing surface ships for entitled sessions before the mechanism is measured in the production topology.** This change adds no tool, no endpoint, no flag, no copy and no legal text. Entitled sessions keep "cannot push", so the Phase-A statement in the toggle copy stays true.
2. **The mechanism is chosen only from measured outcomes.** The spike (`apps/web-platform/test/broker-mechanism-spike.test.ts`, raw record in this feature's `phase-0-measurements.md`, which moves to `specs/archive/` at ship) measured, on one host with the pinned SDK 0.3.284 and a stub gateway:
   - **(c)** `tlsTerminate` is honored when set through `options.sandbox.network` (the sandboxed client saw the sandbox-runtime CA) and not when set through `options.settings`.
   - **(a)** `mask` with `injectHosts` did **not** substitute on the env-proxy carrier in any arm that could be measured (managed-domains flag on and off, plain HTTP; the HTTPS arms without termination are placeholders by design, a CONNECT tunnel cannot be rewritten, and are not evidence): the sandbox saw the sentinel and the destination received the sentinel. The HTTPS arm under `tlsTerminate` is `unmeasurable`: the handshake completed with the runtime CA but the request never reached the destination.
   - **(b)** a request to a virtual host reached its destination over the ordinary egress path (through the real forwarder and a gateway that authenticated the forwarder-injected credential; the virtual host is an allowed hostname, not a broker endpoint), and the sandbox could not read the proxy-hop credential. That the forwarder takes tenant and token from its own environment and requires a matching inbound token is read from `infra/egress-forwarder.mjs`, not observed by a wrong-token arm. Gateway attribution is per connection, not per request: the runtime multiplexes sequential plain-HTTP requests over one forwarder connection.
3. **What is decided and what is left open.** Mechanism A is not usable on the current carrier as measured; whether it substitutes when the runtime handles a request without an upstream proxy chain was not measured, and the HTTPS-under-termination arm is open. The ADR-272 `mask` deferral is therefore resolved for the carrier and arms measured, and left open for the rest. Mechanism B is reachable over plain HTTP, but a push to the forge host is HTTPS, so neither A nor B has been shown for the real use case; and, by inference rather than measurement, a bearer credential held by an in-sandbox caller is usable by every command the agent runs there (ADR-278 records the same-uid residual); the identity signals B could rely on, network position (the per-conversation forwarder, unmeasured as an identity signal) and the approval gate, are not secrets. Mechanism C needs the approval gate and grants in the cc path first.
4. **Approval is part of any credential path.** Any mechanism that injects a credential at the network layer, or mediates its use through an endpoint, is rejected unless every vend is gated by an unconsumed action-bound ADR-309 approval row (repo, ref, commit), because a request from a sandboxed `git` is not a tool call and so, by inference from ADR-305 Decision 1 (`canUseTool` is the only approver of gated tools), never reaches `canUseTool`; no probe here exercises `canUseTool`. A `works` outcome in the spike means the mechanism substitutes; it does not mean the mechanism is acceptable. This needs three additions ADR-309 does not have: a `credential-vend` tool name in `APPROVAL_REQUIRED_TOOLS`, a proposal path that creates the pending row, and a non-tool consumer (ADR-309 defers server-side execution of an approved payload as Option E, and its consume step is single-use with a conversation binding a non-tool consumer may not satisfy). With the `approval-queue` flag off there are no durable rows, so a vend must be denied. Two mechanical guards exist today: the throw in `server/cc-dispatcher.ts` when `CC_MCP_ALLOWLIST` holds an approval-required tool (raised when a session is constructed, not at boot), and the runner census in `apps/web-platform/test/approval/runner-census.test.ts` that fails if the cc runner registers an `APPROVAL_REQUIRED_TOOLS` tool; #11636 and #11637 must not weaken either except as the output of #11635. Network-layer injection fires on any sandbox request to `injectHosts` (for example a push to the forge host), so it bypasses the gated tier by construction unless it is gated.
5. **Vend audit is durable when a vend exists.** `emitWorkspaceActionContext` writes a log line only and has no vend action. The broker follow-up records the approval row plus a new `credential-vend` action line, mirrors every refusal to Sentry, and derives the tenant server-side from the authenticated conversation, never from a value the sandbox controls.
6. **Public claims follow the measurement.** The toggle copy, privacy policy, data-protection disclosure, Article 30 register and DPA item 18 do not change until a broker is live and measured; they may then say only what was measured.

## Limits of the measurement

Measured on a developer workstation, not the production image (its seccomp and AppArmor profiles differ), against a stub gateway, with decoy credentials and a scripted model. No arm may be generalized to production. The re-measure trigger is any change to the pinned SDK version or to the sandbox flags in `buildAgentSandboxConfig`; the suite asserts the exact SDK pin, so a bump fails it and forces a re-measure decision; the re-run itself is not automated. The raw outcomes are in `phase-0-measurements.md`, which moves to `specs/archive/` with the feature; Decision 2 above is the durable summary.

## Open items

- Can an approved ADR-309 row be consumed by a non-tool caller (a broker verifying and consuming the row server-side)? Owned by the broker follow-up.
- Why the HTTPS request does not reach the destination under `tlsTerminate`, and whether trusting the destination's certificate on the host side changes it. Not isolated here.
- Whether `mask` substitutes when the sandbox runtime serves the request without an upstream proxy chain.
- Repeat the measurement under the production run tuple (the docker suite pattern used for ADR-272).

## Alternatives considered

| Alternative | Why not now |
|---|---|
| Build a vending endpoint now (B) | No verified caller-authentication path from inside the sandbox; a secret held in the sandbox contradicts the requirement. |
| Register `github_push_branch` in the cc path now (C) | Needs the approval gate and grants in that path first; adding a gated tool there without them would bypass or invent a second gate. Tracked as follow-ups F1 and F2. |
| Adopt `mask` and rely on the SDK (A) | Did not substitute on the measured carrier (env proxy URL, chained through the forwarder); other carriers are unmeasured. |
| Edit the toggle copy and legal text to say credentials are brokered | Would claim a control that does not exist. |

## C4

No component is added, changed or removed, so no `.c4` file changes. The existing elements and edges (`platform.webapp.egressForwarder`, `platform.infra.egressGw`, and the `claude -> egressForwarder -> egressGw -> publicInternet` edges) already model the carrier the spike used.

## Consequences

- Entitled sessions remain unable to push in-sandbox; the quickest route to a push capability is the cc approval gate (F1) then a cc push tool (F2), which do not depend on the broker (#11635, #11636).
- The broker implementation (#11637, F3) starts from these measurements and from Decision 4; BYOK provider credentials for entitled sessions (#11638, F4) wait for #11637 and #11635.
- The measurement suite stays in the repository as the harness a future SDK bump can re-run.

## Addendum — 2026-11-04 (#12026): the SDK pin moved to 0.3.311

The measurements in Decision 2 were taken on SDK 0.3.284. The pin is now `@anthropic-ai/claude-agent-sdk@0.3.311` (CLI 2.1.311; the embedded Bun is 1.4.4, CVE-2026-111497). `apps/web-platform/test/broker-mechanism-spike.test.ts` was re-run unchanged against the new pin on 2026-11-04 (its declared and installed SDK version assertions now name 0.3.311; its capture model is Haiku 5.5): all rows pass, so the mechanism choice stands. The 0.3.284 record above is not rewritten.

## Addendum — 2026-11-05 (Ref #11636)

This addendum records how #11636 (registering `github_push_branch` in the cc `soleur_platform` server, ADR-309 addendum of the same date) relates to the guards named above. It changes none of the decisions in this record.

- **The `readCcMcpAllowlist` throw was not weakened.** A first draft of #11636 exempted the push FQN from the cc runner's approval-required throw. Review rejected that and the exemption was reverted before merge: the throw is total, every approval-required name including `github_push_branch` still throws, and only its message text now names the gated registrar. `CC_GRANT_WIRED_APPROVAL_TOOLS` survives only as the registrar and census constant.
- **The runner census was not weakened; its expectation changed as the output of #11635.** The census still fails when the cc runner registers an approval-required tool outside the one grant-wired name, and a runtime assertion (`assertCcApprovalSetWired`) now enforces that set on every registrar result. The expectation changed only because ADR-309's #11635 addendum made it a precondition of the first cc registration of an approval-required tool that it "must pass the derived sweep and census, wire the grant-reading builders with the same grants object" (ADR-309, 2026-11-05 addendum for #11635, "Preconditions for the first PR that registers an approval-required tool in cc"): the sweep now allows exactly the registrar's one name and nothing else, and the registered-build tests assert the cc options carry the single `soleur_platform` server.
- **Phase 2 (#3722) must route the push tool through the registrar.** Promotion of the push tool to any other cc surface goes through `resolveCcGithubPushRegistration` (flag, entitlement, persona, repository, installation and default-branch checks), never through the `CC_MCP_ALLOWLIST` environment route, which throws for it by design.
- **Consequence 1 above is now partly realised, still dark.** The cc approval gate (#11635) and the cc push tool (#11636) exist behind the `approval-queue` flag, which this change neither creates nor flips. The statement "Entitled sessions remain unable to push in-sandbox" holds only while the egress forwarder is live; see ADR-309 flip checklist item 12 and addendum item 10. The statement that `buildGithubTools` and the grants are wired only in the legacy runner describes `main` on this record's own date and is left as a historical record.

## Addendum — 2026-11-09 (#12469): server-side read tools for entitled sessions; the broker deferral stands

This addendum records how the entitled-session GitHub read tools relate to this record. It changes none of the decisions above.

- **The broker deferral (#11637) stands.** No credential-bearing surface is added for the sandbox. The read tools run in the dispatch process with the GitHub App installation token and the token never enters the sandbox, so Decisions 1, 4 and 5 are untouched. They cover reads only.
- **The decided set is six names:** `github_list_pull_requests`, `github_read_pr`, `github_read_issue`, `github_read_issue_comments`, `github_list_pr_comments` and `github_read_ci_status`. They register only for entitled, non-support sessions whose connected repository is public (ADR-278 amendment of the same date).
- **Deferred remainder, each with its own tracking issue:** approval-gated write tools (#12467); workflow logs behind verified redaction (#12468); read-tool refinements, namely a page parameter, token invalidate-and-retry and a prefilled new-issue link (#12470); GitHub reads for private repositories (#12471); fail-closed redirect handling in the legacy `githubApiGet` callers and a diffstat on the push approval card (#12472).
- **ADR-309 push-gate residual.** Read-tool ingress can steer commit content that the Owner then approves: injected text in an issue, comment or CI output can shape what the agent commits, and the Owner approves the push by commit sha, not by reading the diff. The read tools do not widen the approval gate, but they add an ingress path that feeds this existing residual. A diffstat on the approval card is tracked in #12472.
- **Scoped amendment to Decision 6 (this release).** Decision 6 reads: "Public claims follow the measurement. The toggle copy, privacy policy, data-protection disclosure, Article 30 register and DPA item 18 do not change until a broker is live and measured; they may then say only what was measured." This release changes the toggle copy and amends Article 30 PA-2, so Decision 6 does not hold unchanged and this amendment narrows it: the freeze continues to apply to every claim about credential brokering, and is lifted only for the disclosure that in-sandbox `gh` is unavailable while the toggle is on and that server-side read tools replace its reads. That disclosure is not a broker claim: it states no credential is vended and none is brokered. It is the narrow exemption, and the privacy policy, data-protection disclosure and DPA item 18 stay frozen. Decision 1 ("No credential-bearing surface ships for entitled sessions before the mechanism is measured") and Decision 4 ("Approval is part of any credential path", covering any mechanism that injects a credential at the network layer or mediates its use through an endpoint) are not engaged by the read tools. The installation token is used inside the dispatch process, no credential is vended to or leaves the server for the sandbox, no endpoint mediates a vend and no broker exists, so there is no credential path for Decision 4's approval requirement to gate. Decision 1's "This change adds no tool" describes that change; for this release it is read as "no credential-bearing surface".

## Addendum — 2026-11-10 (#12514): the SDK pin moved to 0.3.321

The pin is now `@anthropic-ai/claude-agent-sdk@0.3.321` (CLI 2.1.321; embedded Bun 1.4.4). `apps/web-platform/test/broker-mechanism-spike.test.ts` was re-run against the new pin on 2026-11-10 inside a throwaway container with the real-sandbox probes enabled (`SANDBOX_OK`): 19 of 19 rows pass, the version row now naming 0.3.321, so the mechanism choice stands. The 0.3.284 and 0.3.311 records above are not rewritten. Evidence: `knowledge-base/project/specs/archive/20261110-145948-feat-one-shot-12514-claude-code-cli-fable-bump/phase-r-evidence.md`.

## Addendum — 2026-11-10 (#12517): a measured hook; Decision 4 amended on merge of PR #12518

On merge of PR #12518, Decision 4 reads with one measured scope, recorded in [ADR-325](ADR-325-egress-credential-injection-is-a-property-of-the-hop.md). It covers only a network-layer credential path measured against ADR-325's criteria 1 to 9, which today means this mechanism: a per-session CONNECT router, an approval hook that refuses requests off their own tunnel, without TLS or at the body cap, mutual-TLS hook identity, and a closed write policy. Such a path is acceptable when every **write** vend consumes one unconsumed, action-bound ADR-309 approval row for exactly that request, and **reads** vend without a row: REST `GET`/`HEAD`, git upload-pack and the push ref advertisement on a per-workspace repository allowlist, and GraphQL queries, which the hook does not scope to repositories (bounded only by the repositories the token can reach; scoping the token is a #11637 precondition, CTO R38). GraphQL mutations are gated, but their row names no repository: until #11637 resolves the repository server-side and shows it on the card, they are refused (R38). Until that merge, Decision 4 stands as written.

The measurement: a self-run injector (iron-proxy, digest-pinned) behind a per-session CONNECT router, with an approval hook calling `create_approval_request`, `decide_approval`, `consume_approval` and `get_approval_status`, passed all nine criteria with the production run tuple's flags on a GitHub-hosted runner, not on the production image or host (run [42883871262](https://github.com/jikig-ai/soleur/actions/runs/42883871262); [results](../../../project/specs/archive/20261110-211546-feat-agent-runtime-sandbox-eval/injector-spike-results.md)). A write with no approved row was refused and created one pending row; an approved row was consumed exactly once and authorized only the request it was approved for: body, path and verb end to end, the repository for REST and git writes (not for GraphQL mutations, above), and the git ref in the hermetic rows. The run measured Agent SDK 0.3.311 (CLI 2.1.311). The pin move to SDK 0.3.321 (CLI 2.1.321, #12553) fires the results note's re-measure triggers, and that re-measure is a precondition #11637 owns before adoption, so this record does not read as current for the new pins.

What this does not change:

- No credential-bearing surface ships for entitled sessions (Decision 1). Adoption is #11637's, which is blocked by #12585 (production's permission callback denies the SDK's `SandboxNetworkAccess` request) and gated by DPIA trigger t3 (#9853).
- Decision 6 stays frozen as narrowed by the 2026-11-09 addendum: no public or legal wording changes until a measured production control exists.
- Decision 5 (durable vend audit) remains a #11637 requirement; the spike's hook writes markers only. A `consumed` row records that an approval was spent, not that the write was delivered.
- The 2026-11-09 addendum's deferred-remainder bullet names #12467 as the home of approval-gated write tools. On a GO merge that home is #11637 and #12467 closes, with the reopen triggers ADR-325 names (CTO R42).

## Addendum — 2026-11-19 (Ref #11637): open item 1 answered in part; fires on the merge of PR #12967

The first open item asks whether an approved ADR-309 row can be consumed by a non-tool caller. Yes, in part: `server/credential-broker/vend-decision.ts` lists the conversation's live approvals, keeps the one approved row whose tool is `mcp__soleur_platform__credential_vend` and whose action hash, workspace and requester match, and spends it with the atomic `consume_approval`. Only a consumed row allows a vend; a `consumed` row records that an approval was spent, not that a write was delivered. The module is dark: no production module calls it, and the `credential-broker` runtime flag has no Flagsmith feature, so it reads off, as do an unresolvable flag and an env-mirror answer. (ADR-325's note that the injector's adoption also needs #12906 is overtaken by the CTO ruling of 2026-11-19 on #11637: the narrow four-host allow is PR-3's.) The proposal path (the pending row and its card) is deferred to the PR that wires the caller (PR-3 of #11637). Decisions 1 and 6 are unchanged: no credential-bearing surface ships, and no public or legal wording changes. Recorded in [ADR-309](ADR-309-durable-action-bound-approval-requests.md)'s 2026-11-19 addendum.

## Addendum — 2026-12-25 (#14551): the SDK pin moved to 0.3.354

`apps/web-platform/test/broker-mechanism-spike.test.ts` passes on `@anthropic-ai/claude-agent-sdk@0.3.354` (CLI 2.1.354) with the real-sandbox probes enabled and the shim selected by the admin settings file, so the mechanism choice stands. The earlier records are not rewritten.

## Addendum — 2026-12-29 (#14893, phase 1): pointer

The broker refuses some pushes whatever is approved: to the default branch, `main` or `master`, outside `refs/heads/`, a delete, more than one ref, or with a push option. The decision is in ADR-325, "Amendment — 2026-12-29 (#14893, phase 1)". The broker keeps one approval per write, and its flag stays off.
