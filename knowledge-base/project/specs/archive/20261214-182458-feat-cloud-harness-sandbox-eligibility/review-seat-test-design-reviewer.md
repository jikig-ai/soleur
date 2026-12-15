# Test-design review seat — PR #14165 (feat-cloud-harness-sandbox-eligibility)

Head `5c3d1b2c739d7729a290b9b9c7abb83d8922d867`. Scope: the 7 new suites
`apps/web-platform/test/opencode-{route-config,launcher,code-adapter,credential-provider,web-runtime,credential-gauntlet,binary-pin}.test.ts`
(52 tests) against their SUTs in `apps/web-platform/server/opencode-*.ts`,
plus edited `agent-auth-env-vars.ts`, `agent-engine-adapter-composition.ts`,
`agent-runner-sandbox-config.ts`. Plan matrices: Guard 1/Guard 2 mutation
matrices + Acceptance Criteria + Test Scenarios in
`knowledge-base/project/plans/2026-12-14-feat-opencode-cloud-sandbox-plan.md`.

Verdict counts: **P1=1, P2=3, P3=4.**

## P1

### P1-1. Guard 1 row 5 (direct-adapter census) has a proven survivor — multiline call shape stays green

`opencode-credential-gauntlet.test.ts:200-205` defines `findDirectCallSites`
*inside the test file* (not imported from any SUT) with regex
`/createOpencodeCodeAdapter\(/`, and `:226-233` applies it to a non-recursive
`readdirSync(serverDir)` filtered to top-level `*.ts`.

Verified by probe (this seat, not trusted from the implementer claim):
planted `server/zz-mutant-bypass-probe.ts` containing
`createOpencodeCodeAdapter\n  ({} as never, {} as never)` and ran
`vitest run test/opencode-credential-gauntlet.test.ts -t 'real tree'` →
**1 passed, rc=0**. The bypass matrix row 5 promises "a planted bypass fixture
must drive the census RED"; the canonical planted fixture (`:218-222`) is a
single-line in-string literal fed to the test's own local function, which
proves the regex matches that string, not that the tree scan catches a real
call site. Survivor shapes by construction: newline before `(`, aliasing
(`const c = createOpencodeCodeAdapter`), bracket access, any file in a
`server/` subdirectory (scan is depth-1), re-export through an allowed file.

Fix direction: normalize whitespace before matching (or AST-grep), recurse
the tree, and add the multiline + subdirectory shapes as must-RED rows.

## P2

### P2-1. The composition seam registers an opencode factory with no route/qualification check, and no test covers it

`agent-engine-adapter-composition.ts:28-31` (edited in this diff) adds
`factories.opencode` whenever a transport+auth pair is supplied — no
register-cell, subscription, dataClass, EU, or credential-mode check. The
Guard-1 chokepoint lives in `createOpencodeWebEngineFactories`
(`opencode-web-runtime.ts:63-73`), but the census test *allowlists*
`agent-engine-adapter-composition.ts` unconditionally (`gauntlet:198`), so a
caller reaching `composeReviewedEngineFactories` directly bypasses every
Guard-1 check and no suite reds. `agent-engine-adapter-composition.test.ts`
exists but contains no opencode case (grep: zero hits). This is the
factory→resolver wiring seam the brief asked about: asserted at the
web-runtime *construction* layer, unasserted — and structurally open — at the
composition layer beneath it.

### P2-2. Acceptance Criterion "flag OFF ⇒ no opencode factory (test)" has no test

Plan AC: "`opencode` factory registered in `composeReviewedEngineFactories`
behind default-OFF `opencode-engine` flag; with flag OFF no opencode
subprocess can spawn (test)." The flag id exists
(`lib/feature-flags/server.ts:90,312`) but no new suite references
`opencode-engine` (grep over all 7 files: zero). `opencode-web-runtime.test.ts`
asserts factory *construction* refusals, never flag gating. Defense-in-depth
currently rests on non-CONFIRMED production cells alone.

### P2-3. Guard 1 row 3 enumerates the subscription denial list from the SUT itself — list-removal survivor

`opencode-route-config.test.ts:57` loops `OPENCODE_SUBSCRIPTION_PROVIDER_IDS`
imported from `@/server/opencode-route-config` (the SUT, `:32-35` =
`["opencode","opencode-go"]`). Deleting `"opencode-go"` from the SUT list
shrinks the loop; the test stays green while `opencode-go` routes become
resolvable — exactly the FR2 class the row exists to kill. The fixture-side
`find(...)!` at `:58` only reds if the *fixture* loses an entry, not the SUT.
Fix: literal provider-id list in the test (the outside-the-commit anchor the
plan's Guard-1 "Anchor" paragraph demands), loop over that.

## P3

### P3-1. Rows G1R1 and G2R1 are fixture/helper-level, not mirror/SUT mutations

- G1R1 (`opencode-route-config.test.ts:37`): flips a *fixture object's*
  `registerCellState` and asserts the resolver refuses. No test reads
  `vendor-confirmations/register.md` or asserts mirror↔register parity, so
  the plan's Anchor ("generation-checked against register.md… one diff cannot
  both flip a cell and weaken its guard without the parity test reddening")
  is unimplemented in this diff.
- G2R1 (`gauntlet:99-108`): asserts the test-local `assertCensusEquality`
  throws when handed a mismatched pair. It does not mutate the SUT launcher.
  (Mitigated: the main equality test at `:74` derives both sets from the real
  builders, so a launcher emitting an extra decoy-carrying name for the
  fixture route would redden it — but only for the canonical fixture route.)

### P3-2. Guard 2 census never enumerates the production route table

Every gauntlet derivation uses a hand-built fixture `route()` (`:44-50`).
`OPENCODE_PRODUCTION_ROUTES` appears only in `opencode-route-config.test.ts`
(disabled-cell assertions). When a register cell flips CONFIRMED, that route's
`credentialEnvVar` enters the lease path with no suite ever having derived
its injected set. The derivation is generic (row-5 non-canonical test proves
the class), so this is a coverage-assembly gap, not a proven leak.

### P3-3. Plan Test Scenario "property over a generated name alphabet" absent

Plan: "the injected-set derivation equals the denied-set derivation for every
provider env name the lease builder can emit, over a generated name alphabet
(property-based, unit)." No property-based test exists (grep for
fast-check/`fc.assert`: none). Rows 3+5 cover set-based derivation at two
hand-picked names; the quantified claim is untested.

### P3-4. Factory is never invoked; residency "zero spawns" unasserted at the seam

`opencode-web-runtime.test.ts:33-38` asserts only `factories.opencode` is a
function. No test invokes a returned factory or counts spawns through the
factory→resolver path. The residency AC ("typed `ROUTE_UNAVAILABLE`, zero
subprocess spawns") is asserted only at resolver level
(`opencode-route-config.test.ts:69-81`, though with a proper positive control:
same route with `euTenant:false` resolves ok). The adapter transport test
(`opencode-code-adapter.test.ts:126`) does prove decision-before-spawn
ordering and `--session` continuation — but through `createOpencodeRunTransport`
directly, bypassing the factory wiring it is meant to validate.

## Score Table (Farley, suite-level across the 7 files)

| Property | Score | Notes |
|----------|-------|-------|
| Understandable | 8/10 | Row-numbered test names map 1:1 to plan matrices (`row 1:`, `harness row 5`); gauntlet header honestly discloses the CI-arm-only scope. Test-local helpers (`assertCensusEquality`, `findDirectCallSites`) require reading the test file to know what is SUT vs harness. |
| Maintainable | 6/10 | Census regex proven shape-brittle (P1-1); subscription list imported from SUT (P2-3); binary-pin greps Dockerfile text (necessary, but exact-path pins `:31-33` will churn on any install-path change). Adding a production route breaks no test (P3-2) — maintainable in the bad sense. |
| Repeatable | 8/10 | Fixed clocks (`now: () => 1_000`), synthetic decoy secrets, mkdtemp roots cleaned in `afterEach`, env stubbed+unstubbed. No RNG, network, wall-clock assertions, or shared mutable state found. Launcher test sets one ambient env var and deletes it in `finally` (`:53-68`). |
| Atomic | 7/10 | Most tests verify one behavior. Bundled: transport test asserts FR7 order + argv + `--session` + `--auto` absence (`code-adapter:126-159`); web-runtime mode-lock bundles three directions in one `it` (`:40-51`). Failures still localize reasonably. |
| Necessary | 8/10 | Every test traces to an AC or guard row; overlap (proxy placeholder in launcher `:71` and gauntlet `:154`) is seam-vs-census, complementary not redundant. No coverage-theatre tests found. |
| Granular | 8/10 | Typed codes + reason strings asserted via `objectContaining`/`toMatchObject` throughout; expect messages carry routeId/file context. Weak spots: bare `toThrowError()` at `gauntlet:107,118` (any throw passes). |
| Fast | 9/10 | Pure vitest unit: fake processes, fake binary paths injected, no boots. Full 7-file run finished well inside the 300 s cap; gauntlet's sandbox-config builds emit log noise but cost no seconds-scale waits. No `sleep`/`waitForTimeout`/fixed delays anywhere. |
| First (TDD) | 6/10 | Unverifiable from the diff directly; credited partially because the plan's mutation matrices predate implementation and tests are row-mapped to them. No RED-commit evidence inspected. |

**Test Quality Score: 7.5 / 10 (Grade: B)**

## Top 3 Recommendations

1. **Maintainable** — `gauntlet:200-233` (P1-1): whitespace-normalize +
   recursive scan; add multiline/subdirectory must-RED fixtures. Expected
   +1 Maintainable, closes the only proven P1.
2. **Necessary/Granular** — `route-config:57` (P2-3): hard-code the
   subscription provider literals in the test so shrinking the SUT list
   reds. Expected +1 Granular.
3. **Atomic (seam coverage)** — `web-runtime:33` + composition (P2-1/P3-4):
   invoke the returned factory with a fake transport and assert dispatch
   reaches spawn only for a CONFIRMED, qualified, flag-on route; add the
   flag-OFF case (P2-2) and a composition-level refusal case. Expected
   +1 Necessary.

## Patterns Observed

Positive: sentinel-value derivation (ADR-272 method) instead of stored lists
for Guard 2; positive controls present for residency (EU-flip), census
(empty-deny arm), proxy must-PASS, and non-canonical provider names;
decision-before-spawn ordering asserted with an order log
(`code-adapter:133-148`); honest gauntlet header naming the missing
real-sandbox arm instead of implying coverage.

Anti-patterns: harness logic defined inside the test file and then tested
against itself (`findDirectCallSites`, `assertCensusEquality` throws) —
green proves the fixture, weakens the guard claim; SUT-sourced enumeration
lists (P2-3); `typeof factory === "function"` as a wiring assertion (P3-4).

## Mutation verification performed by this seat (implementer claim checked, not trusted)

Baseline: all 7 suites together, `npx vitest run …`, **rc=0**.

- **M1 (Guard 1 row 2, guard's own dispatch):** mutated
  `opencode-web-runtime.ts:63` `=== "customer"` → `=== "never-mutant"`.
  Result: exactly 1 failed / 4 passed — the row-2 test
  (`opencode-web-runtime.test.ts:53`) reds, siblings green. First attempt
  with a comment insertion broke transform (invalid instrument, discarded);
  re-run with the corrected mutant. File restored, `git diff` empty.
  **Row 2 verified.**
- **M2 (Guard 2 row 2/3 derivation):** mutated `agent-auth-env-vars.ts:44`
  filter `"env"` → `"never-mutant"` (derive returns `[]`). Result: exactly
  4 failed / 8 passed — main census equality, positive control, row 3
  set-based, harness row 5 non-canonical red; proxy, deny-read, and census
  grep arms stay green as they should. File restored, `git diff` empty.
  **Guard 2 core rows verified.**
- **M3 (Guard 1 row 5 survivor probe):** planted multiline-call file in
  `server/`, ran the real-tree census test → **passed, rc=0** (P1-1). Probe
  removed.

Rows verified by construction/inspection only (not mutated by this seat):
G1R1, G1R3 (see P2-3 — removal mutant survives by inspection), G1R4, G2R1
(helper-level), G2R4 (placeholder exact-value asserted at `launcher:77-79`).

### Pyramid

| File | Layer | Signals | Verdict | Confidence |
|------|-------|---------|---------|------------|
| `apps/web-platform/test/opencode-route-config.test.ts` | unit | vitest, pure resolver fixtures, no I/O beyond imports | PASS | high |
| `apps/web-platform/test/opencode-web-runtime.test.ts` | unit | vitest, `vi.fn` providers, `transport: {} as never` | PASS | high |
| `apps/web-platform/test/opencode-launcher.test.ts` | unit | vitest, fake child process object, injected `exists`/`spawn` | PASS | high |
| `apps/web-platform/test/opencode-code-adapter.test.ts` | unit | vitest, fake launcher/transport, in-memory streams | PASS | high |
| `apps/web-platform/test/opencode-credential-provider.test.ts` | unit | vitest, injected `load`/`now`/`capWithinLimit` | PASS | high |
| `apps/web-platform/test/opencode-credential-gauntlet.test.ts` | unit | vitest builder-level sentinel derivation over `buildAgentSandboxConfig`/`buildOpencodeEnvironment`; header states real-sandbox arm absent — no bwrap/binary run, no browser | PASS (unit CI arm; not e2e despite the name) | high |
| `apps/web-platform/test/opencode-binary-pin.test.ts` | unit | vitest, `readFileSync` text pins over Dockerfile/constants | PASS | high |

No e2e-layer file added; no `pyramid-justified` marker required. PR body:
not provided to this seat beyond the brief's statement that the diff adds
only unit-level vitest suites — body sink unchecked, file sink clean; no
file classifies e2e on path, framework, or cost signals, so no FAIL/WARN
fires. No fast-feedback cost signals (no fixed waits, boots, or network) in
any file.
