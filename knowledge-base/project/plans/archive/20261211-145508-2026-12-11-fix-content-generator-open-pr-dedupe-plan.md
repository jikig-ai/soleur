---
title: "fix: skip cron-content-generator runs while an open content-generator PR exists"
type: fix
date: 2026-12-11
slug: fix-content-generator-open-pr-dedupe
branch: feat-one-shot-13981-content-generator-dedupe
issue: 13981
closes: 13981
domain: engineering, marketing
brand_survival_threshold: aggregate pattern
lane: cross-domain
---

# fix: skip cron-content-generator runs while an open content-generator PR exists

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-11
**Sections enhanced:** 7 (Research Insights, Proposed Solution, Files to Edit, Technical Considerations, Observability, Guard Contract, Scope Check / Test Scenarios)
**Research & review agents used:** `soleur:engineering:research:repo-research-analyst`, `soleur:engineering:research:learnings-researcher`, `soleur:engineering:cto` (Rule interface `T1`–`T4`), `soleur:marketing:cmo`, `soleur:product:spec-flow-analyzer`, `soleur:engineering:review:code-simplicity-reviewer`, `soleur:engineering:review:typescript-reviewer`, `soleur:engineering:review:security-sentinel`, `soleur:engineering:review:observability-coverage-reviewer`, `soleur:engineering:review:architecture-strategist`, plus implementation-realism and `plan-sharp-edges.md` verification.

### Key Improvements

1. **Corrected live Observability reality (`F-OBS-1`, `F-OBS-2`):** Verified on disk that `scheduled_content_generator` in `apps/web-platform/infra/sentry/cron-monitors.tf:46-52` was pruned in `#6590` PR-B (void-posted by design) and `issue-alerts.tf` has no `op=open-pr-dedup-read-failed` alert; switched the handler catch to `reportSilentFallback(null, ...)` to avoid `#8629` pino-mirror tag dedup; corrected `betterstack-query.sh` credentials to `BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}`.
2. **Closed replay, iterable-string, and scrubbing traps (`F1`–`F3`, `F-SEC-1`, TS #1–#5):** Moved `emitCronOpenPrSkip` and `reportSilentFallback` inside `step.run("sentry-heartbeat", ...)` for strictly-once Inngest replay; validated `Array.isArray` inside `fetchAllPages<unknown>`'s `fetchPage` with `isRecord` narrowing (zero `any`/`as` casts); wrapped `createProbeOctokit()` inside the `redactGithubSourcedText` + control-char scrubber returning a fresh `Error` without `.cause`/`.request`/`.response`; defined discriminated union `OpenContentPrCheckResult`.
3. **Caught `BASELINE_DECLARED_PROBES` ratchet & markdownlint before work:** Measured `preflight-discoverability-test.test.ts` `G1` failing (`113 -> 114`) on the new `credentials_required` block and added it to `Files to Edit` + Quality Gates; replaced the inverted Guard Contract Row 6 with concrete production-code mutations; verified 0 `markdownlint-cli2` errors.

### New Considerations Discovered

- **ADR-126 Amendment Accepted Negative #5 (`ADR-126:263-271`):** Reconciled explicitly — trusting an open PR is safe for `cron-content-generator` because every run edits shared `seo-refresh-queue.md`, every skip emits `SOLEUR_CRON_OPEN_PR_SKIP`, and four independent watchdogs bound unmerged-PR staleness (`cron-bot-pr-reaper` 2h/6h/24h, `stale_bot_pr` 48h, `cron-cloud-task-heartbeat` 9d, `cron-artifact-age.sh` 13d).
- **Test-fixture traps:** `cron-content-generator-open-pr-dedup.test.ts` must use `vi.useFakeTimers({ toFake: ["Date"] })` (not bare `vi.useFakeTimers()`) so `AbortSignal.timeout(30_000)` is unaffected, and Test Scenario #9 must use a `>= 20`-char `ghs_` token to match `API_KEY_RE` (`apps/web-platform/lib/safety/redaction-allowlist.ts:82`).
- **PR labeling:** Touching `plugins/soleur/test/preflight-discoverability-test.test.ts` touches `plugins/soleur/`, so the shipping PR requires a `semver:patch` label.

## Overview

`cron-content-generator` (`apps/web-platform/server/inngest/functions/cron-content-generator.ts`, Tue & Thu 10:00 UTC) currently deduplicates only against same-day audit issues (`dedup-digest-check`) and same-day commits on `main` (`dedup-digest-committed-check`). When an earlier `ci/content-generator-*` pull request remains open across subsequent scheduled runs, the queue row in `knowledge-base/marketing/seo-refresh-queue.md` on `main` still lacks a `generated_date` annotation, causing every subsequent scheduled run to regenerate the exact same article topic and open another duplicate PR.

Between 2026-11-19 and 2026-12-08, this produced six duplicate PRs for `Agent Platform vs. AI Organization` (`#12962`, `#13042`, `#13073`, `#13261`, `#13448`, `#13725`), consuming six full CI/merge-queue slots and risking near-duplicate blog posts and multi-channel social posts.

This plan adds a deterministic, fail-closed, handler-side open-PR gate in `cron-content-generator.ts` backed by a single-sourced branch-prefix helper in `_cron-safe-commit.ts` and an ADR-126-compliant WARN-level Better Stack observability marker (`SOLEUR_CRON_OPEN_PR_SKIP`) in `cron-liveness-marker.ts`.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=present)

## Problem Statement / Motivation

1. **Observed failure (#13981):** Six consecutive `cron-content-generator` runs opened PRs `#12962`, `#13042`, `#13073`, `#13261`, `#13448`, and `#13725` for the same topic (`Agent Platform vs. AI Organization`). Five were closed manually as duplicates on 2026-12-11; `#13725` remained open.
2. **Root cause:**
   - `apps/web-platform/server/inngest/functions/cron-content-generator.ts:249-304` checks only whether a `[Scheduled] Content Generator - <today>` issue and a same-day `feat(content): auto-generate article <today>` commit already exist on `main`. It never inspects open `ci/content-generator-*` PRs from previous days.
   - `CONTENT_GENERATOR_PROMPT` STEP 1 (`cron-content-generator.ts:111-112`) reads `knowledge-base/marketing/seo-refresh-queue.md` on `main` and selects the highest-priority row without `generated_date`. That annotation is only committed to `main` once the PR merges.
   - `apps/web-platform/server/inngest/functions/_cron-claude-eval-substrate.ts:565-568` pins `CRON_BASH_ALLOWLISTS["cron-content-generator"] = ISSUE_CREATOR_BASH_ALLOWLIST` (no `gh pr list`), so the spawned Claude agent cannot inspect open PRs itself.
   - `plugins/soleur/skills/content-writer/SKILL.md:71` derives blog filenames with no deterministic slugifier — evidenced by PR `#13042` (`2026-11-24-ai-agent-platform-vs-ai-organization.md`) vs PR `#13725` (`2026-12-08-agent-platform-vs-ai-organization.md`) for the identical queue row.
3. **Impact:** Each duplicate run burns ~$4.62 median Anthropic API spend (`apps/web-platform/server/inngest/cron-budgets.ts:30`), occupies a full CI and merge-queue slot, creates guaranteed merge conflicts on shared `knowledge-base/marketing/seo-refresh-queue.md`, and risks publishing near-duplicate articles on `soleur.ai/blog/` plus duplicate social posts across Discord, X, Bluesky, and LinkedIn.

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub issue #13981:** Verified `OPEN` via `gh issue view 13981 --json state,title,body`.
- **Cited duplicate PRs:** Verified live via `gh pr view`: `#12962`, `#13042`, `#13073`, `#13261`, `#13448` are `CLOSED`; `#13725` (`headRefName: ci/content-generator-2026-12-08-100004`, `author: app/soleur-ai`) is `OPEN`. All six touched `plugins/soleur/docs/blog/<date>-*agent-platform-vs-ai-organization.md`, `knowledge-base/marketing/distribution-content/*agent-platform-vs-ai-organization.md`, `knowledge-base/marketing/seo-refresh-queue.md`, and (via CI redirect workflow) `apps/web-platform/infra/seo-bulk-redirects.tf`.
- **Collision pre-check:** `collision-precheck.sh 13981` returned only PR `#13984`, verified via `gh pr view 13984` to be this branch's own draft PR (`headRefName: feat-one-shot-13981-content-generator-dedupe`, `isDraft: true`). No competing PR exists.
- **ADR corpus:** Checked `knowledge-base/engineering/architecture/decisions/ADR-054-safe-commit-and-pr-sole-write-path-for-bot-cron-prs.md` (`safeCommitAndPr` is the sole write path for bot cron PRs; `mergeMode: "auto"` for `cron-content-generator`) and `knowledge-base/engineering/architecture/decisions/ADR-126-cron-liveness-must-assert-the-consumed-artifact.md` (`cron-content-generator` is Class B; `livenessOk`/`heartbeatOk`/`retryEligible: false` invariants; Decision #4 requires an enumerable WARN-level `SOLEUR_*` marker on every GREEN-with-no-artifact path). **Explicit ADR-126 reconciliation (`F-ARCH-1`):** `ADR-126:263-271` (Amendment Accepted Negative #5) warned against trusting an open armed PR as committed-artifact evidence because auto-merge can silently disarm on conflict. For `cron-content-generator` specifically, the single-in-flight-PR gate is sound and does not reopen ADR-126's blind spot because: (1) every run mutates shared `knowledge-base/marketing/seo-refresh-queue.md` so parallel PRs guarantee merge conflicts, (2) every skipped run emits the enumerable WARN-level `SOLEUR_CRON_OPEN_PR_SKIP` marker (ADR-126 Decision #4), (3) `dedup-digest-committed-check` stays anchored on `main`, and (4) four independent watchdogs bound any stalled open PR (`cron-bot-pr-reaper` 2h/6h/24h, `stale_bot_pr` at `apps/web-platform/infra/sentry/issue-alerts.tf:1938-1967` 48h, `cron-cloud-task-heartbeat` 9d issue silence, and `scripts/cron-artifact-age.sh:97` 13d `main` staleness).
- **Existing open-PR dedup mechanisms:** Verified via `git grep`:
  - `apps/web-platform/server/github/probe-octokit.ts:122`: `createProbeOctokit()` mints a read-only installation Octokit without audit-writer hooks or global `fetch` pollution in unit tests.
  - `apps/web-platform/server/inngest/functions/_cron-shared.ts:1963-1987`: shared `fetchAllPages` helper (20-page cap, throws on full final page so dedup never decides on a partial view).
  - `apps/web-platform/server/inngest/functions/cron-content-vendor-drift.ts:970-988`: `listOpenPrHeads` uses `fetchAllPages` + same-repo `pr.head.repo?.full_name` filter to block fork-PR DoS.
  - `apps/web-platform/server/compound-promote-create-arm.ts:238-280`: case-insensitive `head.repo.full_name` check + `AbortSignal.timeout(20_000)` + fail-closed `unverifiable` on non-array/error.
  - `apps/web-platform/server/inngest/functions/cron-bot-pr-reaper.ts:492-698` (2h sweep; 6h/24h stuck-PR alert), `apps/web-platform/server/inngest/functions/cron-cloud-task-heartbeat.ts:73,97-162,386-559` (48h `stale-bot-pr` alert + 9d `scheduled-content-generator` issue-gap alert), and `scripts/cron-artifact-age.sh:97` (13d `main` commit staleness) already escalate stuck open `ci/content-generator-*` PRs.

### Property List & Cut List (Phase 0.6b — Mechanism Minimality Gate)

**Property List (discrete observable outcomes required by #13981):**

1. When a trusted open `ci/content-generator-*` PR targeting `main` already exists, a subsequent `cron-content-generator` run does not spawn Claude and does not open another PR.
2. External fork PRs (including deleted-fork PRs with `head.repo === null`) and PRs targeting non-`main` branches cannot suppress `cron-content-generator`.
3. A GitHub API error, malformed response payload, or pagination truncation during the open-PR check fails closed (retries once via Inngest `retries: 1`, then reports to Sentry and posts a RED heartbeat without spawning Claude).
4. Every skipped run emits an ADR-126-compliant, single-emitted (replay-safe) WARN-level Better Stack marker (`SOLEUR_CRON_OPEN_PR_SKIP`) without breaking existing 8-cron cohort dedup, liveness, or parity tests.

**Cut List (mechanisms cut before design):**

- **Per-topic prompt exclusion list + `/pulls/{n}/files` diff parser + post-eval guard** → Property 1 → cut because CTO ruling `T1` established that all runs share `knowledge-base/marketing/seo-refresh-queue.md`, `content-writer/SKILL.md:71` has non-deterministic slug generation, and a handler-side run-level single-in-flight-PR gate satisfies Property 1 with zero prompt-injection surface and zero wasted Claude spend.
- **Refreshing/force-pushing onto the existing open PR branch** → Property 1 → cut because CTO ruling `T1` established it violates ADR-054's single-commit-per-run `safeCommitAndPr` model and burns full Claude + CI spend on every Tue/Thu fire.
- **Widening `CRON_BASH_ALLOWLISTS["cron-content-generator"]` to allow `gh pr list`** → Property 1 → cut because handler-side `createProbeOctokit()` (`apps/web-platform/server/github/probe-octokit.ts:122`) + `fetchAllPages` (`apps/web-platform/server/inngest/functions/_cron-shared.ts:1963-1987`) already provide deterministic open-PR listing without widening agent containment or minting write tokens.

### Value-Proposition Measurement (Phase 0.6c)

- Measured per-run Claude spawn cost from `apps/web-platform/server/inngest/cron-budgets.ts:30`: median `$4.62` (budget cap `$14`). Command: `grep -n 'cron-content-generator' apps/web-platform/server/inngest/cron-budgets.ts`.
- Observed incident (#13981): 5 duplicate PRs (`#12962`, `#13042`, `#13073`, `#13261`, `#13448` plus retained `#13725`) between 2026-11-19 and 2026-12-08 ≈ `~$23` wasted Anthropic spend and 5 wasted full CI + merge-queue runs. Short-circuiting before `mint-installation-token` / `spawnClaudeEval` eliminates 100% of duplicate spawn spend and merge-queue slots.

### Functional Overlap Check (Phase 1.5b)

This is a surgical bug fix inside Soleur's internal Next.js/Inngest cron handler (`apps/web-platform/server/inngest/functions/cron-content-generator.ts`). No external community skill or agent overlaps with or replaces internal Inngest handler deduplication.

### CTO Technical Rulings (Batched Spawn, 2026-12-11)

All four design forks were ruled by `soleur:engineering:cto` and persisted in `knowledge-base/project/specs/feat-one-shot-13981-content-generator-dedupe/decision-challenges.md`:

- **T1 (Architecture):** Ruled by CTO agent, 2026-12-11: Option A — handler-side run-level single-in-flight-PR gate that skips minting a write token and spawning Claude whenever any trusted open `ci/content-generator-*` PR targeting `main` exists - every run edits shared `knowledge-base/marketing/seo-refresh-queue.md`, spawned Claude lacks `gh pr list`, `content-writer/SKILL.md:71` has no deterministic slugifier, ADR-054 `mergeMode: "auto"` auto-merges healthy PRs, and four independent detectors alert on stuck PRs. Dissent: If `cron-content-generator` is ever switched from `mergeMode: "auto"` to long-lived draft editorial review (`mergeMode: "none"`), a single-in-flight-PR gate will serialize the editorial queue and should be revisited alongside deterministic topic-ID frontmatter/queue tracking.
- **T2 (Failure polarity):** Ruled by CTO agent, 2026-12-11: Option 1 — fail-CLOSED by throwing inside `step.run("check-open-content-prs", ...)` wrapped in a handler-level `try/catch` so Inngest `retries: 1` retries transient read errors once and, on final-attempt failure, mirrors via `reportSilentFallback` (`op: "open-pr-dedup-read-failed"`), posts a RED Sentry heartbeat (`ok: false`), and returns `{ ok: false }` without spawning Claude.
- **T3 (Trust boundary):** Ruled by CTO agent, 2026-12-11: Option 1 — match open PRs whose head repo is case-insensitively `${REPO_OWNER}/${REPO_NAME}` (rejecting forks and null/deleted `head.repo`), whose `head.ref` starts with the single-sourced `deriveBranchPrefix("cron-content-generator")` (`ci/content-generator-`) exported from `_cron-safe-commit.ts`, AND whose `base.ref === "main"`.
- **T4 (Observability, heartbeat, transport, placement):** Ruled by CTO agent, 2026-12-11: Option 1 — place `step.run("check-open-content-prs", ...)` AFTER `dedup-digest-check`/`dedup-digest-committed-check` and BEFORE `mint-installation-token`, using `createProbeOctokit()` with `fetchAllPages`. On hit: emit WARN-level `SOLEUR_CRON_OPEN_PR_SKIP` via `emitCronOpenPrSkip` (`{ cron, date, open_pr_count, oldest_pr }`), create NO new audit issue, post GREEN Sentry heartbeat (`ok: true`), and return `{ ok: true }`. *(Refined by SpecFlow F1 below: emit `emitCronOpenPrSkip` and `reportSilentFallback` inside `step.run("sentry-heartbeat", ...)` immediately before `postSentryHeartbeat(...)` so Inngest async replay never double-emits.)*

### SpecFlow & Deepen-Review Findings Folded Into Design

1. **F1 (P1 — Replay double-emission):** Under Inngest async replay (`checkpointing: false`, modeled by `apps/web-platform/test/helpers/inngest-step-harness.ts`), placing `emitCronOpenPrSkip(...)` or `reportSilentFallback(...)` *outside and before* `await step.run("sentry-heartbeat", ...)` fires them **twice** (once on the invocation that executes `sentry-heartbeat`, and a second time on the replay that returns). **Fix:** Emit `emitCronOpenPrSkip(...)` (on skip) and `reportSilentFallback(null, ...)` (on read failure) **inside** `step.run("sentry-heartbeat", ...)` immediately *before* `await postSentryHeartbeat(...)`. Since `postSentryHeartbeat` is fail-open (verified at `_cron-shared.ts:385-511`), the step settles on its first execution, fires telemetry strictly once, records it before the check-in POST, and never double-emits on replay.
2. **F2 (P1 — String-iterable fail-open in `fetchAllPages` + strict TypeScript narrowing):** `fetchAllPages` (`_cron-shared.ts:1972-1975`) spreads `out.push(...data)`. In JS, a degraded 200 HTML string (`"<html>502</html>"`) is iterable and would spread into single characters instead of throwing, silently failing OPEN. **Fix:** Call `fetchAllPages<unknown>(...)`, validate `if (!Array.isArray(raw))` **inside** `fetchPage`, assign `const items: unknown[] = raw`, and validate every PR object with a small `isRecord(v: unknown): v is Record<string, unknown>` type guard (zero `any`, zero `as` casts): require non-null record, `typeof head.ref === "string"`, `typeof base.ref === "string"`, `Number.isInteger(pr.number) && pr.number > 0`, allow `head.repo == null` for deleted forks without throwing, and ignore `state !== "open"` if `typeof pr.state === "string"`.
3. **F3 & F-SEC-1 (P1/P2 — Token redaction, control-char stripping & HTTP status preservation across `StepError`):** `reportSilentFallback` only scrubs email addresses (`apps/web-platform/server/pii-redact.ts:35-50`), not `ghs_` tokens/JWTs, and Inngest `StepError` drops `.status` at the step boundary (`apps/web-platform/test/helpers/inngest-step-harness.ts:79-81`). **Fix:** Place `const client = octokit ?? (await createProbeOctokit());` **inside** `findOpenContentGeneratorPrs`'s scrubbing `try/catch`; handle non-`Error` throws (`err instanceof Error ? err.message : String(err)`); scrub via `redactGithubSourcedText(...)` (`apps/web-platform/lib/safety/redaction-allowlist.ts:172`) AND strip `[\x00-\x1f\x7f\u2028\u2029]` (escape-only per `cq-regex-unicode-separators-escape-only`); append `(status ${status})` *after* redaction when `typeof status === "number" && Number.isFinite(status)`; throw a fresh `new Error(msg)` with only `clean.name` set (no `.cause`/`.request`/`.response`).
4. **F-OBS-1 & F-OBS-2 (P1/P2 — Accurate Sentry alerting + `#8629` tag-dedup prevention + exact Better Stack env vars):**
   - `scheduled_content_generator` was destroyed by the `#6590` PR-B prune (`apps/web-platform/infra/sentry/cron-monitors.tf:46-52`, `apps/web-platform/test/server/inngest/pruned-monitor-slugs.ts:49`); `postSentryHeartbeat` remains in code for cohort parity (`sentry-monitor-iac-parity.test.ts:290`) and writes `/var/lib/inngest/cron-fires/scheduled-content-generator.json` on `ok: true`, but `## Observability` now states this honestly instead of claiming a live Sentry cron monitor alert.
   - Passing an `Error` instance to `reportSilentFallback` triggers `#8629` (`observability.ts:251` logs `logger.error({ err })` → `logger.ts:74-77` captures without `op` tag → Sentry deduplicates the tagged capture). Passing `reportSilentFallback(null, { feature: "cron-content-generator", op: "open-pr-dedup-read-failed", message: "Failed to list open content-generator PRs (failing closed without spawning)", extra: { fn: "cron-content-generator", errorName, errorMessage } })` guarantees the Sentry event carries both `feature` and `op` tags cleanly.
   - `scripts/betterstack-query.sh:22,91-93` requires `BETTERSTACK_QUERY_HOST`, `BETTERSTACK_QUERY_USERNAME`, and `BETTERSTACK_QUERY_PASSWORD` (Doppler `soleur/prd_terraform`).
5. **F4 (P2 — Pagination drift, numeric `oldestPr`, and test isolation):** Pass `sort: "created"`, `direction: "asc"`, and `base: "main"` on `GET /repos/{owner}/{repo}/pulls`; deduplicate matched PR numbers via `new Set<number>()`; compute `oldestPr` numerically (`Math.min(...unique)`); use one shared `AbortSignal.timeout(30_000)` across pagination (bounded step wall-clock; note: `findOpenCreatePr` and `scanOpenPrSkillPaths` use 20s per-request over 3 pages, while 30s total keeps step duration strictly bounded for `cron-content-generator`'s low open-PR count); keep `draft: true` PRs blocking; put behavioral + `runLikeInngest` tests in a dedicated `cron-content-generator-open-pr-dedup.test.ts` (using `vi.useFakeTimers({ toFake: ["Date"] })` so `AbortSignal.timeout` is never broken by fake timers).

### Precedent-Diff Table (Deepen-Plan §4.4)

| Dimension | Planned `findOpenContentGeneratorPrs` (`cron-content-generator.ts`) | `listOpenPrHeads` (`cron-content-vendor-drift.ts:970-988`) | `findOpenCreatePr` (`compound-promote-create-arm.ts:238-280`) | `scanOpenPrSkillPaths` (`cron-compound-promote.ts:1509-1570`) |
|---|---|---|---|---|
| **Octokit / Token** | `createProbeOctokit()` (read-only App installation token, injectable; runs before write token mint) | Minted `installationToken` | Minted `installationToken` | Minted `installationToken` |
| **Route & Params** | `"GET /repos/{owner}/{repo}/pulls"` with `state: "open"`, `base: "main"`, `sort: "created"`, `direction: "asc"`, `per_page: 100`, API version header | `state: "open"`, `per_page: 100` | `state: "open"`, `per_page: 100` | `state: "open"`, `per_page: 100` + `/files` |
| **Same-repo / Fork guard** | Case-insensitive `head.repo.full_name`, `head.repo == null` safely ignored, `base.ref === "main"` | Case-sensitive `head.repo?.full_name`, no `base` check | Case-insensitive `headIsThisRepo` | Intentionally none (skips `dependabot[bot]`) |
| **Timeout** | Shared `AbortSignal.timeout(30_000)` across pagination | None | Per-page `AbortSignal.timeout(20_000)` | Per-request `AbortSignal.timeout(20_000)` + 120s deadline |
| **Cap & Truncation** | `fetchAllPages` (20 pages, throws on full page → fail-closed) | `fetchAllPages` (20 pages → fail-closed) | 3 pages → `{ kind: "unverifiable" }` | 3 PR pages / 150 file reqs → `unverifiable` |
| **Payload Validation** | `Array.isArray(raw)` inside `fetchPage` + `isRecord` per-PR validation + `Set<number>` dedup | None | `Array.isArray(data)` + null-safe checks | `Array.isArray` + `Number.isInteger(pr.number)` |
| **Error Scrubbing** | Wraps `createProbeOctokit()` + fetch; `redactGithubSourcedText` + control-char strip + `(status N)` + fresh `Error` (no `.cause`) | None (outer catch) | Closed `causeToken` enum | Fixed throw strings on payload errors |

### Key Institutional Learnings Applied

- `2026-06-11-pipeline-consolidation-behavior-preserving-migration-traps.md`: Single-source the `ci/content-generator-` branch prefix via `deriveBranchPrefix` in `_cron-safe-commit.ts` so producer and dedup consumer cannot drift.
- `security-issues/git-trace-and-fork-pr-leak-bot-automation-20260919.md` & `2026-10-26-a-create-arm-for-model-authored-public-files-needs-prompt-check-parity-and-a-refreshed-base.md`: Enforce case-insensitive same-repo `head.repo.full_name` check (treating null/deleted `head.repo` as non-matching) so fork PRs cannot spoof suppression.
- `bug-fixes/2026-06-30-cron-digest-double-file-stale-search-index-and-opposite-dedup-predicates.md`: Use primary REST LIST (`GET /repos/{owner}/{repo}/pulls`), never GitHub Search API (index lag).
- `2026-07-05-content-starvation-absence-of-work-is-not-an-error.md` & `2026-03-24-gh-api-paginate-concatenated-arrays.md`: Paginate to completion via `fetchAllPages` and test >1 page explicitly.
- `test-failures/2026-09-19-my-fix-for-the-unpinned-wire-injected-the-seam-under-test.md`: Route `SOLEUR_CRON_OPEN_PR_SKIP` through `cron-liveness-marker.ts`'s dedicated pino instance (single-argument signature, WARN level, fail-open, zero PII/free-text/credentials per ADR-029). Never emit `SOLEUR_*` via Inngest `ctx.logger`.
- `integration-issues/2026-09-24-a-thrown-error-loses-its-status-at-the-inngest-step-boundary-so-return-the-verdict.md`: Fold HTTP status into the scrubbed error message inside the step before Inngest serializes it into `StepError`.

## Proposed Solution

### 1. Single-source branch prefix (`apps/web-platform/server/inngest/functions/_cron-safe-commit.ts`)

Extract and export `deriveBranchPrefix(cronName: string): string` alongside `deriveBranchName` (`_cron-safe-commit.ts:294-300`):

```typescript
/** `ci/<cronName minus cron->-` — single-sourced prefix for both branch creation and open-PR dedup. */
export function deriveBranchPrefix(cronName: string): string {
  const prefix = cronName.replace(/^cron-/, "");
  return `ci/${prefix}-`;
}

/** `ci/<cronName minus cron->-<YYYY-MM-DD-HHMMSS>` — refname-safe (no `:`/`.`). */
export function deriveBranchName(cronName: string, runStartedAt: string): string {
  // "2026-06-10T11:00:03.123Z" → "2026-06-10-110003"
  const ts = runStartedAt.slice(0, 19).replace("T", "-").replace(/:/g, "");
  return `${deriveBranchPrefix(cronName)}${ts}`;
}
```

### 2. Dedicated WARN-level observability marker (`apps/web-platform/server/cron-liveness-marker.ts`)

Add Marker 9 (`SOLEUR_CRON_OPEN_PR_SKIP`) following ADR-126 / ADR-108 / ADR-029 (no PII, no free-text PR titles or error messages, single-argument emitter, `log.warn`, fail-open `try/catch`, zero new imports into `cron-liveness-marker.ts` per `watchdog-dispatch-clock.test.ts:945-969`):

```typescript
export interface CronOpenPrSkipMarker {
  cron: string;
  /** Date anchor (`YYYY-MM-DD`) of the skipped run (`runStartedAt.slice(0, 10)`). */
  date: string;
  /** Number of trusted open PRs matching this cron's branch prefix on `main`. */
  open_pr_count: number;
  /** Lowest (oldest) matching open PR number. */
  oldest_pr: number;
}

/** Emit one `SOLEUR_CRON_OPEN_PR_SKIP` WARN marker. NEVER throws. */
export function emitCronOpenPrSkip(m: CronOpenPrSkipMarker): void {
  try {
    log.warn({ SOLEUR_CRON_OPEN_PR_SKIP: true, ...m }, "cron open pr skip");
  } catch {
    // fail-open: a marker-emit failure must never propagate into the cron.
  }
}
```

### 3. Open-PR discovery helper & handler gate (`apps/web-platform/server/inngest/functions/cron-content-generator.ts`)

Add the 6 required imports to `cron-content-generator.ts`:

- `REPO_OWNER`, `fetchAllPages` from `"./_cron-shared"`
- `deriveBranchPrefix` from `"./_cron-safe-commit"`
- `emitCronOpenPrSkip` from `"@/server/cron-liveness-marker"`
- `createProbeOctokit` from `"@/server/github/probe-octokit"`
- `redactGithubSourcedText` from `"@/lib/safety/redaction-allowlist"`

Export the discriminated union and single-optional-parameter testable helper:

```typescript
export type OpenContentPrCheckResult =
  | { readonly count: 0; readonly oldestPr: null }
  | { readonly count: number; readonly oldestPr: number };

export interface OpenPrListOctokit {
  request(
    route: "GET /repos/{owner}/{repo}/pulls",
    params: {
      owner: string;
      repo: string;
      state: "open";
      base: "main";
      sort: "created";
      direction: "asc";
      per_page: number;
      page: number;
      headers: { "X-GitHub-Api-Version": string };
      request: { signal: AbortSignal };
    },
  ): Promise<{ data: unknown }>;
}
```

`findOpenContentGeneratorPrs(octokit?: OpenPrListOctokit): Promise<OpenContentPrCheckResult>` behavior:

- Wraps `const client = octokit ?? (await createProbeOctokit());` AND all pagination + validation inside a single `try/catch`.
- Allocates one shared `const signal = AbortSignal.timeout(30_000);` across the pagination walk.
- Calls `fetchAllPages<unknown>` (`_cron-shared.ts:1963-1987`) over `"GET /repos/{owner}/{repo}/pulls"` (double-quoted string literal, required by `apps/web-platform/test/github-url.test.ts:320-344`) with `owner: REPO_OWNER`, `repo: REPO_NAME`, `state: "open"`, `base: "main"`, `sort: "created"`, `direction: "asc"`, `per_page: 100`, `page`, `headers: { "X-GitHub-Api-Version": "2022-11-28" }`, `request: { signal }`.
- Inside `fetchPage`: validates `const raw: unknown = res?.data; if (!Array.isArray(raw)) throw new Error("open-pr dedup: pulls payload was not an array"); const items: unknown[] = raw; return { data: items };` (blocks JS string-iterable fail-open).
- Uses a small `isRecord(v: unknown): v is Record<string, unknown>` guard (zero `any`, zero `as` casts) to validate every PR element:
  - Throws if `!isRecord(pr)` or `!isRecord(pr.head)` or `!isRecord(pr.base)` or `typeof pr.head.ref !== "string"` or `typeof pr.base.ref !== "string"` or `typeof pr.number !== "number" || !Number.isInteger(pr.number) || pr.number <= 0`.
  - Allows `pr.head.repo === null || pr.head.repo === undefined` (deleted fork repo → excluded cleanly without throwing).
  - Belt-and-suspenders: if `typeof pr.state === "string" && pr.state !== "open"`, excludes `pr`.
- Matches PRs where ALL three hold:
  1. `isRecord(pr.head.repo) && typeof pr.head.repo.full_name === "string" && pr.head.repo.full_name.toLowerCase() === \`${REPO_OWNER}/${REPO_NAME}\`.toLowerCase()`
  2. `pr.head.ref.startsWith(deriveBranchPrefix("cron-content-generator"))`
  3. `pr.base.ref === "main"`
- Deduplicates matched numbers via `new Set<number>()`; returns `{ count: 0, oldestPr: null }` when empty or `{ count: unique.size, oldestPr: Math.min(...unique) }` when non-empty.
- In `catch (err)`: narrows `err` with `err instanceof Error` and `isRecord(err)` (no `as` casts); scrubs raw message with `redactGithubSourcedText(...)` and strips `[\x00-\x1f\x7f\u2028\u2029]` (escape-only regex per `cq-regex-unicode-separators-escape-only`); appends `(status ${status})` *after* redaction when `typeof status === "number" && Number.isFinite(status)`; throws a fresh `new Error(scrubbed)` with only `clean.name = err instanceof Error ? err.name : "Error"` copied (no `.cause`/`.request`/`.response`).

In `cronContentGeneratorHandler`, immediately **after** the existing `if (digestAlreadyExists && artifactCommitted)` early-return block (`cron-content-generator.ts:294-304`) and **before** `mint-installation-token` (`cron-content-generator.ts:307`):

```typescript
  // #13981 — single-in-flight-PR gate (CTO T1–T4). Runs AFTER dedup-digest-check
  // (preserving cron-cohort-dedup AC2 ordering) and BEFORE mint-installation-token.
  // Skips emit SOLEUR_CRON_OPEN_PR_SKIP (ADR-126 enumerable GREEN); stuck PRs are
  // escalated independently by cron-bot-pr-reaper (2h/6h/24h), stale_bot_pr (48h),
  // cron-cloud-task-heartbeat (9d issue silence), and scripts/cron-artifact-age.sh (13d).
  let openPrs: OpenContentPrCheckResult;
  try {
    openPrs = await step.run("check-open-content-prs", async () =>
      findOpenContentGeneratorPrs(),
    );
  } catch (err) {
    const errorName = err instanceof Error ? err.name : "Error";
    const errorMessage = err instanceof Error ? err.message : String(err);
    await step.run("sentry-heartbeat", async () => {
      // #8629: pass null so pino-mirror does not capture first and strip feature/op tags.
      reportSilentFallback(null, {
        feature: "cron-content-generator",
        op: "open-pr-dedup-read-failed",
        message: "Failed to list open content-generator PRs (failing closed without spawning)",
        extra: { fn: "cron-content-generator", errorName, errorMessage },
      });
      await postSentryHeartbeat({
        ok: false,
        sentryMonitorSlug: SENTRY_MONITOR_SLUG,
        cronName: "cron-content-generator",
        logger,
      });
    });
    return { ok: false };
  }
  const { count: openPrCount, oldestPr } = openPrs;
  if (oldestPr !== null) {
    await step.run("sentry-heartbeat", async () => {
      emitCronOpenPrSkip({
        cron: "cron-content-generator",
        date: runStartedAt.slice(0, 10),
        open_pr_count: openPrCount,
        oldest_pr: oldestPr,
      });
      await postSentryHeartbeat({
        ok: true,
        sentryMonitorSlug: SENTRY_MONITOR_SLUG,
        cronName: "cron-content-generator",
        logger,
      });
    });
    return { ok: true };
  }
```

### 4. Test updates, baseline ratchet & new test coverage

- Update `apps/web-platform/test/server/cron-liveness-marker.test.ts` `MARKERS` table with `SOLEUR_CRON_OPEN_PR_SKIP`.
- Update `apps/web-platform/test/server/inngest/cron-cohort-dedup.test.ts`:
  - Add `if (route === "GET /repos/{owner}/{repo}/pulls") return { data: [] };` to `fakeRequest`.
  - Convert `vi.mock("@/server/inngest/functions/_cron-safe-commit", ...)` to `importOriginal` partial mock so `deriveBranchPrefix` stays real.
- Add `deriveBranchPrefix` unit tests to `apps/web-platform/test/server/inngest/cron-safe-commit.test.ts`.
- Create `apps/web-platform/test/server/inngest/cron-content-generator-open-pr-dedup.test.ts` (using `vi.useFakeTimers({ toFake: ["Date"] })`) covering all pure helper cases, mutation-matrix rows, and `runLikeInngest({ maxAttempts: 2 })` replay/retry/fail-closed behavioral scenarios.
- Update `plugins/soleur/test/preflight-discoverability-test.test.ts`: bump `BASELINE_DECLARED_PROBES` from `113` to `114` with the required `PLACEMENT / TRUTH / NO SUBSTITUTE` rationale comment for `2026-12-11-fix-content-generator-open-pr-dedupe-plan.md` (mirroring `112 -> 113` at `:3218-3225`).

## Files to Edit

- `apps/web-platform/server/inngest/functions/_cron-safe-commit.ts` — export `deriveBranchPrefix(cronName)` and compose it in `deriveBranchName`.
- `apps/web-platform/server/cron-liveness-marker.ts` — add `CronOpenPrSkipMarker` and `emitCronOpenPrSkip` (`SOLEUR_CRON_OPEN_PR_SKIP`).
- `apps/web-platform/server/inngest/functions/cron-content-generator.ts` — add `OpenContentPrCheckResult`, `OpenPrListOctokit`, `findOpenContentGeneratorPrs`, and `check-open-content-prs` gate between `dedup-digest-committed-check` and `mint-installation-token`.
- `apps/web-platform/test/server/cron-liveness-marker.test.ts` — register `SOLEUR_CRON_OPEN_PR_SKIP` in `MARKERS`.
- `apps/web-platform/test/server/inngest/cron-cohort-dedup.test.ts` — handle `GET /repos/{owner}/{repo}/pulls` in `fakeRequest` and partial-mock `_cron-safe-commit` with `importOriginal`.
- `apps/web-platform/test/server/inngest/cron-safe-commit.test.ts` — add `deriveBranchPrefix` unit tests.
- `plugins/soleur/test/preflight-discoverability-test.test.ts` — bump `BASELINE_DECLARED_PROBES` (`113 -> 114`) with the `PLACEMENT / TRUTH / NO SUBSTITUTE` comment for this plan's Better Stack ClickHouse `credentials_required` declaration.

## Files to Create

- `apps/web-platform/test/server/inngest/cron-content-generator-open-pr-dedup.test.ts` — dedicated unit + `runLikeInngest` behavioral + guard-mutation test suite for #13981.

## Open Code-Review Overlap

None. Checked via `gh issue list --label code-review --state open --json number,title,body --limit 200` filtered with standalone `jq --arg path` across all planned edit paths (0 matches).

## Technical Considerations

- **Framework & stack context (`soleur:nextjs-react`, `soleur:typescript-node`):** `apps/web-platform/package.json` pins `next: ~16.4.6`, `react: ^19.1.0`, `inngest: ^4.26.0`, `@octokit/app: ^16.1.2`. This change touches server-only Inngest worker modules under `apps/web-platform/server/` — no App Router/Pages Router route files, no `"use client"` components, no `"use server"` actions, and no database migrations. Verification runs `cd apps/web-platform && npm run typecheck && npx vitest run` on all affected + parity suites, plus `bun test plugins/soleur/test/preflight-discoverability-test.test.ts`.
- **ADR-054 & ADR-126 compliance:** `safeCommitAndPr` remains the sole write path; `PRODUCER_CLASS = "B"`, `COMMIT_MESSAGE`, `heartbeatOk && !spawnResult.abortedByTimeout`, `retryEligible: false`, `DEFAULT_CRON_TOKEN_PERMISSIONS`, and `artifactCommittedSince` remain untouched and parity-green. Every new GREEN-with-no-artifact exit emits a dedicated WARN-level `SOLEUR_*` marker (`SOLEUR_CRON_OPEN_PR_SKIP`), reconciling ADR-126 Amendment Accepted Negative #5 (`ADR-126:263-271`) via four independent stuck-PR detectors.
- **Parity-suite constraints verified on disk:**
  - `cron-safe-commit-parity.test.ts`: no blanket `git add` literals or `"git add "` trailing-space strings anywhere in `cron-content-generator.ts` (including comments); `if (heartbeatOk && !spawnResult.abortedByTimeout)` gate untouched.
  - `cron-producer-output-wiring.test.ts`: no `DeployInProgressError` identifier in non-comment code; `resolveOutputAwareOk`, `ensureScheduledAuditIssue`, `loadPlugin: true`, `deferDeployOnFinalAttempt` untouched.
  - `cron-cohort-title-date-pin.test.ts`: `{{RUN_DATE}}` and `injectRunDate(` untouched.
  - `cron-spawn-git-config-pin.test.ts:622-634`: avoid bare string literals `"git"`, `"gh"`, `"bash"`, `"sh"`, or `"env"` outside comments in `server/inngest/**/*.ts`.
  - `watchdog-dispatch-clock.test.ts:945-969`: zero new imports added to `server/cron-liveness-marker.ts`.
  - `github-url.test.ts:320-344`: `octokit.request("GET /repos/{owner}/{repo}/pulls", ...)` uses a double-quoted string-literal route; zero raw `fetch(` added.
- **Security (fork-PR DoS & credential redaction):** Case-insensitive same-repo check (``pr.head.repo.full_name.toLowerCase() === `${REPO_OWNER}/${REPO_NAME}`.toLowerCase()``, rejecting null/deleted `head.repo`) blocks public-repo fork-PR suppression. Error messages thrown out of `findOpenContentGeneratorPrs` (including `createProbeOctokit()` failures) are scrubbed through `redactGithubSourcedText` + control-char stripping and rethrown as a fresh `Error` without `.cause`/`.request`/`.response` before crossing the Inngest `step.run` boundary into `StepError` / Sentry.
- **NFR register impact:** Reduces unnecessary external LLM API spend and CI/merge-queue contention; adds at most 1–N cheap read-only GitHub REST calls (`GET /pulls`, 30s total timeout) per Tue/Thu run.

## Alternative Approaches Considered

| Alternative | Why Rejected |
|---|---|
| Per-topic extraction from open PR `/files` + prompt-injected exclusion list + post-eval guard | Ruled out by CTO (`T1`): introduces a prompt-injection sink from PR metadata/diffs, relies on brittle heuristic matching against a non-deterministic slug generator (`content-writer/SKILL.md:71`, proven by PR `#13042` vs `#13725`), still wastes ~$4.62 when the post-eval guard trips, and causes merge conflicts on shared `seo-refresh-queue.md`. |
| Refresh/push commits onto the existing open `ci/content-generator-*` PR branch | Ruled out by CTO (`T1`): breaks ADR-054's single-commit-per-run `safeCommitAndPr` model, wastes ~$4.62 + full CI/merge-queue run on every Tue/Thu fire, and conflicts with CI auto-commits (`seo-bulk-redirects.tf`). |
| Fail-OPEN on GitHub pulls API error or `fetchAllPages` cap exhaustion | Ruled out by CTO (`T2`): contradicts `_cron-shared.ts:1981-1984` and the fail-closed open-PR dedup convention in `cron-content-vendor-drift` and `cron-compound-promote`; risks duplicate PRs and wasted spend during GitHub API degradation. |
| Post RED Sentry heartbeat on open-PR skip | Ruled out by CTO (`T4`): conflates a working dedup guard with a cron crash and marks `routine_runs` as `failed` whenever a PR is legitimately awaiting CI or opened via manual trigger. |
| Reuse `emitCronDedupSkip` with an extra field | Ruled out by CTO (`T4`): breaks strict `toEqual({ cron, date, digest_committed })` assertions across all 8 cohort crons in `cron-cohort-dedup.test.ts` and conflates same-day committed dedup with cross-day open-PR suppression. |

## User-Brand Impact

- **If this lands broken, the user experiences:** Either near-duplicate blog articles published on `soleur.ai/blog/` accompanied by duplicate multi-channel social posts (Discord, X, Bluesky, LinkedIn) and delayed CI merge queues (if the gate fails open), or a stalled marketing blog publishing cadence until existing watchdogs alert (if the gate falsely suppresses runs).
- **If this leaks, the user's [data / workflow / money] is exposed via:** No user data, tenant workflow, or user money is handled by `cron-content-generator` (it operates strictly on public marketing content and repository PR metadata); an unredacted error message crossing the Inngest step boundary could theoretically expose an installation token in Sentry/Inngest logs, which this plan closes via `redactGithubSourcedText` + control-char stripping + fresh `Error` without `.cause` before rethrow.
- **Brand-survival threshold:** `aggregate pattern`
- **Threshold decision (challengeable):** A single duplicate or delayed blog PR does not cause user data loss, breach, or financial harm, whereas repeated duplicate public blog posts or prolonged content silence degrades Soleur's public brand credibility and SEO authority in aggregate over time.

## Observability

```yaml
liveness_signal:
  what: "Better Stack WARN marker `SOLEUR_CRON_OPEN_PR_SKIP` on open-PR skips + Inngest `routine_runs` status (`RunLogMiddleware`) + local `/var/lib/inngest/cron-fires/scheduled-content-generator.json` written by `postSentryHeartbeat` on `ok: true` (note: Sentry cron monitor `scheduled_content_generator` was pruned in #6590 PR-B and void-posts by design per `apps/web-platform/infra/sentry/cron-monitors.tf:46-52`) + independent git-history detector `scripts/cron-artifact-age.sh` (Class B, 13-day `main` commit threshold)"
  cadence: "Twice weekly (0 10 * * 2,4 UTC) plus manual trigger `cron/content-generator.manual-trigger`; independent watchdogs run every 2h (`cron-bot-pr-reaper`) and daily (`cron-cloud-task-heartbeat`)"
  alert_target: "Sentry `web-platform` unrouted issue stream (`feature=cron-content-generator`, `op=open-pr-dedup-read-failed`) + live paged backstops: `sentry_alert.stale_bot_pr` (`apps/web-platform/infra/sentry/issue-alerts.tf:1938-1967`, 48h), `[ci/bot-pr-reaper]` (2h/6h/24h), `[cloud-task-silence]` (9d), and `scripts/cron-artifact-age.sh` (13d STALE)"
  configured_in: "apps/web-platform/server/inngest/functions/cron-content-generator.ts (SENTRY_MONITOR_SLUG, check-open-content-prs, sentry-heartbeat); apps/web-platform/server/cron-liveness-marker.ts (emitCronOpenPrSkip); apps/web-platform/infra/sentry/issue-alerts.tf:1938-1967 (stale_bot_pr); scripts/cron-artifact-age.sh:97"

error_reporting:
  destination: "Sentry web-platform via SENTRY_DSN (`reportSilentFallback(null, { feature: cron-content-generator, op: open-pr-dedup-read-failed, ... })` — `null` rawErr prevents #8629 pino-mirror tag deduplication)"
  fail_loud: "On final-attempt read error / malformed payload / 20-page cap exhaustion in `check-open-content-prs`, handler emits `reportSilentFallback(null, ...)` with scrubbed `errorName` + `errorMessage` (carrying HTTP status) strictly once inside `step.run('sentry-heartbeat')`, calls `postSentryHeartbeat({ ok: false, ... })`, and returns `{ ok: false }` (recorded as `status=failed` by Inngest `RunLogMiddleware` at `apps/web-platform/server/inngest/middleware/run-log.ts:159,191`)"

failure_modes:
  - mode: "Open `ci/content-generator-*` PR causes run to skip spawning Claude"
    detection: "In-surface cron-worker WARN marker `SOLEUR_CRON_OPEN_PR_SKIP` (`{ cron, date, open_pr_count, oldest_pr }`) emitted strictly once via `cron-liveness-marker.ts` dedicated pino instance and shipped by Layer 3 (`vector` journald shipper → Better Stack); discriminates single vs multiple open PRs and identifies `oldest_pr` in one event"
    alert_route: "Non-paging on initial skip; if open PR stalls, escalated by `cron-bot-pr-reaper` (2h sweep / 6h–24h `[ci/bot-pr-reaper]` issue), `cron-cloud-task-heartbeat` (48h `stale-bot-pr` routed via Layer 2 `pino` + `sentry_alert.stale_bot_pr` at `issue-alerts.tf:1938-1967`, plus 9d `[cloud-task-silence]` issue), and `scripts/cron-artifact-age.sh:97` (13d `main` commit STALE)"
  - mode: "GitHub pulls API error (403/5xx/timeout), degraded non-array 200 payload, malformed PR object, or `fetchAllPages` 20-page cap exhaustion"
    detection: "In-surface cron-worker `reportSilentFallback(null, ...)` (`feature: cron-content-generator`, `op: open-pr-dedup-read-failed`, `extra: { fn, errorName, errorMessage }`) captured via Layer 1 (`sentry-correlation` middleware + `RunLogMiddleware` `status=failed`) and Layer 2 (`pino` error mirror), with scrubbed error message carrying HTTP status/cause"
    alert_route: "Sentry `web-platform` issue stream (`feature=cron-content-generator`, `op=open-pr-dedup-read-failed`, after 1 automatic Inngest step retry under `retries: 1`); sustained outages additionally trip 9d `[cloud-task-silence]` and 13d `cron-artifact-age.sh` STALE"
  - mode: "Unmatched fork PR attempts to spoof `ci/content-generator-*` branch name"
    detection: "Filtered out deterministically by same-repo `head.repo.full_name` check before skip branch; normal run proceeds and emits Layer 1 (`sentry-correlation`) + Layer 3 (`vector` → `SOLEUR_CRON_DIGEST_LIVENESS`)"
    alert_route: "No alert needed (spoof rejected); any unexpected downstream persistence fault surfaces via Layer 1 (`sentry-correlation`) and Layer 2 (`pino` via `reportSilentFallback`)"

logs:
  where: "Better Stack Telemetry (ClickHouse warehouse via Vector `app_container_warn_filter`, pino level >= 40, `component: cron-liveness`) and Sentry web-platform"
  retention: "Better Stack 30-day log retention; Sentry 90-day event retention"

discoverability_test:
  command: bash scripts/betterstack-query.sh --grep SOLEUR_CRON_OPEN_PR_SKIP --since 7d
  expected_output: "SOLEUR_CRON_OPEN_PR_SKIP"
  credentials_required: "Better Stack ClickHouse read credentials (BETTERSTACK_QUERY_HOST, BETTERSTACK_QUERY_USERNAME, BETTERSTACK_QUERY_PASSWORD via Doppler soleur/prd_terraform; verified at scripts/betterstack-query.sh:22,91-93) — querying live production WARN-level SOLEUR_CRON_OPEN_PR_SKIP markers requires authenticated ClickHouse access; no unauthenticated endpoint exposes Better Stack log streams."
```

## Guard Contract

### Guard 1 — Open-PR single-in-flight dedup gate

**Property.** `cronContentGeneratorHandler` never mints a write installation token or spawns `claude-eval` when at least one same-repo open PR targeting `main` carries a `head.ref` starting with `deriveBranchPrefix("cron-content-generator")`, OR when open-PR enumeration cannot be verified (API error, malformed payload, or pagination cap), while external fork PRs and non-`main` PRs never suppress a run.

**Assembly.** Every scheduled or manual execution of `cron-content-generator` enters the single handler `cronContentGeneratorHandler` (`apps/web-platform/server/inngest/functions/cron-content-generator.ts`, sole registration at `apps/web-platform/app/api/inngest/route.ts:151`), which is serialized by Inngest `concurrency: [{ scope: "fn", limit: 1 }]`. Both PR creation (`safeCommitAndPr` via `deriveBranchName`) and open-PR detection (`findOpenContentGeneratorPrs`) derive the branch prefix from the single chokepoint `deriveBranchPrefix` in `apps/web-platform/server/inngest/functions/_cron-safe-commit.ts`. Open-PR detection executes inside `step.run("check-open-content-prs")` strictly before `mint-installation-token` and `setup-workspace`, using `fetchAllPages` (`apps/web-platform/server/inngest/functions/_cron-shared.ts:1963-1987`) over `"GET /repos/{owner}/{repo}/pulls"`.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove or bypass the `check-open-content-prs` step call in `cronContentGeneratorHandler` (guard dispatch deleted) so an open `ci/content-generator-*` PR falls through to `spawnClaudeEval` | RED |
| 2 | Break pagination (read page 1 only) when page 1 holds 100 unrelated PRs and page 2 holds the matching `ci/content-generator-*` PR (second-page member after compliant first page) | RED |
| 3 | Drop the same-repo `head.repo.full_name` check so a fork PR (`attacker/soleur` with `head.ref: "ci/content-generator-2026-12-10-100000"`) suppresses `spawnClaudeEval` (non-canonical must-PASS input: fork PR must NOT suppress) | RED |
| 4 | Move `Array.isArray(raw)` check outside `fetchAllPages` so a degraded 200 HTML string (`"<html>502</html>"`) spreads into characters and silently returns `count: 0` instead of failing closed | RED |
| 5 | Move `emitCronOpenPrSkip` or `reportSilentFallback` outside/before `step.run("sentry-heartbeat")` so Inngest async replay (`runLikeInngest`) fires telemetry twice instead of once | RED |
| 6 | Replace numeric `Math.min(...unique)` with lexicographic `[...unique].sort()[0]` or drop `new Set<number>()` dedup on `[10000, 9999, 9999]` | RED |
| 7 | Flip the `check-open-content-prs` catch block to fail-OPEN (proceed to `mint-installation-token` / `spawnClaudeEval` on error) | RED |
| 8 | Drop the client-side `pr.base.ref === "main"` check or drop the trailing `-` from `deriveBranchPrefix` so `ci/content-generator` or a non-`main` PR matches | RED |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Expected: a run skips a topic that already has an open content-generator PR (or refreshes that PR instead of opening a new one)." | Proposed Solution §§1, 3 (`deriveBranchPrefix`, `findOpenContentGeneratorPrs`, `check-open-content-prs` gate in `cron-content-generator.ts`); AC1–AC4 | mapped |
| 2 | "Impact: duplicate blog posts on the public site if the PRs merge; merge-queue delay for every other PR meanwhile." | Proposed Solution §3 (single-in-flight-PR gate before `mint-installation-token` / `spawnClaudeEval`, fail-closed on read/truncation error); AC1, AC4, AC5 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/web-platform/server/inngest/functions/cron-content-generator.ts` (`findOpenContentGeneratorPrs` + `check-open-content-prs` gate) | Ask 1: "a run skips a topic that already has an open content-generator PR (or refreshes that PR instead of opening a new one)." | asked |
| `apps/web-platform/server/inngest/functions/_cron-safe-commit.ts` (`deriveBranchPrefix`) | — | inferred — justification: Single-sources the `ci/content-generator-` branch prefix between `deriveBranchName` and `findOpenContentGeneratorPrs` to prevent producer/dedup prefix drift (learning `2026-06-11-pipeline-consolidation-behavior-preserving-migration-traps.md`, CTO ruling `T3`). |
| `apps/web-platform/server/cron-liveness-marker.ts` (`emitCronOpenPrSkip` / `SOLEUR_CRON_OPEN_PR_SKIP`) | — | inferred — justification: Required by ADR-126 Decision #4 (`hr-observability-as-plan-quality-gate`) so every GREEN-with-no-artifact short-circuit emits an enumerable WARN-level Better Stack marker without breaking the 8-cron `SOLEUR_CRON_DEDUP_SKIP` schema (CTO ruling `T4`). |
| `apps/web-platform/test/server/cron-liveness-marker.test.ts` (`MARKERS` row) | — | inferred — justification: Enforcing export-cardinality guard (`cron-liveness-marker.test.ts:184-193`) fails CI if any new `emit*` export lacks a `MARKERS` entry. |
| `apps/web-platform/test/server/inngest/cron-cohort-dedup.test.ts` (`fakeRequest` `/pulls` route + `_cron-safe-commit` partial mock) | — | inferred — justification: Existing cohort suite throws on unknown octokit routes (`cron-cohort-dedup.test.ts:90`) and bare-mocks `_cron-safe-commit` without `deriveBranchPrefix` (`:114-116`); updating keeps all 8-cron cohort tests green. |
| `apps/web-platform/test/server/inngest/cron-safe-commit.test.ts` (`deriveBranchPrefix` tests) | — | inferred — justification: Unit coverage for the new exported `deriveBranchPrefix` helper (`cq-write-failing-tests-before`). |
| `apps/web-platform/test/server/inngest/cron-content-generator-open-pr-dedup.test.ts` | Ask 1: "a run skips a topic that already has an open content-generator PR" | asked |
| `plugins/soleur/test/preflight-discoverability-test.test.ts` (`BASELINE_DECLARED_PROBES` `113 -> 114`) | — | inferred — justification: Measured CI ratchet (`preflight-discoverability-test.test.ts:3225-3250` G1 fails `Expected: 113, Received: 114` because this plan legitimately declares `discoverability_test.credentials_required` for Better Stack ClickHouse). |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `plugins/soleur`
- Planned files: 8 | Estimated changed lines: ~395
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

### Functional Requirements

- [ ] **AC1 — Single-sourced branch prefix** (`apps/web-platform/server/inngest/functions/_cron-safe-commit.ts:deriveBranchPrefix,deriveBranchName`): `deriveBranchPrefix("cron-content-generator")` returns `"ci/content-generator-"` and `deriveBranchName` composes it byte-identically for every cron name.
- [ ] **AC2 — Open-PR skip before token mint / Claude spawn** (`apps/web-platform/server/inngest/functions/cron-content-generator.ts:cronContentGeneratorHandler` `check-open-content-prs` step): When >= 1 open PR targeting `base.ref === "main"` from same-repo `head.repo.full_name` (case-insensitive `${REPO_OWNER}/${REPO_NAME}`) carries a `head.ref` starting with `deriveBranchPrefix("cron-content-generator")` (including `draft: true` PRs), `cronContentGeneratorHandler` does NOT call `mintInstallationToken`, `setupEphemeralWorkspace`, `spawnClaudeEval`, or `safeCommitAndPr`; does NOT create a new `scheduled-content-generator` issue; emits `SOLEUR_CRON_OPEN_PR_SKIP` strictly once (inside `step.run("sentry-heartbeat")`) with `{ cron: "cron-content-generator", date: runStartedAt.slice(0, 10), open_pr_count, oldest_pr }`; calls `postSentryHeartbeat({ ok: true, ... })` strictly once; and returns `{ ok: true }`.
- [ ] **AC3 — Trust boundary & pagination completeness** (`apps/web-platform/server/inngest/functions/cron-content-generator.ts:findOpenContentGeneratorPrs`): Uses `createProbeOctokit()` (`@/server/github/probe-octokit`) + `fetchAllPages<unknown>` (`_cron-shared.ts:1963-1987`) on `"GET /repos/{owner}/{repo}/pulls"` with `state: "open"`, `base: "main"`, `sort: "created"`, `direction: "asc"`, `per_page: 100`, `X-GitHub-Api-Version: "2022-11-28"`, and a shared 30s `AbortSignal.timeout`. Ignores fork PRs (`other-org/soleur`), deleted-fork PRs (`head.repo === null`, without throwing), non-`main` base branches, closed PRs (belt-and-suspenders if `state` present), and non-matching prefixes (`ci/content-publisher-*`, `ci/content-generator` without trailing `-`). Deduplicates PR numbers across pages and computes `oldestPr` numerically (`Math.min`).
- [ ] **AC4 — Fail-closed on read error, malformed payload, or 20-page cap** (`apps/web-platform/server/inngest/functions/cron-content-generator.ts:findOpenContentGeneratorPrs,cronContentGeneratorHandler`): Non-array `res.data` (including iterable strings like `"<html>502</html>"`) validated INSIDE `fetchPage`, malformed PR objects (`null`, missing `head.ref`/`base.ref`, non-positive/non-integer `number`), 20-page cap exhaustion, `createProbeOctokit()` failure, HTTP 4xx/5xx, or timeout throw a fresh `Error` (no `.cause`/`.request`/`.response`) scrubbed with `redactGithubSourcedText` + `[\x00-\x1f\x7f\u2028\u2029]` stripping and preserving `(status N)` after redaction. Under Inngest `retries: 1`, a transient attempt-0 failure retries cleanly; on final-attempt exhaustion, the handler emits `reportSilentFallback(null, { feature: "cron-content-generator", op: "open-pr-dedup-read-failed", message: "Failed to list open content-generator PRs (failing closed without spawning)", extra: { fn: "cron-content-generator", errorName, errorMessage } })` strictly once inside `step.run("sentry-heartbeat")`, calls `postSentryHeartbeat({ ok: false, ... })`, and returns `{ ok: false }` without spawning Claude.
- [ ] **AC5 — ADR-126 / ADR-029 marker compliance** (`apps/web-platform/server/cron-liveness-marker.ts:emitCronOpenPrSkip`, `apps/web-platform/test/server/cron-liveness-marker.test.ts:MARKERS`): `emitCronOpenPrSkip` emits `{ SOLEUR_CRON_OPEN_PR_SKIP: true, cron, date, open_pr_count, oldest_pr }` at `log.warn` on the dedicated pino instance, is fail-open (never throws), adds zero new imports, carries zero PII/free-text/credential-shaped keys, and is registered in `MARKERS`.
- [ ] **AC6 — Step ordering, cohort parity & baseline ratchet preserved** (`apps/web-platform/server/inngest/functions/cron-content-generator.ts`, `apps/web-platform/test/server/inngest/cron-cohort-dedup.test.ts`, `plugins/soleur/test/preflight-discoverability-test.test.ts`): `check-open-content-prs` runs strictly AFTER `dedup-digest-check` / `dedup-digest-committed-check` and strictly BEFORE `mint-installation-token`, preserving `cron-cohort-dedup.test.ts` AC1–AC3 (including AC2's `mockRejectedValueOnce` on `GET /issues`), all 15 Class B liveness scenarios, all deploy-deferral scenarios, and `preflight-discoverability-test.test.ts` `G1` (`BASELINE_DECLARED_PROBES = 114`).

### Quality Gates

- [ ] `cd apps/web-platform && npm run typecheck` exits 0 with zero TypeScript errors.
- [ ] `cd apps/web-platform && npx vitest run test/server/inngest/cron-content-generator-open-pr-dedup.test.ts test/server/inngest/cron-content-generator.test.ts test/server/inngest/cron-cohort-dedup.test.ts test/server/inngest/cron-safe-commit.test.ts test/server/inngest/cron-safe-commit-parity.test.ts test/server/inngest/cron-producer-output-wiring.test.ts test/server/inngest/cron-cohort-title-date-pin.test.ts test/server/cron-liveness-marker.test.ts test/server/watchdog-dispatch-clock.test.ts test/github-url.test.ts` passes 100%.
- [ ] `bun test plugins/soleur/test/preflight-discoverability-test.test.ts` passes 100%.
- [ ] Shipping PR carries `semver:patch` label (touches `plugins/soleur/test/preflight-discoverability-test.test.ts`).

## Domain Review

**Domains relevant:** Engineering, Marketing

### Engineering

**Status:** reviewed (CTO Rule interface, 2026-12-11)
**Assessment:** CTO issued binding rulings on all four technical forks (`T1`–`T4`): run-level single-in-flight-PR gate (`Option A`), fail-closed on API/cap error with 1 Inngest retry (`Option 1`), same-repo + single-sourced `deriveBranchPrefix` + `base.ref === "main"` trust boundary (`Option 1`), and `createProbeOctokit()` placement after `dedup-digest-check` with dedicated WARN marker `SOLEUR_CRON_OPEN_PR_SKIP`, no audit issue, and GREEN heartbeat (`Option 1`, refined by SpecFlow `F1` to emit inside `step.run("sentry-heartbeat")` for replay safety). Full rulings persisted in `decision-challenges.md`.

### Marketing

**Status:** reviewed (`soleur:marketing:cmo`, 2026-12-11)
**Assessment:** APPROVED. Preventing duplicate `ci/content-generator-*` PRs protects `soleur.ai/blog/` against near-duplicate keyword cannibalization and prevents duplicate scheduled social blasts across Discord, X, Bluesky, and LinkedIn. Serializing to 1 open PR fits the 2x/week cadence under `mergeMode: "auto"` and eliminates single-writer merge conflicts on `knowledge-base/marketing/seo-refresh-queue.md`. Operational note (out of scope for #13981): once #13981 ships, open PR `#13725` will immediately pause new runs until merged or closed, so triaging `#13725` promptly keeps the queue moving ahead of the `2026-12-31` Cursor comparison refresh deadline.
**Brainstorm-recommended specialists:** none (CMO explicitly confirmed no copywriter, SEO/AEO analyst, or growth specialist is required).

*(Product/UX Gate: NONE — zero UI files in `Files to Edit` / `Files to Create`; mechanical UI-surface override does not fire.)*

## Test Scenarios

### Unit Tests (`unit`)

1. **`deriveBranchPrefix` composition (`unit`, `cron-safe-commit.test.ts`):** Given `"cron-content-generator"`, when `deriveBranchPrefix` is called, then it returns `"ci/content-generator-"` and `deriveBranchName("cron-content-generator", "2026-12-11T10:00:04.000Z")` returns `"ci/content-generator-2026-12-11-100004"`.
2. **`SOLEUR_CRON_OPEN_PR_SKIP` marker contract (`unit`, `cron-liveness-marker.test.ts`):** Given a `CronOpenPrSkipMarker` payload `{ cron, date, open_pr_count, oldest_pr }`, when `emitCronOpenPrSkip` is called, then `log.warn` is called with exact object `{ SOLEUR_CRON_OPEN_PR_SKIP: true, ...payload }` and message `"cron open pr skip"`, and a throwing logger never propagates.
3. **Empty open-PR list (`unit`, `cron-content-generator-open-pr-dedup.test.ts`):** Given `GET /repos/{owner}/{repo}/pulls` returns `{ data: [] }`, when `findOpenContentGeneratorPrs` runs, then it returns `{ count: 0, oldestPr: null }` and passes `state: "open"`, `base: "main"`, `sort: "created"`, `direction: "asc"`, `per_page: 100`, `X-GitHub-Api-Version: "2022-11-28"`, and an `AbortSignal`.
4. **Numeric `oldestPr` & deduplication (`unit`):** Given open matching PRs `#10000` and `#9999` (plus a duplicate `#9999` appearing on page 2 due to pagination drift), when `findOpenContentGeneratorPrs` runs, then it returns `{ count: 2, oldestPr: 9999 }` (killing lexicographic sort and double-counting bugs).
5. **Multi-page discovery (`unit`):** Given page 1 has 100 unrelated same-repo PRs and page 2 has 1 matching `ci/content-generator-2026-12-08-100004` PR (`#13725`), when `findOpenContentGeneratorPrs` runs, then it paginates to page 2 and returns `{ count: 1, oldestPr: 13725 }`.
6. **Trust boundary & negative filters (`unit`):**
   - Given a fork PR (`head.repo.full_name: "attacker/soleur"`, `head.ref: "ci/content-generator-2026-12-10-100000"`), then it is ignored (`count: 0`).
   - Given a deleted-fork PR (`head.repo: null`, `head.ref: "ci/content-generator-2026-12-10-100000"`), then it is ignored without throwing (`count: 0`).
   - Given a same-repo PR with uppercase casing (`head.repo.full_name: "JIKIG-AI/SOLEUR"`), then it matches (`count: 1`).
   - Given a same-repo PR targeting `base.ref: "staging"`, then it is ignored (`count: 0`).
   - Given a same-repo PR with `head.ref: "ci/content-publisher-2026-12-10-100000"` or `"ci/content-generator"` (missing trailing `-`), then it is ignored (`count: 0`).
   - Given a matching same-repo `draft: true` PR, then it is counted (`count: 1`, blocks spawn).
7. **Degraded payload & fail-closed validation (`unit`):** Given `res.data` is `"<html>502 Bad Gateway</html>"` (string iterable), `null`, `{}`, `[null]`, or a PR with `number: 0` / `NaN` / `"13725"` / missing `head.ref`, when `findOpenContentGeneratorPrs` runs, then it throws (never returns `count: 0`).
8. **20-page cap exhaustion (`unit`):** Given 20 consecutive pages each returning 100 unrelated PRs, when `findOpenContentGeneratorPrs` runs, then `fetchAllPages` throws (fail-closed).
9. **Token redaction, control-char stripping & HTTP status folding (`unit`):** Given Octokit (or `createProbeOctokit()`) throws an error with `status: 503`, `.request = { headers: { authorization: "Bearer secret" } }`, and message containing a `>= 20`-char synthetic token (`ghs_0123456789abcdefghij`) plus `\n` / `\u2028`, when `findOpenContentGeneratorPrs` runs, then the thrown `Error` contains `(status 503)`, contains neither the `ghs_` token nor raw newlines/separators, and has `cause === undefined` and no `.request`/`.response` properties.

### Integration / Inngest Replay Tests (`integration`, `runLikeInngest({ maxAttempts: 2 })`, `vi.useFakeTimers({ toFake: ["Date"] })`)

10. **Regression for #13981 — skip on open PR (`integration`):** Given an open same-repo `ci/content-generator-2026-12-08-100004` PR (`#13725`) and no today's digest, when `cronContentGeneratorHandler` runs under `runLikeInngest({ maxAttempts: 2 })`, then it returns `{ ok: true }`, calls `emitCronOpenPrSkip` **exactly once** with `{ cron: "cron-content-generator", date: TODAY, open_pr_count: 1, oldest_pr: 13725 }`, posts a GREEN `sentry-heartbeat` (`?status=ok`) **exactly once**, and calls `mintInstallationToken`, `setupEphemeralWorkspace`, `spawnClaudeEval`, and `safeCommitAndPr` **zero times**.
11. **Same-day unmerged recovery suppressed by open PR (`integration`):** Given `digestAlreadyExists = true`, `artifactCommitted = false`, and 1 open matching PR `#13725`, when `cronContentGeneratorHandler` runs under `runLikeInngest`, then `emitCronDedupSkip` is called with `{ cron: "cron-content-generator", date: TODAY, digest_committed: 0 }`, `emitCronOpenPrSkip` is called **exactly once**, Claude is not spawned, and the handler returns `{ ok: true }` with GREEN heartbeat.
12. **Transient read error recovers on Inngest retry (`integration`):** Given `GET /pulls` rejects with HTTP 502 on attempt 0 and returns `{ data: [] }` on attempt 1, when `cronContentGeneratorHandler` runs under `runLikeInngest({ maxAttempts: 2 })`, then Inngest retries `check-open-content-prs`, no `reportSilentFallback` fires, and the handler proceeds to normal spawn.
13. **Permanent read error fails closed (`integration`):** Given `GET /pulls` rejects on both attempt 0 and attempt 1 (HTTP 503), when `cronContentGeneratorHandler` runs under `runLikeInngest({ maxAttempts: 2 })`, then it returns `{ ok: false }`, calls `reportSilentFallback` **exactly once** with `(null, expect.objectContaining({ feature: "cron-content-generator", op: "open-pr-dedup-read-failed" }))`, posts a RED `sentry-heartbeat` (`?status=error`) **exactly once**, and calls `mintInstallationToken` and `spawnClaudeEval` **zero times**.
14. **8-cron cohort dedup & parity regression (`integration`, `cron-cohort-dedup.test.ts` + parity suites):** All existing cohort dedup, Class B liveness, deploy-deferral, safe-commit parity, producer-output wiring, title-date pin, watchdog-dispatch-clock, github-url, and `preflight-discoverability-test.test.ts` (`BASELINE_DECLARED_PROBES = 114`) tests pass.

## Dependencies & Risks

- **Open PR `#13725` on `main`:** Once this fix deploys, `cron-content-generator` will immediately skip Tue/Thu runs (emitting `SOLEUR_CRON_OPEN_PR_SKIP` with `oldest_pr: 13725`) until `#13725` merges or is closed. This is the exact desired behavior; triaging `#13725` promptly keeps the queue advancing ahead of `2026-12-31`.
- **In-flight deploy replay residual:** A run interrupted by an untrapped SIGKILL after `safe-commit-pr` and replayed on a new container carrying this change would see its own newly opened PR and short-circuit; `ci-deploy.sh` drains `cron_in_flight` before container swap and `cron-workspace-gc` reaps any orphaned workspace.
- **Future switch to `mergeMode: "none"` (CTO Dissent on `T1`):** If `cron-content-generator` is ever converted from `mergeMode: "auto"` to long-lived draft editorial review, revisit the single-in-flight-PR gate alongside deterministic topic IDs.

## References & Research

- Issue: #13981 (open); duplicate PRs `#12962`, `#13042`, `#13073`, `#13261`, `#13448` (closed), `#13725` (open).
- Decision log: `knowledge-base/project/specs/feat-one-shot-13981-content-generator-dedupe/decision-challenges.md`.
- ADRs: `knowledge-base/engineering/architecture/decisions/ADR-054-safe-commit-and-pr-sole-write-path-for-bot-cron-prs.md`, `knowledge-base/engineering/architecture/decisions/ADR-126-cron-liveness-must-assert-the-consumed-artifact.md`.
- Precedents: `apps/web-platform/server/inngest/functions/_cron-shared.ts:1963-1987` (`fetchAllPages`), `apps/web-platform/server/inngest/functions/cron-content-vendor-drift.ts:970-988`, `apps/web-platform/server/compound-promote-create-arm.ts:238-280`, `apps/web-platform/server/github/probe-octokit.ts:122`.
