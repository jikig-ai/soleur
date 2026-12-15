SEAT user-impact-reviewer verdict=1/1/0

# Fix-round re-run — PR #14165 (HEAD e1944d667c, range 5c3d1b2c73..HEAD)

Re-ran prior repros UI-1..UI-5 against the fixed tree. Verdict counts only
remaining issues in the fix diff. Suites rerun in one foreground call:
`vitest run test/opencode-route-config.test.ts test/opencode-web-runtime.test.ts
test/opencode-code-adapter.test.ts test/opencode-launcher.test.ts` — 4 files,
54 tests passed, rc=0. UI-1 additionally re-run with a direct bun repro script
(importing `createOpencodeWebEngineFactories` from the fixed tree).

## [FINDING 1] UI-1 residual (P1) — residency fail-open when `euTenant` omitted

Artifact: EU tenant code/workspace payload dispatched to a residency-ineligible provider (`route.euEligible: false`, e.g. xai/deepseek rows).
Vector: factory now calls the single resolver (`opencode-web-runtime.ts:94-101`), and billing-model mismatch is checked at `:124-127` — but `euTenant` remains an optional caller-supplied boolean (`opencode-web-runtime.ts:39`), forwarded as-is (`:98`), and the resolver denies residency only when the flag is explicitly true (`opencode-route-config.ts:268`, `if (request.euTenant && !route.euEligible)`). No production caller in `apps/web-platform/server` derives `euTenant` from the tenant/workspace record (grep: only the option declaration and pass-through match). Repro executed: CONFIRMED, `euEligible:false`, proxy-shape, `capWithinLimit:true` route with `euTenant` omitted → factory constructed (`opencode` factory = function); same call with `euTenant:true` → throws `opencode_route_unavailable` / `residency`. A flip-time wiring that omits the flag therefore dispatches an EU tenant's payload to an ineligible provider — the original UI-1 vector, narrowed to the omission path (cap got fail-closed absent-deny at `:269`; residency did not).
Plan section coverage: UNCOVERED on the omission path (test-covered only when the caller sets `euTenant:true`; no factory-level residency test exists — `opencode-web-runtime.test.ts` has none).
Recommendation: make residency fail-closed like cap — require an explicit tenant-residency derivation at the factory boundary (deny absent/unknown residency for non-`euEligible` routes, or derive `euTenant` from the workspace record inside the production caller) and add a factory-level residency test.

## [FINDING 2] UI-3 residual (P2) — session DB deny-read still unwired; teardown still does not erase

Artifact: `opencode.db`, session transcripts and logs under per-tenant HOME/XDG roots.
Vector: `opencodeDenyReadRoots(roots)` (`opencode-launcher.ts:95-97`) still has no production caller — grep across `apps/web-platform` finds it only in `test/opencode-credential-gauntlet.test.ts:195-196`; neither `opencode-code-adapter.ts` nor `opencode-launcher.ts` references sandbox/denyRead/bwrap, and the web runtime spawns OpenCode directly with node `spawn` (`opencode-web-runtime.ts:132-140`). The Claude-path sandbox builder opt (`opencodeDenyReadRoots` in `agent-runner-sandbox-config.ts`) therefore never reaches the OpenCode spawn path: the tenant's own Bash tools run in the host-spawned process under the same HOME and can read the session store. Erase itself improved (kill + await exit before delete, `opencode-code-adapter.ts:364-376`), but `dispose()` (`:377-380`) only kills live processes and never erases tenant roots — deletion still happens only on explicit `erase()`, not on run teardown.
Plan section coverage: UNCOVERED (seam exists and is test-exercised via the Claude sandbox builder; production OpenCode wiring absent).
Recommendation: wire deny-read (or an equivalent forked/bwrap sandbox) into the actual OpenCode spawn path and erase tenant roots at session teardown (`dispose()`), before any customer-data enablement.

## Fixed in the fix diff (re-run, no remaining finding)

- UI-2 env key inheritance — FIXED. Env-shape routes are denied fail-closed at the resolver (`opencode-route-config.ts:270-275`, against the empty `OPENCODE_ENV_SHAPE_GAUNTLET_APPROVED_PROVIDERS` set at `:70`) and again at spawn in the adapter (`opencode-code-adapter.ts:293-298`); proxy-shape routes place only `OPENCODE_PROXY_PLACEHOLDER` in env (`opencode-launcher.ts:138-139`) and a proxy route without `proxyBaseUrl` is refused at spawn (`opencode-code-adapter.ts:299-302`). The real key-carrying env path is unreachable until a gauntlet approval exists.
- UI-4 BYOK cap — FIXED. Absent cap now denies for every billing model (`opencode-route-config.ts:269`, `capWithinLimit !== true`), and the factory routes through the resolver (`opencode-web-runtime.ts:94-101`); factory test at `opencode-web-runtime.test.ts:97-99` asserts absent-cap BYOK throws `cap_exceeded`. No uncapped BYOK dispatch remains reachable by omission.
- UI-5 fixture modelIds — FIXED. `isFixtureOpencodeModelId` (`opencode-route-config.ts:234-236`) refuses empty and `-fixture`/`-fixture#…` modelIds on any resolved route (`:265-267`), so a CONFIRMED flip of the shipped `*-fixture` production rows fails closed with `fixture_model` instead of stranding sessions mid-run; covered by `opencode-route-config.test.ts:128-137`.

Not verified:
- UI-6 (unsanitized tenantKey → recursive erase) not re-run — outside this seat's re-run scope (UI-1..UI-5); not counted in the verdict.
- Real-sandbox/decoy gauntlet not run (recorded NOT RUN upstream); UI-2 verdict rests on the code-level fail-closed env denial, not a gauntlet pass.
- No production caller of `createOpencodeWebEngineFactories` exists yet, so flip-time wiring of `euTenant`/`capWithinLimit` in a future enablement PR was assessed from the factory contract and the executed omission repro, not from a live caller.
