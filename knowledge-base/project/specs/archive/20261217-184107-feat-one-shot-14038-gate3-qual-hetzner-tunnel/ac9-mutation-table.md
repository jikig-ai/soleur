# AC9 mutation table: Guard 1-4 offline Worker hardening

Each mutation was applied to the working tree, the named test file was run with `bun test`, and the file was restored
with `git checkout HEAD -- <file>` (`git status --short` clean after every row). All 30 rows went RED in the final sweep. Final sweep run
on the head that contains `fix(factory-orchestrator): name the cause of a runner_credentials_not_configured refusal`.

Test files: `B` = `apps/factory-orchestrator/worker/test/runner-tunnel-bridge.test.ts`,
`W` = `test/cf-runtime-runner-credentials.test.ts`, `T` = `test/workflow-tunnel.test.ts`,
`G` = `test/canonical-hmac-golden.test.ts`.

## Findings from the first sweep (fixed, then re-run)

- **G1-10 stayed green.** With presence written as `v === undefined`, an empty string still failed the 32-byte minimum
  with the same reason and message, so the mutant was equivalent. Fix: the refusal message now names its cause
  (`is not set` / `has leading or trailing whitespace` / `is shorter than 32 bytes`; variable name only, never the
  value), and the missing, padded and short tests assert the cause. Commits `92b4d7aabb` (test) and the `fix(...)`
  commit (src), then a `dist/index.js` rebuild.
- **G4-4 went red only in assertion (a).** (a), (b) and (c) shared one test, so the first failing assertion hid (b).
  Each vector now has separate (a) / (b) / (c) tests.

## Table

| Guard | Row | Mutation | Failing test (file) | First assertion message |
|---|---|---|---|---|
| G1 | 1 | `cf-runtime.ts` passes `env.FACTORY_STAGING_ACCESS_CLIENT_ID` to the workflow | `Test 12 + H4: hetzner_tunnel dispatch 524 -> reconcile; both requests carry runner Access creds ...` (W) | `expect(received).toBe(expected)` Expected `synthetic-runner-access-id-0001-…` / Received `synthetic-staging-access-id-0004-…` |
| G1 | 2 | bridge reconcile signs with `env.FACTORY_DISPATCH_HMAC_SECRET` | `Test 12 + H4: ...` (W) | `expect(received).toEqual(expected)` (reconcile signature `{ok:false, invalid_signature}` with the runner HMAC) |
| G1 | 3 | `?? FACTORY_STAGING_*` fallback when a runner value is unset | `Tests 2-3: FACTORY_RUNNER_ACCESS_CLIENT_ID unset (staging present) -> runner_credentials_not_configured`; `Guard 1 row 3: staging present, every runner value missing -> refused` (B) | Expected `runner_credentials_not_configured` / Received `runner_credentials_reused` |
| G1 | 4 | presence check covers `ACCESS_CLIENT_ID` only | `Tests 2-3: FACTORY_RUNNER_ACCESS_CLIENT_SECRET unset/empty string`, `Tests 2-3: FACTORY_RUNNER_DISPATCH_HMAC_SECRET unset/empty string` (B) | `expect(received).toBeInstanceOf(expected)` Received value: `undefined` (resolved, no refusal) |
| G1 | 5 | padding (`.trim()`) check removed | `Test 16: runner HMAC = a distinct value + trailing newline (and leading space)` (B) | `toBeInstanceOf(GuardRefusalError)` Received value: `undefined` |
| G1 | 6 | Worker-internal secrets removed from the membership set | `Test 17: runner HMAC = CALLBACK_HMAC_SECRET`; `Test 18: runner Access secret = MAIN_GUARD_INTERNAL_SECRET` (+ worker.tf drift test) (B) | `toBeInstanceOf(GuardRefusalError)` Received value: `undefined` |
| G1 | 7 | staging values removed from the membership set | `Test 20: runner Access id = FACTORY_STAGING_ACCESS_CLIENT_ID`; `Test 20: runner Access secret = FACTORY_STAGING_ACCESS_CLIENT_SECRET`; `Test 4` (B) | `toBeInstanceOf(GuardRefusalError)` Received value: `undefined` |
| G1 | 8 | whole-set duplicate detection, unbound/empty skip removed | `Test 26: ... unbound entries skipped`; `Test 26b: CALLBACK_HMAC_SECRET === FACTORY_DISPATCH_HMAC_SECRET ...` (B) | thrown `GuardRefusalError: dup` (expected to resolve) |
| G1 | 9 | `staging_sink` HMAC trimmed | `Guard 1 row 9: staging_sink credentials pass through byte-identical` (B); `Test 27: staging_sink with a padded staging HMAC ...` (W) | Expected `"synthetic-staging-dispatch-hmac-0006-… "` / Received (trimmed) |
| G1 | 10 | presence check written as `v === undefined` | `Tests 2-3: FACTORY_RUNNER_<member> empty string (staging present)` (B), all three members | `expect(received).toContain(expected)` Expected to contain `is not set` / Received `FACTORY_RUNNER_ACCESS_CLIENT_ID is shorter than 32 bytes` |
| G1 | 11a | missing-member table emptied | `Guard 1 H1: missing-member table has 6 cases ...; collision table has 30 rows` (B) | Expected `6` / Received `0` |
| G1 | 11b | collision table emptied | `Guard 1 H1: ...` (B) | Expected `30` / Received `0` |
| G1 | 12 | `FACTORY_SUPABASE_SERVICE_ROLE_KEY` removed from the membership set | `Test 18b: runner Access secret = FACTORY_SUPABASE_SERVICE_ROLE_KEY`; `worker.tf secret_text drift: ...` (B) | `toBeInstanceOf(GuardRefusalError)` Received value: `undefined`; drift: `expect(received).toEqual(expected)` |
| G1 | 13 | 32-byte minimum removed | `Test 16b: runner HMAC = a distinct 31-byte value -> runner_credentials_not_configured; ...` (B) | `toBeInstanceOf(GuardRefusalError)` Received value: `undefined` |
| G2 | 1 | regex widened to `^factory-runner[a-z0-9-]*\.soleur\.ai$` | `Test 29 / Guard 2 row 1: factory-runner-dev.soleur.ai -> host_not_in_staging_allowlist` (B) | `toBeInstanceOf(GuardRefusalError)` Received value: `undefined` |
| G2 | 1b | dual-host regex restored AND `RUNNER_PRODUCTION_HOSTS` emptied | `Test 6: dispatch URL https://factory-runner.soleur.ai/v1/dispatch is refused in both modes` (B) | `toBeInstanceOf(GuardRefusalError)` Received value: `undefined` |
| G2 | 2 | `RUNNER_PRODUCTION_HOSTS` emptied alone | `Test 6: ...` (B) | Expected `production_tunnel_forbidden` / Received `host_not_in_staging_allowlist` |
| G2 | 3 | reconcile URL skips the allowlist | `Test 7 / Guard 2 row 3: staging dispatch URL + explicit reconcile URL on factory-runner.soleur.ai` (B) | Expected `production_tunnel_forbidden` / Received `host_not_in_staging_allowlist` |
| G2 | 4 | trailing-dot strip removed | `Test 8 / Guard 2 row 4: FACTORY-RUNNER.SOLEUR.AI. variant` (B) | Expected `production_tunnel_forbidden` / Received `host_not_in_staging_allowlist` |
| G2 | 5 | credential resolution moved ahead of URL validation | `Guard 2 row 5: URL validation precedes credential resolution (all FACTORY_RUNNER_* unset)` (B) | Expected `production_tunnel_forbidden` / Received `runner_credentials_not_configured` |
| G2 | 6 | `assertRunnerEndpointAllowed` returns `rawUrl` | `Guard 2 row 6: ideographic full stop host resolves to the rebuilt canonical dispatchUrl` (B) | Expected `https://factory-runner-staging.soleur.ai/v1/dispatch` / Received `https://factory-runner-staging。soleur.ai/v1/dispatch` |
| G3 | 1 | dispatch `case 410` deleted | `Test 9: first dispatch 410 {code:tenant_erased} -> cancelled / tenant_erased after 1 fetch` (T) | Expected `cancelled` / Received `failed` |
| G3 | 2 | 410 mapped without the body `code` check | `Test 11a: stray dispatch 410 with body {} -> failed / dispatch_unexpected_status ...` (T) | Expected `failed` / Received `cancelled` |
| G3 | 3 | redispatch branch treats `tenant_erased` as failed | `Test 10: dispatch 524 -> reconcile not_found -> redispatch 410 ... after 3 fetches` (T) | Expected `cancelled` / Received `failed` |
| G3 | 4 | unbounded 410 body read (`res.text()`) | `Test 11b: ... declared content-length` and `Test 11b: ... streamed without content-length` (T) | Expected `failed` / Received `cancelled` |
| G3 | 5 | `isRecord(parsed)` guard removed | `Test 11d: hostile dispatch 410 body null -> failed / dispatch_unexpected_status, no thrown step error` (T) | `TypeError: null is not an object (evaluating 'parsed.code')` |
| G4 | 1 | `nonce` and `opKey` swapped in `buildCanonicalHmacInput` | `vector w2r-01 (worker-to-runner): (a) Worker createCanonicalHmacHeader == fixture expectedHex` (G), all 8 vectors | Expected `16f06be0…a23e` / Received `b88fe2d3…7f74` |
| G4 | 2 | default domain changed to `soleur-factory/v2` | `vector w2r-02 (worker-to-runner, default domain, lowercase method): (a) ...` (G), all 4 omit-domain vectors | Expected `187bfc0d…962e` / Received `6a6b8608…ce0a` |
| G4 | 3 | method uppercasing removed | `vector w2r-02 (worker-to-runner, default domain, lowercase method): (a) ...` (G) | Expected `187bfc0d…962e` / Received `688d4181…7567` |
| G4 | 4 | fixture `expectedHex` edited alone (w2r-01) | `vector w2r-01 (worker-to-runner): (b) independent reference == fixture canonicalInput, node:crypto HMAC == fixture expectedHex` (G) (also (a), (c)) | Expected `16f06be0…a23f` / Received `16f06be0…a23e` |
