---
module: apps/web-platform/server/inngest/functions/cron-content-generator.ts + _cron-shared.ts + _cron-safe-commit.ts + probe-octokit.ts
date: 2026-12-11
problem_type: duplicate_work_and_fail_open_guards
component: inngest_cron_dedup
symptoms:
  - "cron-content-generator opened six duplicate PRs for the same blog topic between 2026-11-19 and 2026-12-08 while an earlier PR remained unmerged"
  - "Duplicate runs consumed merge-queue slots, ~$4.62 median Anthropic spend each, and risked publishing near-duplicate public posts"
  - "Initial review found fail-open edge cases in malformed non-null head.repo, shared fetchAllPages iterable-string spreading, and raceWithAbort eager-promise unhandled rejections"
root_cause: missing_open_pr_dedup_gate_and_fail_open_payload_edges
resolution_type: code_fix
severity: medium
status: closed
tags: [inngest, cron, dedup, fail-closed, github-api, abort-signal, observability, testing]
issue: 13981
pr: 13984
---

# `cron-content-generator` single-in-flight open-PR dedup gate and fail-closed guard traps

## Problem

Issue `#13981`: `cron-content-generator` deduplicated only against same-day audit issues (`dedup-digest-check`) and same-day commits on `main` (`dedup-digest-committed-check`). Whenever a prior `ci/content-generator-*` PR remained open across subsequent scheduled runs, `knowledge-base/marketing/seo-refresh-queue.md` on `main` still lacked `generated_date`, so each run picked the exact same topic and opened another duplicate PR.

## Root Cause

1. **No cross-day open-PR check:** `cronContentGeneratorHandler` never inspected open `ci/content-generator-*` PRs targeting `main` before calling `mintInstallationToken` and `spawnClaudeEval`.
2. **Shared single-writer queue + non-deterministic slugs:** Every run edits `knowledge-base/marketing/seo-refresh-queue.md`, and `content-writer/SKILL.md` does not enforce deterministic slugs, so parallel open PRs guaranteed merge conflicts and near-duplicate posts.
3. **Class-level fail-open trap in `_cron-shared.ts:fetchAllPages`:** Spreading `out.push(...data)` without an `Array.isArray(data)` guard treats a degraded 200 HTML string or empty string `""` as an iterable, silently failing open for every `fetchAllPages` caller.

## Solution

1. **Single-sourced branch prefix (`_cron-safe-commit.ts`):** Extracted and exported `deriveBranchPrefix(cronName)` (`ci/<name>-`) and composed it in `deriveBranchName` so producer and dedup consumer cannot drift.
2. **ADR-126 WARN marker (`cron-liveness-marker.ts`):** Added `SOLEUR_CRON_OPEN_PR_SKIP` (`emitCronOpenPrSkip`) carrying `{ cron, date, open_pr_count, oldest_pr }` at `log.warn` on the dedicated pino instance (fail-open, zero PII/free text/credentials).
3. **Fail-closed single-in-flight gate (`cron-content-generator.ts`):**
   - Added `findOpenContentGeneratorPrs` using `createProbeOctokit({ signal })`, lazy `raceWithAbort(fn, signal)` with `AbortSignal.timeout(30_000)` and late-rejection absorption, and per-page `fetchAllPages<number | null>` projection.
   - Enforced strict trust boundary: `pr.head.repo === null` skips deleted forks cleanly; `undefined` or malformed non-null `head.repo` throws fail-closed; case-insensitive `${REPO_OWNER}/${REPO_NAME}`, `base.ref === "main"`, `head.ref.startsWith(deriveBranchPrefix("cron-content-generator"))`.
   - Scrubbed errors via `sanitizeStepErrorText` (`redactGithubSourcedText` + `/[\p{Cc}\u2028\u2029]/gu` strip + 440-char cap so `"open-pr-dedup-read-failed: <msg> (status N)"` fits inside `RunLogMiddleware`'s 500-char `ERROR_SUMMARY_MAX`), preserving `(status N)` across Inngest `StepError`.
   - Placed `step.run("check-open-content-prs")` after `dedup-digest-check`/`dedup-digest-committed-check` and before `mint-installation-token`, emitting `emitCronOpenPrSkip` or `reportSilentFallback(null, ...)` inside `step.run("sentry-heartbeat")` for strictly-once Inngest replay.
4. **Class fix & runbook (`_cron-shared.ts`, `probe-octokit.ts`, `cloud-scheduled-tasks.md`):** Added `Array.isArray(data)` inside `fetchAllPages` for all callers, added optional `{ signal }` forwarding + abort retry short-circuit to `createProbeOctokit`, and documented `SOLEUR_CRON_OPEN_PR_SKIP` and `op: open-pr-dedup-read-failed` triage in `cloud-scheduled-tasks.md`.

## Session Errors

1. **Conflated `head.repo === null` (deleted fork) with missing/malformed `head.repo` in initial `findOpenContentGeneratorPrs` (`0c08274`):** Using `!isRecord(pr.head.repo) || typeof pr.head.repo.full_name !== "string"` with `continue` treated `undefined` and `{}` as deleted forks and failed open instead of closed; caught by 7 review seats and fixed in `5778966`.
   **Prevention:** In fail-closed validators, branch explicitly on the exact sentinel (`=== null`) before rejecting all other non-conforming shapes with `throw`, and add negative tests for `undefined`, `{}`, and wrong-type fields alongside `null`.
2. **`Array.isArray` guard initially placed only in caller + bare `.rejects.toThrow()` let Guard Contract Row 4 survive (`0c08274`):** Sibling callers of `fetchAllPages` stayed exposed to iterable-string spreading, and Scenario 7 omitted `""` (0-char string iterable) while matching downstream `isRecord` errors; caught by `pattern-recognition-specialist` and `test-design-reviewer`, fixed in `5778966`.
   **Prevention:** Put payload-shape guards (`Array.isArray`) in the shared pagination helper (`fetchAllPages`), always include the empty-string `""` iterable in non-array test tables, and assert the specific array-validation error message.
3. **`raceWithAbort` accepted an eager `Promise<T>` and threw on `signal.aborted` without attaching `.catch(() => {})` (`5778966`):** If the shared timeout fired between `createProbeOctokit` resolving and `raceWithAbort(fetchAllPages(...), signal)` entry, the eagerly-created promise could reject unhandled and crash Node.js; caught by 4 fix-round-1 seats and fixed in `7f6f9c5`.
   **Prevention:** Always pass a lazy thunk `() => Promise<T>` to abort-race wrappers, check `signal.aborted` before invoking `fn()`, attach `void promise.catch(() => {})` immediately after invoking `fn()`, and unit-test both pre-aborted and late-rejecting paths with a `process.on("unhandledRejection")` trap.
4. **Added optional `opts?: { signal }` to `createProbeOctokit` without adding unit tests in `probe-octokit-retry.test.ts` (`5778966`):** Because the caller's test suite mocked `createProbeOctokit`, deleting the new signal forwarding or retry short-circuit survived green; caught by `test-design-reviewer` and fixed in `7f6f9c5`.
   **Prevention:** Whenever a fix adds a new parameter or branch to a shared helper that caller tests mock, add direct unit tests in the helper's own test file in the same commit.
5. **Stale symlinked plugin-root `semgrep-custom-rules.yaml` (`ae1bb0f433`, pre-#13241) tripped Semgrep 1.188.0 rule parsing:** `${CLAUDE_PLUGIN_ROOT}` symlinked to a detached Nov-18 parent checkout lacking the `#13241` Bash/JS rule split, while the worktree copy `./plugins/soleur/skills/review/scripts/review-scan-gate.sh` ran cleanly (`files=3 rules=220 findings=0`).
   **Prevention:** When `review-scan-gate.sh` reports a `Rule parse error` on a symlinked plugin root, diff `semgrep-custom-rules.yaml` against the checked-out worktree copy immediately before debugging the diff under review.

## Prevention

- Gate cross-day single-writer bot crons on trusted open same-repo PRs targeting `main` before minting write tokens or spawning LLM workers, and pair every GREEN short-circuit with an enumerable ADR-126 WARN marker inside `step.run("sentry-heartbeat")`.
- Cap scrubbed step-error messages below `RunLogMiddleware`'s `ERROR_SUMMARY_MAX` (`500` chars) minus prefix and `(status N)` suffix length so HTTP status is never silently clipped in `routine_runs`.
