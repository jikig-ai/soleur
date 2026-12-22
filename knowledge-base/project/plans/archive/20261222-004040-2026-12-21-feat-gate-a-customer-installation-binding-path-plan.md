---
title: "feat: Implement Gate-A customer installation binding path"
type: feat
date: 2026-12-21
slug: feat-gate-a-customer-installation-binding-path
branch: feat-one-shot-14422-gate-a-customer-binding
issue: 14422
closes: 14422
pr: 14517
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
adr: ADR-350
---

# feat: Implement Gate-A customer installation binding path

## Enhancement Summary

**Deepened on:** 2026-12-21
**Sections enhanced:** Overview, Research Insights, Technical Approach (§1–§5), Implementation Phases (1–6), Files to Edit, Observability, Guard Contract (Guards 1–2), Scope Check, Acceptance Criteria, Test Scenarios, Dependencies & Risks (§4.4 Precedent-Diff tables)
**Research & review agents used:** `repo-research-analyst`, `learnings-researcher`, security/architecture researcher, `soleur:engineering:cto` (Rule interface F1–F6), `soleur:legal:clo` (L1–L2), `soleur:product:cpo` (sign-off C1–C4), `soleur:operations:coo`, `soleur:gdpr-gate`, `soleur:product:spec-flow-analyzer`, scoped advisor consult, `code-simplicity-reviewer` + `architecture-strategist`, `typescript-reviewer` + `test-design-reviewer`, `security-sentinel` + `user-impact-reviewer` + `observability-coverage-reviewer`, and Phase 4.45 verify-the-negative + attribution + Phase 6.5 sharp-edges auditor.

### Key Improvements

1. **Live Doppler `--json` envelope + `fixture-relative-assert` blocker resolved (P1):** Verified against the installed `doppler` CLI that `doppler secrets get CUSTOMER_GITHUB_APP_BINDINGS --json` returns a secret-name-keyed envelope `{"CUSTOMER_GITHUB_APP_BINDINGS": {"computed": "..."}}` (not flat `.computed`). Furthermore, `scripts/bootstrap-customer-github-app.sh` is baselined at `2` in `plugins/soleur/test/fixture-relative-assert.baseline.txt`; piping `doppler ... --json | python3 -I - "$BINDINGS_ENV_FILE"` and writing via `os.open(..., 0o600)` keeps the baseline at `2`, eliminates the `chmod 600` race window, and catches `--format docker` newline corruption (`\n`/`\r`) with 100% precision.
2. **Observability & Sentry hardening (P2):** Moved `getActiveGateABindings()` ahead of the `DOGFOOD_ACCOUNT_IDS` early return in `isAllowedCustomerInstallationAccount` so corrupted `CUSTOMER_GITHUB_APP_BINDINGS` fires Sentry immediately even on dogfood-only traffic (while dogfood still returns `true`). Promoted closed-set `reason` to Sentry `tags` + explicit `fingerprint` on `op: "customer-bindings-config"` so non-blocking `uncommitted_doppler_keys` never groups with hard-fail `invalid_json` or `dogfood_account_collision`. Corrected Layer 2 log-shipper posture for `vector.toml` `app_container_warn_filter` (`level_int >= 40`).
3. **Parser, scanner & meta-guard hardening (P2/P3):** Hardened `scripts/customer-dpa-register-guard.sh` against 6 markdown bypasses (HTML comments, tilde/4+ fences, H3 truncation, CRLF/BOM/`splitlines`, case-insensitive `Record ID` uniqueness, separator/outer-pipe strictness), fixed `REQUIRED_RUNNERS` enrollment to the live guard `scripts/customer-dpa-register-guard.sh` (floor `< 8` → `< 9`), split `test-affected-paths.sh` into `_UNIT_PATHS` and `_LIVE_PATHS`, added `MAX_BINDINGS_ENV_CHARS = 65_536` (`reason: "env_too_large"`), verified Zod v4 `z.int().positive()` and `z.strictObject` directly in `node_modules/zod/v4/classic/schemas.d.ts`, and fixed both pre-existing `9007199054740991` safe-int typos + `T11` lockstep in `bootstrap-customer-github-app.{sh,test.sh}`.
4. **Vitest 4, C4, and sharp-edges fixes:** Pinned exact Vitest 4 `vi.doMock` + `vi.doUnmock` + `vi.resetModules()` + structural `isInstallationNotBoundError` pattern, fixed T10 mock vacuity in `github-app-kind-isolation.test.ts`, fixed `scripts/regenerate-c4-model.sh` path, fixed AC9 to merge-base `origin/main...HEAD`, reconciled `Split Assessment` to `28` planned files with explicit single-PR justification, and added `bash scripts/test-affected-kb-consumers.test.sh` and `markdownlint-cli2` verification.

### New Considerations Discovered

- Merging this PR edits `apps/web-platform/**`, so `.github/workflows/web-platform-release.yml` will build and deploy a new web container image with the Gate-A path inert (`gate-a-binding-records.json = []`, `CUSTOMER_GITHUB_APP_BINDINGS` unset, zero Terraform infra apply).
- Intentional collision-scope asymmetry: runtime `customer-bindings.ts` checks ID collisions over `committed ∩ doppler` (so a typo in a staged uncommitted partner entry never takes active Partner #1 offline), whereas `--stage verify-binding` checks collisions over the **entire** Doppler map before deploy.

## Overview

Implement the reviewed Gate-A customer installation binding path deferred from Wave 3B PR 2 (`#14324`, `ADR-350`), enabling Design Partner #1 and subsequent Segment B partners to be enrolled without widening `DOGFOOD_ACCOUNT_IDS`, without widening the committed binding set through fixtures, without committing private partner identifiers to the public repository, and without introducing any cross-App credential fallback. The path verifies immutable GitHub `account_id`, validates an optional `installation_id` match, and checks `knowledge-base/legal/customer-dpa-register.md` before activation. The separate owner decision in `#14380` remains open and its outcome is not assumed.

Spec lacks valid `lane:` (`knowledge-base/project/specs/feat-one-shot-14422-gate-a-customer-binding/spec.md` absent on direct one-shot entry) — defaulted to `cross-domain` (TR2 fail-closed).

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## Research Insights

### Premise Validation (Phase 0.6)

- `#14422` is OPEN (`priority/p1-high`, `type/feature`, `domain/engineering`, milestone `Phase 4: Validate + Scale`, zero linked closing PRs).
- `#13980` (Segment B epic) is OPEN — this PR uses `Ref #13980`, never `Closes #13980`.
- `#14380` ("Review the post-deploy repo-setup verification outcome", `action-required`, `decision-challenge`) is OPEN — this plan does not assume its outcome or pre-decide H1/H2.
- `#14515` (OPEN, `type/bug`) and draft PR `#14516` (`feat-one-shot-14515-detect-installation-active-workspace`, `files: []`) are running in parallel on `detect-installation` / repo-connect routes. Verified that `#14422` requires zero edits to `apps/web-platform/app/api/repo/*`, cleanly avoiding overlap.
- Collision pre-check (`collision-precheck.sh 14422`): returned `exit=10 prs=14517 foreign=none`. Verified live via `gh pr view 14517` that PR `#14517` is this branch's own draft PR (`headRefName: feat-one-shot-14422-gate-a-customer-binding`, `files: []`) — no foreign duplicate exists.
- Wave 3B PR 2 (`#14324`, commit `79278ccd33`, verified ancestor of `main`) and PR 1 (`#14274`, commit `6463814229`, verified ancestor of `main`) are merged on `main`: `apps/web-platform/server/github/customer-bindings.ts`, `apps/web-platform/server/workspace-binding-gate.ts`, `apps/web-platform/app/api/webhooks/github-customer/route.ts`, `scripts/bootstrap-customer-github-app.sh` (including `--stage resolve-binding`), `knowledge-base/legal/customer-dpa-register.md` (`executed_rows: 0`, `not_yet_executed: true`), `knowledge-base/engineering/operations/runbooks/segment-b-takeover-offboarding.md`, and `ADR-350` (status `accepted`, with 2026-12-17 amendment) all exist on `main`.
- ADR corpus check: `ADR-350` §Alternatives Considered explicitly rejected (a) committing partner account IDs in the public repo and (b) storing bindings in a Supabase table (unreviewed write surface). Wave 3B PR 2 CTO rulings F2 + G6 established the split-record pattern (committed opaque register Record IDs + Doppler `soleur/prd` runtime map `record_id -> { account_id, installation_id? }` + CI parity guard against `customer-dpa-register.md`), which S1 deferred to `#14422`.
- Stack detectors: `detect-nextjs-react.sh` → `stack=nextjs app_dirs=apps/web-platform next_bundled_docs=present`; `detect-mastra.sh` → `stack=none`; `detect-ai-chat.mjs` → `AI_CHAT_SCREEN=no reason=no-ai-sdk`.

### Property List (Phase 0.6b)

- **P1 (Reviewed enrollment without widening dogfood):** A Design Partner can be enrolled through a reviewed PR + runtime Doppler binding record without modifying `DOGFOOD_ACCOUNT_IDS` (`[145963795]`) and without widening the committed binding set through test fixtures.
- **P2 (Two-key intersection & fail-closed verification):** Runtime admits a Gate-A installation if and only if (a) its `record_id` is present in the reviewed committed Gate-A record list (`apps/web-platform/server/github/gate-a-binding-records.json`), (b) runtime Doppler `CUSTOMER_GITHUB_APP_BINDINGS` maps that `record_id` to a valid `{ account_id, installation_id? }`, and (c) customer-JWT `GET /app/installations/{installationId}` returns HTTP 200 with `id === installationId`, `suspended_at == null`, `account.id === entry.account_id`, and (when `entry.installation_id` is present) `installationId === entry.installation_id`. Missing, malformed, colliding, or unreviewed entries fail closed and never fall back to the `ops` App.
- **P3 (DPA register enforcement before activation):** Every committed Gate-A `record_id` must correspond to a real, non-placeholder row in `knowledge-base/legal/customer-dpa-register.md` under `## Executed Customer DPAs (Append-Only)` with column-anchored `Status` in `{dpa-signed, active}` (rejecting `superseded`, `terminated-deletion-pending`, `terminated-deleted`, empty, or malformed tables). Both CI (static parity guard) and pre-activation verification (`--stage verify-binding`) enforce this before activation.
- **P4 (Public-repo neutrality):** Zero private binding identifiers (`account_id`, `installation_id`, org/user logins), zero historical binding counts, and zero non-public repo names appear in committed files, fixtures, PR bodies, CLI stdout/stderr, or new `customer-bindings-config` Sentry/log payloads.
- **P5 (No cross-App fallback & clean parallel scoping):** All existing `appKind: "customer"` isolation invariants, token-cache partitions, and chokepoints remain intact; `apps/web-platform/app/api/repo/*` routes stay untouched so `#14422` does not collide with `#14515`/PR `#14516`.

### Cut List (Phase 0.6b)

- *Supabase `customer_bindings` DB table or admin UI* → P1/P2 → cut (`ADR-350` §Alternatives Considered explicitly rejects a Supabase bindings table as an unreviewed write surface; reviewed git + Doppler split record buys P1–P4 with zero migration/RLS surface).
- *New `ci-deploy.sh` / `soleur-host-bootstrap.sh` / `Dockerfile` env plumbing* → P2 → cut (`resolve_env_file` in `apps/web-platform/infra/ci-deploy.sh` and `apps/web-platform/infra/soleur-doppler-fetch.sh` already download all of `soleur/prd` into container `--env-file` without stripping `CUSTOMER_GITHUB_APP_BINDINGS`, and a static JSON import via `resolveJsonModule: true` bundles inline into `.next/server/**` and `dist/server/index.cjs` with zero `Dockerfile` changes and zero runtime `node:fs` reads).
- *Editing `app/api/repo/detect-installation/route.ts` or sibling `app/api/repo/*` routes* → P2/P5 → cut (all 8 routes already delegate exclusively to `customer-bindings.ts` exports `assertCustomerInstallationBound` / `filterBoundInstallationIds` and `github-app.ts`; zero route changes are required).
- *New separate Tier-B PEM-reading script for pre-activation checks* → P3 → cut (`scripts/bootstrap-customer-github-app.sh` already owns the xtrace-refusing, RAM-tmpfs `0600` shred-trapped `soleur-github-app/prd` PEM + customer-JWT machinery and `--stage resolve-binding`; adding `--stage verify-binding` reuses it without widening Tier-B script surface).
- *Uncalled `list-admissible` subcommand in `scripts/customer-dpa-register-guard.sh`* → P3 → cut (YAGNI; zero callers — `assert-parity` and `check-record <RECORD_ID>` cover every CI, Vitest, and CLI need).
- *Editing `docs/legal/*`, `LEGAL_DOC_SHAS`, `TC_VERSION`, `article-30-register.md`, or opening `P-4`* → P3 → cut (CLO Ruling L1: at 0 enrolled partners, `gate-a-binding-records.json` is `[]` and `CUSTOMER_GITHUB_APP_BINDINGS` is unset; `article-30-2-register.md` `P-4` opens only upon Design Partner #1 bilateral counter-signature).

### Key Repo Paths & Codebase Reality

- **Core binding module:** `apps/web-platform/server/github/customer-bindings.ts` (`DOGFOOD_ACCOUNT_IDS = [145963795]`, `isAllowedCustomerAccountId`, `isCustomerInstallationBound`, `filterBoundInstallationIds`, `assertCustomerInstallationBound`, `installationSchema`, 10m bound / 60s unbound / never-cache unknown cache, `inFlight` coalescing, `refusedInstallations` telemetry dedup).
- **All 4 production call sites of `isAllowedCustomerAccountId` (all 4 already have `installationId` in scope):**
  1. `apps/web-platform/server/github/customer-bindings.ts` (`isCustomerInstallationBound(installationId)`)
  2. `apps/web-platform/app/api/webhooks/github-customer/route.ts` (`POST`, `installationId` validated immediately above)
  3. `apps/web-platform/server/github-app.ts` (`installationEligible(kind, installation)` — `installation.id` on `AppInstallationSummary`, called by `findOrgInstallationForUser` and `findInstallationByAccountLogin`)
  4. `apps/web-platform/server/github-app.ts` (`findInstallationForLoginDetailed` — `data.id` narrowed directly above)
- **All 3 webhook test files mocking `isAllowedCustomerAccountId`:**
  - `apps/web-platform/test/server/webhooks/github-customer-route.test.ts`
  - `apps/web-platform/test/server/webhooks/webhook-push-dispatch.test.ts`
  - `apps/web-platform/test/github-webhook-founder-attribution.test.ts`
- **All 4 test files whose unmocked `GET /app/installations/{id}` responses omit top-level `id`:**
  - `apps/web-platform/test/server/github/customer-bindings.test.ts` (`boundBody()`)
  - `apps/web-platform/test/github-app-kind-isolation.test.ts` (3 inline mocks including T10)
  - `apps/web-platform/test/github-app-find-installation.test.ts` (`skips an unbound org before any token mint`)
  - `apps/web-platform/test/install-route.test.ts` (2 inline mocks reaching real `assertCustomerInstallationBound(42)`)
- **Existing test pins, censuses & baselines:**
  - `apps/web-platform/test/server/github/customer-bindings.test.ts` pins `DOGFOOD_ACCOUNT_IDS === [145963795]` and currently forbids `process.env` / `node:fs` / `.json"` in `customer-bindings.ts`.
  - `apps/web-platform/test/github-app-kind-isolation.test.ts` pins `CREDENTIAL_READERS` (regex `GITHUB_APP_ID|GITHUB_APP_PRIVATE_KEY|CUSTOMER_GITHUB_APP_ID|CUSTOMER_GITHUB_APP_PRIVATE_KEY` — does NOT match `CUSTOMER_GITHUB_APP_BINDINGS`) and `RAW_JWT_OR_CREDS_CALLERS` (already includes `server/github/customer-bindings.ts`).
  - `apps/web-platform/test/github-url.test.ts` pins `fetch(` count = 1 in `server/github/customer-bindings.ts`.
  - `apps/web-platform/test/repo-wide-suites.ts` + `apps/web-platform/test/repo-wide-containment.test.ts` require any Vitest suite reading `knowledge-base/` to be listed in `REPO_WIDE_SUITES`.
  - `plugins/soleur/test/fixture-relative-assert.baseline.txt` baselines `scripts/bootstrap-customer-github-app.sh` at `2` (`> "$PEM_FILE"` and `> "$SECRET_FILE"`). New file writes in `--stage verify-binding` must use Python `os.open(..., 0o600)` over stdin pipe (never a 3rd shell redirect) so the baseline stays at `2`.
  - `scripts/lint-orphan-test-suites.sh` auto-discovers `*.test.sh` via `git ls-files`; its `REQUIRED_RUNNERS` array (currently floored at `< 8`) enrolls **live guard runners** (so enroll `scripts/customer-dpa-register-guard.sh` and bump the floor to `< 9`).
- **DPA register & guard surface:**
  - `knowledge-base/legal/customer-dpa-register.md` (`## Executed Customer DPAs (Append-Only)`, 11 columns, `Record ID` col 1, `Status` col 10, placeholder `_(none yet — 0 signed rows)_`, status enum `dpa-signed | active | superseded | terminated-deletion-pending | terminated-deleted`).
  - `scripts/tenant-dpa-register-guard.sh` is scoped to `#3723` (`tenant-dpa-register.md` / `breach-register.md`) and checks `dpa-signed` only.
  - `scripts/lint-legal-registers.sh` checks `customer-dpa-register.md` only for `TBD`/`TODO` markers.
- **Bootstrap & runbook:**
  - `scripts/bootstrap-customer-github-app.sh` (hardened xtrace-refusing, RAM-tmpfs `0600` shred-trapped Tier-B customer JWT stages `1`, `2`, `webhook-align`, `resolve-binding`; pre-existing `9007199054740991` typo in both `is_positive_safe_integer` and `resolve-binding` Python block, plus `T11` in `scripts/bootstrap-customer-github-app.test.sh` testing `9007199054740992`).
  - `knowledge-base/engineering/operations/runbooks/segment-b-takeover-offboarding.md` §2 and §4.
- **Architecture & C4:**
  - `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md` (Amendment 2026-12-17 still says `DOGFOOD_ACCOUNT_IDS` is the complete binding set and Gate-A is deferred).
  - `knowledge-base/engineering/architecture/diagrams/model.c4` (three `api -> github` / `github -> api` edges say `DOGFOOD_ACCOUNT_IDS` alone — must update and regenerate `model.likec4.json` via `bash scripts/regenerate-c4-model.sh`).
- **Installed SDK & toolchain verification (`apps/web-platform/package.json` & `node_modules`):**
  - `next: ~16.4.6`, `react: ^19.1.0`, `zod: 4.6.6` (`zod/v4`), `typescript: ^5.7.0`, `vitest: ^4.1.11`; `App Router` (modifies one existing dynamic `POST` Route Handler `app/api/webhooks/github-customer/route.ts` only; zero new routes, zero `"use client"` components, zero `"use server"` functions).
  - Verified live in `apps/web-platform/node_modules/zod/v4/classic/schemas.d.ts`:
    - Line 377: `export declare function int(params?: string | core.$ZodCheckNumberFormatParams): ZodInt;` (`ZodInt` enforces `safeint` natively — `Number.MAX_SAFE_INTEGER = 9007199254740991` accepted, `9007199254740992` / `0` / `-1` / `1.5` rejected; avoids the `*legacy*` JSDoc on `z.number().int()` at lines 346–347).
    - Line 531: `export declare function strictObject<T extends core.$ZodLooseShape>(shape: T, params?: string | core.$ZodObjectParams): ZodObject<util.Writeable<T>, core.$strict>;`.
  - Verification commands: `cd apps/web-platform && npx next typegen && NODE_OPTIONS=--max-old-space-size=8192 npm run typecheck && npm run lint && npm run test:ci`.

### Institutional Learnings Applied

- `security-issues/2026-12-21-null-repo-binding-bypass-and-review-round-hardening.md` (`#14324`): grep all non-`importOriginal` `vi.mock("@/server/github/customer-bindings")` blocks when changing exports; keep AST census tests fast via pre-filter regex.
- `integration-issues/2026-12-16-github-app-customer-manifest-public-and-org-conversion.md` (`#14274`): public customer App relies entirely on fail-closed binding allowlist before persistence or LLM egress.
- `logic-errors/2026-12-18-classify-faults-in-the-shared-resolver-answer-them-at-the-route.md` (`#14353`): keep distinct fault classification in shared resolver/observability while preserving uniform caller-facing refusal; use `NODE_OPTIONS=--max-old-space-size=8192` for web-platform `tsc`.
- `2026-05-26-awk-pipe-delimited-markdown-table-column-offset.md` (`#4501`), `2026-04-22-markdown-table-parser-papercuts-and-review-diff-direction.md` (`#2795`), `best-practices/2026-05-21-calibration-fixture-probe-and-markdown-table-pipe-escapes.md` (`#4265`), `2026-07-15-narrowing-is-not-anchoring-and-a-documented-class-recurred-four-times-in-one-pr.md` (`#6456`): resolve markdown table columns by header name, protect escaped `\|` and `\\|`, strip outer formatting symmetrically, match exact cell values, test populated + adversarial fixtures (never vacuous empty-only).
- `2026-12-07-pino-mirror-dedupe-swallows-sentry-fallback-ops.md` (`#13678`): pass plain `{ name, message }` (never `Error` instance) to `reportSilentFallback` with no preceding `log.error({ err })`.
- `runtime-errors/2026-04-28-module-load-throw-collapses-auth-surface.md` (`#3014`): parse `CUSTOMER_GITHUB_APP_BINDINGS` lazily at call time, never throw at module import.
- `2026-11-20-a-shell-mirror-of-an-app-rule-diverged-on-trim-json-strictness-and-exit-status.md` (`#12918`): drive identical adversarial JSON/ID edge cases across TS and shell/Python suites and assert `<output>|<rc>` in shell cases.
- `2026-08-06-my-compliance-pr-breached-its-own-undertaking-and-every-gate-was-green.md` (`#7342`) & `workflow-patterns/2026-11-29-run-the-commands-in-public-copy-and-check-what-the-advice-hides.md` (`#13164`): keep public repo diffs, tests, fixtures, and PR prose strictly neutral with synthesized IDs only (`cq-test-fixtures-synthesized-only`).
- `test-failures/2026-12-20-my-mutation-battery-mutated-the-code-and-never-moved-the-fixtures.md` (`#14407`), `security-issues/2026-12-09-pqc-tls-ssh-probe-openssl4-spoofing-and-guard-vacuity.md` (`#13804`), `workflow-patterns/2026-12-15-subprocessors-parity-guard-and-shard-registration.md` (`#14226`): enumerate fixture axes before mutation battery; obey `guard-vacuity-floor` + `fixture-relative-assert` + 4-site shard registration (`scripts/test-all.sh`, `scripts/lint-orphan-test-suites.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/regenerate-shard-manifest.py`) + `scripts/test-affected-kb-consumers.test.sh`.

### CLAUDE.md / AGENTS Conventions in Play

`hr-github-app-auth-not-pat`, `hr-weigh-every-decision-against-target-user-impact`, `hr-gdpr-gate-on-regulated-data-surfaces`, `hr-observability-as-plan-quality-gate`, `hr-observability-layer-citation`, `hr-third-party-content-grep-on-undertaking`, `hr-technical-fork-is-not-an-operator-question`, `cq-silent-fallback-must-mirror-to-sentry`, `cq-write-failing-tests-before`, `cq-test-fixtures-synthesized-only`, `cq-assert-anchor-not-bare-token`, `cq-cite-content-anchor-not-line-number`.

### Settled Rulings & Domain Conditions (2026-12-21)

All decisions are persisted in `knowledge-base/project/specs/feat-one-shot-14422-gate-a-customer-binding/decision-challenges.md`:

- **CTO F1:** Ruled by CTO agent, 2026-12-21: commit the reviewed Gate-A `record_id` list as `apps/web-platform/server/github/gate-a-binding-records.json` (initialized to `[]`), statically imported into `customer-bindings.ts` via `resolveJsonModule: true` (Zod-validated and re-exported as `GATE_A_CUSTOMER_BINDING_RECORD_IDS: readonly string[]`), combined lazily at call time with optional `process.env.CUSTOMER_GITHUB_APP_BINDINGS` (memoized on raw env string) - gives both TypeScript and Python/bash CI guard one unambiguous RFC 8259 JSON format with zero `Dockerfile` edits and zero runtime `node:fs` reads.
- **CTO F2:** Ruled by CTO agent, 2026-12-21: intersection activation (`committed ∩ doppler`); ignore uncommitted Doppler keys (zero activation) and emit a once-per-env-value non-fatal `reportSilentFallback` warning with count only (never raw keys or IDs) - preserves zero-downtime partner onboarding/offboarding transitions without allowing unreviewed Doppler keys to activate.
- **CTO F3:** Ruled by CTO agent, 2026-12-21: scoped per-entry fail-closed for isolated missing/schema-invalid committed `record_id` entries + whole-Gate-A fail-closed on structural JSON corruption (invalid JSON, non-plain-object root, `__proto__`/`constructor`/`prototype` keys, duplicate JSON keys) or any ID collision (duplicate `account_id` or `installation_id` across active committed Gate-A entries, or collision with `DOGFOOD_ACCOUNT_IDS`); `DOGFOOD_ACCOUNT_IDS` always unaffected - protects cross-partner isolation on staged rollouts while failing closed on global integrity violations.
- **CTO F4:** Ruled by CTO agent, 2026-12-21: replace `isAllowedCustomerAccountId(accountId)` with `isAllowedCustomerInstallationAccount(accountId: number, installationId: number): boolean` across all 4 production call sites, delete the 1-arg export, and update all 3 webhook test mocks in lockstep - eliminates the `findInstallationForLoginDetailed` shadowing bug and enforces `installation_id` pins at every site including the zero-network webhook pre-filter.
- **CTO F5:** Ruled by CTO agent, 2026-12-21: require strict top-level `id: z.int().positive()` and `parsed.data.id === installationId` in `customer-bindings.ts` `installationSchema` (mismatch/absence → `"unbound"` + `installation-parse` Sentry mirror), updating all 4 affected test files' mock responses (`customer-bindings.test.ts`, `github-app-kind-isolation.test.ts`, `github-app-find-installation.test.ts`, `install-route.test.ts`) - achieves strict parity with `bootstrap-customer-github-app.sh`.
- **CTO F6:** Ruled by CTO agent, 2026-12-21: create dedicated `scripts/customer-dpa-register-guard.sh` (+ `scripts/customer-dpa-register-guard.test.sh` wired into `test-all.sh`, `lint-orphan-test-suites.sh`, `test-affected-paths.sh`, and shard manifest, plus a separate `REPO_WIDE_SUITES` Vitest parity suite `apps/web-platform/test/customer-dpa-register-parity.test.ts`), and add `--stage verify-binding --record-id <ID> (--installation-id <ID> | --pre-install)` (refining optional `--installation-id` so skipping live GitHub verification is explicit and fail-closed) to `scripts/bootstrap-customer-github-app.sh` delegating register validation to `scripts/customer-dpa-register-guard.sh` - keeps `#4330`/`#13980` Customer DPA enforcement isolated from `#3723` `tenant-dpa-register-guard.sh` and reuses Tier-B PEM handling without adding a second PEM-reading script.
- **CLO L1:** Ruled by CLO agent, 2026-12-21: keep `docs/legal/*` (including `sub-processors.md`, Eleventy mirrors, `LEGAL_DOC_SHAS`, `TC_VERSION`), `article-30-register.md`, `article-30-2-register.md` (`P-4` reserved), and `compliance-posture.md` `## Vendor DPA Status` untouched at 0 enrolled partners; add merge-conditioned top-of-file HTML comment in `compliance-posture.md` and merge-conditioned guard note in `customer-dpa-register.md`.
- **CLO L2:** Ruled by CLO agent, 2026-12-21: keep `Organization` as the default and conditionally permit `account.type === "User"` for verified contracting B2B solo founders subject to four binding Gate-A preconditions (B2B legal-entity Order Block; mandatory non-waivable `Doppler Inc` Art. 28(3) DPA + Chapter V + secret-version-history verification and `sub-processors.md` / Schedule 2 alignment before writing any `User` `account_id` to `CUSTOMER_GITHUB_APP_BINDINGS`; Selected-repositories scoping; branch-protection/Environment feasibility) plus mandatory Art. 28(3)(g)/Art. 17 offboarding pruning of both committed `gate-a-binding-records.json` and Doppler `CUSTOMER_GITHUB_APP_BINDINGS`.
- **CPO C1–C4 & COO Traps E1–E4 / O1–O3:** CPO approved with conditions (C1 exact runbook activation order recommending pre-seeding `{ account_id }` before Install; C2 unpinned `account_id` default + pinned reinstall-recovery caveat; C3 offboarding parity + Doppler pruning before fleet redeploy and DPA §13.4 confirmation; C4 whole-map pre-activation verification + zero-PII telemetry). COO additionally caught the `--format docker` newline-corruption trap (`--stage verify-binding` MUST reject `\n`/`\r` in `CUSTOMER_GITHUB_APP_BINDINGS` and runbook MUST prescribe `jq -c` compact single-line JSON), `web-platform-release.yml` vs `track.sh` rollout distinction, and suspend-first offboarding ordering.

### Research Reconciliation — Spec vs. Codebase

| Claim / Assumption | Codebase Reality | Plan Response |
|---|---|---|
| Existing `isAllowedCustomerAccountId(accountId)` suffices for Gate-A entries with optional `installation_id` | All 4 production call sites already have `installationId` in scope; keeping an account-only predicate leaves a shadowing bug in `github-app.ts` (`findInstallationForLoginDetailed`) and skips pre-filter enforcement in `github-customer/route.ts` | CTO F4: replace with `isAllowedCustomerInstallationAccount(accountId, installationId)` across all 4 sites + 3 webhook test mocks |
| `customer-bindings.ts` `installationSchema` validates response `id` | `customer-bindings.ts` parses `account` and `suspended_at` only (unlike `bootstrap-customer-github-app.sh`) | CTO F5: enforce strict `id === installationId` + update all 4 affected test files |
| `scripts/tenant-dpa-register-guard.sh` guards `customer-dpa-register.md` | It guards `#3723` `tenant-dpa-register.md` (`dpa-signed` only); `lint-legal-registers.sh` only checks `TBD`/`TODO` on `customer-dpa-register.md` | CTO F6: add dedicated `scripts/customer-dpa-register-guard.sh` + `--stage verify-binding` in `bootstrap-customer-github-app.sh` + `REPO_WIDE_SUITES` Vitest parity suite |
| Adding Doppler env var requires `ci-deploy.sh` / `Dockerfile` edits | `ci-deploy.sh` & `soleur-doppler-fetch.sh` pass all of `soleur/prd` into container `--env-file` (`--format docker` escapes real newlines to `\n`!), and static JSON imports bundle inline in Next.js + esbuild | Zero infra/`Dockerfile` edits; enforce compact single-line JSON (reject `\n`/`\r`) in `--stage verify-binding` via `doppler --json` keyed envelope and prescribe `jq -c` in runbook (COO Trap E2) |
| `#14422` might overlap `#14515` / PR `#14516` on `detect-installation` | None of the 8 `app/api/repo/*` routes touch `DOGFOOD_ACCOUNT_IDS` or `isAllowedCustomerAccountId` directly | Zero edits to `apps/web-platform/app/api/repo/*` |
| `logger.info` webhook drop logs ship to Better Stack | `apps/web-platform/infra/vector.toml` (`app_container_warn_filter`) ships only `level_int >= 40` (WARN/ERROR/FATAL); `logger.info` stays in local container stdout/journald | Reconciled in `## Observability` |

## Problem Statement

Wave 3B PR 2 (`#14324`, `ADR-350`) shipped the fail-closed `ops` vs `customer` GitHub App runtime split and dedicated `/api/webhooks/github-customer` ingress, but deferred the Gate-A partner binding mechanism (`S1`) because zero Customer DPAs were executed at merge time. Today `apps/web-platform/server/github/customer-bindings.ts` hardcodes only `DOGFOOD_ACCOUNT_IDS = [145963795]`.

As a result:

1. Design Partner #1 cannot be enrolled without either widening `DOGFOOD_ACCOUNT_IDS` (violating dogfood/partner separation and exposing partner IDs in a public repository) or bypassing the binding gate.
2. There is no mechanical CI guard preventing a committed partner binding from outliving an unexecuted, superseded, or terminated row in `knowledge-base/legal/customer-dpa-register.md`.
3. There is no pre-activation verification command that checks `account_id`, optional `installation_id` match, `suspended_at == null`, `account.type`, compact single-line Doppler JSON validity across all enrolled partners, and `customer-dpa-register.md` status before redeploy.

## Proposed Solution

Implement the two-key split-record Gate-A binding path ruled by CTO (F1–F6), CLO (L1–L2), CPO (C1–C4), and COO:

1. **Committed reviewed record list (public-neutral):** Add `apps/web-platform/server/github/gate-a-binding-records.json`, initialized to `[]` (0 enrolled partners). It holds **only** opaque `Record ID` strings matching `knowledge-base/legal/customer-dpa-register.md` — never GitHub `account_id`, `installation_id`, logins, or personal names. Statically imported into `customer-bindings.ts` via `resolveJsonModule: true` (Zod-validated and exported as `GATE_A_CUSTOMER_BINDING_RECORD_IDS: readonly string[]`).
2. **Runtime Doppler binding map (private, optional):** Read `process.env.CUSTOMER_GITHUB_APP_BINDINGS` lazily at call time (memoized on the raw env string — zero module-load throw), containing compact single-line JSON mapping `<record_id> -> { "account_id": <safe positive int>, "installation_id"?: <safe positive int> }`. Runtime activates strictly `record_id ∈ (committed ∩ doppler)` with F2 intersection semantics, F3 scoped-per-entry vs whole-Gate-A fail-closed rules, and zero raw env/ID leakage in logs or Sentry.
3. **Consistent `(accountId, installationId)` enforcement & response `id` pin:** Replace `isAllowedCustomerAccountId(accountId)` with `isAllowedCustomerInstallationAccount(accountId, installationId)` across all 4 production call sites (and 3 webhook test mocks), and validate top-level `id === installationId` in `installationSchema` (updating 4 test files). `DOGFOOD_ACCOUNT_IDS` stays `[145963795] as const` and is never widened or affected by Gate-A config faults.
4. **Customer DPA register CI parity guard (single parser):** Add `scripts/customer-dpa-register-guard.sh` (column-anchored fail-closed parser over `knowledge-base/legal/customer-dpa-register.md` `## Executed Customer DPAs (Append-Only)` enforcing `Record ID` case-insensitive uniqueness, placeholder exclusion, `Status ∈ {dpa-signed, active}`, and `gate-a-binding-records.json ⊆ admissible rows`) with `scripts/customer-dpa-register-guard.test.sh` registered across all 4 test-runner sites plus a `REPO_WIDE_SUITES` Vitest parity suite `apps/web-platform/test/customer-dpa-register-parity.test.ts` delegating to the same script.
5. **Pre-activation verification stage:** Extend `scripts/bootstrap-customer-github-app.sh` with `--stage verify-binding --record-id <RECORD_ID> (--installation-id <ID> | --pre-install)` reusing its hardened Tier-B tmpfs/shred/customer-JWT path to verify: (a) register parity via `scripts/customer-dpa-register-guard.sh`, (b) compact single-line JSON (no `\n`/`\r`) and full-map structural + collision validity of `CUSTOMER_GITHUB_APP_BINDINGS` across all committed records (COO Traps E2/E4, CPO C4), (c) `account_id` (and optional `installation_id`) match against live customer-JWT `GET /app/installations/{id}` with `id === installation_id`, `suspended_at == null`, and `account.type ∈ {Organization, User}` (emitting mandatory `User`-account Gate-A checklist warning on stdout when `account.type === "User"` per CLO L2), printing only neutral status tokens (zero secrets, logins, or raw IDs on stdout or stderr).
6. **ADR-350, C4, runbook & legal posture alignment:** Amend `ADR-350`, update the 3 `DOGFOOD_ACCOUNT_IDS`-only edges in `model.c4` + regenerate `model.likec4.json`, update `segment-b-takeover-offboarding.md` §2 and §4 per CLO L2 + CPO C1–C3 + COO sequencing, and add the CLO L1 merge-conditioned notes to `compliance-posture.md` and `customer-dpa-register.md`.

## Technical Approach

### Architecture & Exact Data Contracts

#### 1. Committed Reviewed List (`apps/web-platform/server/github/gate-a-binding-records.json`)

- Initial committed content: `[]\n`.
- Schema: JSON array of unique (case-insensitively via `.toLowerCase()`) non-empty opaque register `Record ID` strings matching `/^(?=.*[A-Za-z])[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/` (requires at least one ASCII letter so a raw numeric GitHub `account_id` or `installation_id` can never be committed as a `Record ID`) **AND** explicitly rejecting prototype keys (`"__proto__"`, `"constructor"`, `"prototype"`). Matching across committed list, register, and Doppler is exact and case-sensitive.
- Statically imported in `apps/web-platform/server/github/customer-bindings.ts` (`import rawGateABindingRecords from "./gate-a-binding-records.json";`), passed directly to `gateARecordIdsSchema.parse(rawGateABindingRecords)` (no `as` cast needed even though `[]` infers as `never[]`), and exported as `export const GATE_A_CUSTOMER_BINDING_RECORD_IDS: readonly string[]`.

#### 2. Runtime Doppler Map (`process.env.CUSTOMER_GITHUB_APP_BINDINGS`)

- Stored in Doppler `soleur/prd` as **compact single-line JSON** (zero `\n`/`\r` so `doppler secrets download --no-file --format docker` never injects literal `\n` escapes).
- Shape (unpinned default per CPO C2):

```json
{"DPA-2026-001":{"account_id":770001}}
```

- Shape (with optional `installation_id` pin):

```json
{"DPA-2026-001":{"account_id":770001,"installation_id":880001}}
```

- Exported pure validator `parseGateABindings(rawEnv: string | undefined, committedRecordIds: readonly string[])` returning `{ byAccountId: ReadonlyMap<number, { installationId?: number }>; warnings: readonly GateABindingConfigWarning[] }` (tested directly for the F2/F3 matrix with zero side effects; `getActiveGateABindings()` wraps it with O(1) lazy memoization keyed on a `const UNINITIALIZED = Symbol("uninitialized")` sentinel + `rawEnv`):
  - **Empty / unset handling:** If `rawEnv === undefined || rawEnv.trim() === ""`:
    - When `committedRecordIds.length === 0`: return empty active map, **0 Sentry events**.
    - When `committedRecordIds.length > 0`: return empty active map, emit `reportSilentFallback` with `reason: "env_missing"`.
  - **Size cap:** Reject `rawEnv.length > MAX_BINDINGS_ENV_CHARS` (`65_536`, ~800 partners) before `JSON.parse` → whole-Gate-A fail-closed (`reason: "env_too_large"`).
  - **Duplicate JSON key & prototype-key detection (post-`JSON.parse` grammar pass):**
    - Run `JSON.parse(rawEnv)` first (ECMA-262 `CreateDataProperty` never mutates `Object.prototype`, and success guarantees valid RFC 8259 syntax and rejects UTF-8 BOM). If `JSON.parse` throws → whole-Gate-A fail-closed (`reason: "invalid_json"`, emits Sentry alert even when `committedRecordIds` is `[]` so corrupted Doppler JSON is always observable).
    - Require non-null plain object root (`parsed !== null && typeof parsed === "object" && !Array.isArray(parsed)`); else whole-Gate-A fail-closed (`reason: "invalid_root_type"`).
    - Run a single stack-based RFC 8259 token pass over `rawEnv` (`{ kind: "object", expectKey: boolean, keys: Set<string> }` / `{ kind: "array" }`): inside string literals, on `\` advance `i += 2` (handles `"foo\\"` cleanly without stale-flag bugs); `,` sets `top.expectKey = true` **only** when `top.kind === "object"` (never inside arrays); `:` and key consumption set `top.expectKey = false`; decode every object key token via `JSON.parse(rawKeyToken)` before checking per-object-frame duplicates (`reason: "duplicate_json_key"`) AND `FORBIDDEN_KEYS` (`"__proto__"`, `"constructor"`, `"prototype"` → `reason: "forbidden_key"`) at **every** nesting depth (defeats Unicode escapes like `"\u005f\u005fproto\u005f\u005f"`, `"\u0044PA-2026-001"`, and surrogate-pair duplicates, while handling repeated `"account_id"` across valid sibling objects).
    - Store top-level entries in `Map<string, unknown>` via `Object.entries(parsed)` (never plain-object prototype lookup) **before** per-entry schema validation, so a typo inside a newly staged *uncommitted* Doppler entry cannot fail-closed already-live committed partners.
  - **Intersection & per-entry validation (CTO F2 + F3):**
    - Count `uncommittedCount` = keys in the top-level `Map` not in `committedSet`. Never activate them.
    - For each `recordId` in `committedRecordIds`:
      - If absent from top-level `Map`: increment `missingCount`, do not activate `recordId`, continue.
      - Validate value with `z.strictObject({ account_id: safePositiveInt, installation_id: safePositiveInt.optional() })` where `safePositiveInt = z.int().positive()` (`apps/web-platform/node_modules/zod/v4/classic/schemas.d.ts:377,531`, native `safeint`). If invalid: increment `invalidCount`, do not activate `recordId`, continue.
    - **Independent dual-warning emission & Sentry searchability:** Inside the unmemoized parse path (runs once per distinct `rawEnv`), emit `reportSilentFallback` (`feature: "github-app"`, `op: "customer-bindings-config"`, plain `{ name: "CustomerBindingsConfigError", message: "..." }` — never an `Error` instance — with `tags: { reason }`, `extra: { reason, ...counts }`, and `fingerprint: ["github-app", "customer-bindings-config", reason]`) independently for `uncommittedCount > 0` (`reason: "uncommitted_doppler_keys"`, `count: uncommittedCount`) AND for `missingCount + invalidCount > 0` (`reason: "invalid_or_missing_entries"`, `missingCount`, `invalidCount`) — zero raw keys, `recordId`s, `account_id`s, or `installation_id`s.
    - **Collision check (whole-Gate-A fail-closed per CTO F3):** Across all valid committed Gate-A entries (`committed ∩ doppler` — intentionally scoped to committed entries at runtime so a staged typo in an uncommitted key cannot break active Partner #1, while `--stage verify-binding` checks collisions over the entire Doppler map before deploy):
      - Any `entry.account_id` in `DOGFOOD_ACCOUNT_IDS` → discard ALL Gate-A entries + emit `reportSilentFallback` (`reason: "dogfood_account_collision"`).
      - Any duplicate `account_id` across two committed entries → discard ALL Gate-A entries + emit `reportSilentFallback` (`reason: "duplicate_account_id"`).
      - Any duplicate `installation_id` across two committed entries → discard ALL Gate-A entries + emit `reportSilentFallback` (`reason: "duplicate_installation_id"`).
  - **Complete enumerated `op: "customer-bindings-config"` `reason` set (11 values):** `env_missing`, `env_too_large`, `invalid_json`, `invalid_root_type`, `forbidden_key`, `duplicate_json_key`, `uncommitted_doppler_keys`, `invalid_or_missing_entries`, `dogfood_account_collision`, `duplicate_account_id`, `duplicate_installation_id`.
  - **Cache & test reset hygiene:**
    - Memoize only the single current `(rawEnv, activeGateA)` snapshot (O(1) memory) initialized to `UNINITIALIZED`. When `rawEnv` changes from a previously memoized value, also `cache.clear()` so tests or env updates never serve stale installation binding cache entries (zero prod cost since container env is immutable).
    - Reset memoized snapshot back to `UNINITIALIZED` inside `_resetCustomerBindingStateForTesting()`.
    - **Never throw at module load** (`runtime-errors/2026-04-28-module-load-throw-collapses-auth-surface.md`).

#### 3. Authorization Predicate (`isAllowedCustomerInstallationAccount`)

```ts
/**
 * Single encapsulated predicate for whether a (GitHub account ID, installation ID)
 * pair is admitted by either the immutable dogfood set or an active reviewed Gate-A binding.
 */
export function isAllowedCustomerInstallationAccount(
  accountId: number,
  installationId: number,
): boolean {
  if (
    !Number.isSafeInteger(accountId) ||
    accountId <= 0 ||
    !Number.isSafeInteger(installationId) ||
    installationId <= 0
  ) {
    return false;
  }
  // Always evaluate lazily-memoized Gate-A config BEFORE the dogfood return
  // (O(1) string-identity hit; 0 Sentry events on clean baseline) so corrupted
  // Doppler JSON surfaces immediately even on dogfood-only traffic.
  const activeGateA = getActiveGateABindings();
  if (DOGFOOD_ACCOUNT_IDS.some((id) => id === accountId)) {
    return true;
  }
  const entry = activeGateA.byAccountId.get(accountId);
  if (!entry) return false;
  if (entry.installationId !== undefined) {
    return entry.installationId === installationId;
  }
  return true;
}
```

- `isCustomerInstallationBound(installationId)` validates `installationSchema` including `id: safePositiveInt` and `account.id: safePositiveInt`, checks `parsed.data.id === installationId` (mismatch/absence → `reportSilentFallback` `op: "installation-parse"` + remember `"unbound"`), checks `suspendedAt == null`, and calls `isAllowedCustomerInstallationAccount(account.id, installationId)`.
- All 4 production call sites use `isAllowedCustomerInstallationAccount(accountId, installationId)`:
  1. `apps/web-platform/server/github/customer-bindings.ts` (`isCustomerInstallationBound`)
  2. `apps/web-platform/app/api/webhooks/github-customer/route.ts` (`POST` owner pre-filter)
  3. `apps/web-platform/server/github-app.ts` (`installationEligible`)
  4. `apps/web-platform/server/github-app.ts` (`findInstallationForLoginDetailed`)
- The 1-arg `isAllowedCustomerAccountId` export is deleted (CTO F4).

#### 4. Customer DPA Register Guard (`scripts/customer-dpa-register-guard.sh`)

- Shell wrapper (`#!/usr/bin/env bash`, `set -euo pipefail`, POSIX-portable — no `stat -c`, `readlink -f`, `sed -i`, `date -d`, or bare `timeout`) invoking `python3 -I` (isolated mode, deterministic, RFC 8259 JSON with `object_pairs_hook` + `parse_constant` rejecting `NaN`/`Infinity` + char-by-char markdown table parser). Stderr errors carry `::error::customer-dpa-register-guard:` prefix (matching `scripts/tenant-dpa-register-guard.sh`).
- CLI interface (minimal 2-subcommand surface — uncalled `list-admissible` cut per YAGNI):
  - `scripts/customer-dpa-register-guard.sh [--register <path>] [--bindings <path>] assert-parity` — asserts **subset inclusion** (`committed ⊆ admissible`, not equality, so adding a `dpa-signed` register row before committing its `Record ID` never deadlocks onboarding): every `Record ID` in `<bindings>` (default `apps/web-platform/server/github/gate-a-binding-records.json`) is valid, case-insensitively unique, matches `/^(?=.*[A-Za-z])[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/`, is not in `{"__proto__", "constructor", "prototype"}`, and exact-matches (case-sensitive) a non-placeholder row in `<register>` (default `knowledge-base/legal/customer-dpa-register.md`) under `## Executed Customer DPAs (Append-Only)` with `Status ∈ {"dpa-signed", "active"}`. Prints `customer-dpa-register-parity:ok records=<N> admissible=<M>` on exit 0.
  - `scripts/customer-dpa-register-guard.sh [--register <path>] check-record <RECORD_ID>` — exits 0 and prints `record_status=<status>` iff `<RECORD_ID>` exact-matches a row in `<register>` with `Status ∈ {"dpa-signed", "active"}`; exits 1 if absent or status is `superseded`/`terminated-deletion-pending`/`terminated-deleted`; exits 2 on malformed/unreadable table or invalid CLI arg.
- **Fail-closed parser & exit-code guarantees:**
  - **Exit `2` (cannot decide / invalid input):** CLI usage errors (unknown flag, empty arg, extra positional arg), missing/unreadable/directory/broken-symlink/non-UTF-8 files, leading or embedded UTF-8 BOM `\ufeff`, lone `\r` (split strictly on `\r?\n`, never Python `str.splitlines()`), missing OR duplicate `## Executed Customer DPAs (Append-Only)` section headings (tolerate trailing whitespace / optional closing `##`; end section ONLY on H1/H2 `^#{1,2}(?:\s|$)` so H3 subsections cannot hide a second table), any HTML comment marker (`<!--` or `-->`) inside the section outside fenced blocks, fenced code blocks (both ```` ```+ ```` and `~~~+` with up to 3 leading spaces and matching fence char/length) ignored so example tables cannot spoof rows, missing/duplicate `Record ID` or `Status` header columns, missing or invalid separator row (every cell must match `^:?-+:?$` with exact header width), table rows missing leading or trailing unescaped `|` (after `rstrip(" \t")`), multiple tables or stray pipe rows, column-count mismatch on any data row (too few or too many cells vs header), placeholder row `_(none yet — 0 signed rows)_` (matched BEFORE inline formatting strip) having non-empty sibling cells OR coexisting with real data rows, duplicate `Record ID` rows (case-insensitive via `.lower()`), invalid `Record ID` shape or prototype key in register or JSON, unknown `Status` outside closed set `{"dpa-signed", "active", "superseded", "terminated-deletion-pending", "terminated-deleted"}`, malformed or duplicate-key or non-array or `NaN`/`Infinity` bindings JSON.
  - **Exit `1` (valid inputs failing assertion):** `assert-parity` when any committed `Record ID` is missing from admissible register rows (or in `superseded`/`terminated-deletion-pending`/`terminated-deleted`); `check-record` when `<RECORD_ID>` is absent or non-admissible.
  - **Exit `0`:** assertion satisfied.
  - Char-by-char pipe splitter handles `\\|` (escaped backslash before real pipe) vs `\|` (escaped pipe inside cell); outer markdown wrappers (backticks, `*`, `**`) are stripped only symmetrically when enclosing the entire trimmed cell.

#### 5. Pre-Activation Verifier (`scripts/bootstrap-customer-github-app.sh --stage verify-binding`)

- Usage:
  `bash scripts/bootstrap-customer-github-app.sh --stage verify-binding --record-id <RECORD_ID> (--installation-id <ID> | --pre-install) [--require-committed] [--register <path>] [--bindings <path>] [--bindings-json-file <path>]`
  - **Strict CLI validation (exit `2`):** Requires `--record-id <RECORD_ID>` (validated against exact opaque alpha-containing regex + forbidden prototype keys); requires **exactly one** of `--installation-id <ID>` (positive safe integer `<= 9007199254740991`, fixing BOTH pre-existing `9007199054740991` typos in `is_positive_safe_integer` and `resolve-binding`'s Python block, using `if ...; then return 1; fi` safe under `set -e`, and updating `T11` in `scripts/bootstrap-customer-github-app.test.sh` to `9007199254740992` in lockstep) OR `--pre-install` (mutually exclusive — passing both or neither exits `2`); rejects unexpected positional arguments or passing `verify-binding`-only flags to other stages.
  - **Secret handling (zero argv secrets, RAM tmpfs + shred, baseline-2 preservation):**
    - Call `setup_customer_work_dir` FIRST (arming `umask 077` + `chmod 700 "$WORK_DIR"` + `EXIT`/`INT`/`TERM` shred traps before any secret touches tmpfs), adding `BINDINGS_ENV_FILE="$WORK_DIR/bindings-env.json"`.
    - Read `CUSTOMER_GITHUB_APP_BINDINGS` from Doppler via `doppler secrets get CUSTOMER_GITHUB_APP_BINDINGS --project soleur --config prd --json 2>/dev/null | python3 -I - "$BINDINGS_ENV_FILE" <<'PY'` writing inside Python via `os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)` (zero shell redirect site — preserves `fixture-relative-assert.baseline.txt` count = `2` and eliminates the `chmod 600` race window!) and extracting the real keyed Doppler envelope `envelope["CUSTOMER_GITHUB_APP_BINDINGS"]["computed"]` (`type(envelope) is dict`, key present, `type(entry) is dict`, `type(entry.get("computed")) is str`). On non-zero Doppler exit, emit a fixed neutral error message (never echo Doppler stderr). When `--bindings-json-file <path>` is passed (hermetic tests), read raw bytes directly from the file and reject `\n`/`\r`.
    - Under `--pre-install`, **skip** reading `CUSTOMER_GITHUB_APP_PRIVATE_KEY` (`soleur-github-app/prd`) and `CUSTOMER_GITHUB_APP_ID` (least privilege — no GitHub JWT needed), and skip requiring `curl`/`openssl` in preflight. Under `--bindings-json-file`, skip requiring `doppler` in preflight.
- Checks performed (all fail-closed, non-zero exit on any failure; wrap entire Python verifier in `try: ... except Exception:` printing only a static generic error class — zero tracebacks or raw input echo):
  1. **Register check:** invokes `scripts/customer-dpa-register-guard.sh --register <register> check-record <RECORD_ID>` → verifies `<RECORD_ID>` exists in `customer-dpa-register.md` with `Status ∈ {"dpa-signed", "active"}`.
  2. **Committed parity check:** invokes `scripts/customer-dpa-register-guard.sh --register <register> --bindings <bindings> assert-parity` (single source of truth for `<bindings>` JSON validation), then loads `<bindings>` to check whether `<RECORD_ID>` is present (reports `committed=yes` or `committed=pending_pr`; exits `1` if `--require-committed` is set and `<RECORD_ID>` is absent).
  3. **Whole-map Doppler JSON check (COO Traps E2 & E4, CPO C4):**
     - Rejects ANY `\n` or `\r` byte in raw `CUSTOMER_GITHUB_APP_BINDINGS` (prevents `doppler secrets download --format docker` newline corruption) and enforces `len(raw) <= 65_536` (`MAX_BINDINGS_ENV_CHARS`).
     - Parses with `object_pairs_hook` (rejecting duplicate keys at every depth) and `parse_constant` (rejecting `NaN`/`Infinity`), forbids `"__proto__"`, `"constructor"`, `"prototype"` at every depth, validates every top-level key against the opaque `Record ID` regex + case-insensitive uniqueness, validates every entry strictly (`type(v) is int` — never `isinstance(v, int)` — `1 <= v <= 9007199254740991`, no extra keys, `installation_id` optional), rejects any `account_id == 145963795` (cross-referenced to `DOGFOOD_ACCOUNT_IDS` in `customer-bindings.ts`), rejects duplicate `account_id` or duplicate `installation_id` across the **ENTIRE** Doppler map, verifies every already-committed `record_id` in `<bindings>` is present and valid in Doppler, verifies `<RECORD_ID>` exists in Doppler, and computes `extra_uncommitted_count` (keys in Doppler other than `committed ∪ {<RECORD_ID>}`).
     - Explicitly calls `customer_shred_file "$BINDINGS_ENV_FILE"` immediately after validation.
  4. **Target installation resolution & live customer-JWT check:**
     - If `--pre-install`: requires Doppler's entry for `<RECORD_ID>` to omit `installation_id` (if `installation_id` is already pinned in Doppler, fail closed — run with `--installation-id` to verify live), skips GitHub API call, and prints `verify_binding=ok`, `record_id=<RECORD_ID>`, `register_status=<status>`, `committed=<yes|pending_pr>`, `extra_uncommitted_count=<N>`, `live_installation_check=skipped_pre_install`, `account_match=skipped_pre_install`, `installation_match=skipped_pre_install`, `account_type=skipped_pre_install`, `suspended=skipped_pre_install`.
     - If `--installation-id <ID>`: if Doppler entry specifies `installation_id`, it MUST equal `<ID>` (else exit `1`, pinned mismatch); if Doppler entry omits `installation_id`, `<ID>` is verified as unpinned (`installation_match=unpinned_ok` per CPO C2). Calls shared `fetch_customer_installation_json` helper (`curl --disable --noproxy '*' --connect-timeout 10 --max-time 30 -sS -X GET -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28" -K "$CURL_CFG" --output "$INSTALL_FILE" --write-out '%{http_code}' "${GITHUB_API_BASE}/app/installations/${INSTALLATION_ID}" 2>/dev/null`) with Customer App JWT. Asserts HTTP 2xx, `type(data["id"]) is int and data["id"] == target_id`, `type(data["account"]["id"]) is int and data["account"]["id"] == expected_account_id`, `data["suspended_at"] is None`, and `data["account"]["type"] in ("Organization", "User")`.
     - If `data["account"]["type"] == "User"`, emits an explicit stdout operator-protection warning (`WARN: account.type=User — CLO Ruling L2 requires verified B2B Order Block, Doppler Inc Art. 28(3) DPA + Schedule 2 alignment, Selected-repositories scope, and branch-protection/Environment feasibility before activation`, per constitution stdout-for-operator-protection rule).
  5. **Strict stdout AND stderr neutrality:** Every error message redacts URLs and values (e.g. `ERROR: GET /app/installations/<redacted> returned HTTP <code|unknown>`) and redirects raw `curl`/`doppler` stderr to `/dev/null` — **never** prints `account.id`, `installation_id`, `account.login`, raw `CUSTOMER_GITHUB_APP_BINDINGS`, PEM, or JWT on stdout or stderr. Shreds all tmpfs files on exit.

### Attack Surface Enumeration (Security-Critical Authorization Surface)

| Vector / Path | Checked by Fix? | Control & Residual |
|---|---|---|
| Unreviewed Doppler `soleur/prd` key insertion (`CUSTOMER_GITHUB_APP_BINDINGS` key absent from git) | Yes | Intersection activation (CTO F2): runtime iterates `GATE_A_CUSTOMER_BINDING_RECORD_IDS` only; uncommitted Doppler keys never activate and emit count-only Sentry alert (`tags: { reason }`, dedicated `fingerprint`). |
| Committed `Record ID` without executed/active DPA row (or after offboarding flip to `terminated-deletion-pending`/`terminated-deleted`/`superseded`) | Yes | `scripts/customer-dpa-register-guard.sh` (CI, enrolled in `REQUIRED_RUNNERS`) + `test/customer-dpa-register-parity.test.ts` (`REPO_WIDE_SUITES`) + `--stage verify-binding`. |
| Mismatched `installation_id` on a pinned Gate-A `account_id` (webhook pre-filter, `findInstallationForLoginDetailed`, `installationEligible`, `isCustomerInstallationBound`) | Yes | CTO F4 replaces 1-arg `isAllowedCustomerAccountId` with 2-arg `isAllowedCustomerInstallationAccount(accountId, installationId)` at all 4 sites; 1-arg export deleted. |
| Malformed GitHub API response omitting or mismatching top-level `id` | Yes | CTO F5 adds strict `id: z.int().positive()` + `parsed.data.id === installationId` in `installationSchema`. |
| Prototype pollution / duplicate JSON keys / Unicode escapes / type coercion / `DOGFOOD_ACCOUNT_IDS` collision / cross-partner ID collision / oversized env | Yes | CTO F3: `MAX_BINDINGS_ENV_CHARS` cap, `JSON.parse`-first + decoded-key stack pass banning duplicate keys & `__proto__`/`constructor`/`prototype` at every depth, `Map` storage, `z.strictObject` + `z.int().positive()`, whole-Gate-A fail-closed on structural/collision fault. |
| Multi-line JSON in Doppler corrupted by `doppler secrets download --format docker` | Yes | COO Trap E2: `--stage verify-binding` reads keyed Doppler `--json` envelope and rejects `\n`/`\r`; runtime `JSON.parse` fails closed with Sentry alert on the first request (even dogfood traffic). |
| Public repo / test fixture / CLI stderr / telemetry leak of partner IDs or historical counts | Yes | `gate-a-binding-records.json` holds opaque alpha-containing Record IDs only (`[]` in this PR); Sentry `customer-bindings-config` emits counts/reason codes only; `--stage verify-binding` redacts URLs and suppresses raw `curl`/`doppler`/Python tracebacks; unit tests use strictly synthesized IDs (`cq-test-fixtures-synthesized-only`). |
| Cross-App credential fallback (`ops` vs `customer`) | Yes | `customer-bindings.ts` remains hard-wired to `createAppJwt("customer")`; `github-app-kind-isolation.test.ts` and `github-url.test.ts` censuses preserved. |
| Compromised holder of BOTH Doppler `soleur/prd` write access AND deploy authority remapping an *already-committed* `record_id` to a different `account_id` | Residual (documented) | Mitigated operationally by single-custodian Doppler access until Paid Partner #2 (Doppler Team RBAC + audit logs is Gate 4 in `segment-b-takeover-offboarding.md` §6) and `--stage verify-binding` pre-deploy verification. |
| `app/api/repo/*` routes (`detect-installation`, `install`, `setup`, `repos`, `create`) | Already gated | All 8 routes delegate to `assertCustomerInstallationBound` / `filterBoundInstallationIds` / `github-app.ts`; intentionally untouched to avoid conflict with `#14515`/PR `#14516`. |

### NFR Register Assessment (`knowledge-base/engineering/architecture/nfr-register.md`)

- **NFR-014 (Externalized Environment Configuration):** Strengthened — `CUSTOMER_GITHUB_APP_BINDINGS` is externalized in Doppler `soleur/prd` (zero partner IDs in git), with single-line JSON verification in `--stage verify-binding`.
- **NFR-024 (Attack Prevention) & NFR-041 (Link-Level Access Control):** Strengthened — two-key reviewed Gate-A allowlist + optional `installation_id` pinning + top-level response `id` verification across all customer-App entry points.
- **NFR-001 (Logging):** Preserved — structured pino + Sentry telemetry with zero partner PII/IDs or raw Doppler values in new config telemetry.
- **NFR-011 (Automated Functional Testability):** Strengthened — full Vitest unit + `REPO_WIDE_SUITES` parity suite + bash guard unit/mutation suite registered in `scripts/test-all.sh`.
- No database write frequency / WAL impact (zero DB reads/writes added; pure in-memory env parsing + existing customer-JWT lookup cache).

### Implementation Phases

#### Phase 1: Committed Record List & Core Runtime Binding Engine

- Create `apps/web-platform/server/github/gate-a-binding-records.json` (`[]`).
- Update `apps/web-platform/server/github/customer-bindings.ts`:
  - Statically import `gate-a-binding-records.json`, validate array of unique (case-insensitive) opaque alpha-containing Record IDs rejecting `__proto__`/`constructor`/`prototype` via `gateARecordIdsSchema.parse(rawGateABindingRecords)`, export `GATE_A_CUSTOMER_BINDING_RECORD_IDS`.
  - Implement exported pure `parseGateABindings(rawEnv, committedRecordIds)` and lazy O(1) `UNINITIALIZED`-sentinel memoized `getActiveGateABindings()` with `MAX_BINDINGS_ENV_CHARS = 65_536`, `JSON.parse`-first + decoded-key stack duplicate/forbidden-key pass (`if (ch === "\\") { i += 2; continue; }`), `Map<string, unknown>` top-level storage before per-entry `z.strictObject({ account_id: z.int().positive(), installation_id: z.int().positive().optional() })`, F2 intersection activation, F3 scoped per-entry vs whole-Gate-A fail-closed rules, independent dual-warning emission with Sentry `tags: { reason }` + `extra: { reason, ...counts }` + `fingerprint: ["github-app", "customer-bindings-config", reason]`, and `cache.clear()` when `rawEnv` changes from a previously memoized value.
  - Replace `isAllowedCustomerAccountId(accountId)` with `isAllowedCustomerInstallationAccount(accountId, installationId)` (delete 1-arg export), evaluating `getActiveGateABindings()` BEFORE the `DOGFOOD_ACCOUNT_IDS` early return.
  - Add top-level `id: z.int().positive()` and `account.id: z.int().positive()` to `installationSchema` and enforce `parsed.data.id === installationId` (mismatch/absence → `"unbound"` + `op: "installation-parse"` Sentry mirror).
  - Reset memoized env parse state back to `UNINITIALIZED` in `_resetCustomerBindingStateForTesting()`.
- Update the 3 other production call sites:
  - `apps/web-platform/app/api/webhooks/github-customer/route.ts`: call `isAllowedCustomerInstallationAccount(ownerId, installationId)`.
  - `apps/web-platform/server/github-app.ts`: call `isAllowedCustomerInstallationAccount(accountId, installation.id)` in `installationEligible` and `isAllowedCustomerInstallationAccount(data.account.id, data.id)` in `findInstallationForLoginDetailed`.

#### Phase 2: Customer DPA Register Parity Guard & Runner Registration

- Create `scripts/customer-dpa-register-guard.sh` (`assert-parity`, `check-record <RECORD_ID>`; `python3 -I`; POSIX-portable; `::error::customer-dpa-register-guard:` stderr prefix; fail-closed `exit 2` on all structural/BOM/CRLF/HTML-comment/fence/H3/column-mismatch/case-insensitive-duplicate/placeholder errors, `exit 1` on assertion failure, `exit 0` on pass; prints `customer-dpa-register-parity:ok records=<N> admissible=<M>`).
- Create `scripts/customer-dpa-register-guard.test.sh`:
  - Uses bare `SANDBOX="$(mktemp -d)"` + `mktemp -d -p "$SANDBOX"` (zero `fixture-relative-assert` hits; never reads files outside its declared `test-affected-paths.sh` list).
  - Obeys `guard-vacuity-floor.test.sh` ARMs 1–10d (`cases=$((cases + 1))` incremented outside `pass()`/`fail()`, literal `MIN_CASES=<exact_count>` immediately above multi-line `if [[ "$cases" -lt "$MIN_CASES" ]]; then ... fi`, accounting conservation `passes + fails == cases`, dispatcher self-test with counter rewind, no bare `<<` outside real heredocs).
- Wire the new bash suite across all 4 registration sites:
  - `scripts/test-all.sh` (inside `if want_scripts; then ... fi`, directly below an existing single-line `run_suite` so `--affected` does not degrade to full battery): register `scripts/customer-dpa-register-guard-unit` and `scripts/customer-dpa-register-guard-live`.
  - `scripts/lint-orphan-test-suites.sh`: enroll **`scripts/customer-dpa-register-guard.sh`** (live guard runner, NOT `.test.sh`) in `REQUIRED_RUNNERS` and ratchet the count floor `< 8` → `< 9`.
  - `scripts/lib/test-affected-paths.sh`: add edge-selected `AFFECTED_SCRIPTS_CUSTOMER_DPA_REGISTER_GUARD_UNIT_PATHS` and `AFFECTED_SCRIPTS_CUSTOMER_DPA_REGISTER_GUARD_LIVE_PATHS` (each covering `scripts/customer-dpa-register-guard.sh`, `scripts/customer-dpa-register-guard.test.sh` (unit), `knowledge-base/legal/customer-dpa-register.md`, `apps/web-platform/server/github/gate-a-binding-records.json`, and `scripts/lib/test-affected-paths.sh` — NOT `ALWAYS_ON_SUITES`).
  - Run `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write` (updates `scripts/suite-durations.tsv` and `scripts/suite-shard-legs.tsv`).
- Create `apps/web-platform/test/customer-dpa-register-parity.test.ts` (reads live `customer-dpa-register.md` + `gate-a-binding-records.json` via `scripts/customer-dpa-register-guard.sh`, asserts live parity and pins `gate-a-binding-records.json` empty whenever `customer-dpa-register.md` has 0 executed rows) and register it in alphabetical order in `apps/web-platform/test/repo-wide-suites.ts`.

#### Phase 3: Pre-Activation Verifier (`bootstrap-customer-github-app.sh --stage verify-binding`)

- Update `scripts/bootstrap-customer-github-app.sh`:
  - Fix BOTH pre-existing `9007199054740991` → `9007199254740991` safe-integer upper bounds (`is_positive_safe_integer` with `set -e`-safe `if` check AND `resolve-binding`'s inline Python check).
  - Extract shared `fetch_customer_installation_json` helper with GitHub API headers + `-K "$CURL_CFG"` + `--connect-timeout 10 --max-time 30` (used by both `resolve-binding` and `verify-binding`, with per-stage error formatting).
  - Add `--stage verify-binding --record-id <ID> (--installation-id <ID> | --pre-install) [--require-committed] [--register <path>] [--bindings <path>] [--bindings-json-file <path>]`, using `setup_customer_work_dir` first, piping `doppler secrets get ... --json 2>/dev/null` into Python `os.open(..., 0o600)` (preserving `fixture-relative-assert.baseline.txt` count = `2`), extracting keyed `envelope["CUSTOMER_GITHUB_APP_BINDINGS"]["computed"]`, validating whole-map JSON (no `\n`/`\r`, `<= 65_536` chars, dup keys, `NaN`, forbidden keys, Record ID regex + case-insensitive uniqueness, strict `type(v) is int`, no dogfood/ID collisions, all committed siblings present, `extra_uncommitted_count`), shredding `$BINDINGS_ENV_FILE`, skipping Tier-B PEM read under `--pre-install`, redacting stderr URLs + redirecting `curl`/`doppler` stderr, and emitting CLO L2 stdout warning on `account.type === "User"`.
- Update `scripts/bootstrap-customer-github-app.test.sh`:
  - Update `T11` (`9007199054740992` → `9007199254740992`) in lockstep with the safe-int ceiling fix.
  - Add hermetic `--stage verify-binding` coverage (real keyed Doppler `--json` envelope mock, valid `Organization`, valid `User` stdout warning, pinned match/mismatch, unpinned default with `--installation-id` & `--pre-install` skipping PEM read & refusing pinned Doppler entry, mutual-exclusion exit `2`, `\n`/`\r` rejection, `>65536` rejection, dup keys / `NaN` / bool / float / `9007199254740992` / dogfood collision / missing committed sibling / `extra_uncommitted_count`, non-admissible DPA status, suspended install, response `id` mismatch, tmpfs shred, strict stdout AND stderr neutrality).
- Update `AFFECTED_SCRIPTS_BOOTSTRAP_CUSTOMER_GITHUB_APP_PATHS` in `scripts/lib/test-affected-paths.sh` to include `scripts/customer-dpa-register-guard.sh`, `apps/web-platform/server/github/gate-a-binding-records.json`, and `knowledge-base/legal/customer-dpa-register.md`.

#### Phase 4: Vitest Unit & Lockstep Mock Updates

- Update `apps/web-platform/test/server/github/customer-bindings.test.ts`:
  - Keep `DOGFOOD_ACCOUNT_IDS === [145963795]`, assert `GATE_A_CUSTOMER_BINDING_RECORD_IDS` equals the imported `gate-a-binding-records.json` (while `customer-dpa-register-parity.test.ts` owns live 0-rows ↔ `[]` parity so Partner #1's enrollment PR doesn't hit a brittle duplicate pin).
  - Strip comments with `stripComments` (`test/helpers/strip-comments.ts`) before static source pins: forbid `node:fs`/`fs`, assert total `\bprocess\.env\b` occurrences equal exact `process.env.CUSTOMER_GITHUB_APP_BINDINGS\b` matches (forbidding `process["env"]`, `process.env[`, and aliasing), and assert the only `.json` literal is `"./gate-a-binding-records.json"`.
  - Add `"CUSTOMER_GITHUB_APP_BINDINGS"` to `ENV_NAMES` cleanup and update `boundBody(installationId, accountId)` to include matching top-level `id`.
  - Add exhaustive unit tests covering F1–F5 via (a) direct pure `parseGateABindings(rawEnv, committedRecordIds)` calls AND (b) isolated `describe` block using `vi.resetModules()` + `vi.doMock("@/server/github/gate-a-binding-records.json", () => ({ default: [...] }))` + dynamic `import()` + `afterEach(() => { vi.doUnmock("@/server/github/gate-a-binding-records.json"); vi.resetModules(); })` (asserting `isInstallationNotBoundError(err) === true` across module resets).
- Update the 3 webhook test mocks for `isAllowedCustomerInstallationAccount`:
  - `apps/web-platform/test/server/webhooks/github-customer-route.test.ts` (use a `vi.fn` spy verifying both `(ownerId, installationId)` arguments and drop on mismatched `installationId`)
  - `apps/web-platform/test/server/webhooks/webhook-push-dispatch.test.ts`
  - `apps/web-platform/test/github-webhook-founder-attribution.test.ts`
- Update the 3 remaining test files whose unmocked `GET /app/installations/{id}` mocks omit top-level `id` (CTO F5) + `find-installation-by-account`:
  - `apps/web-platform/test/github-app-kind-isolation.test.ts` (3 inline mocks, with T10 deriving `id: Number(url.split("/").pop())` dynamically so T10 still fails on unbound `account.id`; add `"CUSTOMER_GITHUB_APP_BINDINGS"` to `ENV_NAMES`)
  - `apps/web-platform/test/github-app-find-installation.test.ts` (add `id: 123` + pinned-`installation_id` non-shadowing regression with distinct synthetic User/Org account IDs)
  - `apps/web-platform/test/github-app-find-installation-by-account.test.ts` (add regression verifying `findInstallationByAccountLogin` skips a pinned Gate-A org installation when `installation.id` mismatches)
  - `apps/web-platform/test/install-route.test.ts` (add `id: 42` to both inline mocks)

#### Phase 5: Architecture (ADR-350 / C4), Runbook, & Legal Posture Updates

- Update `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md` with dated amendment (`## Amendment 2026-12-21 (#14422 — Gate-A Customer Installation Binding Path)`) recording F1–F6 and L1–L2.
- Update `knowledge-base/engineering/architecture/diagrams/model.c4` (three edges: `api -> github` Workstream, `api -> github` Repo connect, `github -> api` Customer webhook ingress) to accurately describe the `DOGFOOD_ACCOUNT_IDS ∪ Gate-A split-record` binding gate, and regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `bash scripts/regenerate-c4-model.sh` (verified with `c4-code-syntax.test.ts`, `c4-render.test.ts`, `c4-count-parity.test.sh`).
- Update `knowledge-base/engineering/operations/runbooks/segment-b-takeover-offboarding.md` §2 and §4 incorporating CLO L2 drafted wording + CPO C1–C3 + COO Traps E1–E4 / O1–O3: exact enrollment order recommending pre-seeding `{ account_id }` before Install, unpinned default + pinned reinstall caveat, `jq -c` compact single-line Doppler update, `web-platform-release.yml` (when git/`gate-a-binding-records.json` changes) vs `track.sh` (same-version redeploy for Doppler-only edits / suspend-first cache drop), updating `executed_rows` and `not_yet_executed: false` in `customer-dpa-register.md` frontmatter on Row 1, suspend-first offboarding + lockstep PR removing `record_id` + Doppler pruning (`{}` or secret delete on last partner 1 → 0) before release deploy + Doppler secret-version-history verification/honest non-overclaim (`gdpr-gate` `DL-01`) + private ops evidence custody.
- Update `knowledge-base/legal/compliance-posture.md` (`last_updated: 2026-12-21` + CLO L1 exact merge-conditioned HTML comment naming `gate-a-binding-records.json` and `GATE_A_CUSTOMER_BINDING_RECORD_IDS`; `## Vendor DPA Status` untouched).
- Update `knowledge-base/legal/customer-dpa-register.md` (CLO L1 exact merge-conditioned guard note naming `gate-a-binding-records.json` and `GATE_A_CUSTOMER_BINDING_RECORD_IDS`; `executed_rows: 0`, `not_yet_executed: true`, and placeholder row untouched).

#### Phase 6: Verification & Compliance Exit Checks

- Run `cd apps/web-platform && npx next typegen && NODE_OPTIONS=--max-old-space-size=8192 npm run typecheck && npm run lint` and targeted + repo-wide Vitest suites (`customer-bindings.test.ts`, `customer-dpa-register-parity.test.ts`, `repo-wide-containment.test.ts`, `github-app-kind-isolation.test.ts`, `github-app-find-installation.test.ts`, `github-app-find-installation-by-account.test.ts`, `install-route.test.ts`, `github-customer-route.test.ts`, `webhook-push-dispatch.test.ts`, `github-webhook-founder-attribution.test.ts`, `github-url.test.ts`, `c4-code-syntax.test.ts`, `c4-render.test.ts`, `legal-doc-consistency.test.ts`).
- Run `bash scripts/customer-dpa-register-guard.test.sh`, `bash scripts/customer-dpa-register-guard.sh assert-parity`, `bash scripts/bootstrap-customer-github-app.test.sh`, `bash scripts/guard-vacuity-floor.test.sh`, `bash scripts/lint-orphan-test-suites.sh`, `bash scripts/test-affected-kb-consumers.test.sh`, `bash plugins/soleur/test/fixture-relative-assert.test.sh`, `bash plugins/soleur/test/fixture-dir-operand-assert.test.sh`, `bash plugins/soleur/test/c4-count-parity.test.sh`, `bash scripts/lint-legal-registers.sh`, `python3 scripts/lint-subprocessors-parity.py`, `python3 scripts/lint-encryption-posture.py`.
- Run `soleur:gdpr-gate` on the diff (work Phase 2 exit) and neutrality grep (`hr-third-party-content-grep-on-undertaking`) verifying zero private binding IDs, zero historical binding counts, and zero non-public repo names in the diff, plus `git diff --name-only origin/main...HEAD -- apps/web-platform/app/api/repo/` returning 0 lines.

## Files to Create

- `apps/web-platform/server/github/gate-a-binding-records.json` — committed reviewed list of opaque `customer-dpa-register.md` Record IDs (initialized to `[]`).
- `scripts/customer-dpa-register-guard.sh` — fail-closed, header-anchored parser and CI/pre-activation parity guard over `knowledge-base/legal/customer-dpa-register.md` and `gate-a-binding-records.json`.
- `scripts/customer-dpa-register-guard.test.sh` — hermetic unit + fixture-axis + mutation battery for `customer-dpa-register-guard.sh`.
- `apps/web-platform/test/customer-dpa-register-parity.test.ts` — `REPO_WIDE_SUITES` Vitest parity test pinning `gate-a-binding-records.json` against `customer-dpa-register.md` via `scripts/customer-dpa-register-guard.sh`.

## Files to Edit

- `apps/web-platform/server/github/customer-bindings.ts` — static import of `gate-a-binding-records.json`, lazy memoized `CUSTOMER_GITHUB_APP_BINDINGS` parser (F1–F3), `isAllowedCustomerInstallationAccount(accountId, installationId)` replacing `isAllowedCustomerAccountId` (F4), strict top-level `id === installationId` and `account.id` validation in `installationSchema` (F5).
- `apps/web-platform/app/api/webhooks/github-customer/route.ts` — switch owner pre-filter to `isAllowedCustomerInstallationAccount(ownerId, installationId)` (F4).
- `apps/web-platform/server/github-app.ts` — switch `installationEligible` and `findInstallationForLoginDetailed` to `isAllowedCustomerInstallationAccount` (F4).
- `scripts/bootstrap-customer-github-app.sh` — add `--stage verify-binding` reusing hardened Tier-B tmpfs/shred/customer-JWT path (with Python `os.open(..., 0o600)` pipe preserving baseline=2), shared `fetch_customer_installation_json` helper with timeouts, and fix both `9007199054740991` safe-int typos (F6, COO E2/E4, CPO C4, CLO L2).
- `scripts/bootstrap-customer-github-app.test.sh` — update `T11` (`9007199254740992`) + hermetic test coverage for `--stage verify-binding`.
- `scripts/test-all.sh` — register `scripts/customer-dpa-register-guard-unit` and `scripts/customer-dpa-register-guard-live` inside `want_scripts`.
- `scripts/lint-orphan-test-suites.sh` — enroll live guard `scripts/customer-dpa-register-guard.sh` in `REQUIRED_RUNNERS` and ratchet floor `< 8` → `< 9`.
- `scripts/lib/test-affected-paths.sh` — add edge-selected `AFFECTED_SCRIPTS_CUSTOMER_DPA_REGISTER_GUARD_UNIT_PATHS` and `AFFECTED_SCRIPTS_CUSTOMER_DPA_REGISTER_GUARD_LIVE_PATHS`, and extend `AFFECTED_SCRIPTS_BOOTSTRAP_CUSTOMER_GITHUB_APP_PATHS`.
- `scripts/suite-durations.tsv` — updated by `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write`.
- `scripts/suite-shard-legs.tsv` — updated by `python3 scripts/regenerate-shard-manifest.py --group light --incremental --write`.
- `apps/web-platform/test/repo-wide-suites.ts` — register `test/customer-dpa-register-parity.test.ts` alphabetically.
- `apps/web-platform/test/server/github/customer-bindings.test.ts` — comment-stripped static source pins (`DOGFOOD_ACCOUNT_IDS`, `GATE_A_CUSTOMER_BINDING_RECORD_IDS`, `CUSTOMER_GITHUB_APP_BINDINGS` only, `./gate-a-binding-records.json` only, zero `node:fs`), add `id` to `boundBody()`, add full Gate-A unit test suite.
- `apps/web-platform/test/server/webhooks/github-customer-route.test.ts` — update mock to `isAllowedCustomerInstallationAccount` spy verifying `(ownerId, installationId)`.
- `apps/web-platform/test/server/webhooks/webhook-push-dispatch.test.ts` — update mock to `isAllowedCustomerInstallationAccount`.
- `apps/web-platform/test/github-webhook-founder-attribution.test.ts` — update mock to `isAllowedCustomerInstallationAccount`.
- `apps/web-platform/test/github-app-kind-isolation.test.ts` — include top-level `id` in 3 inline `GET /app/installations/{id}` mocks (dynamic `id` in T10) + `"CUSTOMER_GITHUB_APP_BINDINGS"` in `ENV_NAMES` (F5).
- `apps/web-platform/test/github-app-find-installation.test.ts` — include top-level `id` in inline mock (F5) + add pinned `installation_id` non-shadowing test (F4).
- `apps/web-platform/test/github-app-find-installation-by-account.test.ts` — add regression verifying `findInstallationByAccountLogin` skips pinned `installation_id` mismatch (F4).
- `apps/web-platform/test/install-route.test.ts` — include top-level `id` in 2 inline mocks (F5).
- `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md` — add 2026-12-21 Gate-A binding amendment.
- `knowledge-base/engineering/architecture/diagrams/model.c4` — update the 3 `DOGFOOD_ACCOUNT_IDS`-only edge descriptions.
- `knowledge-base/engineering/architecture/diagrams/model.likec4.json` — regenerated via `bash scripts/regenerate-c4-model.sh`.
- `knowledge-base/engineering/operations/runbooks/segment-b-takeover-offboarding.md` — update §2 and §4 per CLO L2, CPO C1–C3, and COO Traps E1–E4 / O1–O3.
- `knowledge-base/legal/compliance-posture.md` — update `last_updated` and add CLO L1 merge-conditioned HTML comment.
- `knowledge-base/legal/customer-dpa-register.md` — add CLO L1 merge-conditioned guard note (0 rows preserved).

## Open Code-Review Overlap

None. (Queried `gh issue list --label code-review --state open --limit 200` on 2026-12-21 and checked every planned file path with standalone `jq --arg`: 0 matches.)

## Alternative Approaches Considered

| Alternative | Why Rejected | Tracking |
|---|---|---|
| Commit partner `account_id` / `installation_id` in git (or widen `DOGFOOD_ACCOUNT_IDS`) | Violates `#14422` scope, `ADR-350` §Alternatives Considered, and public-repo neutrality (`hr-third-party-content-grep-on-undertaking`). | Rejected permanently |
| Supabase `customer_bindings` table + admin UI | Rejected in `ADR-350`: adds an unreviewed database write surface and new migration/RLS attack surface. | Rejected permanently |
| TypeScript leaf file `gate-a-binding-records.ts` parsed by shell regex | Rejected by CTO F1: brittle TS syntax parsing in a shell/Python DPA parity guard risks silent fail-open drift. | Rejected (CTO F1) |
| Whole-map reject on uncommitted Doppler keys or isolated missing entries | Rejected by CTO F2/F3: creates partner outage windows during Partner N+1 staged onboarding or Partner K offboarding. | Rejected (CTO F2/F3) |
| Extend `scripts/tenant-dpa-register-guard.sh` for Customer DPA | Rejected by CTO F6: conflates `#3723` tenant deploy-substrate register with `#4330`/`#13980` Customer DPA register and widens an always-on suite. | Rejected (CTO F6) |
| Pre-redirect eligibility check / dedicated pinned-mismatch UI / `ReconnectNotice` variant | Already tracked in separate Phase 4 issues; zero UI changes needed here to avoid colliding with `#14515`/PR `#14516`. | Existing issues `#14425`, `#14429`, `#14515` (no new deferral issue needed) |

## Architecture Decision (ADR/C4)

### ADR

Amend `knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md` (already `status: accepted`) in-scope with a dated section `## Amendment 2026-12-21 (#14422 — Gate-A Customer Installation Binding Path)` documenting the split-record trust boundary (`gate-a-binding-records.json` ∩ `CUSTOMER_GITHUB_APP_BINDINGS`), intersection activation (F2), per-entry vs whole-Gate-A fail-closed semantics (F3), 2-arg `(accountId, installationId)` enforcement (F4), top-level response `id` verification (F5), dedicated Customer DPA register guard + `--stage verify-binding` (F6), and CLO L1/L2 `Organization`-default / conditional-`User` legal posture. No new ADR ordinal is needed because this fulfills the exact deferred Gate-A binding seam explicitly named inside `ADR-350`.

### C4 Views

All three C4 source files (`knowledge-base/engineering/architecture/diagrams/{spec.c4,views.c4,model.c4}`) were read directly and `bash plugins/soleur/test/c4-count-parity.test.sh` ran green (13/13 passed, 0 failed):

- **External human actors checked:** `founder` (existing, unchanged), `betaContact` (existing, unchanged), `publicReader` (existing, unchanged). No new external human actor introduced (Design Partners are governed by existing `founder` / `betaContact` actors; zero new partner rows enrolled at merge).
- **External systems / vendors checked:** `github` (existing), `doppler` (existing). Zero new external vendors or SaaS integrations added.
- **Containers / data stores checked:** `platform.webapp.api` (existing), `doppler` (`soleur/prd`, existing). Zero new containers or persistent stores added.
- **Actor/system relationships checked:** `doppler -> hetzner` (already models `soleur/prd` wholesale download into container `--env-file`), `api -> github` (Workstream and Repo connect edges), `github -> api` (Customer webhook ingress edge).
- **Required `.c4` edit (in-scope deliverable):** Three existing edge descriptions in `knowledge-base/engineering/architecture/diagrams/model.c4` currently state `DOGFOOD_ACCOUNT_IDS` as the sole binding set (`api -> github` Workstream edge, `api -> github` Repo connect edge, and `github -> api` Customer webhook ingress edge). Update those three descriptions to accurately reflect `DOGFOOD_ACCOUNT_IDS` plus the reviewed Gate-A split-record binding set (`gate-a-binding-records.json` ∩ Doppler `CUSTOMER_GITHUB_APP_BINDINGS`, enforced by `scripts/customer-dpa-register-guard.sh` against `customer-dpa-register.md`, verifying `account_id` and optional `installation_id`), then regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `bash scripts/regenerate-c4-model.sh` and pass `apps/web-platform/test/c4-code-syntax.test.ts`, `c4-render.test.ts`, and `plugins/soleur/test/c4-count-parity.test.sh`. No changes needed to `views.c4` or `spec.c4`.

### Sequencing

The ADR-350 amendment and C4 update land in the same PR (`#14517`) as the runtime binding code and CI parity guard so recorded architecture stays true at merge.

## User-Brand Impact

- **If this lands broken, the user experiences:** (1) An enrolled Design Partner's connected repository fails to connect, sync, receive webhooks, or run Concierge sessions (receiving `installation_not_bound` refusals on `/connect-repo` or in active chat sessions), OR (2) enrolling Partner #2+ with a malformed Doppler entry silently knocks active Design Partner #1 offline, OR (3) a partner whose `installation_id` is pinned hits a dead-end `"Disconnect → Connect"` → `"Apply as a Beta Tester"` loop after reinstalling the App.
- **If this leaks, the user's data / workflow is exposed via:** (1) An uncontracted third party installs the public `soleur-customer` App and their private repository content is cloned or sent to Anthropic without an executed GDPR Art. 28 Customer DPA (if the two-key intersection, optional `installation_id` match, top-level response `id` check, or DPA register parity guard fails open), OR (2) private partner identifiers (`account_id`, `installation_id`, logins, or non-public repository names) leak permanently into the public `jikig-ai/soleur` git history, PR text, CLI stdout/stderr, or Sentry config-alert telemetry, OR (3) a `customer`-kind call falls back to the privileged `ops` (`soleur-ai`) App credential holding `administration:write` / `secrets:write`.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Chosen `single-user incident` (rather than `aggregate pattern`) because a single uncontracted repository ingestion without a DPA, a single public leak of a Design Partner's identity, or a single broken Partner #1 binding breaks Soleur's Segment B trust promise and GDPR Art. 28 obligations immediately.
- **Sign-off & review gates:** `requires_cpo_signoff: true`. CPO plan-time sign-off obtained (`APPROVED WITH CONDITIONS`, C1–C4 incorporated into this plan — see `## Domain Review`). `soleur:engineering:review:user-impact-reviewer` and `soleur:engineering:review:security-sentinel` are mandatory at review; `soleur:gdpr-gate` runs at plan Phase 2.7 and work Phase 2 exit.

## Observability

Canonical 7-layer observability coverage (`hr-observability-layer-citation`):

- **CI / pre-activation (`workflow run log` / `::error::`):** `scripts/customer-dpa-register-guard.sh` (CI + local, emitting `::error::customer-dpa-register-guard:` annotations) and `scripts/bootstrap-customer-github-app.sh --stage verify-binding` (pre-deploy).
- **Application logging (`pino`) & log shipping (`vector`):** `reportSilentFallback` in `apps/web-platform/server/observability.ts` logs via `pino` at `error` level (level 50), shipped by Vector (`app_container_warn_filter`, `level_int >= 40`) to Better Stack Logs source `2457081`. `apps/web-platform/app/api/webhooks/github-customer/route.ts` `logger.info` `reason: "installation_not_bound"` drops stay in local container stdout/journald; WARN+ webhook anomalies ship via `vector` to Better Stack Logs source `2457081`.
- **Error tracking (`sentry-correlation`) & release correlation (`release`):** `reportSilentFallback` in `apps/web-platform/server/github/customer-bindings.ts` emits to Sentry `web-platform` (`SENTRY_DSN`, tagged with container `release`) under `feature: "github-app"` (`op: "customer-installation-not-bound"` / `"customer-bindings-config"` / `"installation-parse"`, plain `{ name, message }` payload; `customer-bindings-config` attaches `tags: { reason }`, `extra: { reason, ...counts }`, and `fingerprint: ["github-app", "customer-bindings-config", reason]`; `installation-parse` attaches `tags: { reason }` with closed set `schema_invalid | id_mismatch | account_null`; zero raw env values or private binding IDs in config telemetry). Note: no dedicated `sentry_alert` paging rule in `apps/web-platform/infra/sentry/issue-alerts.tf` matches `feature="github-app"` yet (tracked in `#14379` ahead of Design Partner #1 activation).

```yaml
liveness_signal:
  what: "CI and local Gate-A DPA register parity guard (`scripts/customer-dpa-register-guard.sh assert-parity` via `workflow run log` / `::error::`) plus runtime `sentry-correlation` (`feature=github-app`, `op=customer-bindings-config`, `op=installation-parse`, `op=customer-installation-not-bound`) and `pino` -> `vector` (`level_int >= 40`) -> Better Stack Logs source `2457081`"
  cadence: "per-PR / per-push in CI (`scripts/test-all.sh` + `REPO_WIDE_SUITES`), pre-activation via `--stage verify-binding`, and per-env-value / per-installation in runtime"
  alert_target: "CI required check failure on PR (`workflow run log` / `::error::`); runtime events land in un-routed Sentry `web-platform` issue stream (`SENTRY_DSN`, `sentry-correlation`, `release`) + Better Stack Logs source `2457081` (`pino` + `vector`) — no paging `sentry_alert` rule configured yet in `apps/web-platform/infra/sentry/issue-alerts.tf` (tracked in `#14379` pre-Partner-#1)"
  configured_in: "apps/web-platform/server/github/customer-bindings.ts, scripts/customer-dpa-register-guard.sh, scripts/test-all.sh"

error_reporting:
  destination: "Sentry `web-platform` (`sentry-correlation` + `release` via `SENTRY_DSN`) and `pino` -> `vector` (`app_container_warn_filter`, `level_int >= 40`) -> Better Stack Logs source `2457081` via `reportSilentFallback` with plain `{ name, message }` object — never an Error instance — under `feature: github-app` with `tags: { reason }` and per-reason `fingerprint` on `op=customer-bindings-config`"
  fail_loud: "Structural/size/collision Doppler config errors fail entire Gate-A map closed and emit once-per-env-value Sentry `op=customer-bindings-config` (reason + counts only, evaluated even on dogfood traffic); missing/invalid single committed record refuses that record and emits `op=customer-bindings-config`; malformed/mismatched GitHub `id` emits `op=installation-parse` (`tags.reason` in `schema_invalid | id_mismatch | account_null`); unbound/unknown installation refuses with typed `InstallationNotBoundError` (`code: installation_not_bound`) and emits `op=customer-installation-not-bound` once per installation per process"

failure_modes:
  - mode: "Committed Gate-A record_id absent from `customer-dpa-register.md` or row transitioned to `superseded` / `terminated-deletion-pending` / `terminated-deleted`"
    detection: "CI fails red via `scripts/customer-dpa-register-guard.sh assert-parity` (`workflow run log` / `::error::` annotation; enrolled in `REQUIRED_RUNNERS` + `apps/web-platform/test/customer-dpa-register-parity.test.ts` in `REPO_WIDE_SUITES`)"
    alert_route: "GitHub Actions required `test` check blocks PR merge (`workflow run log` / `::error::`)"
  - mode: "`CUSTOMER_GITHUB_APP_BINDINGS` malformed, oversized, multi-line corrupted by `--format docker`, contains duplicate keys / prototype keys / ID collisions, or misses a committed record_id"
    detection: "Pre-activation blocked by `bootstrap-customer-github-app.sh --stage verify-binding`; at runtime, `customer-bindings.ts` fails closed (whole Gate-A map on structural/collision fault; single record on missing/invalid entry) and emits `pino` error -> `vector` (`app_container_warn_filter`, `level_int >= 40`) -> Better Stack Logs source `2457081` plus `sentry-correlation` (`release`) `feature=github-app op=customer-bindings-config` with searchable `tags.reason` and isolated `fingerprint`"
    alert_route: "Un-routed Sentry `web-platform` issue stream (`sentry-correlation`, `release`) + Better Stack Logs source `2457081` (`pino` + `vector`); no dedicated `sentry_alert` paging rule yet (tracked in `#14379` pre-Partner-#1)"
  - mode: "Uncommitted key staged in Doppler `CUSTOMER_GITHUB_APP_BINDINGS`"
    detection: "Runtime ignores uncommitted key (zero activation) and emits once-per-env-value `pino` error -> `vector` -> Better Stack Logs source `2457081` plus `sentry-correlation` (`release`) `feature=github-app op=customer-bindings-config` with `tags.reason=uncommitted_doppler_keys`, dedicated fingerprint, and integer `count` only"
    alert_route: "Un-routed Sentry `web-platform` issue stream (`sentry-correlation`, non-blocking drift visibility isolated by fingerprint) + Better Stack Logs source `2457081` (`pino` + `vector`); tracked in `#14379` pre-Partner-#1"
  - mode: "GitHub `GET /app/installations/{id}` returns missing or mismatched top-level `id` or `account: null`"
    detection: "`customer-bindings.ts` classifies as `unbound` (cached <=60s) and emits `pino` error -> `vector` -> Better Stack Logs source `2457081` plus `sentry-correlation` (`release`) `feature=github-app op=installation-parse` (`tags.reason` in `schema_invalid | id_mismatch | account_null`)"
    alert_route: "Un-routed Sentry `web-platform` issue stream (`sentry-correlation`, `release`) + Better Stack Logs source `2457081` (`pino` + `vector`) + typed `InstallationNotBoundError` refusal; tracked in `#14379` pre-Partner-#1"

logs:
  where: "Web container stdout JSON logs (`pino`); WARN+ events (level >= 40, including `reportSilentFallback` errors) ship via `vector` (`app_container_warn_filter`) to Better Stack Logs source `2457081`; `logger.info` webhook drops stay in local container stdout/journald; Sentry `web-platform` project (`sentry-correlation` + `release`)"
  retention: "Better Stack Logs source retention + Sentry 90-day event retention (zero raw Doppler JSON, zero partner `account_id`, zero `account.login`, and zero `record_id` in new `customer-bindings-config` logs/Sentry extras; pre-existing private operational `installation-parse`/`customer-installation-not-bound` telemetry carries numeric `installationId` per Wave 3B PR 2 CTO S14 and never reaches public outputs)"

discoverability_test:
  command: bash scripts/customer-dpa-register-guard.sh assert-parity
  expected_output: "customer-dpa-register-parity:ok"
```

## Guard Contract

### Guard 1 — Customer DPA Register & Committed Binding Parity (`scripts/customer-dpa-register-guard.sh` + `apps/web-platform/test/customer-dpa-register-parity.test.ts`)

**Property.** Every `Record ID` committed in `apps/web-platform/server/github/gate-a-binding-records.json` resolves to a unique (case-insensitive), non-placeholder row in `knowledge-base/legal/customer-dpa-register.md` under `## Executed Customer DPAs (Append-Only)` whose column-anchored `Status` is `dpa-signed` or `active`, and no raw numeric GitHub ID, HTML-commented row, or malformed table can pass.

**Assembly.** Both enforcement entry points — CI shell suite `scripts/customer-dpa-register-guard.sh` (registered in `scripts/test-all.sh`, enrolled in `REQUIRED_RUNNERS` in `scripts/lint-orphan-test-suites.sh`, and edge-selected in `scripts/lib/test-affected-paths.sh`) and Vitest `REPO_WIDE_SUITES` parity suite `apps/web-platform/test/customer-dpa-register-parity.test.ts` — plus pre-activation verification `scripts/bootstrap-customer-github-app.sh --stage verify-binding` all flow through the single parser chokepoint `scripts/customer-dpa-register-guard.sh` reading the exact committed JSON (`apps/web-platform/server/github/gate-a-binding-records.json`) and markdown register (`knowledge-base/legal/customer-dpa-register.md`). Anchor: changing `gate-a-binding-records.json` to enroll a partner requires simultaneously committing a reviewed, non-placeholder `dpa-signed`/`active` row in `customer-dpa-register.md` (reviewed PR on protected `main`), and a pure-numeric ID is rejected structurally.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add `"DPA-2026-001"` to `gate-a-binding-records.json` while `customer-dpa-register.md` remains at 0 executed rows (placeholder only) | RED (exit 1) |
| 2 | Add valid row `DPA-2026-001` (`Status = dpa-signed`) AND add a **second** committed entry `"DPA-2026-002"` whose register row has `Status = terminated-deletion-pending` (tests multi-member completeness — must not stop at first compliant member) | RED (exit 1) |
| 3 | Precondition holds, property fails: plant literal `dpa-signed` in the `Notes` column of a row whose `Status` column is `terminated-deleted` (tests column-anchoring vs bare-token grep) | RED (exit 1) |
| 4 | Guard dispatch / vacuity: corrupt `## Executed Customer DPAs (Append-Only)` heading, remove `Status` header column, or wrap a spoofed row inside `<!-- ... -->` in `customer-dpa-register.md` (must exit 2, never vacuous 0) | RED (exit 2) |
| 5 | Pure-numeric / case-variant duplicate / prototype key / malformed JSON: put `["145963795"]`, `["constructor"]`, or `["DPA-2026-001","dpa-2026-001"]` in `gate-a-binding-records.json`, or duplicate `Record ID` rows in the register | RED (exit 2) |
| 6 | Harness mutation: drop an assertion call in `scripts/customer-dpa-register-guard.test.sh` so `cases < MIN_CASES` (proves test harness cannot silently pass vacuously) | RED (exit 1 `[FATAL] anti-vacuity floor`) |
| 7 | Must-PASS non-canonical control: register fixture with two valid rows (`DPA-2026-001` `dpa-signed` containing escaped `\|` in `Notes` + `DPA-2026-002` `active` plus a 3rd uncommitted `dpa-signed` row verifying subset inclusion) and `gate-a-binding-records.json` containing `["DPA-2026-001", "DPA-2026-002"]` | PASS (exit 0 `customer-dpa-register-parity:ok`) |

### Guard 2 — Runtime Binding Isolation & 2-Arg Enforcement (`apps/web-platform/test/server/github/customer-bindings.test.ts` + `apps/web-platform/test/github-app-kind-isolation.test.ts`)

**Property.** `DOGFOOD_ACCOUNT_IDS` remains pinned exclusively to `[145963795]`, `customer-bindings.ts` reads no credentials/filesystem/other env vars beyond `process.env.CUSTOMER_GITHUB_APP_BINDINGS` and `./gate-a-binding-records.json`, every customer binding decision enforces both `accountId` and optional `installationId` plus top-level response `id === installationId`, and no cross-App credential fallback exists.

**Assembly.** Structural source-level scans across `apps/web-platform/{app,server,lib}/**/*.{ts,tsx}` (`github-app-kind-isolation.test.ts` pinning `OPS_FILES`, `CUSTOMER_FILES`, `CREDENTIAL_READERS`, `ACCESS_TOKENS_FILES`, `OCTOKIT_MINT_FILES`, `RAW_JWT_OR_CREDS_CALLERS`) paired with comment-stripped `customer-bindings.test.ts` source pins on `server/github/customer-bindings.ts` and behavioral tests over `isAllowedCustomerInstallationAccount` and `isCustomerInstallationBound`. Anchor: any attempt to widen `DOGFOOD_ACCOUNT_IDS`, re-introduce 1-arg `isAllowedCustomerAccountId`, add a second env/fs read or alias `process.env` in `customer-bindings.ts`, or read ops credentials in customer code fails CI independently of runtime Doppler state.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Add a second ID to `DOGFOOD_ACCOUNT_IDS` or a fixture ID to `gate-a-binding-records.json` | RED |
| 2 | Add an extra `process.env.OTHER_VAR` read, `process["env"]` alias, or `node:fs` import into `server/github/customer-bindings.ts` | RED |
| 3 | Drop the `entry.installationId === installationId` check in `isAllowedCustomerInstallationAccount` while keeping `accountId` matching (precondition holds, property fails on pinned partner) | RED |
| 4 | Add a second committed partner whose `account_id` collides with `DOGFOOD_ACCOUNT_IDS` or with the first partner's `account_id` (second-member collision must fail entire Gate-A map closed) | RED |
| 5 | Dispatch / vacuity: remove `parsed.data.id === installationId` check in `isCustomerInstallationBound` (mismatched top-level response `id` must be refused and mirrored) | RED |
| 6 | Harness mutation: remove `CUSTOMER_GITHUB_APP_BINDINGS` from `ENV_NAMES` reset or omit `vi.doUnmock` in `customer-bindings.test.ts` | RED |
| 7 | Must-PASS non-canonical control: two distinct committed synthetic Gate-A records (one unpinned `{ account_id }`, one pinned `{ account_id, installation_id }`) plus one ignored uncommitted Doppler key — both valid partners admitted on exact match, unpinned partner survives reinstall with a second `installation_id`, pinned partner refused on wrong `installation_id`, uncommitted key refused | PASS |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #14422 / brief] Add a reviewed binding-enrollment path that verifies `account_id`, validates an optional `installation_id` match, and checks the customer DPA register before activation." | Phase 1 (`gate-a-binding-records.json`, `customer-bindings.ts`, `isAllowedCustomerInstallationAccount`), Phase 2 (`scripts/customer-dpa-register-guard.sh`, `test/customer-dpa-register-parity.test.ts`), Phase 3 (`bootstrap-customer-github-app.sh --stage verify-binding`) | mapped |
| 2 | "[brief] Do not widen DOGFOOD_ACCOUNT_IDS, do not widen the committed set through fixtures, and do not add a cross-App credential fallback." | Guard 2 (`customer-bindings.test.ts` + `github-app-kind-isolation.test.ts` pins), `gate-a-binding-records.json` initialized to `[]`, synthesized test fixtures via `parseGateABindings` / `vi.doMock` only | mapped |
| 3 | "[brief] Keep public PRs, issues, and committed files neutral (never write historical binding counts, private binding identifiers, or non-public repo names into public text)." | Phase 1 (opaque alpha-containing `Record ID`s only; zero raw IDs/env in config logs/Sentry), Phase 3 (neutral `--stage verify-binding` stdout & stderr), Phase 5–6 neutrality grep gate | mapped |
| 4 | "[issue #14422 / brief] The separate owner decision on the read-only historical-binding check remains open in #14380; do not assume its outcome." | Preserved across Overview, `segment-b-takeover-offboarding.md` §2, `compliance-posture.md` comment, and `ADR-350` amendment | mapped |
| 5 | "[brief] Note: #14515 is running in a parallel session (PR #14516) on detect-installation/repo-connect routes — keep #14422 cleanly scoped to avoid unnecessary overlap." | Zero edits to `apps/web-platform/app/api/repo/*` (verified in Research Insights, Cut List & AC9) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/server/github/gate-a-binding-records.json` | Asks 1–3 ("reviewed binding-enrollment path", "do not widen the committed set through fixtures", "Keep ... committed files neutral") | asked |
| `apps/web-platform/server/github/customer-bindings.ts` | Asks 1–3 ("verifies `account_id`, validates an optional `installation_id` match", "Do not widen DOGFOOD_ACCOUNT_IDS", "do not add a cross-App credential fallback") | asked |
| `apps/web-platform/app/api/webhooks/github-customer/route.ts` & `apps/web-platform/server/github-app.ts` (`isAllowedCustomerInstallationAccount`) | Ask 1 ("validates an optional `installation_id` match") — CTO F4 fixed concrete shadowing & pre-filter bypass when `installation_id` is pinned | asked |
| `scripts/customer-dpa-register-guard.sh` + `scripts/customer-dpa-register-guard.test.sh` + `apps/web-platform/test/customer-dpa-register-parity.test.ts` | Ask 1 ("checks the customer DPA register before activation") | asked |
| `scripts/test-all.sh`, `scripts/lint-orphan-test-suites.sh`, `scripts/lib/test-affected-paths.sh`, `scripts/suite-durations.tsv`, `scripts/suite-shard-legs.tsv`, `apps/web-platform/test/repo-wide-suites.ts` | — | inferred — justification: required 4-site CI test registration and `repo-wide-containment.test.ts` enforcement so the new DPA parity guards actually run in CI and do not fail orphan/containment gates |
| `scripts/bootstrap-customer-github-app.sh` (`--stage verify-binding`) + `scripts/bootstrap-customer-github-app.test.sh` | Ask 1 & 3 ("verifies `account_id`, validates an optional `installation_id` match, and checks the customer DPA register before activation", neutral output) | asked |
| Lockstep test mock updates (`customer-bindings.test.ts`, 3 webhook test files, `github-app-kind-isolation.test.ts`, `github-app-find-installation.test.ts`, `github-app-find-installation-by-account.test.ts`, `install-route.test.ts`) | — | inferred — justification: mandatory lockstep test updates for CTO F4 (`isAllowedCustomerInstallationAccount`) and CTO F5 (top-level `id === installationId` validation in `installationSchema`) |
| `ADR-350`, `model.c4` + `model.likec4.json` | — | inferred — justification: plan Phase 2.10 (`wg-architecture-decision-is-a-plan-deliverable`) — `ADR-350` Amendment 2026-12-17 and 3 `model.c4` edges currently assert `DOGFOOD_ACCOUNT_IDS` is the sole binding set and would become false at merge |
| `segment-b-takeover-offboarding.md`, `compliance-posture.md`, `customer-dpa-register.md` | Ask 1 & 4 ("checks the customer DPA register before activation", "#14380 remains open") | inferred — justification: CLO L1/L2, CPO C1–C3, and COO operational ordering conditions; runbook §2 currently holds `#14422` as deferred and §4 must remove `record_id` in lockstep with `terminated-deletion-pending` or CI reds on offboarding |

### Split Assessment

- Subsystems touched: 3 — `apps/web-platform`, `scripts`, `knowledge-base`
- Planned files: 29 (4 create + 25 edit: includes 2 auto-generated shard TSVs + 1 regenerated `model.likec4.json` + 7 mechanical lockstep test-mock edits for CTO F4/F5) | Estimated changed lines: ~760
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR (threshold exception justified — 29 files exceeds the `> 25` file threshold solely due to 3 auto-generated/regenerated artifacts (`suite-durations.tsv`, `suite-shard-legs.tsv`, `model.likec4.json`) and 7 small lockstep test-mock edits forced atomically by CTO F4/F5; logical authored file count is 19 across 3 subsystems and ~760 lines, and splitting runtime from its DPA parity guard or ADR/C4/runbook truth would land a broken or misleading intermediate state on `main`)

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1 (Committed reviewed list, neutral at baseline):** `apps/web-platform/server/github/gate-a-binding-records.json` exists, contains `[]`, is statically imported and Zod-validated in `apps/web-platform/server/github/customer-bindings.ts` (`GATE_A_CUSTOMER_BINDING_RECORD_IDS`), rejects pure-numeric, prototype-key (`__proto__`/`constructor`/`prototype`), or case-insensitive duplicate IDs, and requires zero `Dockerfile` edits or runtime `node:fs` reads. (`apps/web-platform/server/github/customer-bindings.ts:GATE_A_CUSTOMER_BINDING_RECORD_IDS`)
- [ ] **AC2 (Two-key intersection & optional `installation_id` match):** `isAllowedCustomerInstallationAccount(accountId, installationId)` in `apps/web-platform/server/github/customer-bindings.ts` evaluates `getActiveGateABindings()` first, then admits (a) `DOGFOOD_ACCOUNT_IDS` (`[145963795]`, unchanged) or (b) any `record_id` present in BOTH `GATE_A_CUSTOMER_BINDING_RECORD_IDS` and `process.env.CUSTOMER_GITHUB_APP_BINDINGS` whose `account_id` matches `accountId` AND (when `installation_id` is present) whose `installation_id` matches `installationId`. Uncommitted Doppler keys never activate and emit a once-per-env-value count-only `reportSilentFallback` warning (`op: "customer-bindings-config"`, plain `{ name: "CustomerBindingsConfigError", message }`, `tags: { reason }`, `fingerprint: ["github-app", "customer-bindings-config", reason]`, zero raw keys/IDs). (`apps/web-platform/server/github/customer-bindings.ts:isAllowedCustomerInstallationAccount`)
- [ ] **AC3 (Fail-closed config integrity & cross-partner isolation):** In `apps/web-platform/server/github/customer-bindings.ts`, oversized env (`> 65_536` chars), structural JSON corruption (invalid JSON, non-object root, `__proto__`/`constructor`/`prototype` keys, literal or Unicode-escaped duplicate JSON keys at any depth), and ID collisions across committed active entries (duplicate `account_id`, duplicate `installation_id`, or collision with `DOGFOOD_ACCOUNT_IDS`) fail the entire Gate-A map closed while keeping `DOGFOOD_ACCOUNT_IDS` active; an isolated missing or schema-invalid committed `record_id` (or malformed uncommitted entry) never breaks valid sibling committed partners; unset/empty env with empty committed list produces zero Sentry events; parsing is lazy (zero module-load throw) and clears `cache` when `rawEnv` changes from a previously memoized value. (`apps/web-platform/server/github/customer-bindings.ts:parseGateABindings`)
- [ ] **AC4 (Consistent 2-arg enforcement across all 4 call sites):** 1-arg `isAllowedCustomerAccountId` is removed; all 4 production call sites (`customer-bindings.ts`, `app/api/webhooks/github-customer/route.ts`, `server/github-app.ts` `installationEligible` and `findInstallationForLoginDetailed`) call `isAllowedCustomerInstallationAccount(accountId, installationId)` and all 3 webhook test mocks are updated in lockstep. Zero files under `apps/web-platform/app/api/repo/` are modified. (`apps/web-platform/app/api/webhooks/github-customer/route.ts:POST`, `apps/web-platform/server/github-app.ts:installationEligible`, `apps/web-platform/server/github-app.ts:findInstallationForLoginDetailed`)
- [ ] **AC5 (Strict top-level response `id` verification):** `installationSchema` in `apps/web-platform/server/github/customer-bindings.ts` requires both top-level `id` and `account.id` via `z.int().positive()` and `isCustomerInstallationBound(installationId)` refuses any response where `parsed.data.id !== installationId` as `"unbound"` with `reportSilentFallback` (`op: "installation-parse"`). All 4 affected test files include matching `id` in their mocks (with dynamic `id` in T10 of `github-app-kind-isolation.test.ts`). (`apps/web-platform/server/github/customer-bindings.ts:isCustomerInstallationBound`)
- [ ] **AC6 (Customer DPA register CI parity guard):** `scripts/customer-dpa-register-guard.sh` (`assert-parity`, `check-record <RECORD_ID>`) parses `knowledge-base/legal/customer-dpa-register.md` (`## Executed Customer DPAs (Append-Only)`) header-anchored by `Record ID` and `Status`, handles `\|`/`\\|`, ignores fenced blocks, rejects HTML comments, BOM/lone-CR, H3 extra tables, column-count mismatches, case-insensitive duplicate IDs, placeholder coexistence, and malformed tables with exit 2, rejects any committed `Record ID` not in `{dpa-signed, active}` with exit 1, and prints `customer-dpa-register-parity:ok` on exit 0. Both `scripts/customer-dpa-register-guard.test.sh` (wired across `test-all.sh`, `lint-orphan-test-suites.sh` `REQUIRED_RUNNERS` enrolling `scripts/customer-dpa-register-guard.sh` with floor `< 9`, `test-affected-paths.sh` `_UNIT_PATHS` & `_LIVE_PATHS`, and shard manifests) and `apps/web-platform/test/customer-dpa-register-parity.test.ts` (registered in `REPO_WIDE_SUITES`) pass green. (`scripts/customer-dpa-register-guard.sh:main`)
- [ ] **AC7 (Pre-activation verification stage):** `scripts/bootstrap-customer-github-app.sh --stage verify-binding --record-id <ID> (--installation-id <ID> | --pre-install)` fixes both pre-existing `9007199054740991` typos (+ `T11`), delegates register checks to `scripts/customer-dpa-register-guard.sh`, reads keyed Doppler `--json` via Python `os.open(..., 0o600)` pipe (keeping `fixture-relative-assert.baseline.txt` at `2`), rejects `\n`/`\r` and `> 65_536` chars in `CUSTOMER_GITHUB_APP_BINDINGS`, validates the entire Doppler map (structure, case-insensitive unique Record IDs, collisions, all committed siblings, `extra_uncommitted_count`) plus live customer-JWT `GET /app/installations/{id}` (`id === installation_id`, `suspended_at == null`, `account.type ∈ {Organization, User}` with stdout CLO L2 warning on `User`, skipped under `--pre-install` without reading Tier-B PEM), shreds tmpfs on exit, and prints strictly neutral status tokens (zero secrets, logins, or raw IDs on stdout OR stderr). (`scripts/bootstrap-customer-github-app.sh:STAGE==verify-binding`)
- [ ] **AC8 (ADR-350, C4, runbook & CLO L1/L2 posture updates):** `ADR-350` carries the 2026-12-21 amendment; `model.c4` updates the 3 `DOGFOOD_ACCOUNT_IDS`-only edges and `model.likec4.json` is regenerated via `bash scripts/regenerate-c4-model.sh`; `segment-b-takeover-offboarding.md` §2 and §4 incorporate CLO L2, CPO C1–C3, and COO sequencing (`jq -c`, pre-seeding `{ account_id }` default, `web-platform-release.yml` vs `track.sh`, frontmatter `executed_rows` update, suspend-first + lockstep PR + Doppler prune including 1→0 delete/`{}` before deploy + Doppler version-history non-overclaim); `compliance-posture.md` and `customer-dpa-register.md` carry the CLO L1 merge-conditioned notes with `docs/legal/*`, `LEGAL_DOC_SHAS`, `article-30-register.md`, `article-30-2-register.md` (`P-4` reserved), `## Vendor DPA Status`, and `customer-dpa-register.md` `executed_rows: 0` untouched.

### Non-Functional Requirements

- [ ] **AC9 (Isolation & neutrality):** `DOGFOOD_ACCOUNT_IDS` remains `[145963795]`; `github-app-kind-isolation.test.ts` and `github-url.test.ts` stay green; zero `ops` fallback introduced; diff contains zero private binding identifiers, zero historical binding counts, zero non-public repo names, and zero edits to `apps/web-platform/app/api/repo/*` (verified via `git diff --name-only origin/main...HEAD -- apps/web-platform/app/api/repo/` returning 0 lines).
- [ ] **AC10 (Observability discoverability):** `bash scripts/customer-dpa-register-guard.sh assert-parity` exits 0 in <1s and prints `customer-dpa-register-parity:ok`.

### Quality Gates

- [ ] `cd apps/web-platform && npx next typegen && NODE_OPTIONS=--max-old-space-size=8192 npm run typecheck && npm run lint` passes with zero errors, and Vitest suites (`customer-bindings.test.ts`, `customer-dpa-register-parity.test.ts`, `repo-wide-containment.test.ts`, `github-app-kind-isolation.test.ts`, `github-app-find-installation.test.ts`, `github-app-find-installation-by-account.test.ts`, `install-route.test.ts`, `github-customer-route.test.ts`, `webhook-push-dispatch.test.ts`, `github-webhook-founder-attribution.test.ts`, `github-url.test.ts`, `c4-code-syntax.test.ts`, `c4-render.test.ts`, `legal-doc-consistency.test.ts`) all pass.
- [ ] Script/guard suites pass: `scripts/customer-dpa-register-guard.test.sh`, `scripts/bootstrap-customer-github-app.test.sh`, `scripts/guard-vacuity-floor.test.sh`, `scripts/lint-orphan-test-suites.sh`, `scripts/test-affected-kb-consumers.test.sh`, `plugins/soleur/test/fixture-relative-assert.test.sh`, `plugins/soleur/test/fixture-dir-operand-assert.test.sh`, `plugins/soleur/test/c4-count-parity.test.sh`, `scripts/lint-legal-registers.sh`, `python3 scripts/lint-subprocessors-parity.py`, `python3 scripts/lint-encryption-posture.py`.
- [ ] `soleur:gdpr-gate` runs on the final diff at work Phase 2 exit with zero unaddressed Critical findings.

## Domain Review

**Domains relevant:** Engineering (CTO), Legal (CLO), Product (CPO — `single-user incident` sign-off; UX tier NONE), Operations (COO)

### Engineering (CTO)

**Status:** reviewed (Rule interface — Items F1–F6 settled 2026-12-21)
**Assessment:** Ruled on all 6 technical forks (static JSON `gate-a-binding-records.json` + lazy `CUSTOMER_GITHUB_APP_BINDINGS`, intersection activation with count-only drift warning, scoped per-entry vs whole-Gate-A fail-closed semantics, 2-arg `isAllowedCustomerInstallationAccount` replacing 1-arg across all 4 call sites + 3 mocks, strict top-level `id === installationId` across runtime + 4 test files, dedicated `scripts/customer-dpa-register-guard.sh` + `REPO_WIDE_SUITES` parity suite + `--stage verify-binding` on `bootstrap-customer-github-app.sh`). All persisted in `decision-challenges.md`.

### Legal (CLO)

**Status:** reviewed (Items L1–L2 ruled 2026-12-21 with exact drafted wording)
**Assessment:** Confirmed zero edits to `docs/legal/*`, `LEGAL_DOC_SHAS`, `TC_VERSION`, `article-30-register.md`, `article-30-2-register.md` (`P-4` stays `RESERVED`), and `compliance-posture.md` `## Vendor DPA Status` at 0 enrolled partners; drafted merge-conditioned HTML comment for `compliance-posture.md` and guard note for `customer-dpa-register.md` (L1). Ruled `Organization` default + conditional `User` path for contracting B2B solo founders subject to mandatory non-waivable `Doppler Inc` Art. 28(3) DPA + Chapter V + Schedule 2 alignment before writing any `User` `account_id` to Doppler, Selected-repositories scope, branch-protection feasibility, and Art. 28(3)(g)/Art. 17 offboarding pruning (L2). Confirmed `soleur:gdpr-gate` required at plan Phase 2.7 and work Phase 2 exit.

### Operations (COO)

**Status:** reviewed (`PASS WITH CONDITIONS`, 2026-12-21)
**Assessment:** Confirmed `$0.00/mo` incremental cost, zero new vendors, zero new infra/monitoring slots. Caught high-risk `--format docker` multi-line JSON corruption trap (fixed via rejecting `\n`/`\r` in `--stage verify-binding` and prescribing `jq -c`), whole-map validation for Partner N+1 safety, `web-platform-release.yml` vs `track.sh` rollout distinction, and suspend-first offboarding + Doppler prune before release deploy + private ops evidence custody.

### Product

**Status:** reviewed (`APPROVED WITH CONDITIONS` — C1–C4 incorporated; UI-surface override checked against `ui-surface-terms.md`: zero UI files created or edited → Product/UX Gate tier `NONE`, no `.pen` wireframe required)
**Assessment:** Confirmed alignment with `Phase 4: Validate + Scale` (`#13980`) and `brand-guide.md`. Validated `single-user incident` threshold and issued CPO plan-time sign-off (`requires_cpo_signoff: true`) conditioned on C1 (runbook pre-seeding activation order), C2 (unpinned `account_id` default + pinned reinstall-recovery caveat), C3 (offboarding lockstep PR + Doppler pruning before redeploy/confirmation), and C4 (whole-map pre-activation validation + zero-PII telemetry). All 4 conditions are encoded in Phases 1, 3, and 5 and Acceptance Criteria AC2, AC7, and AC8.

## GDPR / Compliance Gate (Phase 2.7)

Ran `soleur:gdpr-gate` (corpus freshness: 14 days since `last-verified`, fresh) against this plan and touched regulated-data surfaces (`app/api/webhooks/github-customer/route.ts`, `server/github/customer-bindings.ts`, `knowledge-base/legal/customer-dpa-register.md`, `compliance-posture.md`). Output is advisory-only (not legal review; CLO + legal-compliance-auditor govern legal sign-off).

- **Critical (`GDPR-Art-9`):** **0 findings.** No Article 9 special-category fields or columns.
- **Important (`2` — both already covered by CLO Rulings L1 & L2):**
  1. `GDPR-Chapter-V` (`DT-EU-CB`): `CUSTOMER_GITHUB_APP_BINDINGS` in US-based `Doppler Inc` (`AUTO — verification pending`) and customer-App egress to `GitHub Inc` (`PENDING`). Inert at 0 partners (`[]`, env unset per CLO L1); remains a hard pre-Partner-#1 Gate-A blocker (and non-waivable for any `User` `account_id` per CLO L2).
  2. `DL-01` (Art. 17 / Art. 28(3)(g)): Doppler secret pruning deletes only the active version, not necessarily vendor secret version history. Addressed in runbook §2/§4 per CLO L2 (verify Doppler secret-version-history retention/purge before writing any `User` `account_id`; never overclaim instant vendor-history destruction in DPA §13.4 confirmations).
- **Suggestion (`2` — reconciled in plan):**
  1. `T-05`: Clarified `## Observability` `logs.retention` to distinguish zero-ID public/config telemetry from pre-existing private operational `installationId` telemetry (CTO S14), and ensured `--stage verify-binding` redacts stderr URLs, redirects `curl`/`doppler` stderr, and catches Python JSON exceptions without echoing raw input.
  2. `DL-05`: Confirmed O(1) single-snapshot memoized Doppler env cache + suspend-first redeploy ordering for pre-existing `BOUND_TTL_MS` / `refusedInstallations`.
- **Public-repo neutrality audit (`hr-third-party-content-grep-on-undertaking`):** **PASS** (0 private binding IDs, 0 historical counts, 0 non-public repo names, 0 personal names/emails).

## Test Scenarios

All fixtures use strictly synthesized numeric IDs (e.g. `account_id: 770001`, `770002`, `installation_id: 880000`, `880001`, `880002`), disjoint from real accounts (`cq-test-fixtures-synthesized-only`).

### Acceptance Tests (RED phase targets)

- **T1 (`unit` — `customer-bindings.test.ts`):** Given `./gate-a-binding-records.json` mocked via `vi.doMock` (`{ default: ["DPA-2026-001"] }`) + `vi.resetModules()` (while the real committed JSON stays `[]`) and unpinned `CUSTOMER_GITHUB_APP_BINDINGS='{"DPA-2026-001":{"account_id":770001}}'`, when `isCustomerInstallationBound(880001)` AND `isCustomerInstallationBound(880002)` each receive HTTP 200 `{ id: <req>, account: { id: 770001, login: "synth-org", type: "Organization" }, suspended_at: null }`, BOTH return `"bound"` (proving CPO C2 unpinned reinstall survival).
- **T2 (`unit` — `customer-bindings.test.ts`):** Given a mocked committed `["DPA-2026-001"]` and pinned Gate-A binding `{"DPA-2026-001":{"account_id":770001,"installation_id":880001}}`, when `isCustomerInstallationBound(880001)` is called it returns `"bound"`, and when `isCustomerInstallationBound(880002)` receives HTTP 200 for the same `account.id: 770001` with `id: 880002`, it returns `"unbound"` (fail-closed on `installation_id` mismatch).
- **T3 (`unit` — `customer-bindings.test.ts`):** Given `CUSTOMER_GITHUB_APP_BINDINGS` containing an uncommitted key `{"DPA-2026-999":{"account_id":770999}}` not in the committed list (and also a second case where an uncommitted key has a malformed value alongside a valid committed partner — verifying uncommitted-entry isolation), when `isAllowedCustomerInstallationAccount(770999, 880999)` is called, it returns `false`, active committed partners stay admitted, and `reportSilentFallback` emits once with plain `{ name: "CustomerBindingsConfigError", message }`, `op: "customer-bindings-config"`, `tags: { reason: "uncommitted_doppler_keys" }`, `fingerprint: ["github-app", "customer-bindings-config", "uncommitted_doppler_keys"]`, `extra: { reason: "uncommitted_doppler_keys", count: 1 }`, and zero raw key/ID substrings.
- **T4 (`unit` — `customer-bindings.test.ts`):** Given oversized env (`> 65_536` chars), malformed JSON (including when committed list is `[]` AND when only `DOGFOOD_ACCOUNT_IDS[0]` is queried), non-object JSON (`[]`, `null`, `"x"`), prototype-pollution keys (`{"__proto__":...}`, `{"\u005f\u005fproto\u005f\u005f":...}`, `"constructor"`, `"prototype"`, nested inside arrays `{"A":[{"__proto__":1}]}`), duplicate JSON keys (literal, Unicode-escaped `"\u0044PA-2026-001"`, nested duplicate `"account_id"`, nested inside array `{"A":[{"k":1,"k":2}]}`, surrogate-pair duplicate), `account_id` colliding with `DOGFOOD_ACCOUNT_IDS[0]`, duplicate `account_id`, or duplicate `installation_id` across two committed records (plus valid empty `{}` / strings with `:,{}[]\"\\`), then ALL failing Gate-A cases fail closed (`false`), `DOGFOOD_ACCOUNT_IDS[0]` remains admitted (`true`), and `reportSilentFallback` fires once per env value with plain `{ name, message }` (never an `Error` instance), searchable `tags.reason`, per-reason `fingerprint`, and zero raw values.
- **T5 (`unit` — `customer-bindings.test.ts`):** Given `parseGateABindings` with two committed records `["DPA-2026-001", "DPA-2026-002"]` where `DPA-2026-001` is valid in Doppler and `DPA-2026-002` is missing or fails strict Zod validation (extra property, float, `0`, negative, string, `9007199254740992`), plus a combined case with both an uncommitted key and a missing committed key (dual-warning test), then `DPA-2026-001` remains admitted (`true`), `DPA-2026-002` is refused (`false`), and both independent `reportSilentFallback` warnings fire once with counts only (CTO F3).
- **T6 (`unit` — `customer-bindings.test.ts`):** Given HTTP 200 `{ id: 999999, account: { id: DOGFOOD_ACCOUNT_IDS[0], ... }, suspended_at: null }` for requested `installationId = 880001` (or HTTP 200 omitting `id`, or `account.id: 0`), when `isCustomerInstallationBound(880001)` runs, it returns `"unbound"` and emits `reportSilentFallback` (`op: "installation-parse"`) (CTO F5).
- **T7 (`unit` — `github-app-find-installation.test.ts`, `github-app-find-installation-by-account.test.ts`, `github-customer-route.test.ts`):** Given mocked committed records `["DPA-2026-001", "DPA-2026-002"]` with personal account `770001` pinned to old `installation_id: 880000` (while live personal install is `880001`) and bound org `770002` with live org install `880002`, `findInstallationForLoginDetailed` skips personal `880001` and selects org `880002` (and when no bound org exists, still returns `ineligiblePersonalId: 880001` so the caller hits typed refusal); `findInstallationByAccountLogin` skips a pinned org installation when `installation.id` mismatches; and `/api/webhooks/github-customer` calls `isAllowedCustomerInstallationAccount(ownerId, installationId)` with both arguments and drops a mismatched delivery at the zero-network pre-filter without calling `assertCustomerInstallationBound` (CTO F4).
- **T8 (`unit` — `scripts/customer-dpa-register-guard.test.sh` & `integration` — `apps/web-platform/test/customer-dpa-register-parity.test.ts`):** Exercise all 7 Guard 1 mutation-matrix rows plus full fixture axes (0 rows + `[]`, `dpa-signed`, `active`, `superseded`, `terminated-deletion-pending`, `terminated-deleted`, unknown status, escaped `\|` and `\\|` in `Notes`, literal `dpa-signed` planted in `Notes`, `<!-- ... -->` HTML comment, ```` ``` ```` & `~~~` fenced code blocks, H3 extra table, UTF-8 BOM & lone `\r`, column-count mismatch, missing outer pipe, placeholder coexisting with real rows or non-empty sibling cells, duplicate section heading, case-insensitive duplicate `Record ID`, prototype keys `constructor`/`prototype`, missing section/header/separator, pure-numeric ID in JSON, duplicate JSON keys, `NaN`, exact `<output>|<rc>` assertions for 0/1/2) and live repo parity (`customer-dpa-register-parity:ok`).
- **T9 (`unit` — `scripts/bootstrap-customer-github-app.test.sh`):** Exercise `--stage verify-binding` across real keyed Doppler `--json` envelope mock `{"CUSTOMER_GITHUB_APP_BINDINGS":{"computed":...}}`, valid `Organization`, valid `User` (asserting CLO L2 stdout warning), pinned `installation_id` match & mismatch, unpinned default with `--installation-id` & `--pre-install` (confirming `--pre-install` skips Tier-B PEM read and refuses pinned Doppler `installation_id`), mutual-exclusion exit `2`, multi-line `\n`/`\r` JSON rejection, `>65_536` rejection, duplicate-key / `NaN` / bool / float / unsafe-int (`9007199254740992`) / dogfood-collision / missing-sibling rejection, `extra_uncommitted_count`, non-admissible DPA status rejection, suspended installation rejection, response `id` mismatch rejection, tmpfs shred cleanup, and strict stdout AND stderr neutrality (asserting synthetic `account_id`, `installation_id`, `account.login`, and raw Doppler JSON NEVER appear on stdout or stderr), plus lockstep `T11` (`9007199254740992`).

### Regression & Property Tests

- **R1 (`unit` — `customer-bindings.test.ts`):** `DOGFOOD_ACCOUNT_IDS` equals `[145963795]`, `GATE_A_CUSTOMER_BINDING_RECORD_IDS` matches the imported `gate-a-binding-records.json` (while `customer-dpa-register-parity.test.ts` enforces live 0-rows ↔ `[]`), no `node:fs` import, comment-stripped `\bprocess\.env\b` count equals exact `process.env.CUSTOMER_GITHUB_APP_BINDINGS\b` matches, only `./gate-a-binding-records.json` JSON import, and module import never throws even when `CUSTOMER_GITHUB_APP_BINDINGS="{broken"` is set before import.
- **R2 (`unit` — `github-app-kind-isolation.test.ts` & `github-url.test.ts`):** All existing App-kind censuses, token-cache isolation tests, T10 mint-refusal tests (failing on unbound `account.id`, not `installation-parse`), and `fetch(` count = 1 pin remain green.
- **R3 (`unit` — `c4-code-syntax.test.ts`, `c4-render.test.ts`, `c4-count-parity.test.sh`):** C4 model parses, renders cleanly, and passes count parity after updating the 3 `model.c4` edges and regenerating `model.likec4.json`.

### Integration Verification (for `soleur:qa`)

- **Local parity verify:** `bash scripts/customer-dpa-register-guard.sh assert-parity` exits 0 and prints `customer-dpa-register-parity:ok`.
- **Guard suites verify:** `bash scripts/customer-dpa-register-guard.test.sh && bash scripts/bootstrap-customer-github-app.test.sh && bash scripts/guard-vacuity-floor.test.sh && bash scripts/lint-orphan-test-suites.sh && bash scripts/test-affected-kb-consumers.test.sh && bash plugins/soleur/test/fixture-relative-assert.test.sh`.
- **Route isolation verify:** `git diff --name-only origin/main...HEAD -- apps/web-platform/app/api/repo/` returns empty (0 lines).

## Dependencies & Risks

- **Parallel PR `#14516` (`#14515`):** Touches `detect-installation` / repo-connect routes. Mitigated structurally by zero edits to `apps/web-platform/app/api/repo/*`.
- **Open owner decision `#14380`:** Independent post-deploy historical-binding verification decision (H1/H2). This plan does not assume its outcome or alter historical bindings.
- **Merge-trigger production deploy:** Because this PR edits `apps/web-platform/**`, merging to `main` triggers `.github/workflows/web-platform-release.yml` to build and deploy a new web container image (with Gate-A inert at `[]` and `CUSTOMER_GITHUB_APP_BINDINGS` unset; zero Terraform apply).
- **Undischarged Gate-A legal preconditions (not closed by `#14422`):** Anthropic Commercial + ZDR, `GitHub Inc` DPA `PENDING`, `Doppler Inc` DPA + Schedule 2 verification (non-waivable before any `User` `account_id` write), `Proton AG` `#7845`, and Design Partner #1 bilateral signature + `P-4` activation all remain open and enforced by `segment-b-takeover-offboarding.md` §1–§2.
- **`--format docker` newline trap:** Mitigated by reading Doppler `--json` envelope and rejecting `\n`/`\r` in `--stage verify-binding`, documenting `jq -c` in the runbook, and fail-closed runtime JSON parsing.

### Precedent-Diff A: `scripts/customer-dpa-register-guard.sh` vs `scripts/tenant-dpa-register-guard.sh` (§4.4)

| Dimension | Precedent: `scripts/tenant-dpa-register-guard.sh` (`#3723` / `#7717`) | Planned: `scripts/customer-dpa-register-guard.sh` (`#14422` / `#4330`) | Risk & Mitigation |
|---|---|---|---|
| **Engine** | `bash` + POSIX `awk` | `bash` + `python3 -I` (isolated mode) | Must validate RFC 8259 JSON (`object_pairs_hook` dup-key + `parse_constant` `NaN`/`Infinity`), UTF-8, and backslash-escaped pipes char-by-char; `awk` is brittle for JSON + backslash escapes. |
| **Exit codes** | `0` ok, `1` assertion failed, `2` cannot decide | Identical (`0` / `1` / `2`) | Matches repo guard contract; prevents vacuous `0` on unreadable/malformed tables. |
| **Section & column anchoring** | Single `## Rows` (`--section`) + single `Status` column | `## Executed Customer DPAs (Append-Only)` + **both** `Record ID` and `Status` resolved by exact header name | Closes duplicate section heading, HTML comments, fenced blocks, H3 extra tables, double-backslash-pipe splits, column-count mismatch, and placeholder coexistence (`exit 2`). |
| **Status vocabulary** | Single literal `dpa-signed`; unknown statuses silently non-signed | Closed 5-value enum (`dpa-signed`, `active`, `superseded`, `terminated-deletion-pending`, `terminated-deleted`); admissible `{dpa-signed, active}`; unknown → `exit 2` | Fail-closed against typos in legal register rows. |
| **CI & orphan-lint wiring** | `ALWAYS_ON_SUITES`; NOT in `REQUIRED_RUNNERS`; live arm runs `count-signed` | Edge-selected `AFFECTED_SCRIPTS_CUSTOMER_DPA_REGISTER_GUARD_{UNIT,LIVE}_PATHS`; live arm runs `assert-parity`; **`scripts/customer-dpa-register-guard.sh`** enrolled in `REQUIRED_RUNNERS` (floor `< 8` → `< 9`) + `REPO_WIDE_SUITES` Vitest parity suite | Prevents silent de-registration of live parity check without adding always-on corpus weight. |
| **Stderr & test floor** | `::error::tenant-dpa-register-guard:` prefix; `MIN_ASSERTIONS` | `::error::customer-dpa-register-guard:` prefix; `MIN_CASES` + call-site `cases` conservation + `mktemp -d -p "$SANDBOX"` | Satisfies `guard-vacuity-floor.test.sh` and `fixture-relative-assert.test.sh` with zero slack. |

### Precedent-Diff B: `--stage verify-binding` vs `--stage resolve-binding` in `scripts/bootstrap-customer-github-app.sh` (§4.4)

| Dimension | Precedent: `--stage resolve-binding` (Wave 3B PR 2) | Planned: `--stage verify-binding` (`#14422`) | Risk & Mitigation |
|---|---|---|---|
| **CLI & safe-int bound** | Positional `<installation_id>`; pre-existing `9007199054740991` typo in both bash + Python (`T11` tests `9007199054740992`) | Named flags `--record-id <ID> (--installation-id <ID> \| --pre-install)`; fixes both sites to `9007199254740991` and updates `T11` to `9007199254740992` | Aligns bash/Python ceiling with JS `Number.MAX_SAFE_INTEGER` without regressing `T11`. |
| **Doppler & Tier-B PEM** | Always reads `CUSTOMER_GITHUB_APP_PRIVATE_KEY` + `CUSTOMER_GITHUB_APP_ID` via `--plain` (`>` shell redirect baselined at `2`) | Reads `CUSTOMER_GITHUB_APP_BINDINGS` via `--json` piped into Python `os.open(..., 0o600)` (keyed `envelope["CUSTOMER_GITHUB_APP_BINDINGS"]["computed"]`; preserves baseline = `2`); `--pre-install` skips Tier-B PEM & App ID | Exact `\n`/`\r` byte detection (COO Trap E2), least privilege under `--pre-install`, zero `fixture-relative-assert` regression. |
| **Network call & timeouts** | `curl --disable --noproxy '*' -sS -X GET` with GitHub headers, `-K "$CURL_CFG"`, no timeout flags | Shared `fetch_customer_installation_json` adding `--connect-timeout 10 --max-time 30`; `verify-binding` redirects `curl`/`doppler` stderr (`2>/dev/null`) | Prevents hung connections and stops curl transport diagnostics from leaking `installation_id`. |
| **Stdout & stderr neutrality** | Prints `account.id`, `account.type`, `suspended_at`; stderr prints `/app/installations/${INSTALLATION_ID}` | Strictly neutral status tokens only (`verify_binding=ok`, etc.); stderr redacts URLs (`/app/installations/<redacted>`) and catches Python exceptions without raw echo | Prevents accidental partner-identifier paste into public PRs/issues (P4, `gdpr-gate` `T-05`). |

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only `TBD`/`TODO`/placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6. (Populated and verified above.)
- `apps/web-platform/vitest.config.ts` enforces `REPO_WIDE_SUITES` containment: any test reading `knowledge-base/` MUST live in its own file listed in `apps/web-platform/test/repo-wide-suites.ts` (never inside unit-scoped `test/server/github/customer-bindings.test.ts`).
- `scripts/test-all.sh` `--affected` classification degrades to a full battery if a `run_suite` line is added outside `want_scripts` or not directly adjacent to an existing single-line `run_suite`; always verify via `bash scripts/test-all.sh --enumerate scripts | grep customer-dpa-register-guard`.
- Never pass a live `Error` instance to `reportSilentFallback` (pino-mirror `#8629`/`#13678` dedupe silently swallows the tagged Sentry event); always pass a plain `{ name, message }` object and assert `not.toBeInstanceOf(Error)` in unit tests.
- Never widen `gate-a-binding-records.json` with test fixtures; test F2/F3 matrix cases via exported pure `parseGateABindings(rawEnv, committedRecordIds)` and end-to-end runtime cases (`T1`, `T2`, `T7`) via `vi.doMock("@/server/github/gate-a-binding-records.json", () => ({ default: [...] }))` + `vi.resetModules()` + dynamic `import()` + `vi.doUnmock(...)` in `afterEach` (zero production test-setter backdoor), while `customer-dpa-register-parity.test.ts` pins live register-to-JSON parity.
- `scripts/bootstrap-customer-github-app.sh` is baselined at `2` in `plugins/soleur/test/fixture-relative-assert.baseline.txt` — never add a 3rd shell file redirect (`> "$FILE"`); write `$BINDINGS_ENV_FILE` from Python via `os.open(..., 0o600)`.
