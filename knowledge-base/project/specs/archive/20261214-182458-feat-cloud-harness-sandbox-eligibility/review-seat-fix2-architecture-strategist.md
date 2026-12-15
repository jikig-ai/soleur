SEAT architecture-strategist verdict=0/1/1

# Round-2 targeted re-check — architecture-strategist — PR #14165

Head: `551a9e5e73` · Range: `e1944d667c..HEAD` · Scope: the five fix-round
repros only (composition boolean, qualification optionality, C4 edges, binary
fallback, dead enumerator). Counts below = remaining issues on those repros.

## Repro results

### FIXED — Composition boolean (prior P1-1, boolean arm)

The caller-supplied `opencodeEnabled: boolean` gate is gone. Composition now
registers `factories.opencode` only when handed a resolver-minted branded
verdict: `opencodeTransport && opencodeAuth && isOpencodeRouteVerdict(options.opencodeVerdict)`
(`agent-engine-adapter-composition.ts:19,33`). The brand is a module-private
`WeakSet` populated only at the mint site in `resolveOpencodeRoute`
(`opencode-route-config.ts:227-232,316-318`), so a boolean, literal, spread, or
JSON look-alike is not a member. The transport re-checks the same brand before
spawn (`opencode-code-adapter.ts:357-359`, `denySpawn("verdict_invalid", …)`),
and the web-runtime now resolves by provider/model/billing ids against the
production table and passes the resolution through
(`opencode-web-runtime.ts:125-132,201-207`). The composition test pins the
rejection: boolean and forged `{ok:true, route}` verdicts yield no opencode
factory; only `mintedVerdict()` registers
(`test/agent-engine-adapter-composition.test.ts:52-55`). Composition alone no
longer legitimizes enablement.

### FIXED — C4 edges (prior P2-2)

The built credential-proxy component and its two edges are gone. The container
description now states the loopback proxy "is PLANNED, not built (#14182)",
with proxy-shape carrying only a non-secret placeholder, and an explicit
comment records that no Credential Proxy component is drawn
(`model.c4:229,242-244`); no `opencodeLauncher -> opencodeCredentialProxy ->
egressForwarder` edges remain. The adapter→route-config edge is reworded to
match the code — web-runtime resolves ids against the production table and
the transport spawn re-checks the branded verdict (`model.c4:526`) — and both
clauses now have code support: resolution at `opencode-web-runtime.ts:125`,
brand re-check at `opencode-code-adapter.ts:357`, with the adapter importing
from route-config (`opencode-code-adapter.ts:16-23`). ADR-349 §3's proxy
statement is covered by the ADR's `adopting`/target-state status note
(`ADR-349…md:16`). The diagram no longer certifies an unbuilt component as
built.

### FIXED — Binary fallback (prior P2-3)

Pin-only resolution per ADR-349 §5: `resolveOpencodeBinary` resolves the
single pinned candidate (`options.binaryPath ?? OPENCODE_BINARY_PATH`) and
throws typed `opencode_binary_unavailable` with
`resolvedCandidates: [candidate]` on absence (`opencode-launcher.ts:192-211`).
No `OPENCODE_BIN` env-first override and no `/usr/bin/opencode` fallback
remain in server code (grep: only the docstring negation and the test pinning
their absence, `test/opencode-launcher.test.ts:151-159`). The code path the
ADR forbids is deleted, not merely reworded.

### P2-1 — Qualification optionality still not fixed (prior P2-1)

Unchanged in substance: `createReviewedEngineAdapter` consults
`registry.resolve` only when a `selection` is supplied and otherwise falls
back to `registry.get`, checking only `enabledFor*Runs`
(`agent-engine-adapter-factory.ts:18-25,33-34`). Dispatch still supplies a
selection only via the optional `egress` field
(`agent-engine-dispatch.ts:141,162-168`), and the egress requirement still
fires only for `codex` (`agent-engine-dispatch.ts:103-107`). For opencode, the
ordinary dispatch paths therefore never consult the recorded qualification
(expiry, capabilities, authMode/dataClass); `enabledForNewRuns: false` remains
the only thing masking the gap. Flipping the enable flag alone would still
activate a selection-less path — qualification does not gate dispatch.

### P3-1 — Dead enumerator still not fixed (prior P3-1, enumerator arm)

`enumerateResolvableOpencodeRoutes` (`opencode-route-config.ts:324-339`) still
has no production caller: grep across `apps/web-platform` returns only the
definition and `test/opencode-route-config.test.ts:51,88`. The settings
surface that the enumeration was for now uses the sibling summary instead
(`describeOpencodeEligibility`, `app/api/dashboard/settings/agent-engine/route.ts:43`),
leaving the enumerator as exported, tested, unconsumed mechanism. (The
companion "dependency-free" header arm is fixed: the module now has no imports
and the claim at `opencode-route-config.ts:2-4` holds.)

## Not verified:

- No test suites run by this seat (static repro re-run only; run discipline).
  Test pins cited above were read, not executed.
- Full round-2 diff file list/stat (no `git diff` run — guard
  `unsupported-harness`); findings scoped to the five named repros and the
  files they touch.
- `model.likec4.json` regeneration state vs `model.c4`.
- Whether a production caller of the web-runtime factories exists outside
  `apps/web-platform` (grep covered that tree; hits are definitions + tests).
WROTE knowledge-base/project/specs/feat-cloud-harness-sandbox-eligibility/review-seat-fix2-architecture-strategist.md
