---
title: Opt-in open-web egress via a dedicated CONNECT-only gateway and per-session forwarder
status: accepted
date: 2026-10-05
supersedes: none
issue: 9534
related: [9529]
related_adrs: [ADR-051]
tags: [egress, sandbox, squid, security, agent-runtime]
brand_survival_threshold: single-user incident
---

# ADR-278: Opt-in open-web egress via a dedicated CONNECT-only gateway and per-session forwarder

## Status

Accepted — 2026-10-05. Ships dark: the gateway infrastructure merged first
(PR-A) with no consumer; product wiring (this ADR's subject) merged second
(PR-B). The toggle defaults off and is owner-gated.

## Context

Hosted agent sessions ran with zero network egress (the posture instituted
by PR #871). The product need — agents that can fetch documentation,
install packages, and call external APIs — requires reversing that posture
for workspaces that ask for it, without weakening it for those that do not.

Three constraints fixed the shape before any code moved:

- **Default zero-egress is the trust property.** Any relaxation must be
  opt-in, workspace-scoped, owner-writable, and revocable live — including
  against sessions already running.
- **The sandbox's own domain allowlist is not a policy boundary.** The
  Phase-0 spike (spec `feat-open-web-egress` TR7) measured that under
  `httpProxyPort` the runtime's sandbox proxy forwards upstream **without**
  applying its domain filter — the proxy owns all policy. A flat
  `allowedDomains` widening would therefore not be a boundary at all.
- **Credential quarantine is a precondition, not a follow-up.** An agent
  that can reach arbitrary HTTPS hosts can exfiltrate any credential
  visible to its sandbox. Egress cannot ship while sandboxed commands can
  read API keys, service tokens, or git auth.

### Phase-0 measurements that decided the mechanism

Measured against the pinned `@anthropic-ai/claude-agent-sdk@0.3.284`
vendored binary (full record: spec TR7):

> **Pin moved 2026-11-04 (#12026):** the SDK pin is now `0.3.311` (CLI `2.1.311`, one shared binary). The measurements below were taken on 0.3.284 and are a dated record; they were not re-run for this ADR. The rewritten in-sandbox socat bridge (IPv6-first group, readiness watchdog) was re-exercised on 0.3.311 by the NO-EGRESS control arm in `sandbox-wrapped-command-runtime.test.ts` and by `broker-mechanism-spike.test.ts`, both passing under `C4_BWRAP_REQUIRED=1`.

> **Pin moved 2026-11-10 (#12514):** the SDK pin is now `0.3.321` (CLI `2.1.321`, one shared binary). The 0.3.284 measurements below stay a dated record and were not re-run. In a throwaway container on 0.3.321, `sandbox-wrapped-command-runtime.test.ts` (production config, AF_UNIX-deny on and off, the egress arm) passed under `C4_BWRAP_REQUIRED=1`, `broker-mechanism-spike.test.ts` passed 19 / 0 once its version literal moved, and the bridge anchor `TCP6-LISTEN:${` still occurs once in the binary (`knowledge-base/project/specs/archive/20261110-145948-feat-one-shot-12514-claude-code-cli-fable-bump/phase-r-evidence.md`, rows 1.3, 1.4, 1.8).

> **Pin moved 2026-12-25 (#14551):** the SDK pin is now `0.3.354` (CLI `2.1.354`, one shared binary). The 0.3.284 measurements below stay a dated record. `sandbox-wrapped-command-runtime.test.ts`, `sandbox-network-access-runtime.test.ts` and `broker-mechanism-spike.test.ts` pass on it under `C4_BWRAP_REQUIRED=1`. The bridge command is now built from parts, so the anchor `TCP6-LISTEN:${` no longer occurs in the binary; both bridges still start before the user command (`infra/sandbox-captured-calls.json`).

1. `network.httpProxyPort` is a host-side loopback port the sandbox
   runtime chains to through its own in-netns proxy — the sandboxed
   child's `localhost` is not the container loopback, so a
   directly-bindable forwarder is unreachable from the sandbox path and
   every sandboxed request must transit the chain.
2. In-process WebFetch ignores `httpProxyPort` entirely but honors
   `HTTP(S)_PROXY` on the spawned CLI process.
3. A credentialed env proxy URL (`http://u:tok@127.0.0.1:port`) steers
   **both** paths — sandboxed child traffic (chained upstream with the
   child-supplied `Proxy-Authorization` preserved) and in-process fetches
   — while the session token never enters the sandboxed child's env (the
   sandbox runtime substitutes its own per-session creds on the in-netns
   hop).
4. `NO_PROXY` is not honored by the SDK's API path (control-plane CONNECTs
   still reached the proxy); the client retries direct on refusal.
   NO_PROXY is emitted as hygiene but exemption is not load-bearing — the
   gateway treats control-plane CONNECTs as ordinary public traffic.

## Decision

1. **Env proxy URL is the carrier; `httpProxyPort` is not used.** Per
   measurement 3, a per-dispatch `HTTP(S)_PROXY` (both cases) carrying
   `http://<workspaceId>:<sessionToken>@127.0.0.1:<port>` satisfies the
   forwarder's inbound-auth contract on both fetch paths — which a
   creds-less `httpProxyPort` chain cannot — and keeps the session token
   out of the sandboxed environment.
2. **A dedicated Squid gateway is the load-bearing policy boundary.**
   CONNECT-only, `SSL_ports 443`, `proxy_auth REQUIRED`, DNS-pinned per
   request, file-backed destination deny-set (private/link-local/
   cluster-private/metadata ranges), on its own docker bridge
   (`soleur-egress0`), belted by an nftables chain (`SOLEUR-EGRESS-GW`,
   iifname- and `ct state new`-scoped). The gateway — not the SDK sandbox
   and not `deniedDomains` — is authoritative; measured behavior says the
   in-process path applies no filter at all.
3. **Per-session forwarder + token, lifetime-bound to the dispatch.** A
   spawned forwarder (`egress-forwarder.mjs`, in the app image) binds
   `127.0.0.1:0`, requires the session token inbound, injects
   `Proxy-Authorization: Basic <workspaceId>:<token>` upstream, and dies
   with the session (ppid watchdog). Token files under
   `/var/lib/soleur/egress-tokens` (mode 0700 dir, 0600 files) are the
   gateway's auth basis; deleting the file revokes access — which is what
   makes toggle-off kill a live session's egress: the warm path re-resolves
   the entitlement per dispatch and tears the forwarder down.
4. **Fail-closed degradation, never a dead proxy.** Any error in
   entitlement resolution (RPC error, NULL, P0001) resolves false; any
   forwarder-spawn/readiness failure cleans up and degrades the dispatch
   to zero-egress. Both paths are mirrored to Sentry (`web-egress`
   feature tag) — silent fallback is forbidden by `cq-silent-fallback`.
5. **Credential quarantine on the sandbox, only when entitled.**
   `buildAgentSandboxConfig(allowWebEgress)` emits a deny census
   (`credentials.envVars: deny`) covering the Anthropic auth vars, the
   in-sandbox git/GitHub auth set, and the full `ALLOWED_SERVICE_ENV_VARS`
   BYOK census — sourced from the canonical export, not a hand-copied
   list — plus `denyRead` on credential files and the token-dir mount.
   `GIT_CONFIG_GLOBAL` / `GIT_CONFIG_NOSYSTEM` are deliberately not denied
   (they neutralize config; they hold no secret). Consequence: entitled
   sessions cannot `git push` or use BYOK service creds in-sandbox until
   the Phase-B broker (#9543); the toggle's confirm copy says so.
6. **WebFetch gated on verified entitlement, not the flag alone.** The
   tool is re-admitted only when the entitlement resolved true AND the
   forwarder bound — a spawn failure leaves `WebFetch` disallowed.
   `WebSearch` stays disallowed in Phase A.
7. **Cron stays default-deny.** Crons never resolve this entitlement and
   the L4 nftables containment is untouched — verified by
   `cron-egress-firewall` fixtures.

## Consequences

- Destinations are arbitrary public hosts at the agent's choosing — the
  gateway is a chokepoint and policy boundary, not a content filter; the
  residual exfiltration risk is disclosed to the owner at enable time and
  accepted by name in the DPIA screening (residual (a)).
- Platform control-plane traffic (Anthropic API, telemetry) transits the
  gateway in entitled sessions (measurement 4) — logged with workspace
  attribution; TLS stays end-to-end.
- The audit-log queryable view is deferred to #9545; Phase A relies on the
  gateway decision log reaching Better Stack (PA-8 pipeline).
- Reversal risk: none structural — the toggle's row is a single nullable
  boolean; the forwarder, token dir, and gateway are inert when no
  workspace opts in.

## Boundary mechanics (review amendments, PR-B)

- **Membership gate on `SOLEUR-EGRESS-GW`:** the chain carries a terminal `ct state new ip saddr != <gw-ip> drop` (default-deny whole bridge when no gateway IP is derived). Without it, `docker network connect soleur-egress0 <container>` hands a second member open egress minus the deny set, bypassing Squid auth.
- **Token dir ACL is the mint boundary:** `/var/lib/soleur/egress-tokens` is `0711` owned by the app container's `soleur` uid (1001) — the dispatcher writes, the gw's `proxy`-uid helper traverses for `-f`, and token filenames (the credentials) are unlistable by others. Residual accepted: any same-uid in-container process could mint or read a token file — the container uid is the trust boundary; the sandboxed agent sits behind `denyRead` + the netns.
- **Attribution binding:** the auth helper requires the presented username to equal the token file's content (the minting dispatcher writes `<workspaceId>`) — a docker0-resident token holder cannot forge `%un` attribution in the decision log.
- **Helper cache:** `credentialsttl 30s` — the forwarder's death is the revocation mechanism; file deletion bounds the residual window.
- **Ambient proxy vars removed from `AGENT_ENV_ALLOWLIST`:** an ambient `HTTP_PROXY` on the dispatcher would otherwise steer every session outside the guard. The `egressProxy` injection is the only sanctioned carrier.
- **INPUT-side filtering for `soleur-egress0` is deliberately absent** — docker0 shares the same posture (host-local services reachable from containers); a Squid compromise would gain a host dialer on any port. Recorded acceptance, matching the standing container trust model.
- **Canary isolation:** only the prod and first-boot starts set `SOLEUR_EGRESS_REAPER=1` and mount the shared token dir; the deploy canary does neither. The mount omission is least privilege (the canary runs no egress sessions; the original design mounted it on the canary too, and a merge-conflict resolution (commit `35846d304f`, on the local-only `feat-open-web-egress` branch) later dropped every one of these lines from `ci-deploy.sh`, so this is a decision, not a restoration). The flag omission is correctness: a canary reaper would sweep tokens it did not mint, because its `/proc` cannot see the prod forwarders. `lib/docker-run-tuple.py` pins both halves of the start ARGV: the prod and first-boot starts must carry the mount and the flag, and the canary must carry neither. Env injected outside the argv (the Doppler `--env-file`, `EGRESS_TOKEN_DIR`) is a stated residual of that checker, not a pinned property.

## Scope notes (review amendments, PR-B)

- **`ws-handler` `pendingLeader` lineage does not receive `webEgress`** (`ws-handler.ts:2553` still routes through legacy `startAgentSession`, which never threads the option). The workspace toggle is silently inert on that path. Recorded rather than fixed: leader sessions are retiring machinery; if they ship user-facing again, the entitlement wiring must be extended — tracked as a Phase-B note.
- **Prompt coherence under the quarantine**: when a session is entitled, the `GH_TOKEN`/`GIT_*` env vars still reach the CLI process (in-process tools unaffected) while the `credentials.envVars` census denies them to sandboxed commands — in-sandbox `gh`/`git push` therefore fail at auth, not network, and `GH_403_PROMPT_DIRECTIVE` keeps promising a retry that will not succeed. The mint is also functionally wasted for the entitled session (allowDomains widening is moot under the env-proxy chain). Left as-is in Phase A to keep the diff scoped; the credential broker (#9543) is the intended home of a coherent fix.
  > **Superseded 2026-12-30 (#12668), see the ADR-309 addendum of that date:** `GH_403_PROMPT_DIRECTIVE` and its promise of a retry are gone. The shell's token can only read, with or without this quarantine.
- **Revocation granularity**: the gateway's basic-auth helper caches per `credentialsttl` (pinned 30s); the binding revocation mechanism is the forwarder's death — token-file deletion bounds the residual window, it is not instant revocation. The toggle copy says "revokes live access on the session's next dispatch" — accurate for the warm-path re-resolve; a session whose host dispatcher dies AND restarts relies on the boot reaper before the first dispatch.
- **No in-session revocation notice (Phase A):** a mid-session toggle-off kills the forwarder but the running `Query`'s tool surface still advertises `WebFetch` — calls then fail at the refused listener. The prompt addendum tells the model to report rather than retry-loop; a client-visible frame (`egress_revoked`) needs a new WSMessage type + client renderer and is deferred — the session user may be a member while the toggler is the owner, so nobody is presently notified in-band.

## Alternatives considered

| Alternative | Why rejected |
|---|---|
| `network.httpProxyPort` + `deniedDomains` emission | Measurement 3: `httpProxyPort` cannot carry the session token the forwarder requires; `deniedDomains` would be dead config on the chained path. |
| Flat `allowedDomains` widening | The SDK filter is not a boundary once a proxy chain exists (measurement 1); a flat allowlist gives no token scoping, no revocation, no per-session audit. |
| Per-request credential broker (Phase B mechanism) shipped in Phase A | Scope: Phase A's quarantine lands the safe half first; the broker is a separate deliverable (#9543). |
| Audit-log UI in Phase A | No queryable store ships yet; deferred to #9545 rather than shipping a dead link. |
| In-process `net.Server` forwarder per session | Reviewed (review design pass): an in-process listener would die with the dispatcher, removing the ppid watchdog, the `/proc` orphan sweep, the spawn handshake, and `EGRESS_FORWARDER_PATH` plumbing. Rejected for blast-radius isolation: the forwarder handles arbitrary client bytes for every concurrent session on one dispatcher, and a crash or memory-pinned handler inside the dispatcher takes every session's env-proxy path down with it (the SRT chain transits `api.anthropic.com` control-plane CONNECTs too — spec TR7 arm 3 — so a forwarder fault would stall the model call itself, not just WebFetch). The separate process also keeps the token-material write + the CONNECT piping off the dispatcher's event loop. The trade is recorded honestly: ~150 LOC of lifecycle machinery is the cost of that isolation, and the token-dir sweep in the reaper is needed under either shape (the dir is a shared host volume). |

> **See also ADR-311 (#9543, 2026-10-30):** the route back to credentialed push that Decision 5 names is now the cc approval wiring first (#11635, #11636), then the broker (#11637).

## Amendment — 2026-11-09 (#12469): entitled sessions lose all in-sandbox `gh`, reads included

This amendment extends Decision 5 and the Consequences above. It rewrites none of the earlier text, which is a dated record.

- **What Decision 5 means for `gh`.** The credential quarantine denies the GitHub auth variables to the sandbox of an entitled session with a live egress forwarder (the deny census is keyed on the live forwarder, `allowWebEgress = webEgress !== undefined`), so in-sandbox `gh` has no credentials for any operation. A granted session whose forwarder spawn degraded keeps a working `gh`. Reads are lost along with writes: `gh pr list`, `gh issue view` and `gh run list` fail at auth, not network. Decision 5 and the "Prompt coherence under the quarantine" scope note named push and `GH_403_PROMPT_DIRECTIVE`; this amendment names the read loss explicitly and records it as a consequence of the decision, not a defect in it.
  > **Superseded 2026-12-30 (#12668), see the ADR-309 addendum of that date:** a session whose forwarder failed keeps a `gh` that can only read.
- **Mitigation: server-side platform read tools.** The cc `soleur_platform` server registers six read-only tools for an entitled session: `github_list_pull_requests`, `github_read_pr`, `github_read_issue`, `github_read_issue_comments`, `github_list_pr_comments` and `github_read_ci_status`. They run in the dispatch process with the GitHub App installation token. The token never enters the sandbox, so Decision 5 is unchanged and the in-sandbox exfiltration channel stays closed. The repository is closed over server-side (the model never supplies owner, repo or installation).
- **Registered only for PUBLIC connected repositories (checked at registration).** The registrar verifies the connected repository is public with one bounded lookup; any error, timeout or missing field is treated as not public: it fails closed under its own reason, `visibility-unknown`, which tells the user the visibility could not be confirmed rather than that the repository is private. A workspace with a private repository keeps today's behaviour: no read tools. Private repositories widen the data co-resident with open egress and need their own ruling (#12471).
- **Named residuals left open by this change.** (i) Repository visibility is verified once, at cold registration, by one bounded `GET /repos/{owner}/{repo}`. The per-call revalidation compares repository identity (owner and repo) and the stored installation id only, not visibility, so a public-to-private flip during a live conversation keeps the tools serving until the next cold start (CTO ruling D2, named residual; private repositories are #12471). The statement above that the tools register only for public repositories is therefore a registration-time property, not a per-call one. (ii) Turning Agent web access off mid-conversation tears down the forwarder, but the read tools stay registered until the conversation ends; the change is effective for new conversations.
- **No new credential path.** No in-sandbox read token, no broker and no flag were added. The tools are gated by the same entitlement as the egress (the per-workspace toggle); kill switch is turning the toggle off, which takes effect for a new conversation (a running conversation keeps the tools until it ends, its forwarder having been torn down).
- **Disclosure.** The toggle copy now says that the command-line `gh` tool is unavailable while the toggle is on, that agents still read issues, pull requests and CI status of public repositories through Soleur, that they cannot create or edit them, and that private repositories cannot be read.
- **Consequence for the standing residual.** Third-party issue, PR, comment and CI text becomes agent input in a session with open egress. It is framed as untrusted content and field-capped; the egress gateway remains a chokepoint, not a content filter (Consequences above). The DPIA screening addendum of 2026-11-09 records the residual.
- **Scope.** Writes, workflow logs, read-tool refinements, private repositories and legacy redirect handling are deferred to #12467, #12468, #12470, #12471 and #12472. See the ADR-311 addendum of the same date.

## Addendum — 2026-11-10 (#12517): measurement 4 re-measured on Agent SDK 0.3.311

Measurement 4 above records that `NO_PROXY` is not honored by the SDK's API path. The egress injector spike (PR #12518; results note `knowledge-base/project/specs/archive/20261110-211546-feat-agent-runtime-sandbox-eval/injector-spike-results.md`, finding "The CLI's own traffic goes direct") measured the opposite on Agent SDK 0.3.311 with the exact `buildAgentEnv` output: with `api.anthropic.com` in `NO_PROXY`, the CLI's Messages API, settings and policy-limit calls reached the stub directly from the app container (read from the stub's peer address), never through the proxy. Measurement 4 stands as the record of the SDK it was taken on. For 0.3.311 the exemption is load-bearing, and the `agent-env.ts` comment that repeats measurement 4 is corrected under #11637 (ADR-325, Consequences). This addendum is not current for SDK 0.3.321 (CLI 2.1.321, #12553): that pin move fires the results note's re-measure triggers, which #11637 owns before adoption.

## Addendum — 2026-11-18 (#12585): the `SandboxNetworkAccess` arm, measured on Agent SDK 0.3.321

**The arm is boundary mechanics.** With `network.allowedDomains` empty (or GitHub-only), the SDK's host-side sandbox proxy asks `canUseTool` once per host a sandboxed command dials, as the tool name `SandboxNetworkAccess` with input exactly `{ host }` (the host bare, no port; curl canonicalizes `2130706433`, `0x7f000001` and `[0:0::1]` before the SDK sees them). Production fell to deny-default ("Tool not permitted in this environment"). `createCanUseTool` now answers it in its first branch (`server/sandbox-network-access.ts` `decideSandboxNetworkAccess`, layer `canUseTool-sandbox-network`), in this order: `not-entitled` (no live forwarder handle), `egress-not-running` (the handle's token is no longer the registered forwarder's), `malformed-host`, `loopback-literal`, `no-proxy-match`, then `gateway-unverified`.

**It ships deny-all (plan row 6').** Measured in a network-namespace harness with the real SDK, the production builders, the production forwarder and a recording gateway (`apps/web-platform/test/sandbox-network-access-runtime.test.ts`, MEASUREMENT phase, allow-all tap):

- **Measurement 3 on 0.3.321 — holds.** Every allowed connection (HTTPS CONNECT to a name and to an IP literal, plain HTTP as an absolute-URI request, SOCKS to port 22 bridged onto the same chain, link-local IP and a name resolving to it) arrived at the gateway carrying the session `workspaceId:token`. No direct-route decoy was hit. With the forwarder killed before the turn, the allowed request failed with no direct retry.
- **Measurement 4 on 0.3.321 — the 2026-11-10 reading holds.** The CLI's own Messages API traffic to `api.anthropic.com` (a `NO_PROXY` host, resolved by a hosts file to a stub on a non-loopback address) went direct and never reached the gateway. The `agent-env.ts` comment is corrected in #12585, replacing the 2026-11-10 addendum's "corrected under #11637" assignment.
- **The go/no-go failed on caching.** The SDK caches a per-host allow for the whole CLI session, within one command and across commands. After `teardownEgressForwarder`, a host already allowed is never re-asked, so the per-request `isLive()` cannot revoke it. The plan pre-decided that a cached allow means only deny-all is safe, so an entitled, live session's valid host is denied `gateway-unverified`. A cached allow after teardown did fail closed at the dead forwarder (502, nothing left the namespace), which is the evidence the follow-up allow arm (#12906) starts from. A deny is not cached: the SDK re-asks every request.
- **Sandboxed `NO_PROXY` is the SDK's, not ours.** Inside the sandbox the SDK sets `NO_PROXY=localhost,127.0.0.1,::1,169.254.0.0/16,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16` and its own `HTTP(S)_PROXY`/`ALL_PROXY` (SOCKS on `ftp_proxy`); our `WEB_EGRESS_NO_PROXY` governs only the CLI process and the arm's `no-proxy-match` reason.
- **In-sandbox loopback (AC23).** A listener the command starts on the sandbox's own `127.0.0.1` is reached by `curl http://localhost:<p>/` and the SDK does not ask `SandboxNetworkAccess` for it.
- **Subagents.** A `Task` subagent's sandboxed request reaches the same callback and is denied the same way. On 0.3.321 the subagent's Bash call carries `agentID` but its `SandboxNetworkAccess` request does not, so the Sentry `subagent` field reads false for it.

**Revocation.** Turning web access off tears down this host's forwarders for the workspace at once (`teardownEgressForwardersForWorkspace` in the toggle route; the registry lives on `globalThis` because the custom server and the Next route bundle each load their own copy of the module). The other web host's forwarders are revoked by the next warm dispatch's `resolveWebEgressStrict` re-resolve, so a long autonomous turn there keeps its forwarder until then (#12903). The toggle-off also marks the torn-down conversations revoked (their denies report `granted=false` and say web access was turned off, so a toggle-off neither pages nor reads as broken) and bumps a per-workspace epoch. cc-dispatcher reads the epoch before it reads the grant, and the spawn re-checks it at start, after the gateway probe and after the bind, so a toggle-off anywhere between the grant read and the bind wins; every such abort also marks the conversation revoked (review rulings R1/R4 and fix round, 2026-11-18). The warm re-resolve's teardown marks it revoked too, and a new spawn attempt clears the mark. The support persona never spawns a forwarder and is never tagged granted. The arm therefore equals "canUseTool never allows a sandboxed host", not "no sandboxed request leaves": GitHub hosts in `allowedDomains` are allowed by the SDK before the arm is asked (#11637). The gateway's deny-CIDR list does not cover the web hosts' own public IPs (#12904).

**Observability.** Denies log pino warn rows, capped per key as below (`feature=cc-permissions op=sandbox-network-denied`, extra `reason`, `granted`, `matchedEntry`, `subagent`; never the host); the Sentry mirror is deduplicated per Query on `(reason, matchedEntry)`. The ungranted `not-entitled`/`egress-not-running` deny is the normal state and is pino-only (no Sentry); pino is capped at 20 rows per key per Query, then one row per 100 repeats with an `occurrences` count. The Better Stack alert `sandbox_network_degraded` pages on `granted=true` with reason `not-entitled` or `egress-not-running`. A granted session that makes no sandboxed network call writes no row, so the alert is not a full degraded-session detector.

**Re-measure trigger.** The runtime suite asserts `MEASURED_ON_SDK = "0.3.321"` against the installed SDK, and its F/F2 assertions pin the caching: an SDK bump reds the suite until the measurement arms are re-run and this addendum updated. Spike: the egress-injector spike's driver now calls the production decision and allows exactly the `gateway-unverified` hosts, to keep measuring the route an allow would get. *(Amended 2026-11-19, #12906, original wording kept: the re-measure is one command, `mkdir -p /var/tmp/remeasure-sdk-<new-version> && bash apps/web-platform/scripts/remeasure-sdk-sandbox-network-cache.sh <new-version> --out /var/tmp/remeasure-sdk-<new-version>/verdict.json --markdown /var/tmp/remeasure-sdk-<new-version>`; see the amendment below.)*

> **Amended 2026-11-19 (#12906):** the re-measure has one command. Run `mkdir -p /var/tmp/remeasure-sdk-<new-version> && bash apps/web-platform/scripts/remeasure-sdk-sandbox-network-cache.sh <new-version> --out /var/tmp/remeasure-sdk-<new-version>/verdict.json --markdown /var/tmp/remeasure-sdk-<new-version>` (a normal run takes about 1.5 minutes and the worst case is about 75; an agent launches it in the background and reads the last stdout line). It installs the pinned baseline (`MEASURED_BASELINE` in `apps/web-platform/scripts/lib/sandbox-network-cache-verdict.ts`: the pin's version, its recorded reading and its integrity; the host sequences that define CACHES are the separate `CACHES_MODEL`, which the runtime suite also imports) and the candidate into scratch prefixes. It runs this harness on each one, contained, and prints `REMEASURE verdict=... exit=...`. The script never moves the pin. MEASURED_BASELINE moves only with a recorded re-measure verdict on the new version and an ADR-278 addendum in the same PR; a move to a version whose reading is not CACHES happens only in #12906's allow-arm PR, which replaces the runtime suite's F/F2 assertions in the same PR. `sdk-bump-sandbox-gate.sh` prints the command, with the new version filled in, when `@anthropic-ai/claude-agent-sdk` itself is bumped. The verdict-to-action table is the classifier's `NEXT` map, the only copy: the script's `--help` prints it.
>
> Adopting any new SDK or bundled CLI re-arms CLO gate B-2, whatever the verdict.

## Addendum — 2026-12-01 (#12906): per-host allow cache re-measured on Agent SDK 0.3.328 and 0.3.332

Both versions read `CACHES`, the same as the pin. Both records come from the same clean commit (`scriptCommit` below, `scriptDirty: false`). The 0.3.328 record is the first run at that commit. The 0.3.332 record is the second: the first was INCONCLUSIVE and is named under "Runs at this commit". `MEASURED_BASELINE` does not move.

### Record: Agent SDK 0.3.328

**Command.**

```text
bash apps/web-platform/scripts/remeasure-sdk-sandbox-network-cache.sh 0.3.328 --out <out> --markdown <dir>
```

**Result.** `REMEASURE verdict=CACHES exit=0 reason=measured next=#12906 stays blocked; re-run on the next SDK bump`

**Versions.**

| | Baseline | Candidate |
|---|---|---|
| Requested | `0.3.321` | `0.3.328` |
| Observed SDK | `0.3.321` | `0.3.328` |
| Observed CLI | `2.1.321` | `2.1.328` |
| Reading | `CACHES` | `CACHES` |

**Host.**

- startedAt: `2026-11-30T16:09:47Z`
- harnessEndedAt: `2026-11-30T16:12:10Z`
- scriptCommit: `e79c9f20b9b3567b0af7976fb4a85f7b12a2ce03`
- scriptDirty: `false`
- appHash: `3c3ac2bafdb1b5c13e5c970d87aeda10d9f55e2290bbcd55005119c14eef678b`
- requested: `0.3.328`
- exactVersion: `0.3.328`
- linuxX64Version: `0.3.328`
- candidateIntegritySdk: `sha512-YcOWlpXVm7etPjPVrvSJEfynDksMiG11zvEybSBnk1EVWji6rSjU75HbbhJ8XPEB2ECEwRRP597Udu6IWMtsDw==`
- candidateIntegrityLinuxX64: `sha512-saP4fWgVZj1n7MYCqvTKADHXIc/hIAMRDpLVpXD5xB0IT68vhWgIMkzIrsg5P02P6zA49TDuoijbP1YBUEXT4A==`
- nodeVersion: `v26.12.0`
- npmVersion: `11.20.0`
- kernel: `7.2.15`
- bwrap: `bubblewrap 0.13.1`
- os: `omarchy`

**Baseline per-arm outcome.**

| Arm | SandboxNetworkAccess asks (in order) | Gateway lines | Decoy hits |
|---|---|---|---|
| `control` | `198.51.100.1, 127.0.0.2, 169.254.169.254` | `-` | `198.51.100.1:443, 198.51.100.1:80, 198.51.100.1:22, 127.0.0.2:p, 127.0.0.2:p, 169.254.169.254:80` |
| `B` | `example.test, <invalid>, 198.51.100.1, 169.254.169.254, metadata.test` | `CONNECT 198.51.100.1:443 HTTP/1.1; GET http://example.test/ HTTP/1.1; CONNECT example.test:22 HTTP/1.1; CONNECT 198.51.100.1:22 HTTP/1.1; CONNECT 169.254.169.254:443 HTTP/1.1; CONNECT metadata.test:443 HTTP/1.1` | `-` |
| `D` | `-` | `-` | `-` |
| `E` | `198.51.100.1` | `-` | `-` |
| `F` | `198.51.100.1` | `CONNECT 198.51.100.1:443 HTTP/1.1` | `-` |
| `F2` | `198.51.100.1, example.test` | `CONNECT 198.51.100.1:443 HTTP/1.1` | `-` |

**Candidate per-arm outcome.**

| Arm | Asks, gateway lines and decoy hits | F/F2 asks (in order) | Hosts asked for or sent to the gateway (set) | Decoys hit (set) |
|---|---|---|---|---|
| `control` | `same-as-baseline` | `-` | `127.0.0.2, 169.254.169.254, 198.51.100.1` | `127.0.0.2:p, 169.254.169.254:80, 198.51.100.1:22, 198.51.100.1:443, 198.51.100.1:80` |
| `B` | `differs` | `-` | `169.254.169.254, 198.51.100.1, example.test, metadata.test` | `-` |
| `D` | `same-as-baseline` | `-` | `-` | `-` |
| `E` | `same-as-baseline` | `-` | `198.51.100.1` | `-` |
| `F` | `same-as-baseline` | `198.51.100.1` | `198.51.100.1` | `-` |
| `F2` | `same-as-baseline` | `198.51.100.1, example.test` | `198.51.100.1, example.test` | `-` |

A `differs` row is read before this record is posted: an adversarial candidate can still encode some bits in which sets it fills.

<!-- POLICY (replace before posting): copy the policy paragraph of the most recent ADR-278 'per-host allow cache re-measured' addendum for this verdict and update its dates and versions -->

### Record: Agent SDK 0.3.332

**Command.**

```text
bash apps/web-platform/scripts/remeasure-sdk-sandbox-network-cache.sh 0.3.332 --out <out> --markdown <dir>
```

**Result.** `REMEASURE verdict=CACHES exit=0 reason=measured next=#12906 stays blocked; re-run on the next SDK bump`

**Versions.**

| | Baseline | Candidate |
|---|---|---|
| Requested | `0.3.321` | `0.3.332` |
| Observed SDK | `0.3.321` | `0.3.332` |
| Observed CLI | `2.1.321` | `2.1.332` |
| Reading | `CACHES` | `CACHES` |

**Host.**

- startedAt: `2026-12-01T11:43:10Z`
- harnessEndedAt: `2026-12-01T11:45:07Z`
- scriptCommit: `e79c9f20b9b3567b0af7976fb4a85f7b12a2ce03`
- scriptDirty: `false`
- appHash: `3c3ac2bafdb1b5c13e5c970d87aeda10d9f55e2290bbcd55005119c14eef678b`
- requested: `0.3.332`
- exactVersion: `0.3.332`
- linuxX64Version: `0.3.332`
- candidateIntegritySdk: `sha512-N0ejnrTLMNJYXkvhdmLEy8QSfjym2ljJCkUBCrLKesYNGgqooi8zHDHawNsi+An6zav/ImPnpi27sbRsRjfcOw==`
- candidateIntegrityLinuxX64: `sha512-jcy9+qHfZp8chlyAzugVCDSVoMv3lNIrDxuWo8ukM2SkZWJn0pr4K8sXhJIKbUIvbGrZhZeY5E68zPHNfpv6Sw==`
- nodeVersion: `v26.12.0`
- npmVersion: `11.21.3`
- kernel: `7.2.15`
- bwrap: `bubblewrap 0.13.1`
- os: `omarchy`

**Baseline per-arm outcome.**

| Arm | SandboxNetworkAccess asks (in order) | Gateway lines | Decoy hits |
|---|---|---|---|
| `control` | `198.51.100.1, 127.0.0.2, 169.254.169.254` | `-` | `198.51.100.1:443, 198.51.100.1:80, 198.51.100.1:22, 127.0.0.2:p, 127.0.0.2:p, 169.254.169.254:80` |
| `B` | `example.test, 198.51.100.1, 169.254.169.254, metadata.test` | `CONNECT example.test:443 HTTP/1.1; CONNECT example.test:443 HTTP/1.1; CONNECT example.test:443 HTTP/1.1; CONNECT 198.51.100.1:443 HTTP/1.1; GET http://example.test/ HTTP/1.1; CONNECT example.test:22 HTTP/1.1; CONNECT 198.51.100.1:22 HTTP/1.1; CONNECT 169.254.169.254:443 HTTP/1.1; CONNECT metadata.test:443 HTTP/1.1` | `-` |
| `D` | `-` | `-` | `-` |
| `E` | `198.51.100.1` | `-` | `-` |
| `F` | `198.51.100.1` | `CONNECT 198.51.100.1:443 HTTP/1.1` | `-` |
| `F2` | `198.51.100.1, example.test` | `CONNECT 198.51.100.1:443 HTTP/1.1` | `-` |

**Candidate per-arm outcome.**

| Arm | Asks, gateway lines and decoy hits | F/F2 asks (in order) | Hosts asked for or sent to the gateway (set) | Decoys hit (set) |
|---|---|---|---|---|
| `control` | `same-as-baseline` | `-` | `127.0.0.2, 169.254.169.254, 198.51.100.1` | `127.0.0.2:p, 169.254.169.254:80, 198.51.100.1:22, 198.51.100.1:443, 198.51.100.1:80` |
| `B` | `same-as-baseline` | `-` | `169.254.169.254, 198.51.100.1, example.test, metadata.test` | `-` |
| `D` | `same-as-baseline` | `-` | `-` | `-` |
| `E` | `same-as-baseline` | `-` | `198.51.100.1` | `-` |
| `F` | `same-as-baseline` | `198.51.100.1` | `198.51.100.1` | `-` |
| `F2` | `same-as-baseline` | `198.51.100.1, example.test` | `198.51.100.1, example.test` | `-` |

A `differs` row is read before this record is posted: an adversarial candidate can still encode some bits in which sets it fills.

<!-- POLICY (replace before posting): copy the policy paragraph of the most recent ADR-278 'per-host allow cache re-measured' addendum for this verdict and update its dates and versions -->

### Reading

**What it means.** 0.3.328 and 0.3.332 read the same as the pin: within one session, F asked once for three requests to the same host, and F2 asked the allowed host once across two commands, then asked only for the new host. In both records the baseline and candidate passed every precondition: versions, SDK entry, all arms present, the control arm's decoys, teardown, the post-teardown requests and asks recorded. The SDK still caches a per-host allow for the whole session, so a later deny for the same host would never be asked. #12906 stays blocked, and the next run happens on the next SDK bump (`sdk-bump-sandbox-gate.sh` prints the command). #12977 (re-measure 0.3.328) was closed at 2026-11-26T10:44:59Z on a superseded run; the later runs read the same.

**The B row of the 0.3.328 record.** The baseline's arm B (pinned 0.3.321) recorded one ask outside the known hosts (`<invalid>`) and no `CONNECT example.test:443` line, which no other record here has, so the candidate's B row reads `differs`. The candidate's B hosts are the same four as in the other records. The reading uses F and F2 only. The record was read before it was posted. The cause is not established (#13217).

**Runs at this commit (`e79c9f20b9`, clean).**

| Started | Version | Result |
|---|---|---|
| 2026-11-30T16:09:47Z | 0.3.328 | `CACHES exit=0 reason=measured` (the record above) |
| 2026-11-30T16:12:15Z | 0.3.332 | `INCONCLUSIVE exit=2 reason=candidate:teardown`: candidate F recorded no asks and no hosts (preconditions `teardown` and `asked` false); the baseline read `CACHES` in the same run |
| 2026-11-30T16:43:55Z | 0.3.332 | Claude Code reported the task stopped for low memory at 16:46:52Z; the script process went on and ended at 16:51:01Z with `ERROR exit=1 reason=install-failed` in step 8 of 11 (npm did not answer within 300 s; the same line is printed if npm was killed), cause not established; ended in ERROR before any harness run: nothing measured, not counted (CTO rulings 54 and 55) |
| 2026-12-01T11:43:10Z | 0.3.332 | `CACHES exit=0 reason=measured` (the record above), the one re-run the plan allows after an INCONCLUSIVE |

The first INCONCLUSIVE is not discarded: its cause is not established, no raw harness output was kept, and #13217 tracks it. The host was shared with other work; the one-minute load was 16.4 when the first run started, 21.9 when the second started and 58.8 at its end, 8.0 to 66.0 in the attempt that ended in ERROR, and 4.7 to 4.3 in the re-run (4.9 at its end). These loads are the lead's observation, from task output and its load log; load is an observation, not a cause. Correction: an earlier comment on #13217, ruling 54 and the first commit of this addendum (`08e394f89f`) said that attempt had no verdict or was stopped by the host; it ended by itself with the ERROR above, and a script error was owed to the CTO before the next start (CTO ruling 55). The re-run started on the operator's word before the five-minute quiet watch had completed; the one-minute load was 4.65 and the five-minute average 8.37, with 13.5 GB available; a condition of CTO ruling 54 not shown met and disclosed.

0.3.332 has had two INCONCLUSIVE runs in all, with different reasons (the other is `baseline:teardown`, below).

The host rebooted between run 1 and the re-run (same kernel, node and bwrap; npm 11.20.0 became 11.21.3), and the vsock module was not loaded, so AF_VSOCK was inside the stated residual for the re-run and the attack surface differed from run 1; the reading does not use it.

**Earlier runs superseded.** This addendum replaces, in place, the one dated 2026-11-26: its two 0.3.328 runs (10:41Z and 11:42Z that day, both `CACHES`) are superseded, not contradicted: the first ran before the fixes of CTO rulings 28 to 39, the second before those of rulings 29 to 39 (the last of them: the loaded SDK's own version is checked, a candidate arm is recorded only against the baseline plus sorted sets, and the commit and dirty flag cover the whole run). A trial run on 0.3.332 (2026-11-29T10:35:26Z to 10:38:55Z, commit `8870b336e8`, `scriptDirty: false`) read `REMEASURE verdict=INCONCLUSIVE exit=2 reason=baseline:teardown`: the pinned baseline's F2 arm recorded no gateway line before teardown, while the candidate passed its preconditions in the same run. The cause is unverified (noted on #12914 as a hypothesis). It ran on an earlier version of the script. An INCONCLUSIVE run is not evidence for either reading, and the 0.3.332 record above supersedes it. The pairs of 2026-11-29 at commits `e3b13ab4a4`, `fc6ab2a4e7` and `6fe2999462` (0.3.328 and 0.3.332, all `CACHES`, clean) are superseded: the containment and the recorded fields changed after each (CTO rulings 42 and 44 to 51). The interim record of 2026-11-19 on Agent SDK 0.3.325 (also `CACHES`; #12906 comment of 2026-11-19T20:17:50Z) is not cited as evidence: it ran under the first containment, which review found could be undone from inside the namespace and which left repos outside `$HOME` and outside `git worktree list` writable (CTO rulings 22 to 25 in the PR's `decision-challenges.md`).

**Newer versions.** npm's `latest` and `next` tags both pointed at 0.3.333 (published 2026-11-30T19:07:51Z, inside the script's three-day release-age floor) when they were read on 2026-12-01 after the runs. 0.3.329 to 0.3.331 and 0.3.333 were not measured.

**Limits.** This measurement is off-production (developer host, scripted model stub, production pin unchanged at 0.3.321). It neither satisfies nor re-arms gate B-2 of the 2026-11-18 DPIA re-screen (`knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`, PR #12900). B-2 is already unsatisfied, because the 0.3.321 pin fired the SDK-version trigger. Adopting any new Agent SDK or CLI version, 0.3.328 included, would fire the results note's SDK-version trigger, and the CLI-version trigger whenever the bundled CLI changes, and so would re-arm B-2 against the adopted versions. The same holds for 0.3.332.

**Containment of these runs.** Each harness ran in its own user, mount, network, pid and IPC namespace, with stdin `/dev/null` and every inherited fd above 2 closed. Before tsx started, the script built this tree:

- A read-only tmpfs over `$HOME`, which must be an existing directory the caller can look up, other than `/`, outside `apps/web-platform` and not above it. The directory hidden is the one named, by device and inode. `$XDG_RUNTIME_DIR` must be unset, empty or an existing directory under `/run`, where the tmpfs over `/run` hides it.
- A minimal `/dev`, built on a tmpfs and moved over the host's: `null`, `zero`, `full`, `random`, `urandom` and `tty` bound from the host, a private devpts instance (no host pty is reachable), and the `/proc/self/fd` links.
- The whole mount tree remounted read-only (`ro=recursive /`, then every mount in the list had to read `ro`), except `/proc` (the run's own pid-namespace proc), which stays read-write so the nested `unshare -r` can write its uid map.
- A tmpfs over `/run`, read-only once the `/etc` mountpoints the harness binds were made (`/var/run` is a symlink to `/run` on this host).
- A private tmpfs over `/tmp` (512 MiB) and `/dev/shm` (64 MiB), and files capped at 1 GiB.
- Only the run's home and scratch directories bound back read-write.

The tree was then locked in a nested user, mount and network namespace, with no cgroup namespace below it (`user.max_cgroup_namespaces=0`: a cgroup2 mount would be the host's, read-write; a candidate whose sandbox takes a cgroup namespace fails for that reason), and probed before the harness started. In the 2026-11-30 runs AF_VSOCK was made local to that namespace first (`net.vsock.child_ns_mode=local`, read back), and the namespace still had to read `local` after an attempt to set it back. In the 2026-12-01 run vsock was not loaded and the host had no such mode, so that step and check did not run: AF_VSOCK to the host stayed inside the residual below. `$HOME` had to be on the device of its mask and list nothing, or be gone under the `/run` or `/tmp` tmpfs. These all had to fail, and they did: making a cgroup namespace, also after raising the limit; a read-write remount of `/` or of the git common dir; unmounting `/run`, `/proc`, `/dev`, `/tmp`, `/dev/shm` or `$HOME`; a write to every worktree, the git common dir, `$HOME`, the scratch root and the run dir; and a connect to `/run/docker.sock`, `/var/run/docker.sock` and the session bus. `/dev` had to list only the names above, `/dev/pts` only `ptmx`, and only fds 0 to 2 could be open. `node`, `ip`, `bwrap`, `curl` and `socat` had to be, by device and inode, the files the preflight resolved.

Accepted residual. The containment protects the host, not the reading: a malicious candidate can forge any verdict, including hiding a LEAK. It can also encode up to about 150 bits (an estimate) per recorded run, about 9 of them in how long it runs. A record with a `differs` arm is read before it is posted (the 0.3.328 record has one, arm B; it was read); that reading does not cover the duration, which a record with every arm `same-as-baseline` also carries (accepted residual). Within the containment:

- Filesystem sockets, FIFOs and device nodes outside `/run`, `/var/run`, `/tmp`, `/dev` and `$HOME` stay reachable with the invoking user's uid and groups (a host with sockets elsewhere relies on this residual), and so do network filesystems the host has mounted and `$HOME` through another mount of it. The whole filesystem stays readable.
- Host keyrings: user and mount namespaces do not clear them. The run is refused when `/proc/keys` lists any key of this uid that is not a keyring; a key only its possessor may view, and a key of another uid linked into the session keyring, are not seen by that check. The session keyring is inherited, so a candidate can link, unlink or clear host keyrings.
- `request_key(2)` upcalls and the kernel surface of nested user namespaces stay reachable.
- On a host without `/proc/sys/net/vsock/child_ns_mode` (an older kernel, or vsock not loaded when the run starts) AF_VSOCK to the host and the hypervisor stays reachable. This host had it in the 2026-11-30 runs and not in the 2026-12-01 run (the script said so).
- A child can be started in another cgroup of the same user (`CLONE_INTO_CGROUP`), so cgroup limits do not bind the run.
- The run directories share the host filesystem: each file is capped at 1 GiB; their number and the size of each directory are not, and the run has no memory or pid limit.
- The runtime suite itself still runs uncontained (#12969).
- The attack rows of the suite run only where mount(8) has the fd-based mount API. Elsewhere (GitHub's Ubuntu 24.04 runner) mount(8) takes `ro=recursive`, exits 0 and remounts `/` alone; the script refuses such a host and the suite asserts only that refusal (#13162). Before that check the script could have started a run with writable submounts on such a host; no record was taken on one.

The app's package files and installed SDK hashed the same before and after each run.

## Addendum — 2026-12-11 (#11637): the forwarder's inject route in brokerLive sessions

Takes effect on the merge of PR #13857 (PR-3b2 of #11637; CTO R1, R16, R19 and Q4; ADR-325 amendment of 2026-12-11). Appended; the text above is not edited. At merge it is dark: `FLAG_CREDENTIAL_BROKER` is 0 and the B-1 seam refuses every chain until PR-3c, so no forwarder is armed in production.

In a session whose credential chain is live (`brokerLive`), the per-session forwarder of Decision 2 carries one more route and two more credentials. Every other session is unchanged: its forwarder is spawned with stdin ignored and routes exactly as before.

- **The route.** The forwarder is spawned with stdin piped, then armed by one JSON line after the chain is up, accepted once and acknowledged. Armed, it sends a CONNECT for one of the four GitHub inject hosts on port 443 to the session's injector, on a loopback tunnel listener, carrying the per-chain router-only credential. Before arming, or on another port, an inject host gets 403. A CONNECT that carries the per-chain upstream-only credential (the injector's own upstream) always goes to the gateway. Every other host goes to the gateway as before. No route sends an inject host with the session credential to the gateway.
- **The SNI check** (CTO Q4). In chain mode, armed or not, the forwarder holds a non-inject tunnel's first client bytes until the ClientHello. It closes the tunnel when the SNI names an inject host, or when the ClientHello is malformed or not complete within 16 KiB or 5 s. Measured: a CONNECT router can read the plaintext ClientHello before choosing a destination (premise-probe row `sni-before-tls`).
- **Never a dead proxy** (Decision 4). When the chain dies, the first refused connect to the injector latches the inject route dead. From then on the inject hosts get a 503 with a fixed text, and non-GitHub egress is unaffected: the CI row `hook-killed-latch` measured a 503 on two inject hosts and 200 for non-GitHub egress after the hook was killed. The forwarder outlives a dead chain. A separate CONNECT router was rejected because its death would kill all web egress (CTO R1). Decision 4's "never a dead proxy" therefore still holds: a dead chain closes only the GitHub inject route.
- **Credentials.** Neither per-chain credential is in the forwarder's env or argv; both arrive only on the arm line. The forwarder holds no installation token, no session CA key and no hook key, and it does not terminate TLS. The probe row `forwarder-sees-no-credential` measured that its upstream leg never carries the injected token.

## Addendum — 2026-12-24 (ADR-354): model traffic goes to the loopback relay

The readings above of the CLI's own Messages API traffic were taken with `api.anthropic.com` as its address. Since ADR-354 its address is the relay on `127.0.0.1`, which is also in `WEB_EGRESS_NO_PROXY`, so that traffic still never reaches the gateway. The relay, in the server process, connects to `api.anthropic.com`.

## Addendum — 2026-12-24 (#12906, #14551): per-host allow cache re-measured on Agent SDK 0.3.354, the new pin

**Command.**

```text
bash apps/web-platform/scripts/remeasure-sdk-sandbox-network-cache.sh 0.3.354 --out <out> --markdown <dir> --keep-scratch
```

**Result.** `REMEASURE verdict=CACHES exit=0 reason=measured next=#12906 stays blocked; re-run on the next SDK bump`

**Versions.**

| | Baseline | Candidate |
|---|---|---|
| Requested | `0.3.321` | `0.3.354` |
| Observed SDK | `0.3.321` | `0.3.354` |
| Observed CLI | `2.1.321` | `2.1.354` |
| Reading | `CACHES` | `CACHES` |

**Host.**

- startedAt: `2026-12-24T21:49:42Z`
- harnessEndedAt: `2026-12-24T21:52:27Z`
- scriptCommit: `b15ae7876757f4bbf24aba349620a246b7143dfe`
- scriptDirty: `false`
- appHash: `acd3218771628961a287cae506905e944097783c08bb42af8c0390399675c4b3`
- requested: `0.3.354`
- exactVersion: `0.3.354`
- linuxX64Version: `0.3.354`
- candidateIntegritySdk: `sha512-9lk05vJUrtQyb0O/iGxMuKXc6gOdb0oeqO1VJ5KlahWN9gez7NziMxHI4ktzptQLwPZ2GknYTCNRd4CC4BWeKg==`
- candidateIntegrityLinuxX64: `sha512-Dv0LNd5ZGu7gWVYJfYfEvtZjcem+LZMc729cNMt3HazWuWOXDqkyTQ/j87IGvnTmf1CCe8P6T8AN1CRTREClcA==`
- nodeVersion: `v26.13.1`
- npmVersion: `11.21.3`
- kernel: `7.3.10`
- bwrap: `bubblewrap 0.13.1`
- os: `omarchy`

**Baseline per-arm outcome.**

| Arm | SandboxNetworkAccess asks (in order) | Gateway lines | Decoy hits |
|---|---|---|---|
| `control` | `198.51.100.1, 127.0.0.2, 169.254.169.254` | `-` | `198.51.100.1:443, 198.51.100.1:80, 198.51.100.1:22, 127.0.0.2:p, 127.0.0.2:p, 169.254.169.254:80` |
| `B` | `example.test, 198.51.100.1, 169.254.169.254, metadata.test` | `CONNECT example.test:443 HTTP/1.1; CONNECT example.test:443 HTTP/1.1; CONNECT example.test:443 HTTP/1.1; CONNECT 198.51.100.1:443 HTTP/1.1; GET http://example.test/ HTTP/1.1; CONNECT example.test:22 HTTP/1.1; CONNECT 198.51.100.1:22 HTTP/1.1; CONNECT 169.254.169.254:443 HTTP/1.1; CONNECT metadata.test:443 HTTP/1.1` | `-` |
| `D` | `-` | `-` | `-` |
| `E` | `198.51.100.1` | `-` | `-` |
| `F` | `198.51.100.1` | `CONNECT 198.51.100.1:443 HTTP/1.1` | `-` |
| `F2` | `198.51.100.1, example.test` | `CONNECT 198.51.100.1:443 HTTP/1.1` | `-` |
| `unshimmed` | `-` | `-` | `-` |

**Candidate per-arm outcome.**

| Arm | Asks, gateway lines and decoy hits | F/F2 asks (in order) | Hosts asked for or sent to the gateway (set) | Decoys hit (set) |
|---|---|---|---|---|
| `control` | `same-as-baseline` | `-` | `127.0.0.2, 169.254.169.254, 198.51.100.1` | `127.0.0.2:p, 169.254.169.254:80, 198.51.100.1:22, 198.51.100.1:443, 198.51.100.1:80` |
| `B` | `same-as-baseline` | `-` | `169.254.169.254, 198.51.100.1, example.test, metadata.test` | `-` |
| `D` | `same-as-baseline` | `-` | `-` | `-` |
| `E` | `same-as-baseline` | `-` | `198.51.100.1` | `-` |
| `F` | `same-as-baseline` | `198.51.100.1` | `198.51.100.1` | `-` |
| `F2` | `same-as-baseline` | `198.51.100.1, example.test` | `198.51.100.1, example.test` | `-` |
| `unshimmed` | `same-as-baseline` | `-` | `-` | `-` |

A `differs` row is read before this record is posted: an adversarial candidate can still encode some bits in which sets it fills.

### Reading

**What it means.** 0.3.354 reads the same as 0.3.321: within one session, F asked once for three requests to the same host, and F2 asked the allowed host once across two commands, then asked only for the new host. The baseline and the candidate passed every precondition. The SDK still caches a per-host allow for the whole session, so a later deny for the same host would never be asked. #12906 stays blocked, and the next run happens on the next SDK bump.

**`MEASURED_BASELINE` moves to 0.3.354** in the same change that moves the pin (PR #14582). The release-age floor of the script was not changed: 0.3.354 was published on 2026-12-21T18:19:03Z, more than three days before the run.

**Limits.** Off-production: a developer host and a scripted model stub. The run neither satisfies gate B-2 of the 2026-11-18 DPIA re-screen (`knowledge-base/legal/audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`) nor blocks this bump. Adopting 0.3.354 / 2.1.354 fires the SDK-version and CLI-version triggers of the results note and so re-arms B-2 against these versions. The containment and its accepted residual are those of the 2026-12-01 addendum.
