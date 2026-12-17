# Tasks: ADR-344 Gate 3 qualification report, Hetzner runner tunnel cutover plan, and Gate 3 closeout prerequisites

Plan: `knowledge-base/project/plans/2026-12-17-feat-adr-344-gate3-qualification-report-and-hetzner-tunnel-cutover-plan.md`
Rulings: `knowledge-base/project/specs/feat-one-shot-14038-gate3-qual-hetzner-tunnel/decision-challenges.md`
PR: #14323 (draft, `Ref #14038`). Zero live mutations: no `terraform apply`, no Doppler write, no `gh workflow run`.
Out of scope: `docs/legal/**`, Eleventy legal mirrors, `LEGAL_DOC_SHAS`, `TC_VERSION`, `dsar-export.ts`, any `.tf`,
`apps/web-platform/**`, `PRODUCTION_FORBIDDEN_HOSTS`, `dist/dispatch-sink.js`.

## Phase 1: Setup

- [ ] 1.1 Confirm a clean tree on `feat-one-shot-14038-gate3-qual-hetzner-tunnel`.
- [ ] 1.2 Record the baseline with `bun test apps/factory-orchestrator/worker/` and `bash apps/factory-orchestrator/infra/main.test.sh`.
- [ ] 1.3 List every Guard 1-4 row (mutation, its test name) here before GREEN (plan Phase 1).

## Phase 2: RED tests (`cq-write-failing-tests-before`)

- [ ] 2.1 `test/runner-tunnel-bridge.test.ts`
  - [ ] 2.1.1 Flip the dual-host test: `factory-runner.soleur.ai` is refused with `production_tunnel_forbidden` in both modes, for both the dispatch URL and the reconcile URL (Tests 6-8).
  - [ ] 2.1.2 Make every pre-existing refusal case assert its exact `reason`. Add the three Guard 2 row 5 URL-ordering cases with all `FACTORY_RUNNER_*` unset.
  - [ ] 2.1.3 Credential cases. Tests 1-5 and 16-20 cover the unset, empty (`""`), padded, Worker-internal, member-equal and staging-equal cases. H1 asserts the table shapes statically: 6 missing-member cases and a generated 30-row collision table. Add Test 16b (31-byte value) and Test 18b (`FACTORY_SUPABASE_SERVICE_ROLE_KEY`), plus the `worker.tf` `secret_text` drift test (CTO S1).
  - [ ] 2.1.4 Host and mode cases. Tests 21-25 cover the sink host in hetzner mode, the runner host in staging mode, uppercase and blank mode, and an unset tunnel URL. Test 29 covers the `-dev` host and the `:443` variant. Guard 2 H3 adds the host-normalization rows, with expected results taken from bun `new URL`, and the ideographic-full-stop must-PASS row with exact `dispatchUrl` (CTO S8).
  - [ ] 2.1.5 Unbound-target positive case (Test 26) and the equal non-runner entries case (Test 26b). Update the `toEqual({ mode, dispatchUrl })` assertions to include `credentials`.
- [ ] 2.2 `test/workflow-tunnel.test.ts`
  - [ ] 2.2.1 Stub `isTenantErased` to false in all of these.
  - [ ] 2.2.2 First dispatch returns `410` with `code: "tenant_erased"`: the run ends `cancelled` / `tenant_erased` after 1 fetch (Test 9).
  - [ ] 2.2.3 Redispatch after reconcile `not_found` returns the same 410: the run ends `cancelled` / `tenant_erased` after 3 fetches (Test 10).
  - [ ] 2.2.4 Stray 410 (Test 11a, with `extra.status = 410` on `dispatch_failed`). Oversize erasure-shaped body, both with a declared `content-length` and streamed (Test 11b). Stray 410 on the redispatch ends `redispatch_unexpected_status` (Test 11c). Hostile 410 bodies (`null`, `[]`, a bare string, an array `code`, invalid UTF-8, deep nesting) end `unexpected_status` (Test 11d).
  - [ ] 2.2.5 A 410 body with an extra field still maps to `tenant_erased`, and the event has the exact key set (Test 30).
- [ ] 2.3 Create `test/cf-runtime-runner-credentials.test.ts` for the wiring tests. Signature checks use `nowMs = Number(capturedTimestamp) * 1000` and a fresh nonce store, and the wrong-secret check asserts `reason === "invalid_signature"`.
  - [ ] 2.3.1 `hetzner_tunnel`, dispatch 524 then reconcile: both requests carry the runner Access id and secret, and each signature verifies with the runner secret and fails with the staging one (Test 12).
  - [ ] 2.3.2 `staging_sink` passes credentials through byte-identical (Test 27).
  - [ ] 2.3.3 `staging_sink` regression (Test 28). H4 checks that the step list contains `dispatch-stage` and `commit-run-outcome`, that the serialization contains the `opKey`, and that it contains none of the six credential values.
  - [ ] 2.3.4 The `runner_credentials_reused` event carries `extra.collidingVarA` / `extra.collidingVarB` as names only (Test 31).
- [ ] 2.4 `test/fixtures/canonical-hmac-golden-vectors.json` and `test/canonical-hmac-golden.test.ts`.
  - [ ] 2.4.1 Fixture inputs are synthesized and gitleaks-clean. Record the `gitleaks dir` output over the fixture and the test for the PR body (CTO S6).
  - [ ] 2.4.2 Each vector carries `domain`, plus one vector per direction that omits it; field values are pairwise distinct; one vector uses a lowercase method and one an empty body.
  - [ ] 2.4.3 Each vector stores `canonicalInput` and an externally generated `expectedHex`, with `_provenance` naming the generator command; secrets are low-entropy literals under key names without `secret`, `token` or `key`. Assertions (a), (b1) and (b2) hold; `verifyCanonicalHmacHeader` accepts each vector with `nowMs = timestampSec*1000` and a fresh nonce store; direction coverage matches `HMAC_DIRECTIONS` (Test 13).

## Phase 3: GREEN (Worker hardening)

- [ ] 3.1 `runner-tunnel-bridge.ts`
  - [ ] 3.1.1 Validate URLs before resolving credentials.
  - [ ] 3.1.2 `RunnerBridgeConfig.credentials`. Values are used verbatim. In `hetzner_tunnel` mode, an empty value, a padded value, or one under 32 UTF-8 bytes gives `runner_credentials_not_configured`; the set includes `FACTORY_SUPABASE_SERVICE_ROLE_KEY`; and the CTO R2-2 membership check gives `runner_credentials_reused`, skipping unbound entries.
  - [ ] 3.1.3 `staging_sink` passes credentials through byte-identical.
  - [ ] 3.1.4 Widen `RunnerBridgeEnvLike` to an explicit `Pick`.
  - [ ] 3.1.5 Narrow `HETZNER_TUNNEL_HOST_RE` to `^factory-runner-staging\.soleur\.ai$`.
  - [ ] 3.1.6 Export `RUNNER_PRODUCTION_HOSTS: ReadonlySet<string>`, checked right after `PRODUCTION_FORBIDDEN_HOSTS`.
  - [ ] 3.1.7 Bridge reads `config.credentials`; correct the header comment.
- [ ] 3.2 `cf-runtime.ts`: add three optional `FACTORY_RUNNER_*` env fields; pass `bridgeConfig.credentials` to the workflow deps. The refusal catch forwards `err.safeExtra` as the event's `extra` (names only). The order stays emit, then rethrow.
- [ ] 3.3 `contracts.ts`: add two type-only `GuardRefusalReason` members. Leave `ALLOWED_GUARD_REFUSAL_REASONS` unchanged.
- [ ] 3.4 `workflow.ts`
  - [ ] 3.4.1 Dispatch `case 410`: read the body bounded to 64 KiB, call `JSON.parse` inside `try`, and check `isRecord(parsed) && parsed["code"] === "tenant_erased"`, mirroring `case 409`. The `dispatch_failed` emit for `unexpected_status` adds `extra: { status }`.
  - [ ] 3.4.2 Export `HMAC_DIRECTIONS`.
  - [ ] 3.4.3 Do not edit `buildCanonicalHmacInput`, `verifyCanonicalHmacHeader` or `BoundedNonceStore`.
- [ ] 3.5 Rebuild with `bun apps/factory-orchestrator/worker/scripts/build-worker.ts`, then:
  - [ ] 3.5.1 Confirm `--check` passes.
  - [ ] 3.5.2 Confirm `dist/dispatch-sink.js` is unchanged.
  - [ ] 3.5.3 Commit `dist/index.js` alone.
- [ ] 3.6 Apply each Guard 1-4 mutation row, observe it fail, then revert. Record the mutation, test name and assertion message for the PR body (AC9).

## Phase 4: Documents

- [ ] 4.1 Report `knowledge-base/engineering/audits/2026-12-17-adr-344-gate3-qualification-report.md`.
  - [ ] 4.1.1 First lines: `Gate 3: NOT PASSED (PARTIAL)`, then `This report does not authorize production customer runs.`
  - [ ] 4.1.2 Evidence matrix.
  - [ ] 4.1.3 51-row `## Scenario Applicability Matrix`, using `<Category> #k` rows and per-category counts.
  - [ ] 4.1.4 Closeout prerequisites, each with its issue. Include the deferred hardening: F4a-2, F10b-2, F5-2 and F4b, routed to #14326 / #14327.
  - [ ] 4.1.5 Cutover summary and the drift note.
  - [ ] 4.1.6 `## Wording constraints`.
  - [ ] 4.1.7 The report also states: synthetic-only; "not a legal determination"; #14053; DPIA-1 Trigger #1; the Partner #1-5 sentence.
- [ ] 4.2 Runbook `knowledge-base/engineering/operations/runbooks/adr-344-factory-runner-tunnel-cutover.md`.
  - [ ] 4.2.1 STOP banner.
  - [ ] 4.2.2 Topology.
  - [ ] 4.2.3 Preconditions: tooling predicates (i)-(viii), the EU pin, and the Apply B bundle check (refusal commit and mode-flip replay guard).
  - [ ] 4.2.4 Apply A1, A2 and A3.
  - [ ] 4.2.5 Drain gate.
  - [ ] 4.2.6 Apply B.
  - [ ] 4.2.7 Verification.
  - [ ] 4.2.8 R-functional rollback, and the 8-step R-compromise order (CTO S2).
  - [ ] 4.2.9 Sink retirement.
  - [ ] 4.2.10 Staging gated by variables, not `-target`; no `ssh`.
  - [ ] 4.2.11 `## Diagnosis (no SSH)`, using the Workers Observability telemetry query API, the tunnel connections API and `betterstack-query.sh`.
- [ ] 4.3 ADR-344
  - [ ] 4.3.1 Status line: `NOT PASSED (PARTIAL)`, still `adopting`, and no reference to `apps/web-platform/infra/tunnel.tf`.
  - [ ] 4.3.2 `#### 2.3.1 Gate 3 runner topology and runner wire contract`, marked "Worker-side contract v0 (proposed)", with domain `soleur-factory/v1`, the response-authenticity row (CTO S4) and the runner obligations, including restart replay (CTO S7).
  - [ ] 4.3.3 Fix the ADR-331 citation in §2.3 item 1.
  - [ ] 4.3.4 Add the "Stop expanding" carve-out sentence.
  - [ ] 4.3.5 Add a pointer from §4 to the report.
- [ ] 4.4 C4
  - [ ] 4.4.1 `model.c4`: add `factoryRunner` (PLANNED - not built) with direct PLANNED edges, not via `platform.infra.tunnel`; update the sink edge description.
  - [ ] 4.4.2 `views.c4`: include `platform.infra.factoryRunner`.
  - [ ] 4.4.3 Commit the regenerated `model.likec4.json`.
- [ ] 4.5 README
  - [ ] 4.5.1 Add a Gate 3 section linking the report and the runbook.
  - [ ] 4.5.2 Add the `FACTORY_RUNNER_*` names.
  - [ ] 4.5.3 Rewrite the status banner, the `PRIVACY_HMAC_SECRET` bullet, the "Offline boundary" bullet and the ADR-241 D3 sentence.

## Phase 5: Verification

- [ ] 5.1 Worker checks (AC8):
  - [ ] 5.1.1 `bun test apps/factory-orchestrator/worker/`
  - [ ] 5.1.2 `apps/web-platform/node_modules/.bin/tsc --noEmit -p apps/factory-orchestrator/worker/tsconfig.json`
  - [ ] 5.1.3 `build-worker.ts --check`
  - [ ] 5.1.4 `main.test.sh`
  - [ ] 5.1.5 Web-platform parity: `vitest run test/server/factory-orchestrator-privacy.test.ts`
- [ ] 5.2 C4 checks (AC7):
  - [ ] 5.2.1 `c4-model-freshness.test.sh`
  - [ ] 5.2.2 `c4-count-parity.test.sh`
  - [ ] 5.2.3 Every suite from `git grep -l 'model\.c4' -- '*.test.ts' '*.test.sh'`
- [ ] 5.3 Infra lint (AC5): `lint-infra-no-human-steps.py --changed --base origin/main`, plus the explicit report path showing `1 scanned file(s)`.
- [ ] 5.4 AC1-AC6, AC10, AC10b and AC11 greps. Then `technical-ruling-gate.sh --branch` (AC13).
- [ ] 5.5 PR body (AC12):
  - [ ] 5.5.1 `Ref #14038` and `NOT PASSED (PARTIAL)`.
  - [ ] 5.5.2 Zero live mutations; bundle drift (`dist/index.js` only).
  - [ ] 5.5.3 The Partner #1-5 statement.
  - [ ] 5.5.4 AC9 mutation table; commit 3 excluded from the reviewed-line count.
- [ ] 5.6 CI `test` check green on the pushed head. `user-impact-reviewer` runs at review.
