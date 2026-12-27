# Stage 0 Spike S3 (`#9845`) — Credential Broker Results & Stage-1 Design Note

- **Epic / Tracking:** Epic `#9842`, Tracking ADR `#9854` (`ADR-355`, remains `status: proposed`), Issue `#9845` (`spike(S3): credential broker - Anthropic key never enters the sandbox`)
- **Pre-Run Criteria Locked:** `ADR-355` (`S3-1`..`S3-8`, CTO Rulings `T1`–`T4`, `2026-12-27`, committed in `74f5349020` prior to measurement)
- **Measured Date (UTC):** `2026-12-27T10:26:39.925Z` (Run 1) and `2026-12-27T10:27:52.126Z` (Run 2)
- **Incremental Spend:** `$0.00` (100% synthetic decoys, local hermetic stubs, zero WAN traffic, zero production files modified)
- **Pre-Run Evaluator Verdict (Verbatim, Unmodified):** **`NO-GO` (`7/8` Pass, `1/8` Fail on `S3-2` local `p95` tail)**
- **Post-Run Binding CTO Disposition (CTO Ruling T5, `2026-12-27`):** **`CONDITIONAL GO`** — closes `#9845` while preserving the pre-run `NO-GO (7/8)` record verbatim, gated on mandatory Hetzner `cpx32` streaming-tail re-measurement in S2 (`#9844`).

## Host, Runtime & Storage Parity

| Dimension | Measured Value |
|---|---|
| Host OS / Kernel / Arch | Linux `7.3.10-6-omarchy` (`x64`) |
| Node / Claude Code CLI | Node `v26.15.1`, `/usr/bin/claude` `2.1.358` |
| Block Storage (`/data`) | dm-crypt `ext4` (`statfs` magic `0xef53`, verified fail-closed) |
| Pinned `runsc` Release | `release-20261226.0`, binary SHA-256 `06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4` |
| `runsc` Launch Posture | `--platform=systrap --rootless --ignore-cgroups --directfs=true --network=none --host-uds=open` |
| `/run/soleur-broker` Mount Mode | **`ro,nodev,nosuid,noexec`** (empirically verified `roMountProbeResult.ok = true` on `release-20261226.0`) |

## Verbatim 8-Gate Scoreboard (`S3-1`..`S3-8`)

| Gate | Dimension | Locked Pre-Run Threshold (`ADR-355`) | Run 1 (`10:26:39Z`) | Run 2 (`10:27:52Z`) | Pre-Run Verdict |
|---|---|---|---|---|---|
| **S3-1** | Anthropic broker (`api_key` + `oauth_token`) & XOR hygiene | Both schemes pass via placeholder-only env; XOR enforced; upstream verifies real decoy only; `401` wrong/cross-scheme; `404` non-allowlisted; `101 -> 502` | `api_key=true`, `oauth_token=true`, `xor=true`, `realDecoyOnly=true`, `401=true`, `404=true`, `101->502=true` | Identical (`all true`) | **PASS** |
| **S3-2** | Streaming-delta latency & error/retry (`5 x 50 = 250` deltas) | `0` drops; `p50 <= 5 ms`; total local `p95 <= 50 ms`; inc. broker `p95 <= 15 ms`; `429`/`529`/`CUT_SHORT` pass | `250/250`, `0` drops, `p50=4.0 ms`, `directP95=51.0 ms`, **`brokeredP95=54.0 ms`** (`> 50 ms`), `incP95=+3.0 ms` (`<= 15 ms`), `429`/`529`/`CUT_SHORT` pass | `250/250`, `0` drops, `p50=5.0 ms`, `directP95=28.0 ms`, **`brokeredP95=71.0 ms`** (`> 50 ms`), **`incP95=+43.0 ms`** (`> 15 ms`), `429`/`529`/`CUT_SHORT` pass | **FAIL** *(tail `p95`; Conditional GO via CTO T5)* |
| **S3-3** | `soleur-go-runner` / `cost-writer` usage & cost parity | Exact `input_tokens`, `output_tokens`, `cache_read_input_tokens`, `cache_creation_input_tokens`; finite positive cost; `NaN` refuses `$0` WORM row | Exact match (`1234`, `321`, `4567`, `890`), finite cost `> 0`, `NaN -> unpriced` refuses WORM row | Identical (`all true`) | **PASS** |
| **S3-4** | Offline `600 s` tenant JWT refresh (`TTL/4`) & `denied_jti` | `600 s` TTL, `aud="soleur-runtime"`, offline zero-WS mint, proactive refresh at `150 s` elapsed (`450 s` remaining), singleflight coalescing, `denied_jti <= 100 ms`, `rotation` ceiling, zero service-role/OTP leak | `ttl=600 s`, `refresh150s=true`, `coalesced=true`, **`deniedJtiLatency=0.78 ms`**, `rotation=true`, `0` leaks | `ttl=600 s`, `refresh150s=true`, `coalesced=true`, **`deniedJtiLatency=1.05 ms`**, `rotation=true`, `0` leaks | **PASS** |
| **S3-5** | gVisor `--network=none --host-uds=open` egress carrier | `curl`, `git ls-remote`, `git push`, Node `fetch` (`NODE_USE_ENV_PROXY=1`) inject real decoy over `egress.sock`; Name-Constrained CA rejects non-inject DNS & IP leaves | `curl=true`, `gitLsRemote=true`, `gitPush=true`, `fetch=true`, `nonInjectReject=true`, `ipReject=true` | Identical (`all true`) | **PASS** |
| **S3-6** | `ADR-325` Criterion 1 — zero secret observability | `0` hits across all 5 decoy classes in env, `/proc`, `$HOME`, `/workspace`, `/run/soleur-broker`, CLI stdout/stderr; host paths blocked; in-sandbox & host positive controls found | `0` hits across `9` surfaces / `151,963` bytes; `inCtrl=true`, `outCtrl=true`, `hostBlocked=true` | `0` hits across `9` surfaces / `151,966` bytes; `inCtrl=true`, `outCtrl=true`, `hostBlocked=true` | **PASS** |
| **S3-7** | `ADR-325` Criterion 5 — concurrent two-tenant isolation | `N=2` live `runsc` sandboxes receive own credentials only; cross-tenant placeholder (`401`), proxy auth (`407`), CA (TLS error), and host FS (`ENOENT`) all blocked | `tenantA=true`, `tenantB=true`, `xPlaceholder=true`, `xProxy=true`, `xCa=true`, `xFs=true` | Identical (`all true`) | **PASS** |
| **S3-8** | `ADR-325` Criterion 6 — `ADR-278` controls & log scan | L3 direct loopback/metadata/private-net blocked; L7 deny-CIDRs (`127.0.0.1`, `::1`, `localhost`, `169.254.169.254`, `10.0.1.1`), port `80`, multi-dot spelling, SNI mismatch, `407`/`405`/`400`, plain-HTTP-in-443 refused; `0` secret/body log hits + positive control | All L3 & L7 controls `true`; `0` secret hits, `0` body hits across `5,816` log bytes (`logCtrl=true`) | Identical (`all true`) | **PASS** |

## Post-Run CTO T5 Disposition & `S3-2` Tail Analysis

Per CTO Ruling T1 dissent (`2026-12-27`), `evaluateS3Measurements` (`apps/web-platform/test/s3-credential-broker-spike/s3-evaluator.ts`) retains the locked pre-run `S3-2` thresholds unchanged and honestly reports `NO-GO (7/8)`. Following review of both verbatim live runs (`s3-live-results.json`, `s3-live-results-run2.json`), `model-broker.ts` (`res.flushHeaders()` + immediate `reply.pipe(res)` with zero chunk buffering), and `S1a-6` (`knowledge-base/project/s1a-gvisor-canary-spike-results.md`, where `claude` inside `runsc systrap` with zero UDS/socat/broker already measured `p50=2.0 ms`, `p95=39.0 ms`, `max=74.0 ms`), **CTO Ruling T5 (`2026-12-27`)** accepts Spike S3 as **Conditional GO** and closes `#9845` subject to:

1. **Mandatory S2 (`#9844`) `cpx32` streaming-tail conformance gate:** Measure brokered streaming on target Hetzner `cpx32` hardware against `p50 <= 5 ms`, `0` dropped deltas, and broker-hop incremental `p95 <= 15 ms` (isolating broker+UDS from CLI GC). If `cpx32` breaches this bar, Stage 1 must replace the in-sandbox `socat` fork bridge with a persistent UDS-native hop or escalate to parked Kata `virtio-blk`.
2. **Mandatory Stage-1 `executor-query.ts` CLI flag check (`--bare` vs `oauth_token`):** S3 empirically discovered that Claude Code CLI `2.1.358` disables `CLAUDE_CODE_OAUTH_TOKEN` when `--bare` is supplied (exiting `1` before calling `/v1/messages`), whereas `api_key` succeeds under `--bare` and `oauth_token` succeeds without `--bare`. Stage-1 `executor-query.ts` MUST NOT pass `--bare` on `oauth_token` sessions (relying on `settingSources: []` and `CLAUDE_CONFIG_DIR` isolation instead).

## Stage-1 Broker Design Note (`ADR-355` Input)

### 1. Per-Session No-Network UDS Carrier (`--network=none --host-uds=open`)

- **Host layout:** Per session, the host supervisor/control plane creates a `0700` session socket directory containing:
  - `model.sock` (`0600`) — host-side Anthropic credential-swapping broker bound to one session (`credentialHandle`, `authScheme: "api_key" | "oauth_token"`), holding the real BYOK credential exclusively in host memory and speaking `POST /v1/messages` + `POST /v1/messages/count_tokens` only (`model-relay.ts` parity).
  - `egress.sock` (`0600`) — host-side per-session CONNECT router matching `apps/web-platform/infra/egress-forwarder.mjs` wire semantics (`CONNECT <host>:443`, single `Proxy-Authorization: Basic`, deny-CIDR/IPv6/port-80/multi-trailing-dot/ClientHello-SNI/plain-HTTP-in-443 enforcement) fronting the TLS-terminating GitHub injector.
  - `session-ca.pem` (`0644`) — public certificate ONLY of the ephemeral per-session P-256 ECDSA CA with CRITICAL RFC 5280 Name Constraints permitting only `github.com`, `api.github.com`, `uploads.github.com`, `gist.github.com` and excluding all IPv4/IPv6 ranges. The CA private key NEVER enters this directory.
- **Sandbox mount & flags:** Mount the session socket directory into `/run/soleur-broker` with **`ro,nodev,nosuid,noexec`** (verified operational on `runsc` `release-20261226.0` with `--network=none --host-uds=open`; NEVER `--host-uds=create` or `--host-uds=all`). Inside the sandbox, a lightweight loopback-to-UDS bridge exposes sandbox-private `127.0.0.1` ports for `ANTHROPIC_BASE_URL` and `HTTPS_PROXY` with `NODE_USE_ENV_PROXY=1`, `SSL_CERT_FILE`, `GIT_SSL_CAINFO`, and `NODE_EXTRA_CA_CERTS`.
- **Stage-1 `iron-proxy` integration parity disclosure (CTO T3):** S3 verified the gVisor UDS carrier and `ADR-325` Criteria 1, 5, and 6 using a self-contained pure-Node TLS-terminating injector speaking the exact `egress-forwarder.mjs` CONNECT contract (`iron-proxy` itself was previously measured on Linux/bwrap in `PR #12518` and `PR #13857`). Stage 1 must run a brief integration check plugging production `egress-forwarder.mjs` + `iron-proxy` behind `egress.sock` before flipping any production feature flag.

### 2. Proposed Stage-1 `RemoteQuery` v1.1 `jwt_refresh` Contract (CTO T4)

- S4's archived `apps/web-platform/test/remote-query-spike/protocol.ts` remains untouched in Stage 0. On Stage-1 promotion into production, `ParentToExecutorFrameSchema` gains one `z.strictObject` variant:
  - `{ type: "jwt_refresh", epoch: number, jwt: string, jti: UUID, expiresAtMs: number, refreshedAtMs: number }`
- Control-plane `OfflineTenantJwtBroker` wraps `apps/web-platform/lib/supabase/tenant.ts` (`generateLink` + `verifyOtp` via service role — zero online user WebSocket dependency), remints proactively at **`TTL/4` (`150 s` elapsed / `450 s` remaining for `600 s` TTL, matching `tenant.ts:957`)** with singleflight coalescing, and terminates the executor fail-closed via S4's existing `fatal("runtime_auth_denied_jti")` frame on confirmed `denied_jti` revocation (`0.78–1.05 ms` measured). Internal OTP hashes, signing keys, and `SUPABASE_SERVICE_ROLE_KEY` never enter any frame.

### 3. Reconciliation with `#9543`, `ADR-311` Decision 6, & `ADR-325` DPIA Trigger `t3` (`#9853`)

- **`#9543` scope updated:** `#9543`'s localhost credential-vending design (originally silent on Anthropic keys) is unified with `#9845` under the two-socket host hop (`model.sock` for Anthropic Messages API swap + `egress.sock` for `ADR-325` GitHub/HTTPS CONNECT injection behind `ADR-309` approvals).
- **Legal gates preserved untouched:** S3 runs exclusively with synthetic decoys in quarantined test code and terminates zero tenant traffic. `ADR-311` Decision 6 stays frozen (zero public/legal wording changes until a measured production control ships) and `ADR-325` DPIA trigger `t3` (`#9853`, owned by `soleur:legal:clo` + external French counsel ePrivacy Q-1) remains a mandatory Stage-1 production merge gate before enabling any tenant-serving TLS-terminating hop.

## Quarantined Artifacts & Offline Verification

- Harness & tests (100% self-contained, zero production imports, zero cross-spike imports): `apps/web-platform/test/s3-credential-broker-spike/` (`runsc-pin.ts`, `oci-bundle.ts`, `x509-ca.ts`, `model-broker.ts`, `egress-broker.ts`, `jwt-refresh-broker.ts`, `secret-scanner.ts`, `s3-evaluator.ts`, `run-s3-live.ts`, plus always-on offline Vitest suites `boundary-guard.test.ts`, `model-broker.test.ts`, `jwt-refresh-broker.test.ts`, `egress-broker.test.ts`).
