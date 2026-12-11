# Tasks — `feat-one-shot-13981-content-generator-dedupe`

Plan: `knowledge-base/project/plans/2026-12-11-fix-content-generator-open-pr-dedupe-plan.md`
Issue: #13981
Decisions: `knowledge-base/project/specs/feat-one-shot-13981-content-generator-dedupe/decision-challenges.md`

## Phase 1: Foundation (Single-Sourced Prefix & Observability Marker)

- [ ] **1.1** Write failing unit tests for `deriveBranchPrefix` in `apps/web-platform/test/server/inngest/cron-safe-commit.test.ts` (AC1).
- [ ] **1.2** Export `deriveBranchPrefix(cronName: string): string` in `apps/web-platform/server/inngest/functions/_cron-safe-commit.ts` and compose it in `deriveBranchName` (AC1).
- [ ] **1.3** Add the `SOLEUR_CRON_OPEN_PR_SKIP` row (`emitCronOpenPrSkip`, msg `"cron open pr skip"`, `{ cron, date, open_pr_count, oldest_pr }`) to `MARKERS` in `apps/web-platform/test/server/cron-liveness-marker.test.ts` (RED first, AC5).
- [ ] **1.4** Implement `CronOpenPrSkipMarker` and `emitCronOpenPrSkip` in `apps/web-platform/server/cron-liveness-marker.ts` (dedicated pino `log.warn`, fail-open `try/catch`, zero new imports, zero PII/free-text/credential keys) (AC5).

## Phase 2: Core Implementation (Open-PR Discovery & Handler Gate)

- [ ] **2.1** Create `apps/web-platform/test/server/inngest/cron-content-generator-open-pr-dedup.test.ts` with failing unit tests (Scenarios #3–#9) and `runLikeInngest({ maxAttempts: 2 })` behavioral tests (Scenarios #10–#13), using `vi.useFakeTimers({ toFake: ["Date"] })` and a `>= 20`-char synthetic `ghs_` token in Scenario #9 (AC2–AC4).
- [ ] **2.2** Implement `OpenContentPrCheckResult`, `OpenPrListOctokit`, `isRecord`, and `findOpenContentGeneratorPrs` in `apps/web-platform/server/inngest/functions/cron-content-generator.ts`:
  - Wrap `createProbeOctokit()` + `fetchAllPages<unknown>` + validation in a single scrubbing `try/catch` (zero `any`, zero `as` casts).
  - Query `"GET /repos/{owner}/{repo}/pulls"` with `state: "open"`, `base: "main"`, `sort: "created"`, `direction: "asc"`, `per_page: 100`, `X-GitHub-Api-Version: "2022-11-28"`, and shared `AbortSignal.timeout(30_000)`.
  - Validate `Array.isArray(raw)` inside `fetchPage`; validate PR object shape; allow `head.repo == null` without throwing; filter case-insensitively on `${REPO_OWNER}/${REPO_NAME}`, `deriveBranchPrefix("cron-content-generator")`, `base.ref === "main"`, and `state !== "closed"`; dedup with `Set<number>` and compute `Math.min`.
  - Scrub errors via `redactGithubSourcedText` + `[\x00-\x1f\x7f\u2028\u2029]` stripping, append `(status N)` after redaction, and throw a fresh `Error` without `.cause`/`.request`/`.response` (AC3, AC4).
- [ ] **2.3** Wire `step.run("check-open-content-prs", ...)` in `cronContentGeneratorHandler` strictly AFTER `dedup-digest-check` / `dedup-digest-committed-check` and BEFORE `mint-installation-token`:
  - Catch arm: inside `step.run("sentry-heartbeat", ...)`, call `reportSilentFallback(null, { feature: "cron-content-generator", op: "open-pr-dedup-read-failed", message: "Failed to list open content-generator PRs (failing closed without spawning)", extra: { fn: "cron-content-generator", errorName, errorMessage } })` followed by `postSentryHeartbeat({ ok: false, ... })`, then return `{ ok: false }` (AC4).
  - Skip arm (`oldestPr !== null`): inside `step.run("sentry-heartbeat", ...)`, call `emitCronOpenPrSkip({ cron: "cron-content-generator", date: runStartedAt.slice(0, 10), open_pr_count: openPrCount, oldest_pr: oldestPr })` followed by `postSentryHeartbeat({ ok: true, ... })`, then return `{ ok: true }` (AC2, AC6).

## Phase 3: Cohort Test Parity, Baseline Ratchet & Verification

- [ ] **3.1** Update `apps/web-platform/test/server/inngest/cron-cohort-dedup.test.ts`: handle `"GET /repos/{owner}/{repo}/pulls"` returning `{ data: [] }` in `fakeRequest` and convert the `_cron-safe-commit` mock to `importOriginal` partial mock (AC6).
- [ ] **3.2** Update `plugins/soleur/test/preflight-discoverability-test.test.ts`: bump `BASELINE_DECLARED_PROBES` from `113` to `114` with the required `PLACEMENT / TRUTH / NO SUBSTITUTE` rationale comment for `2026-12-11-fix-content-generator-open-pr-dedupe-plan.md` (AC6).
- [ ] **3.3** Run `cd apps/web-platform && npm run typecheck` and confirm exit 0.
- [ ] **3.4** Run the full targeted Vitest + parity suite: `cd apps/web-platform && npx vitest run test/server/inngest/cron-content-generator-open-pr-dedup.test.ts test/server/inngest/cron-content-generator.test.ts test/server/inngest/cron-cohort-dedup.test.ts test/server/inngest/cron-safe-commit.test.ts test/server/inngest/cron-safe-commit-parity.test.ts test/server/inngest/cron-producer-output-wiring.test.ts test/server/inngest/cron-cohort-title-date-pin.test.ts test/server/cron-liveness-marker.test.ts test/server/watchdog-dispatch-clock.test.ts test/github-url.test.ts`.
- [ ] **3.5** Run `bun test plugins/soleur/test/preflight-discoverability-test.test.ts` and confirm `G1` passes (`114`).
