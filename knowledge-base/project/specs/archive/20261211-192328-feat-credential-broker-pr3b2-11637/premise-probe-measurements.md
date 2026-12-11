# Premise probe measurements: PR-3b2 Phase 1.5 (CTO F6, R4, R12, R18, R21; R9)

Append-only. Each run adds a dated section below the last one; nothing above it is edited. Plan:
`knowledge-base/project/plans/2026-12-10-feat-credential-broker-pr3b2-iron-proxy-carrier-plan.md`, Phase 1.5. Rulings that
cite these rows live in `decision-challenges.md`.

Probe: `apps/web-platform/test/infra/egress-chain/measure.test.sh` (wrapper: binary sha256 check, clean environment) runs
`premise-probe.mjs` (rows, stubs) and `clients.sh` (every git and gh process, through `git_fixture_env`). Rerun one or more
rows with `bash apps/web-platform/test/infra/egress-chain/measure.test.sh --binary <iron-proxy> --rows <a,b>`; with no
`--binary` it fetches the pinned binary in the fetch script's test mode (needs `crane`). The `premise-probe` job of
`.github/workflows/egress-chain-measure.yml` runs every row on each push that touches these files.

A verdict of `pass` means the observation equals the row's recorded expectation; the run exits non-zero on any
difference, so a changed binary or environment is seen before code relies on the old behaviour.

## 2026-12-11, local run (Phase 1.5 baseline)

- Binary: the pinned injector, sha256 `ffc438b5...9b1f` (the fetch script's constant; fetched in both release and test
  mode, identical bytes). One fresh injector process per row.
- Host: Linux 7.2.15 x86_64; node v26.15.0; git 2.56.1; gh 2.106.0; curl 8.23.0 (nghttp2 1.71.0); bubblewrap 0.13.1;
  OpenSSL 4.1.1.
- Topology: client -> front router (stand-in for the forwarder's inject route) -> `tunnel_listen` -> transforms `grpc`
  (stub hook, mTLS, unix socket) -> `allowlist` (the four inject hosts) -> `secrets` (random decoy, `type: file`, whole
  `Authorization`, host + method rules) -> `upstream_proxy` (stub forwarder) -> stub upstream (TLS for the four hosts,
  HTTP/2 with HTTP/1.1 fallback, `git http-backend` for github.com). `max_request_body_bytes` = `VEND_BODY_CAP_BYTES + 1`.
- Result: 25 of 25 rows `pass`, exit 0 (the first full run had 24; `large-response` was added on the CTO's Q7 ruling and
  a second full run the same day gave 25 of 25).

### Rows

| Row | Premise / question | Observed | Verdict |
|---|---|---|---|
| `control-continue-injects` | Positive control: a CONTINUE hook gets the decoy to upstream | 200/200; each upstream request carried exactly one `Authorization`, the decoy | pass (the failure rows below are not vacuous) |
| `unspecified-empty` | Hook replies `TRANSFORM_ACTION_UNSPECIFIED` with an empty message | Forwarded: client 200, 1 upstream request, **credentialed**. `grpc.go` treats every action other than REJECT as CONTINUE | premise does NOT hold as a fail-closed row; CTO 2026-12-11 Q1: a hook decision, not a failure; F6's fallback does not fire; Phase 3 serialization guard |
| `grpc-internal` | gRPC `INTERNAL` | Client 502; 0 upstream requests; injector alive. `git ls-remote` prints `remote: bad gateway` then `fatal: unable to access 'https://github.com/o/r.git/': The requested URL returned error: 502`, rc 128, in 76 ms | pass (fail closed) |
| `grpc-unavailable` | gRPC `UNAVAILABLE` | Client 502; 0 upstream | pass |
| `grpc-deadline-exceeded` | gRPC `DEADLINE_EXCEEDED` (as a status) | Client 502; 0 upstream | pass |
| `mid-call-reset` | Response headers, then `RST_STREAM(INTERNAL_ERROR)` before a message | Client 502; 0 upstream | pass |
| `mtls-failure` | (a) the hook refuses the injector's client certificate; (b) the injector refuses the hook's server certificate | Both: the CONNECT itself fails (the hook is called first on the synthetic CONNECT), client sees CONNECT 403, 0 hook calls, 0 upstream; injector logs `Unavailable ... connection error` | pass |
| `oversize-reply` | A 5 MiB REJECT reply (above grpc-go's 4 MiB receive default) | Client 502; 0 upstream | pass |
| `never-answering-hook` | A hook stream that never answers (iron-proxy sets no deadline) | The request waits until the CLIENT gives up: curl `-m 8` timed out at 8.0 s (CONNECT 200, request 000, rc 28); `git ls-remote` printed **nothing** on stdout or stderr and was still waiting when killed at 15.0 s (git has no timeout of its own). 0 upstream requests. When the client disconnects, the injector cancels the hook stream (RST) | pass (fail closed; R12 records the silent hang) |
| `transform-error-status` | The status a transform error gives | Inner request: **502** (`bad gateway`). On the synthetic CONNECT: **403** to the client (`tunnelTransformCheck` maps an error to 403; the injector's own audit line says 502). 0 upstream | pass (the plan's "502 expected" holds for requests; CONNECT is 403) |
| `reject-status-0` | REJECT with `status_code` 0; REJECT with no response | Both 403; 0 upstream | pass |
| `modified-request-header-drop` | `modified_request` drops every omitted header | (a) With other headers present: the omitted `X-Probe-Drop` and `Idempotency-Key` did not reach upstream; credential attached. (b) A request whose ONLY header is a stripped one (`Idempotency-Key`; no `User-Agent`/`Accept`): the modified header map is empty, and iron-proxy keeps the **original** headers (`applyModifiedRequest` replaces the map only when `len(headers) > 0`): upstream received `Idempotency-Key` with the credential | premise holds only for a non-empty map; (b) is the gap: CTO 2026-12-11 Q2, Phase 3 refuses when a strip leaves zero header values |
| `body-cap-plus-one` | Cut at `VEND_BODY_CAP_BYTES + 1` | Sent 3,149,824 bytes; the hook received 3,145,729 (cap + 1); a CONTINUE forwards the same cut 3,145,729 bytes | pass (the core must refuse `bytes.length > cap`, as `translate.ts` already does) |
| `host-header` | `Host` in the header map vs `request.host` (G8) | HTTP/1.1 and HTTP/2: the header map never has a `Host` key; `request.host` = `api.github.com`, `sni` = `api.github.com`, tunnel target `api.github.com:443`. `Host: github.com` inside an `api.github.com` tunnel: the injector answers **400** (`SNI and Host header mismatch`) **before the hook**; 0 hook calls for the request, 0 upstream | pass: G8's synthesis fires on every request; CTO 2026-12-11 Q5: the G8 CI row expects the injector's 400 |
| `connect-shape` | What the hook gets for the synthetic CONNECT | `method` CONNECT, `host` `api.github.com:443` (with port), `url` `//api.github.com:443`, `sni` `api.github.com`, no tunnel context, no body; headers `Proxy-Connection`, `Proxy-Authorization` (the client's, verbatim), `User-Agent`. The inner requests carry no `Proxy-Authorization` and have tunnel target `api.github.com:443` | recorded: the core has no CONNECT row; CTO 2026-12-11 Q3 (hook CONNECT gate, router-credential verifier) |
| `measured-uris` | The request-targets git and gh emit | `git ls-remote https://github.com/o/r.git`: CONNECT `github.com:443`; GET `/o/r.git/info/refs?service=git-upload-pack`; POST `/o/r.git/git-upload-pack`. Without `.git`: the same with `/o/r/...`. `git clone`: GET info/refs then two POST `git-upload-pack`. `git push`: GET `/o/r.git/info/refs?service=git-receive-pack`, POST `/o/r.git/git-receive-pack`. `gh api repos/o/r`: GET `/repos/o/r`; `gh api user`: GET `/user`; `gh repo view`: POST `/graphql`. Every request-target is origin-form | pass (recorded for G1(b) / #13946) |
| `large-response` | CTO Q7: a clone larger than grpc's 4 MiB default and than 16 MiB, through the chain | `git clone` of a repository holding one random 20 MiB blob: rc 0, 20,604 kB `.git`; the hook got 3 `TransformResponse` calls (`send_response_body` off, so no body rides them) | pass |
| `secrets-file-reread` | `type: file` re-read (G7) | With no `ttl`: the value read at the first request is cached for the process; a rewrite (write + rename) is NOT seen. With `ttl: 1s`: the new value is used after expiry | pass: G7's fallback applies (no change; the chain never refreshes the token) |
| `forwarder-sees-no-credential` | No secrets stage on the forwarder (ADR-325 item 4) | The upstream_proxy leg sees only a CONNECT head (`host`, `user-agent`, `proxy-authorization`) with no decoy, and tunnel bytes that start with a TLS handshake (0x16) and never carry the decoy in plaintext; upstream got the decoy twice | pass |
| `upstream-proxy-credential` | R18: the injector's upstream CONNECT carries the upstream-only credential | Every upstream CONNECT (target `api.github.com:443`) carried exactly one `Proxy-Authorization: Basic upstream:<credential>` from the rendered `upstream_proxy` URL. And: `HTTPS_PROXY` in the injector's **environment** overrides the rendered `upstream_proxy` (spawned with it naming a closed port: client 502, 0 forwarder CONNECTs) | pass; CTO 2026-12-11 Q6: spawned with an allowlisted environment, no proxy variable (Phase 5) |
| `tunnel-listen-unix-socket` | R21: can `tunnel_listen` be a unix socket? | Refused in all three spellings (bare path, `unix://`, `unix:`): `listen tcp: address ...: missing port in address` / `unknown port`; no socket file created. **The injector exits with code 0 on this fatal start error** | premise fails: R21's decided fallback applies, `tunnel_listen` on TCP loopback; CTO 2026-12-11 Q6: spawn-failed by readiness, never by exit code |
| `sni-before-tls` | R3 flip: can a CONNECT router read the server name before TLS? | Yes. The client's first tunnel bytes are a plaintext ClientHello naming the host, for curl, git (libcurl) and gh (Go). A router that answers the CONNECT 200 itself read `github.com` from a CONNECT whose target was `example.com:443` (curl `--connect-to`) before choosing any destination | pass: the R3 condition is met, R3 flips (CTO 2026-12-11 Q4, Phase 4) |
| `injector-rss` | Injector RSS (R16 input) | Idle 27,140 kB (25,688 kB on an earlier run); after 40 small requests over the four hosts plus 3 cap-sized POST bodies: 54,744 kB peak (67,612 kB on an earlier run) | recorded (budget input: about 25 MiB idle, under 70 MiB peak at this load) |
| `injector-audit-log` | What the injector logs per request (B-3 input) | One INFO JSON audit line per request (and one per CONNECT) with host, method and **path**; no query string, no header values, no decoy. Errors log at WARN/ERROR with the gRPC error text | pass: the B-3 scrubber is required for the path |
| `bwrap-dev-shm` | R9 / AC-L6: does a bwrap sandbox see the host `/dev/shm`? | No, with the SDK's argument order. `claude-agent-sdk-linux-x64` 0.3.321 builds bwrap with its filesystem binds first and `--dev /dev` after them; reproduced with an explicit `--bind /dev/shm /dev/shm` before `--dev /dev`: a host marker under `/dev/shm` is not visible (fresh empty tmpfs). Control without `--dev`: visible | pass: R9's dedicated `--tmpfs` is not needed; the Phase 10 AC-L6 row still probes from inside the real SDK sandbox, and the same-uid Read/Grep/Glob/LS tools run outside bwrap |

### Side observations (not premises; recorded for later phases)

- The hook must implement `TransformResponse`: iron-proxy calls it for every forwarded request, after the request has gone
  upstream, and an error there turns the client's answer into 502 (first stub run: `Unimplemented` -> every request 502
  after a credentialed upstream request). The production hook answers it CONTINUE.
- An HTTP/1.1-only upstream that sends `Keep-Alive` makes the injector copy that header into its HTTP/2 reply, which git's
  libcurl rejects (`Invalid HTTP header field was received: ... [keep-alive]`). The stub upstream now speaks HTTP/2 as
  GitHub does; noted in case an HTTP/1.1 upstream ever appears on the path.
- The injector's `upstream_deny_cidrs` default includes loopback and applies to the dialled address (the upstream proxy);
  the probe renders a list without loopback, as the spike did.

## 2026-12-11, CI run (Phase 10 session rows)

Measured by the `session-rows` job of `egress-chain-measure.yml` on `ubuntu-24.04`. The harness
(`apps/web-platform/test/infra/egress-chain/session-rows.ts`, run by `measure.test.sh --suite session`) calls
`spawnEgressChain` directly, because the B-1 seam refuses every chain (R14). It drives the production hook bundle, the
pinned injector at `/app/bin/egress-injector` and the chain-mode forwarder. Two kinds of rows:

- **Stub rows:** the chain runs against a stub CONNECT gateway and a stub TLS upstream (`git http-backend` for `github.com`),
  with a decoy token and a throwaway stub CA in the system trust store.
- **P-c rows:** the gateway passes the real GitHub hosts. The chain carries the job's `github.token` (contents: read)
  against `jikig-ai/soleur`. The token is masked first and passed through a 0600 file, never argv, and the output JSON is
  scrubbed.

Run: https://github.com/jikig-ai/soleur/actions/runs/48776155092 (head `ed7a1fd665`). All 21 rows pass.

| Row | Covers | Observed (run 48776155092) | Result |
|---|---|---|---|
| `chain-live` | Spawn, argv, chain dir | Live in 195 ms. Hook argv `<node> --max-old-space-size=128 .../infra/egress-hook.mjs --chain-dir <dir>`. Injector `/app/bin/egress-injector -config <file>`, in the hook's process group. Chain dir mode 700, under `/dev/shm` | pass |
| `process-env-argv` | AC-B3, B-3 | Hook and injector env keys: `PATH` only. The pepper and Supabase key markers were set in the parent but reached neither. No process holds a credential (the forwarder holds only its own session token) | pass |
| `read-vends-c15` | C15, B-2 | Stand-in read: 200, one Authorization upstream, the decoy. An agent-supplied Authorization was replaced by exactly one decoy, and the agent's value did not arrive. `git ls-remote`: rc 0, both requests credentialed. No audit line (reads are not audited) | pass |
| `f95-stand-in-position` | F95 | Stand-in in the query string and in the body: both 403 `invalid-action/placeholder-position`. 0 upstream requests; the decoy is never in a URL | pass |
| `off-allowlist-refused` | AC-B11 | A repository outside the session allowlist: 403 `not-allowlisted/outside-allowlist`, 0 upstream requests | pass |
| `g8-host-mismatch` | G8, AC-B23 (CTO Q5) | `Host: github.com` inside an `api.github.com` tunnel: the injector answers 400 on HTTP/1.1 and on HTTP/2. 0 upstream requests, 0 core decisions | pass |
| `empty-header-map` | CTO Q2, `modified_request` echo | A request whose only header is stripped (`Idempotency-Key`): 403, 0 upstream requests. Control: 200, credentialed, `Idempotency-Key` stripped, the echo header kept | pass |
| `type-file-reread` | G7 | After the token file is rewritten, the injector still carries the first value | pass |
| `push-approval` | Write path, B-6 | First push: rc 1. The 4-byte `0000` probe was vended without an approval row. One `createVend`, refused `no-approval` with the approval-card text on stderr. After approval, the retry: rc 0; a 2,098,278-byte pack arrived credentialed; one consume; one `vended` audit line | pass |
| `push-over-cap` | Body cap | Two pushes over 3 MiB: rc 1 both times, `body-too-large` (plus `invalid-action/receive-pack` on the continuation). 0 packs upstream, no create | pass |
| `tunnel-listen-l20` | CLO L20 | 7 rejection cases, all 403, with 0 gateway connects during them: no credential, the session credential, the upstream credential, a wrong router credential, two router lines, a non-inject host, port 80. Positive control: 200 | pass |
| `bwrap-chain-dir` | AC-L6, R9 | Inside bwrap, with the SDK's argument order: the chain root is absent; 0 glob and grep hits; the token, the CA key and `/proc/<hook>/environ` cannot be read. Outside (the control): all visible | pass |
| `rss-budget` | R16 (N = 256 MiB) | Hook VmHWM 119,476 kB (VmRSS 98,356). Injector VmHWM 60,424 kB (VmRSS 51,428). **Sum of peaks 179,900 kB <= 262,144 kB.** Forwarder VmRSS 70,704 kB (outside the budget) | pass |
| `revocation-flag-off` | Latch | 200 before. After the flag turns off: 403 `session-restart-required/flag-off` in 74 ms. Still 403 after the flag turns back on. 0 credentialed requests after the flip | pass |
| `revocation-web-off` | Latch | The same with web access: 403 `session-restart-required/web-off` in 74 ms; still latched after web access is turned back on | pass |
| `channel-timeout` | AC-B4 (CTO ruling B) | The dispatcher never answers the flag read. 403 `flag-off/read-failed` after 5,104 ms, 0 credentialed requests, the chain still live | pass |
| `hook-killed-latch` | AC-L5b, dead-route latch | The hook is SIGKILLed: `chain-dead`/`hook-exit`, injector gone. The next inject CONNECT is 503 `text/plain` with the dead text, and so is a second inject host. Non-GitHub egress: 200. 0 credentialed requests, chain dir removed, no respawn, still ended 3 s later | pass |
| `hook-hung-watchdog` | Watchdog | The hook is SIGSTOPped: `probe-timeout` at 20,015 ms (5 s x 3 misses plus the probe). The client gets no answer (curl status 0). 0 credentialed requests; hook and injector gone | pass |
| `dispose-web-off` | Guard 7 | Disposed with cause web-off. Next inject CONNECT: 503. Hook and injector gone, chain dir removed, 0 credentialed requests | pass |
| `pc-tarball-redirect` | CPO P-c | `gh api repos/jikig-ai/soleur/tarball/main` through the real chain: rc 0, 236,754,558 bytes, gzip magic. 2 hook decisions (the API request and the `codeload.github.com:443` hop, an inject host). No refusal | pass (the sentence stays) |
| `pc-release-download` | CPO P-c | `gh release download v3.433.0` of a 7,227-byte asset: rc 0, size matches. The redirect hop went to `release-assets.githubusercontent.com:443` (not an inject host, so it goes direct). 3 hook decisions; gh's GraphQL call was refused `graphql-refused`, and the download still succeeded | pass (the sentence stays) |

The same job also passed on run 48775273174 (head `f4d27eae8c`), except `hook-hung-watchdog`. That row read `/proc` in
the same tick as the chain's SIGKILL, so the hook was not yet gone. Fixed in `ed7a1fd665`: the row now polls for up to
3 s, and the assertion is unchanged. RSS on that run: 119,644 + 60,852 = 180,496 kB.

On run 48773283507 (head `16b0e43d8f`), `pc-tarball-redirect` failed only because of its own pass condition. It expected a
`vended` audit for codeload, but a read that injects is never audited. The route itself worked (rc 0, 236,752,794
bytes). Fixed in `f4d27eae8c`: the row counts hook decisions instead.

The runner-build job's F80 check also passes on these runs. The hook bundle boots in the runner image with no
`node_modules` and waits for its handshake: `rc=124`, no output. The injector-key cache hits from the second run onward,
so the Docker Hub pull and crane are skipped.

### Local reference (Docker, `node:24-trixie-slim`, privileged)

All 19 stub rows pass. The P-c rows are skipped with no token. RSS: hook VmHWM 112,016 kB plus injector 66,416 kB =
178,432 kB. An earlier local run gave 126,508 + 67,392 = 193,900 kB. `channel-timeout`: 403 `flag-off/read-failed` in
5,068 ms. Before CTO ruling B the same row measured 30,062 ms: the 30 s channel timeout was the only bound.

### Harness notes

- In the harness, git needs `GIT_HTTP_PROXY_AUTHMETHOD=basic` (`PROBE_PROXY_BASIC=1`). libcurl first sends the CONNECT
  without credentials, and the forwarder closes the connection after its 407. In production, sandboxed git reaches the
  forwarder through the SDK's sandbox proxy, so this is a harness artifact.
- A read that injects writes no audit line; only vends and refusals are audited. The real-chain rows therefore count
  hook decisions through the channel's flag reads (one per decided request).
- `session-restart-required/flag-off` and `/web-off` latch for the session, so each revocation row runs on a fresh chain.
