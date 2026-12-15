# Security review — PR #14165 (feat-cloud-harness-sandbox-eligibility)

Head `5c3d1b2c739d7729a290b9b9c7abb83d8922d867`, range `origin/main...HEAD`.
Lens: credential leak paths, binary-resolution hijack, Dockerfile supply chain,
sandbox deny census, route-string injection, subscription-bypass shapes.
Scan receipt given: `SOLEUR_REVIEW_SCAN_GATE ok engine=semgrep files=22 rules=221 findings=23` (not re-run).

Mitigating posture noted throughout: flag default-off fail-closed
(`FLAG_OPENCODE_ENGINE=0`), registry definition `enabledForNewRuns/ExistingRuns: false`,
all production routes config-off (no CONFIRMED cell), customer data class refused at
factory construction, no production caller of `createOpencodeWebEngineFactories` yet,
real-sandbox gauntlet not run (declared residual). Findings below are graded on the
mechanism as built for its enablement path; several are safe today only because every
gate is off, and become live the moment a wiring/flip PR trusts them.

Sound elements (no finding): stderr drained and discarded; stream errors reduced to a
fixed code (`sanitizeOpencodeError`, adapter); route-decision audit event carries ids
only; minimal non-inheriting child env; `--standalone` hard-coded, no `--auto`;
proxy config file contains `{env:NAME}` reference, never the secret, mode 0600;
tenant roots created 0700; spawn with no `shell:` option; SHA256 checked in the
Dockerfile build (`sha256sum -c`) before install; no `releases/latest`.

## SEC-01 (P1) Guard 1 is not one mechanism — factory re-checks a subset of the resolver

`resolveOpencodeRoute` (opencode-route-config.ts, `resolveOpencodeRoute`) has zero
production callers (grep over server/app/lib, non-test). The factory that a future
dispatcher wiring will actually call, `createOpencodeWebEngineFactories`
(opencode-web-runtime.ts, factory guards), re-checks only two of the resolver's
conditions: subscription provider and `registerCellState !== "CONFIRMED"`. It never
checks: route-table membership (the `route` is a caller-supplied object — any caller
can fabricate `{providerId:"anthropic", registerCellState:"CONFIRMED", …}` literals),
EU residency (`euEligible` vs tenant), founder cap (`capWithinLimit`), or that
`route.billingModel` matches the selected `authMode`. Property-fails shape:
precondition (factory throws for UNVERIFIED/subscription) holds, property (only a
resolved, residency- and cap-checked route can spawn) fails for residency/cap/billing.

Dissent: this dissents from the settled design-validity ruling recorded in the brief
("Guard 1 must be ONE mechanism — factory gated on `resolveOpencodeRoute`"). The PR
ships the discrepancy it itself documents. Fix: factory calls
`resolveOpencodeRoute(OPENCODE_PRODUCTION_ROUTES, request)` and spawns only
`resolution.route`; delete the subset re-check.

## SEC-02 (P1) Guard 2 deny census is wired only in tests, and governs the wrong process

`buildAgentSandboxConfig` honours `opts.opencodeCredentialEnvVars` /
`opts.opencodeDenyReadRoots` (agent-runner-sandbox-config.ts, census concat and
denyRead spread), but no production caller passes either opt (grep: only
opencode-credential-gauntlet.test.ts passes them, manually). Worse, that sandbox
config shapes the Claude Agent SDK process; the OpenCode transport spawns its own
host subprocess (`createOpencodeRunTransport` → launcher → `child_process.spawn`)
whose internal Bash/tool subprocesses inherit the OpenCode process env — including
the real key on `env`-shape routes — and nothing in this diff applies the deny
census or denyRead to that process tree. The gauntlet test therefore passes in the
property-fails form: the test hands the config the opts production never hands.
`/proc/<pid>/environ` of the OpenCode process and of its tool children is likewise
unaddressed (plan admits the bwrap question is unmeasured; the code currently has
no mechanism at all, measured or not). Today this is inert (no prod caller, flag
off, synthetic-only). It must block any enablement wiring until the deny is applied
to the process that holds the key, or proxy-shape-only is enforced for real keys.

## SEC-03 (P1) Tenant-root path traversal + recursive-delete primitive

`createOpencodeTenantRoots(base, tenantKey)` does `join(base, tenantKey)` with no
validation (opencode-launcher.ts, `createOpencodeTenantRoots`), and
`eraseOpencodeTenantRoots` runs `rmSync(join(roots.home, ".."), {recursive:true})`.
`tenantKey: ""` or `"."` makes the erase target the entire tenant base (default
`/tmp` in opencode-web-runtime.ts — recursive delete of everything the host created
there); `"../x"` escapes the base for both the 0700 create and the recursive erase.
Today `tenantKey` defaults to the authenticated `userId` (UUID-shaped, safe), but
it is an exported option threaded through `OpencodeWebRuntimeOptions.tenantKey` and
`OpencodeRunTransportOptions.tenantKey` with no shape check, and erase is reachable
from the transport's public `erase()` verb. This is the real hit behind the
path-join-traversal semgrep findings in the launcher (test-file hits are tmpdir
fixtures — see SEC-09). Fix: validate `tenantKey` (`/^[A-Za-z0-9_-]+$/`, reject
`.`/`..`/separators), resolve and assert the tenant root is strictly inside `base`,
and erase the resolved tenant root only.

## SEC-04 (P2) Binary resolution: env-override priority and unpinned fallback defeat the pin

`resolveOpencodeBinary` (opencode-launcher.ts) tries `options.env.OPENCODE_BIN`
first, then the pinned `/usr/local/bin/opencode`, then unpinned `/usr/bin/opencode`.
The one production call site passes no env, so today `OPENCODE_BIN` is ignored —
but the exported resolver's contract makes env-first the default a future wiring
will reach for, and an env-controlled binary executes with the tenant credential in
its environment (credential theft by binary substitution). The `/usr/bin/opencode`
fallback silently runs an unversioned, unchecksummed binary in place of the probed
2.5.1 whose config shapes the adapter depends on. Fix: drop the env candidate (or
require the env value to equal the pinned path), drop the `/usr/bin` fallback, and
fail closed typed — the error path already exists.

## SEC-05 (P2) Route strings reach env/config/argv unvalidated; endpoint assertion is dead code

Route fields are typed `string` and flow verbatim into security-sensitive sinks with
no validation anywhere: `credentialEnvVar` becomes a child-env key
(`env[route.credentialEnvVar] = …`, buildOpencodeEnvironment) — a future data-flip
row naming `PATH`, `HOME`, or `LD_PRELOAD` clobbers the pinned launcher env (env
assignment order puts the credential assignment last); `proxyBaseUrl` is written
verbatim as the custom provider `baseURL` (writeOpencodeProxyTenantConfig) with no
loopback/https/allowlist check, although `assertOpencodeEndpoint` exists and is
called by nobody; `egressHosts` is likewise never asserted on the spawn path;
`writeOpencodeProxyTenantConfig` itself has no caller, so proxy-shape routes
currently spawn with a placeholder and no provider config. DC-10 says register
cells flip as data — the validation must therefore live in code, not in review of
each flip. Fix: one `validateOpencodeRoute` (env-var name regex + reserved-name
denial, provider/model consistency, `assertOpencodeEndpoint(proxyBaseUrl, […egressHosts])`
for proxy shape) invoked by the resolver/factory, and either wire the proxy config
writer into spawn or delete it until wired.

## SEC-06 (P2) Subscription denial is exact-string only — normalization bypass shapes

`isSubscriptionProvider` is an exact `includes` on the raw string
(opencode-route-config.ts). `"OpenCode"`, `"opencode-go "`, `"OPENCODE"` do not
match. Today provider ids come from the frozen route table, so this is not directly
attacker-reachable; but the custom-provider probe path (DC-7) introduces
server-generated provider ids, and the factory trusts a caller-supplied route
object (SEC-01), so the denial's robustness matters exactly where ids stop being
table literals. The same gap applies to the `providerId` embedded in `modelId`:
nothing checks `modelId` starts with `providerId + "/"`, and
writeOpencodeProxyTenantConfig derives the model key by slicing
`providerId.length + 1` characters — a mismatched pair silently manufactures a
wrong provider/model binding. Fix: normalize (trim + lowercase) before the denial
check and assert model/provider prefix consistency in the SEC-05 validator.

## SEC-07 (P3) Dockerfile pin: build-ARG override desyncs from the code pin; test is static-text only

The install is integrity-checked (`curl -fsSL` of the versioned release asset →
`sha256sum -c` against `OPENCODE_SHA256` → install to `/usr/local/bin/opencode`) —
sound as far as it goes. But version and SHA are build `ARG`s: a build invoked with
overriding `--build-arg` values produces an image whose binary differs from
`OPENCODE_BINARY_VERSION/SHA256` in route-config, while
test/opencode-binary-pin.test.ts passes because it regexes the Dockerfile text, not
the built artifact; and nothing at runtime attests the executed binary's version.
The checksum also authenticates nothing about provenance (integrity against a
value transcribed from the same release a
...[truncated 4123 chars]