SEAT security-sentinel verdict=0/0/1

# Round-2 targeted re-check — PR #14165 (FIX-SEC-01/02/04/05)

Head `551a9e5e73`; range `e1944d667c..HEAD` (258164301b + docs 551a9e5e73).
Counts = remaining issues in the round-2 range only. Each prior repro was
re-run live against the fixed tree (suites + a throwaway bun repro script,
since deleted; outputs quoted below).

Suites (foreground, one call): `npx vitest run` over opencode-web-runtime,
opencode-launcher, opencode-route-config, opencode-credential-gauntlet →
4 files / 54 tests passed.

## Closed (repro re-run)

- **FIX-SEC-01 closed (singleton tautology).** The caller-supplied route
  OBJECT input is gone: `OpencodeWebRuntimeOptions` now takes ids
  (`providerId`/`modelId`, opencode-web-runtime.ts:39-40) and the factory
  resolves them against `options.routeTable ?? OPENCODE_PRODUCTION_ROUTES`
  (:92, :125-132) — membership is no longer satisfied by construction.
  Live pin: test "#14182 a caller-fabricated route OBJECT is not accepted:
  ids resolve against the production table (route_missing)"
  (opencode-web-runtime.test.ts) passes in the run above. The remaining
  `routeTable` field is a labelled test seam (:41-43); grep shows no
  non-test caller passes it. All other Guard-1 conditions stay in the one
  resolver (residency fail-closed :307-308, cap :309, env-shape :310-315,
  subscription :288, register :299).
- **FIX-SEC-04 closed (binary fallback).** `resolveOpencodeBinary`
  (opencode-launcher.ts:198-211) resolves the pinned
  `OPENCODE_BINARY_PATH` only — no `OPENCODE_BIN` env candidate (the `env`
  opt is deleted), no `/usr/bin/opencode` fallback (`BINARY_CANDIDATES`
  deleted), typed `opencode_binary_unavailable` otherwise. Live repro:
  `resolveOpencodeBinary({exists: p => p === "/usr/bin/opencode"})` →
  throws `opencode_binary_unavailable`, `resolvedCandidates:
  ["/usr/local/bin/opencode"]`. Launcher pin-only test passes.
- **FIX-SEC-02 closed (deny-read opt) via the offered alternative.** The
  `opencodeDenyReadRoots` opt is DELETED from `buildAgentSandboxConfig`
  (agent-runner-sandbox-config.ts:475-481) and the over-claiming comment
  ("are deny-read for opencode runs") is removed with it; the launcher
  helper `opencodeDenyReadRoots()` is also deleted. Grep: only the two
  deletion-notice comments remain (builder + gauntlet test). The residual
  is recorded in opencode-adapter-design.md:73 (wire deny-read derivation
  at the seam that owns the tenant base when the prod caller lands). No
  test-only mechanism masquerading as production wiring remains.

## FIX-SEC-05 (P3, remaining) credentialEnvVar + model/provider prefix still unvalidated

Both halves of the repro still execute live on the fixed tree:

1. `buildOpencodeEnvironment` still assigns `env[route.credentialEnvVar]`
   last, after the pinned PATH/HOME, with no env-var-name regex and no
   reserved-name denial (opencode-launcher.ts:187-188). Live repro with
   `credentialEnvVar: "PATH"`: child `PATH` becomes the credential value
   (`opencode-proxy-placeholder` under proxy shape) instead of the pinned
   `/usr/local/bin:/usr/bin:/bin`.
2. `resolveOpencodeRoute` still never asserts `modelId` starts with
   `providerId + "/"` (opencode-route-config.ts:291-297 matches normalized
   provider and exact modelId separately; no `startsWith` in the resolver).
   Live repro: a CONFIRMED proxy row `{providerId:"anthropic",
   modelId:"openai/gpt-5", …}` resolves `ok:true` for
   `{providerId:"anthropic", modelId:"openai/gpt-5"}` — a lease checked
   against `anthropic` binds to a model string naming `openai`.

No `validateOpencodeRoute` was added in the round-2 diff (route-config
diff is brand/residency/perf only). Held at P3, not P2: production routes
are frozen code literals, env-shape (real-key placement) is denied at the
resolver, the clobbering value today is only the proxy placeholder, and
there is still no production caller of the factory. It becomes live the
moment a data-flip row (DC-10) or a prod `routeTable` wiring supplies a
poisoned literal — a validator at the resolver is the one-line-class fix
prior prescribed. Anchors: opencode-launcher.ts:187,
opencode-route-config.ts:291-297.

## Not verified:

- SAST receipt for the round-2 range was not re-run in this seat; no
  clean-scan claim is made (dispositions of any scanner findings are the
  lead's battery, not re-derived here).
- `binaryPath`/`routeTable` test seams: verified by grep that no non-test
  caller passes them today; whether a future prod wiring accidentally
  threads them through `createOpencodeWebEngineFactoriesForBinding`
  (opencode-web-runtime.ts:221-222 spreads runtime) is a wiring-time
  review point, not exercised now (no prod caller exists).
- Real-sandbox gauntlet, `/proc/<pid>/environ` exposure of the proxy
  placeholder, and built-image binary attestation: not run (declared
  residuals; no binary/image in this environment).
- The `agent-sandbox-credential-deny` suite from round 1 was not re-run
  (its subject — env census derivation — is unchanged in this range apart
  from the memoization at agent-runner-sandbox-config.ts:32-35, read but
  not separately executed).
- SEC-07 onward from the original report: still out of scope for this
  targeted re-run (brief limited to FIX-SEC-01/02/04/05).
