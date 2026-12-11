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
