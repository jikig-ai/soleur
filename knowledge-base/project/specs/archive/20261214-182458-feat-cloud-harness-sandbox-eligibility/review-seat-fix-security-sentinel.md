SEAT security-sentinel verdict=0/2/2

# Fix-round re-check — PR #14165 (SEC-01..06 from prior seat report)

Head `e1944d667ccf19b5575b92d63f821952382a98d8`; fix range
`5c3d1b2c739d7729a290b9b9c7abb83d8922d867..HEAD` (e381cf48d5 + e1944d667c).
Scan receipt (fix range, given, not re-run): `SOLEUR_REVIEW_SCAN_GATE ok
engine=semgrep files=20 rules=221 findings=25` — not a clean-scan claim under
the seat protocol (findings=25 ≠ 0); dispositions of those 25 were not in scope.
Verdict counts remaining issues in the FIX diff only. Targeted suites re-run
foreground: `npx vitest run` over opencode-route-config, opencode-launcher,
opencode-web-runtime, opencode-credential-gauntlet, agent-sandbox-credential-deny
→ 5 files / 57 tests passed (see Not verified for one non-reproducing first-run
failure). Prior report file truncates mid-SEC-07 in-tree; scope here is SEC-01..06
per brief.

## Closed (repro re-run against fixed tree)

- **SEC-03 closed.** `opencodeTenantSegment` (opencode-launcher.ts:35-47)
  rejects empty/`.`/`..`/separators/NUL and hashes the key to a 16-hex segment;
  `createOpencodeTenantRoots` requires an absolute base (:56-61); `eraseOpencodeTenantRoots`
  proves the resolved target strictly inside the resolved base before `rmSync`
  (:85-92). Prior repro shapes (`tenantKey:""`, `"."`, `"../x"`, erase of base)
  now throw typed errors. Launcher suite passes incl. evil/outside erase cases.
- **SEC-06 normalization closed.** `normalizeOpencodeProviderId` trims +
  lowercases (opencode-route-config.ts:60-62); `isSubscriptionProvider`
  compares normalized forms (:225-230); resolver normalizes request and route
  provider ids (:254-257). `"OpenCode"`, `"OPENCODE_GO "`, `" opencode-go "`
  now deny — route-config test row 3 pins exactly this and passes. The
  model/provider-prefix aspect of SEC-06 is not closed; it is folded into
  FIX-SEC-05 below (no `startsWith` check exists in the resolver).
- **SEC-02 credential half closed.** Env-shape delivery is now denied by
  construction at both gates: resolver refuses `credentialShape==="env"`
  unless the provider is in `OPENCODE_ENV_SHAPE_GAUNTLET_APPROVED_PROVIDERS`
  (opencode-route-config.ts:70,270-275; set is empty), and the adapter
  re-denies at spawn (opencode-code-adapter.ts:293-298, normalized compare).
  Real keys therefore cannot enter the OpenCode process env on any current
  path — the proxy-shape-only alternative from SEC-02 is enforced. The Guard-2
  env census is now derived inside `buildAgentSandboxConfig` from
  `OPENCODE_PRODUCTION_ROUTES` (agent-runner-sandbox-config.ts:786-795 via
  `deriveOpencodeCredentialEnvVars`, agent-auth-env-vars.ts:40-46), not from a
  caller/test-only opt.
- **SEC-05 endpoint/proxy-writer halves closed.** `assertOpencodeEndpoint`
  is invoked on the spawn paths (opencode-code-adapter.ts:303-307;
  opencode-launcher.ts:227-229 with the route endpoint wired at
  opencode-web-runtime.ts:165-167), and proxy routes without `proxyBaseUrl`
  deny at spawn (adapter:299-302). `writeOpencodeProxyTenantConfig` no longer
  exists anywhere under apps/web-platform (grep: no matches) — the
  delete-until-wired alternative was taken.

## FIX-SEC-01 (P2, residual of SEC-01) Guard-1 membership is tautological in the factory

`createOpencodeWebEngineFactories` resolves against a singleton list built
from the candidate itself — `resolveOpencodeRoute([options.route], {providerId:
options.route.providerId, modelId: options.route.modelId, billingModel:
options.route.billingModel, ...})` (opencode-web-runtime.ts:94-101) — and
spawns `resolution.route` (:112). Every other SEC-01 condition is now enforced
by the one resolver (register, residency :268, cap :269, billing identity
:259 + authMode match web-runtime:124-127, subscription :252, env-shape
:270-275), so this is downgraded from P1. But route-table membership — the
condition that distinguishes a reviewed production route from a fabricated
`{providerId:"anthropic", registerCellState:"CONFIRMED", credentialShape:"proxy", …}`
literal — is satisfied by construction for any caller-supplied object. The
prior report's prescription was `resolveOpencodeRoute(OPENCODE_PRODUCTION_ROUTES,
request)`; the binding entry point still threads a caller-supplied `route`
through (opencode-web-runtime.ts:180-191) and no production caller exists yet
(grep: tests only), so the membership anchor remains unimplemented exactly
where DC-10 data-flip wiring will land. Anchor: opencode-web-runtime.ts:94.

## FIX-SEC-04 (P2, unchanged) Binary resolution still env-first with unpinned fallback

`resolveOpencodeBinary` still prepends `options.env.OPENCODE_BIN`
(opencode-launcher.ts:157-159) and falls back to `/usr/bin/opencode`
(`BINARY_CANDIDATES`, :143) — identical to pre-fix HEAD (verified against
`5c3d1b2c…:opencode-launcher.ts:131,146`). The one production call site passes
no env (opencode-web-runtime.ts:160), so the env candidate is inert today,
but the exported resolver's contract is unchanged and the `/usr/bin` fallback
is live whenever the pinned `/usr/local/bin/opencode` is absent: an
unversioned, unchecksummed binary then executes in place of the probed pin.
Prior prescription (drop env candidate and `/usr/bin` fallback, fail closed
typed) was not applied; the launcher tests pin only the happy path
(test/opencode-launcher.test.ts:133-139). Anchors: opencode-launcher.ts:143,
opencode-launcher.ts:157-159.

## FIX-SEC-02 (P3, residual of SEC-02) denyRead roots for opencode tenant roots still test-only

The comment at agent-runner-sandbox-config.ts:634-636 states per-tenant
opencode roots "are deny-read for opencode runs", but the mechanism is still
the opt-in `opts?.opencodeDenyReadRoots` (:471, :636) and grep over
apps/web-platform shows the only caller passing it is
test/opencode-credential-gauntlet.test.ts:195. The production sandbox caller
(agent-runner-query-options.ts:444-456) passes `denyReadExtra` only. Impact is
now bounded — proxy-shape-only means the roots hold no real credential (env
denied above) — but the session DB/logs/config under those roots remain
readable to sandboxed Bash in the container unless a future wiring passes the
opt, i.e. the claim verb outruns the mechanism (same shape as prior SEC-02's
test-only wiring, narrowed to denyRead). Either derive the roots inside the
builder (as was done for the env census) or drop the opt and the claim.
Anchor: agent-runner-sandbox-config.ts:636.

## FIX-SEC-05 (P3, residual of SEC-05/SEC-06) credentialEnvVar and model/provider prefix still unvalidated at sinks

No `validateOpencodeRoute` exists. `buildOpencodeEnvironment` still assigns
`env[route.credentialEnvVar] = …` last, after the pinned PATH/HOME
(opencode-launcher.ts:138-139), with no env-var-name regex and no
reserved-name denial (`PATH`, `HOME`, `LD_PRELOAD`); and the resolver never
asserts `modelId` starts with `providerId + "/"` (opencode-route-config.ts:
255-261 matches provider and exact modelId separately; grep: no `startsWith`
in the resolver). A route object naming `credentialEnvVar:"PATH"` clobbers
the pinned PATH in the child env (placeholder value under proxy shape today;
real-key placement is currently blocked by the env-shape denial, which is why
this is P3, not P2), and a mismatched provider/model pair binds a lease
checked only against `route.providerId` (adapter:287-292) to a model string
naming a different provider. Both gaps become live through the same
caller-supplied-route surface as FIX-SEC-01; fix is one validator invoked by
the resolver. Anchors: opencode-launcher.ts:138,
opencode-route-config.ts:255-261.

## Not verified:

- Semgrep receipt taken as given (findings=25); the 25 findings' dispositions and rules were not re-run or read.
- Prior report is truncated mid-SEC-07 in-tree (file ends at line 134 inside SEC-07); SEC-07 onward could not be re-checked and no verdict is offered on them. SEC-07 needs the full text restored before a fix-round can adjudicate it.
- First combined targeted run showed 1 failure in opencode-route-config row 3 (`subscription_provider` enumeration); the same test passes isolated and the full 5-file set passed on re-run (57/57). Flake reproduced 0/3 subsequent runs; root cause not investigated (test-design seat territory).
- Real-sandbox gauntlet / `/proc/<pid>/environ` exposure for the proxy placeholder and the OpenCode process tree itself: not run (no binary in this environment; declared residual in the design doc). Proxy-shape-only enforcement verified by code read + unit tests only.
- Built Docker image binary attestation (prior SEC-07's runtime-attestation shape): not verified — no image build run.
- No production caller of `createOpencodeWebEngineFactories` exists at HEAD (grep: tests + the ForBinding wrapper only); enablement wiring and any route-table data flip (DC-10) remain future surfaces for FIX-SEC-01/05.
- SEC-01 symptom-shape tests for residency/cap/billing via the factory were read, not re-derived; factory coverage verified through the passing web-runtime suite.
