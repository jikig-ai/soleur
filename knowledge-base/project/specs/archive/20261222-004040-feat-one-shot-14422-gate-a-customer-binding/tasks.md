# Tasks: Implement Gate-A customer installation binding path (#14422)

Plan: `knowledge-base/project/plans/2026-12-21-feat-gate-a-customer-installation-binding-path-plan.md`
Decisions: `knowledge-base/project/specs/feat-one-shot-14422-gate-a-customer-binding/decision-challenges.md`
Branch: `feat-one-shot-14422-gate-a-customer-binding` (PR `#14517`, `Ref #13980`, `#14380` open/unassumed)

## Phase 1: Committed Record List & Core Runtime Binding Engine

- [x] 1.1 Create `apps/web-platform/server/github/gate-a-binding-records.json` initialized to `[]` (0 enrolled partners; zero private identifiers or fixtures).
- [x] 1.2 Implement Gate-A binding parser and 2-arg authorization predicate in `apps/web-platform/server/github/customer-bindings.ts`:
  - [x] 1.2.1 Statically import `./gate-a-binding-records.json`, validate via Zod array schema (unique case-insensitively via `.toLowerCase()`, regex `/^(?=.*[A-Za-z])[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/`, rejecting `"__proto__"`, `"constructor"`, `"prototype"`), and export `GATE_A_CUSTOMER_BINDING_RECORD_IDS: readonly string[]`.
  - [x] 1.2.2 Implement exported pure `parseGateABindings(rawEnv, committedRecordIds)` with `MAX_BINDINGS_ENV_CHARS = 65_536`, `JSON.parse`-first + decoded-key stack-based duplicate/forbidden-key pass (`if (ch === "\\") { i += 2; continue; }`), `Map<string, unknown>` top-level storage before per-entry `z.strictObject({ account_id: z.int().positive(), installation_id: z.int().positive().optional() })`, CTO F2 intersection activation, and CTO F3 scoped per-entry vs whole-Gate-A fail-closed + collision checks (`DOGFOOD_ACCOUNT_IDS`, duplicate `account_id`, duplicate `installation_id` across committed active entries).
  - [x] 1.2.3 Wrap with O(1) lazy memoization (`const UNINITIALIZED = Symbol("uninitialized")`), calling `cache.clear()` when `rawEnv` changes from a previously memoized value, emitting independent `reportSilentFallback` alerts (`feature: "github-app"`, `op: "customer-bindings-config"`, plain `{ name: "CustomerBindingsConfigError", message }`, `tags: { reason }`, `extra: { reason, ...counts }`, `fingerprint: ["github-app", "customer-bindings-config", reason]`, zero raw keys/IDs/env), and resetting memoized state in `_resetCustomerBindingStateForTesting()`.
  - [x] 1.2.4 Replace 1-arg `isAllowedCustomerAccountId(accountId)` with 2-arg `isAllowedCustomerInstallationAccount(accountId: number, installationId: number): boolean` (delete 1-arg export), evaluating `getActiveGateABindings()` BEFORE the `DOGFOOD_ACCOUNT_IDS` early return.
  - [x] 1.2.5 Tighten `installationSchema` to require `id: z.int().positive()` and `account.id: z.int().positive()`, and refuse any response where `parsed.data.id !== installationId` as `"unbound"` with `reportSilentFallback` (`op: "installation-parse"`).
- [x] 1.3 Update the 3 other production call sites to `isAllowedCustomerInstallationAccount` (zero edits to `apps/web-platform/app/api/repo/*`):
  - [x] 1.3.1 `apps/web-platform/app/api/webhooks/github-customer/route.ts` (`POST` owner pre-filter)
  - [x] 1.3.2 `apps/web-platform/server/github-app.ts` (`installationEligible` and `findInstallationForLoginDetailed`)

## Phase 2: Customer DPA Register Parity Guard & Runner Registration

- [x] 2.1 Create `scripts/customer-dpa-register-guard.sh` (`assert-parity`, `check-record <RECORD_ID>`; `python3 -I`; POSIX-portable; `::error::customer-dpa-register-guard:` stderr prefix; fail-closed exit `2` on structural/HTML-comment/fence/H3/BOM/lone-CR/column-mismatch/case-insensitive-duplicate/placeholder/JSON errors, exit `1` on parity/status failure, exit `0` printing `customer-dpa-register-parity:ok records=<N> admissible=<M>`).
- [x] 2.2 Create `scripts/customer-dpa-register-guard.test.sh` covering all 7 Guard 1 mutation rows + full fixture axes using bare `SANDBOX="$(mktemp -d)"` + `mktemp -d -p "$SANDBOX"` (0 `fixture-relative-assert` hits, reading only declared affected paths) and satisfying `guard-vacuity-floor.test.sh` ARMs 1–10d (`MIN_CASES`, call-site `cases`, `passes + fails == cases`, dispatcher self-test).
- [x] 2.3 Register the new bash guard across all 4 runner/shard sites:
  - [x] 2.3.1 Add `scripts/customer-dpa-register-guard-unit` and `scripts/customer-dpa-register-guard-live` (`assert-parity`) inside `want_scripts` in `scripts/test-all.sh` directly adjacent to an existing single-line `run_suite`.
  - [x] 2.3.2 Enroll live runner `scripts/customer-dpa-register-guard.sh` in `REQUIRED_RUNNERS` in `scripts/lint-orphan-test-suites.sh` and ratchet floor `< 8` → `< 9`.
  - [x] 2.3.3 Add edge-selected `AFFECTED_SCRIPTS_CUSTOMER_DPA_REGISTER_GUARD_UNIT_PATHS` and `AFFECTED_SCRIPTS_CUSTOMER_DPA_REGISTER_GUARD_LIVE_PATHS` in `scripts/lib/test-affected-paths.sh` (NOT `ALWAYS_ON_SUITES`).
  - [x] 2.3.4 Run `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write` to update `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv` and confirm `bash scripts/test-all.sh --enumerate scripts | grep customer-dpa-register-guard`.
- [x] 2.4 Create `apps/web-platform/test/customer-dpa-register-parity.test.ts` delegating to `scripts/customer-dpa-register-guard.sh assert-parity` (and asserting `gate-a-binding-records.json` is `[]` when `customer-dpa-register.md` has 0 executed rows) and register it alphabetically in `apps/web-platform/test/repo-wide-suites.ts`.

## Phase 3: Pre-Activation Verifier (`bootstrap-customer-github-app.sh --stage verify-binding`)

- [x] 3.1 Update `scripts/bootstrap-customer-github-app.sh`:
  - [x] 3.1.1 Fix both pre-existing `9007199054740991` → `9007199254740991` safe-int constants (`is_positive_safe_integer` with `set -e`-safe `if` check AND `resolve-binding`'s inline Python check).
  - [x] 3.1.2 Extract shared `fetch_customer_installation_json` helper with GitHub API headers, `-K "$CURL_CFG"`, and `--connect-timeout 10 --max-time 30`.
  - [x] 3.1.3 Implement `--stage verify-binding --record-id <ID> (--installation-id <ID> | --pre-install) [--require-committed] [--register <path>] [--bindings <path>] [--bindings-json-file <path>]`: call `setup_customer_work_dir` first, read keyed Doppler `--json` envelope (`envelope["CUSTOMER_GITHUB_APP_BINDINGS"]["computed"]`) via Python `os.open(..., 0o600)` pipe (preserving `fixture-relative-assert.baseline.txt` count = `2`), delegate register parity to `scripts/customer-dpa-register-guard.sh`, enforce no `\n`/`\r` and `<= 65_536` chars, validate whole-map structure/uniqueness/collisions/committed siblings + `extra_uncommitted_count`, shred `$BINDINGS_ENV_FILE`, skip Tier-B PEM read under `--pre-install`, verify live customer-JWT response (`id`, `account.id`, `suspended_at is None`, `account.type ∈ {Organization, User}` with stdout CLO L2 warning on `User`), redact stderr URLs + redirect `curl`/`doppler` stderr, and emit strictly neutral stdout/stderr.
- [x] 3.2 Update `scripts/bootstrap-customer-github-app.test.sh`: update `T11` (`9007199254740992`) in lockstep and add full hermetic `--stage verify-binding` tests (T9 matrix, including real keyed Doppler `--json` envelope mock and stdout+stderr neutrality assertions).
- [x] 3.3 Extend `AFFECTED_SCRIPTS_BOOTSTRAP_CUSTOMER_GITHUB_APP_PATHS` in `scripts/lib/test-affected-paths.sh` with `scripts/customer-dpa-register-guard.sh`, `apps/web-platform/server/github/gate-a-binding-records.json`, and `knowledge-base/legal/customer-dpa-register.md`.

## Phase 4: Vitest Unit & Lockstep Mock Updates

- [x] 4.1 Update `apps/web-platform/test/server/github/customer-bindings.test.ts`:
  - [x] 4.1.1 Update comment-stripped (`stripComments`) static pins (`DOGFOOD_ACCOUNT_IDS === [145963795]`, `GATE_A_CUSTOMER_BINDING_RECORD_IDS` equals imported JSON, zero `node:fs`, exact `process.env.CUSTOMER_GITHUB_APP_BINDINGS` only, `./gate-a-binding-records.json` only), add `"CUSTOMER_GITHUB_APP_BINDINGS"` to `ENV_NAMES`, and include top-level `id` in `boundBody()`.
  - [x] 4.1.2 Add full T1–T6 & R1 unit test suite using pure `parseGateABindings` AND an isolated `vi.doMock("@/server/github/gate-a-binding-records.json", () => ({ default: [...] }))` + `vi.resetModules()` + `afterEach(vi.doUnmock + vi.resetModules)` block (with structural `isInstallationNotBoundError(err)` assertions and CPO C2 unpinned reinstall survival).
- [x] 4.2 Update the 3 webhook test mocks for `isAllowedCustomerInstallationAccount`:
  - [x] 4.2.1 `apps/web-platform/test/server/webhooks/github-customer-route.test.ts` (spy verifying `(ownerId, installationId)` and drop on mismatched `installationId`)
  - [x] 4.2.2 `apps/web-platform/test/server/webhooks/webhook-push-dispatch.test.ts`
  - [x] 4.2.3 `apps/web-platform/test/github-webhook-founder-attribution.test.ts`
- [x] 4.3 Update the remaining 4 GitHub App test suites for CTO F4/F5:
  - [x] 4.3.1 `apps/web-platform/test/github-app-kind-isolation.test.ts` (add top-level `id` to 3 inline mocks with dynamic `id` in T10; add `"CUSTOMER_GITHUB_APP_BINDINGS"` to `ENV_NAMES`)
  - [x] 4.3.2 `apps/web-platform/test/github-app-find-installation.test.ts` (add `id: 123` + T7 pinned-`installation_id` non-shadowing regression with distinct synthetic User/Org account IDs)
  - [x] 4.3.3 `apps/web-platform/test/github-app-find-installation-by-account.test.ts` (add T7 regression verifying `findInstallationByAccountLogin` skips pinned `installation_id` mismatch)
  - [x] 4.3.4 `apps/web-platform/test/install-route.test.ts` (add `id: 42` to both inline mocks)

## Phase 5: Architecture (ADR-350 / C4), Runbook, & Legal Posture Updates

- [x] 5.1 Amend `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md` with dated section `## Amendment 2026-12-21 (#14422 — Gate-A Customer Installation Binding Path)` recording F1–F6 and L1–L2.
- [x] 5.2 Update the 3 `DOGFOOD_ACCOUNT_IDS`-only edges in `knowledge-base/engineering/architecture/diagrams/model.c4` and regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `bash scripts/regenerate-c4-model.sh`.
- [x] 5.3 Update `knowledge-base/engineering/operations/runbooks/segment-b-takeover-offboarding.md` §2 and §4 incorporating CLO L2 drafted wording, CPO C1–C3, and COO Traps E1–E4 / O1–O3 (`jq -c`, pre-seeding `{ account_id }` default, pinned reinstall caveat, `web-platform-release.yml` vs `track.sh`, frontmatter `executed_rows` update, suspend-first + lockstep PR + Doppler prune including 1→0 `{}`/delete before deploy + Doppler version-history non-overclaim + private ops evidence custody).
- [x] 5.4 Update `knowledge-base/legal/compliance-posture.md` (`last_updated: 2026-12-21` + CLO L1 exact merge-conditioned HTML comment; leave `## Vendor DPA Status` untouched) and `knowledge-base/legal/customer-dpa-register.md` (CLO L1 exact merge-conditioned guard note; keep `executed_rows: 0`, `not_yet_executed: true`, and placeholder row untouched).

## Phase 6: Verification & Compliance Exit Checks

- [x] 6.1 Run web-platform typecheck, lint, and targeted + repo-wide Vitest suites: `cd apps/web-platform && npx next typegen && NODE_OPTIONS=--max-old-space-size=8192 npm run typecheck && npm run lint && npx vitest run test/server/github/customer-bindings.test.ts test/customer-dpa-register-parity.test.ts test/repo-wide-containment.test.ts test/github-app-kind-isolation.test.ts test/github-app-find-installation.test.ts test/github-app-find-installation-by-account.test.ts test/install-route.test.ts test/server/webhooks/github-customer-route.test.ts test/server/webhooks/webhook-push-dispatch.test.ts test/github-webhook-founder-attribution.test.ts test/github-url.test.ts test/c4-code-syntax.test.ts test/c4-render.test.ts test/legal-doc-consistency.test.ts`.
- [x] 6.2 Run all affected script/guard gates: `bash scripts/customer-dpa-register-guard.test.sh && bash scripts/customer-dpa-register-guard.sh assert-parity && bash scripts/bootstrap-customer-github-app.test.sh && bash scripts/guard-vacuity-floor.test.sh && bash scripts/lint-orphan-test-suites.sh && bash scripts/test-affected-kb-consumers.test.sh && bash plugins/soleur/test/fixture-relative-assert.test.sh && bash plugins/soleur/test/fixture-dir-operand-assert.test.sh && bash plugins/soleur/test/c4-count-parity.test.sh && bash scripts/lint-legal-registers.sh && python3 scripts/lint-subprocessors-parity.py && python3 scripts/lint-encryption-posture.py`.
- [x] 6.3 Verify route isolation (`git diff --name-only origin/main...HEAD -- apps/web-platform/app/api/repo/` returns 0 lines), run `soleur:gdpr-gate` on the diff, run neutrality grep (`hr-third-party-content-grep-on-undertaking`), and rely on CI's required `test` check on the pushed head.
