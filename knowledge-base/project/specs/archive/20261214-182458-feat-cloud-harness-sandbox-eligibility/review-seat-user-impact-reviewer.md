# User-impact review — PR #14165 (5c3d1b2c73)

Plan threshold verified verbatim: `single-user incident` (plan frontmatter +
`## User-Brand Impact`, lines 176–181). Section is concrete (named artifacts:
tenant provider key, EU tenant code, promised model, banned key), not generic
boilerplate — passes the Step-5 rejection screen. Findings below are modes the
section names but the diff does not actually mitigate in the production path,
plus modes it does not name. Today every mode is latent: flag OFF, registry
`enabledForNewRuns/ExistingRuns: false`, synthetic-only qualification,
`dataClass: "customer"` refused, all production routes non-CONFIRMED, and no
production caller wires `OPENCODE_PRODUCTION_ROUTES`/`resolveOpencodeRoute`
into a factory (both appear only in tests). Latency is not mitigation: the
enablement flip this PR builds toward (cell → CONFIRMED + flag on) activates
the paths below as written.

Roles traced: existing Claude-code app user (flag-off cohort); BYOK key owner;
Model-1 (Soleur-key) billed customer; EU-residency tenant; synthetic-gauntlet
operator. No anonymous/prospect surface in the diff.

## UI-1 (P1) Residency and billing-model checks exist only in a test-only resolver

Artifact: EU tenant code/workspace payload; Model-1 vs BYOK billing.amount.
Vector: `resolveOpencodeRoute` (euTenant→euEligible residency deny, cap check,
exact provider/model/billing match — `opencode-route-config.ts:200-223`) has no
production caller. The production factory `createOpencodeWebEngineFactories`
re-checks only subscription-provider, register state, customer data class, and
auth-mode-vs-provider-mode (`opencode-web-runtime.ts:63-86`): it never checks
`route.euEligible`, never checks `route.billingModel` against `authMode`, and
trusts a caller-supplied `route` object ("already resolved enabled"). The
route table contains `euEligible: false` rows (xai, deepseek). A conforming
enablement flip (cell CONFIRMED) therefore dispatches an EU tenant's payload
to a residency-ineligible provider, contradicting the plan's "enforced in code
at dispatch" (Property 5) and "impossible by construction" (Observability).
Plan section coverage: UNCOVERED in the production path (unit-test-covered in
the resolver only).
Recommendation: gate the factory on `resolveOpencodeRoute` as the single
Guard-1 mechanism (settled design-validity ruling; dissent recorded here per
brief) and delete the subset re-check.

## UI-2 (P1) Real keys in the OpenCode process environment on env-shape routes

Artifact: tenant BYOK `api_key.token`; DeepSeek Model-1 Soleur key.
Vector: `buildOpencodeEnvironment` places the real `lease.accessToken` in the
process env for every `credentialShape: "env"` route — all BYOK rows
(anthropic/openai/xai) plus the DeepSeek Model-1 row
(`opencode-launcher.ts:95-96`, `opencode-route-config.ts:92,118,157,170`).
The web runtime spawns OpenCode directly with node `spawn`
(`opencode-web-runtime.ts:94-100`); the Claude-path env census/deny in
`agent-runner-sandbox-config.ts` does not scrub OpenCode's own Bash-tool
subprocesses, which inherit the parent env — prompt-injected code reads the
key via env dump or `/proc/<pid>/environ`. The plan names exactly this vector
and claims proxy/broker injection (DC: proxy-first), but the shipped BYOK
shape is env, and the real-sandbox gauntlet that would measure it is recorded
NOT RUN (the CI gauntlet test checks name-set equality against the Claude
sandbox census, not OpenCode's tool env on the host-spawn path).
Plan section coverage: UNCOVERED for the env-shape enablement path.
Recommendation: make every production row proxy-shape (placeholder in env,
loopback injector holds the key), or gate env-shape rows off until the
real-sandbox decoy gauntlet on the actual spawn path passes.

## UI-3 (P2) Session DB/transcripts store is deny-read only as an unwired seam

Artifact: `opencode.db`, session transcripts and logs under per-tenant
HOME/XDG roots (may persist env-derived key material and proxied transcripts).
Vector: `opencodeDenyReadRoots` + `opencodeDenyReadRoots` sandbox opt exist
(`opencode-launcher.ts:53-55`, sandbox-config opt-in), but no production
caller passes them on the OpenCode spawn path; the store sits under a
host-spawned process's tenant HOME, readable by the tenant's own tools.
Deletion happens only on explicit `erase()` (`eraseOpencodeTenantRoots`),
not on run teardown — the plan's "deleted with the run root on
erase/teardown" overstates the wiring.
Plan section coverage: UNCOVERED (seam exists, wiring does not).
Recommendation: wire deny-read roots (or a bwrap/forked sandbox) into the
actual OpenCode spawn path and erase tenant roots at session teardown, before
any customer-data enablement.

## UI-4 (P2) BYOK cap check passes when absent; factory checks no cap at all

Artifact: `billing.amount` charged to the tenant's own provider key.
Vector: resolver denies BYOK only when `capWithinLimit === false` explicitly;
absent ("not yet checked") passes for BYOK while it denies for Model-1
(`opencode-route-config.ts:220-221`), and the factory checks no cap. The
Model-1 provider does pre-check its cap (`opencode-credential-provider.ts:116`),
but a BYOK/tenant-key run has no equivalent wired check: a runaway loop
charges the tenant's key uncapped and risks the vendor ban the plan names as
stranding work. The plan's cost-surprise consequence is named; the BYOK
mitigation is not in the diff.
Plan section coverage: UNCOVERED for BYOK money.
Recommendation: deny-by-default cap semantics for both billing models at the
single Guard-1 chokepoint, with the cap wired from the same operator-set
source as Model-1.

## UI-5 (P2) Fixture modelIds flip straight into production dispatch

Artifact: promised model (`route.modelId`) and the in-flight session.
Vector: every production row carries a `*-fixture` modelId passed verbatim to
`-m` (`opencode-route-config.ts:73,86,99,112,125,138,151,164`). A cell flip
to CONFIRMED without a modelId rewrite (nothing in code distinguishes them)
dispatches a nonexistent model: the run fails with a sanitized generic
provider error mid-session — fail-closed dead-end stranding the user's work,
with no `ROUTE_UNAVAILABLE`-grade signal. Silent substitution to a different
model is correctly impossible (exact-match resolver, no fallback); the
stranding failure is the residue the plan names without a code guard.
Plan section coverage: consequence named, mitigation UNCOVERED.
Recommendation: a factory/resolver guard rejecting fixture-shaped modelIds
on any CONFIRMED route, so the flip PR fails in CI until real modelIds land.

## UI-6 (P3) Unsanitized tenantKey reaches recursive erase

Artifact: sibling tenant's workspace roots on the shared host/`/tmp` base.
Vector: `createOpencodeTenantRoots` joins caller-supplied `tenantKey`
unsanitized (`opencode-launcher.ts:32-33`) and `eraseOpencodeTenantRoots`
`rmSync`s that path recursively (`:49-51`); web-runtime defaults
`tenantKey` to `userId` and `tenantBase` to `/tmp` (`opencode-web-runtime.ts:89-90`).
A key containing `../` escapes the tenant root for both placement and erase.
Plan section coverage: UNCOVERED (plan does not name tenant-key-as-path).
Recommendation: validate/allowlist the tenant key (or hash it) at root
creation and refuse erase paths outside the tenant base.

## Covered (mitigated in diff, no finding)

- Existing Claude users, flag-off: default OFF in `.env.example`, registry
  disabled for new/existing runs, additive-only sandbox opts, Dockerfile
  additive — no behavior change.
- Subscription-billed provider (`opencode`, `opencode-go`): denied in both
  resolver and factory despite the resolver gap in UI-1.
- Silent wrong-model substitution: exact provider/model/billing match, no
  fallback engine or credential mode, `--auto` never emitted, auth-mode
  mismatch throws.
- Model-1 unconfigured / over-cap: fail-closed provider errors (no silent
  BYOK fallback); customer data class refused at the factory; synthetic-only
  qualification recorded.
- Key in argv/logs/errors: `--standalone` hard-coded, key never in argv,
  stderr drained/discarded, errors sanitized to a code — these vectors stay
  covered even where UI-2/UI-3 are not.
