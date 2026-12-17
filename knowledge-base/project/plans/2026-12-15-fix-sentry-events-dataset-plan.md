---
title: "fix(infra): pass dataset=errors to remaining Sentry org /events/ callers (HTTP 410)"
type: fix
date: 2026-12-15
slug: fix-sentry-events-dataset
branch: feat-one-shot-14247-sentry-dataset-errors
issue: 14247
closes: 14247
priority: p2-medium
domain: engineering
brand_survival_threshold: none
requires_cpo_signoff: false
lane: cross-domain
---

# fix(infra): pass dataset=errors to remaining Sentry org /events/ callers (HTTP 410)

## Enhancement Summary

**Deepened on:** 2026-12-16  
**Sections enhanced:** 17  
**Research agents used:** sequential inline fallback only — local repo census, upstream Sentry source/doc research, and the architecture/correctness, code-simplicity, and CTO/devex review lenses were applied in this process; no independent parallel agent ran.

### Key Improvements

1. Expanded the issue's three example callers into a verified 18-file `origin/main` census, including the two spans/performance migrations the issue bullets did not name.
2. Replaced a bare dataset append with vendor-supported spans semantics (`is_transaction:true`, `transaction`, `span.duration`, preserved `measurements.*` fields) and a precise error/spans caller taxonomy.
3. Designed per-caller regression pins with an exact endpoint/token association contract, RED→GREEN ordering, anti-vacuity floors, and explicit `scripts/test-all.sh` registration.
4. Added the required Scope Check, Observability, User-Brand Impact, Encryption Posture, Guard Contract, Acceptance Criteria, Test Scenarios, and Open Code-Review Overlap dispositions.

### New Considerations Discovered

- PR #14246 merged after this branch was created; implementation must first sync/rebase and preserve its already-compliant bastion caller.
- Error probes include boot/follow-through rows that may be `captureMessage`/`event.type:default` events rather than exceptions. Upstream evidence indicates the `errors` API path maps to the events storage/query-builder family rather than adding an implicit `event.type:error` filter, but this remains the highest-value optional live validation because no read-only Sentry credential is available in this planning environment.
- Neither `scripts/*.test.sh` nor `scripts/followthroughs/*.test.sh` is auto-discovered by `SUITE_GLOBS`; new suites are inert unless explicitly registered.
- Open code-review issues #7942 and #14072 also touch `scripts/test-all.sh`; both are acknowledged as unrelated residuals and not folded into this scope.

Reviewed-Coverage: sequential-fallback

## Overview

Restore the remaining Sentry organization events queries by making each caller select a supported Sentry dataset explicitly, then pin the generated request URLs in tests so the retired default dataset cannot silently return HTTP 410 again.

## Research Insights

### Premise Validation (Phase 0.6)

- Issue #14247 is `OPEN` and has no closing PR. Its title is `fix(infra): pass dataset=errors to remaining Sentry org /events/ callers (HTTP 410)`.
- Cited PR #14246 is now `MERGED` (2026-12-16T01:32:05Z, merge commit `66bb23e33c4334d9802e98b441fb08f82773869a`). On current `origin/main`, `tests/scripts/lib/bastion-host-replace-gate.sh` already carries `dataset=errors` and `tests/scripts/test-bastion-host-replace-gate.sh` already pins it. The checked-out branch predates that merge, so implementation must sync/rebase onto current `origin/main` first and must not re-apply or revert the bastion hunk.
- Collision pre-check reported PR #14248 (`feat-one-shot-14247-sentry-dataset-errors`, draft). That is this pipeline's own draft PR, not a foreign duplicate; no foreign `proc.sh` run was reported.
- The cited caller files exist on `origin/main`: `apps/web-platform/infra/scripts/fresh-host-boot-trail.sh`, `scripts/sentry-issue.sh`, and `scripts/followthroughs/kb-semantic-oom-soak-13311.sh`.
- Broader `git grep` against `origin/main` confirms the issue's three bullets are examples, not the whole census. Besides the already-compliant `scripts/followthroughs/dispatch-recovery-sweeper-11211.sh` and `tests/scripts/lib/bastion-host-replace-gate.sh`, 18 executable source files still construct organization-scoped `/events/` queries without an explicit supported dataset. `.github/` has no organization `/events/` caller. Runtime TypeScript under `apps/web-platform/server` has no organization `/events/` caller; the runtime Sentry API use there is issue-scoped, not explore-events-scoped.
- Project-scoped `GET /api/0/projects/{org}/{project}/events/` readers exist (for example the fallback in `fresh-host-boot-trail.sh`), but the Sentry retirement notice names the organization explore `/events/`, `/events-timeseries/`, and `/replay-count/` APIs. Project-scoped events are therefore out of scope unless live evidence contradicts that boundary.

### Mechanism Minimality (Phase 0.6b)

**Property List:**

1. Every executable organization-scoped Sentry `/events/` query under `apps/`, `scripts/`, `tests/`, and `.github/` explicitly selects `dataset=errors` or `dataset=spans`; no caller relies on the retired implicit `discover` default.
2. Error-event probes keep their existing query semantics while gaining `dataset=errors`.
3. Transaction/performance probes use `dataset=spans`, include `is_transaction:true`, and use spans-dataset field names (`transaction`, `span.duration`, and the supported `measurements.*` web-vitals fields) so the migration is semantic rather than a bare parameter append.
4. Each updated caller has a unit-level pin proving the dataset and migration-critical query/field tokens reach the request construction.
5. The merged #14246 bastion fix remains intact after the branch sync.

**Cut List:**

- A shared Sentry-events query helper → buys centralization → cut: the migration is a small parameter/field correction across heterogeneous shell probes, and a helper rewrite would multiply blast radius without buying a property the acceptance criteria name.
- A repo-wide lint gate over every mention of `/events/` → buys future drift prevention → cut: a generic static scan cannot infer which dynamically assembled `PATH_PART`/query-builder combinations are organization explore calls without false positives or a broad exception framework; file-specific migration pins plus behavior tests are the minimal enforcement mechanism requested here.
- Deleting closed follow-through probes instead of migrating them → buys less migration surface → cut: retirement/deletion is a separate lifecycle decision and would destroy still-useful forensic probes without an operator asking for that cleanup.
- Blindly adding `dataset=errors` to `cwv-field-rum-9178.sh` and `dashboard-cold-tiers-8978.sh` → buys uniformity → cut: both query transaction/performance data; Sentry's migration guide requires `dataset=spans` plus `is_transaction:true` and field migration.
- Editing project-scoped `/api/0/projects/.../events/` fallback reads → buys overcautious uniformity → cut: the cited retirement is for organization explore datasets, and the issue scopes organization `/events/` callers.

### Local Research (sequential inline fallback)

RESEARCH GOAL: determine the exact caller census, existing repo conventions, and test seams needed for a minimal migration.
COVERAGE QUESTIONS:
1. Which executable source files on current `origin/main` construct organization-scoped `/events/` requests, and which already pass a supported dataset?
2. Which of those queries are error-event probes versus transaction/performance probes?
3. Which existing test suites already exercise the affected request construction?
4. What repo conventions constrain the change?

**Findings:**

1. Census on `origin/main` (`git grep -E 'organizations/.*/events/' origin/main -- apps scripts tests .github`): 20 non-fixture executable constructor files construct organization `/events/` URLs. Already compliant: `scripts/followthroughs/dispatch-recovery-sweeper-11211.sh` (two URLs, `dataset=errors`) and `tests/scripts/lib/bastion-host-replace-gate.sh` (`dataset=errors` from #14246). Eighteen files require edits:
   - Error-event probes: `apps/web-platform/infra/scripts/fresh-host-boot-trail.sh`, `scripts/sentry-issue.sh`, `scripts/rotate-sentry-actions-ro-token.sh`, `scripts/followthroughs/ac10-workspace-reconcile-sentry-4246.sh`, `scripts/followthroughs/ac8-founder-ambiguous-soak-5673.sh`, `scripts/followthroughs/accounted-beacon-live-6462.sh`, `scripts/followthroughs/anthropic-admin-key-6297.sh`, `scripts/followthroughs/cron-machinery-soak-9272.sh`, `scripts/followthroughs/discord-blog-webhook-fallback.sh`, `scripts/followthroughs/egress-enforce-probe-11361.sh`, `scripts/followthroughs/git-data-rehearsal-evidence.sh`, `scripts/followthroughs/kb-semantic-oom-soak-13311.sh`, `scripts/followthroughs/phase3-ga-soak-5274.sh`, `scripts/followthroughs/reconcile-ff-only-sentry-4977.sh`, `scripts/followthroughs/workspaces-luks-soak-6604.sh`, `scripts/followthroughs/zot-soak-6122.sh`.
   - Transaction/performance probes: `scripts/followthroughs/cwv-field-rum-9178.sh` and `scripts/followthroughs/dashboard-cold-tiers-8978.sh`.
   Endpoint literals also appear in `.test.sh` files, `tests/scripts/test-bastion-host-replace-gate.sh`, lint fixtures, and documentation; those are request fixtures/assertions rather than executable Sentry callers and are excluded from the caller census, while the two executable constructor controls above are retained as controls. A broader `/events/` sweep adds only project-scoped Sentry references, package metadata, documentation/comments, and the unrelated Inngest `/v1/events/<id>/runs` API path.
2. Existing relevant test suites on `origin/main`: `scripts/sentry-issue-discover.test.sh`, `scripts/rotate-sentry-actions-ro-token.test.sh`, `apps/web-platform/infra/fresh-host-boot-trail.test.sh`, `scripts/followthroughs/discord-blog-webhook-fallback.test.sh`, `scripts/followthroughs/cwv-field-rum-9178.test.sh`, `scripts/followthroughs/kb-semantic-oom-soak-13311.test.sh`, `scripts/followthroughs/zot-soak-6122.test.sh`, `scripts/followthroughs/anthropic-admin-key-6297.test.sh`, and `scripts/followthroughs/git-data-rehearsal-evidence.test.sh`. `dashboard-cold-tiers-8978.sh` and several closed follow-through probes have no dedicated suite.
3. Existing suites already pin adjacent request invariants: `sentry-issue-discover.test.sh` pins host/org/query construction; `rotate-sentry-actions-ro-token.test.sh` has exact probe URL lists; `cwv-field-rum-9178.test.sh` records the curl argv; `kb-semantic-oom-soak-13311.test.sh` enforces pinned Sentry destination and ordering params; `git-data-rehearsal-evidence.test.sh` asserts pinned project/window/query tokens; `discord-blog-webhook-fallback.test.sh` greps the assembled URL.
4. `scripts/followthroughs/dispatch-recovery-sweeper-11211.test.sh` already contains the model assertion `sentry URLs read the errors dataset` against `dataset=errors`.
5. Repo convention: `knowledge-base/project/learnings/2026-10-29-sentry-events-sort-optional-pin-it-for-coverage-arguments.md` and `scripts/lint-followthrough-varq-ban.sh` rule 6 require ordering/window pins on `/events/` coverage arguments. The dataset migration must preserve those pins and must not use the new parameter as a substitute for them.
6. Repo convention: credentialed curl calls keep bearer tokens off argv. Most probes use stdin `--config -`; `rotate-sentry-actions-ro-token.sh` instead uses a trap-cleaned header file passed as `-H @file`. The migration only changes query parameters and must not disturb either transport-confinement shape.
7. `apps/web-platform/infra/fresh-host-boot-trail.test.sh` is characterization-based. Its curl stub routes organization `/events/` URLs but does not currently inspect query parameters, so a dataset assertion needs a URL-recording addition that does not alter byte-identical golden output.
8. Several affected follow-through trackers are closed, while #6297, #9178, #5274, and #8211 are open. The acceptance criterion does not distinguish active from closed probes, so the plan treats every executable file that remains in the repo as a caller.

### External Research (sequential inline fallback)

RESEARCH GOAL: determine the vendor-supported migration shape for error and transaction queries.
COVERAGE QUESTIONS:
1. Which datasets replace the retired implicit `discover` default?
2. What additional migration is required for transaction/performance queries beyond the dataset parameter?
3. Which fields remain valid for spans-dataset web-vitals and transaction-duration reads?

**Findings:**

- Sentry's migration notice (https://www.sentry.help/en/articles/17632566-migrating-from-the-transactions-and-discover-api-datasets) says `transactions`, `discover`, and `events` are retired for API queries; requests that omit `dataset` default to `discover` and are affected. Supported explicit replacements are `dataset=spans` and `dataset=errors`.
- The same guide says error queries use `dataset=errors`; performance queries use `dataset=spans`, add `is_transaction:true`, replace `transaction.duration`/`duration` with `span.duration`, replace `title` with `transaction`, and use supported measurement names.
- Error/default-event inclusion check: upstream `src/sentry/data_export/endpoints/data_export.py` maps API dataset `errors` to `Dataset.Events` and selects `ErrorsQueryBuilder`; upstream `src/sentry/search/events/builder/errors.py` resolves fields against the events entity and does not add an implicit `event.type:error` condition. Sentry's own alert-rule documentation treats “Number of Errors” as `eventTypes` `error` or `default`. This is evidence (not a substitute for a positive live read) that `captureMessage`/default boot-beacon rows remain in the `errors` dataset unless the query itself filters them out.
- Sentry's span-property documentation (https://docs.sentry.io/concepts/search/searchable-properties/spans/) lists `span.duration`, `span.op`, `is_transaction`, `transaction`, `transaction.op`, and `transaction.method` as searchable span properties.
- Sentry's own prebuilt “All Transactions” query uses `dataset: spans`, fields `[id, span.op, span.description, span.duration, transaction, timestamp]`, query `is_transaction:true`, and order `-timestamp` (`src/sentry/explore/endpoints/explore_saved_queries.py` upstream).
- Upstream `src/sentry/search/eap/spans/attributes.py` defines `simple_measurements_field("lcp")`, `fcp`, `cls`, `inp`, and `ttfb`; `simple_measurements_field` exposes them publicly as `measurements.<name>`. Therefore the CWV probe can keep `measurements.lcp`, `measurements.fcp`, `measurements.cls`, `measurements.inp`, and `measurements.ttfb` in the spans dataset while changing `title` to `transaction` and adding `is_transaction:true`.
- Sentry's organization events API documentation (https://docs.sentry.io/api/explore/query-explore-events-in-table-format/) defines `dataset` as the dataset selector and documents the `/events/validate/` endpoint as a validation surface, but validation requires the same credentialed org access; no unauthenticated live validation is assumed in this plan.

**Open questions (research not found):** positive `captureMessage`/`event.type:default` visibility under `dataset=errors` could not be live-verified because no read-only Sentry credential is present in this planning environment; upstream source evidence is strong enough to proceed, and the residual is carried as a vendor-semantics risk rather than a blocker.

### Community and Functional Discovery

- Built-in stack detection: `soleur:nextjs-react` matched (`stack=nextjs`, `app_dirs=apps/web-platform`); TypeScript is present in the monorepo, so `soleur:typescript-node` also matches. The planned edits are shell-only; no Next.js/React application surface is modified.
- Mastra detection returned `stack=none`.
- A community skill search found Sentry integration/debugging material, but nothing that performs this repo-specific dataset migration or safely encodes the existing probe taxonomy. No community artifact is installed.
- Functional overlap conclusion: no install; use Sentry's official migration documentation and the repo's existing curl/test conventions.

## Coverage

1. answered — census and compliant/noncompliant split above.
2. answered — error-event versus transaction/performance split above.
3. answered — existing test suite inventory above.
4. answered — ordering, credential transport, characterization-test, and merged-PR constraints above.

## Problem Statement / Motivation

Sentry retired the legacy `transactions`, `discover`, and `events` dataset selections for the organization explore APIs. A request that omits `dataset` is still interpreted as the retired `discover` default and now fails with HTTP 410. Several Soleur shell probes use `GET /api/0/organizations/jikigai-eu/events/` as production evidence. Those probes currently fail closed as TRANSIENT or cannot establish their verdict, which is preferable to a false PASS but still blinds the follow-through sweep and boot-trail tooling to the error/performance signals they exist to read.

Issue #14247 names three remaining callers, but its acceptance criterion explicitly asks for an audit of **all** callers across `apps/`, `scripts/`, `tests/`, and `.github/`. The live `origin/main` census shows the three bullets are incomplete: 18 executable source files still need migration. The two transaction/performance probes require more than a one-token change because spans-dataset field names differ from the retired transaction/discover field names.

## Proposed Solution

Perform one synchronized migration after rebasing the branch onto current `origin/main`:

1. Add `dataset=errors` to every error-event organization `/events/` request without changing its existing project, query, window, ordering, field, transport, or credential-handling semantics.
2. Migrate the two transaction/performance probes to `dataset=spans` with `is_transaction:true`:
   - `cwv-field-rum-9178.sh`: keep the `/dashboard` pageload/navigation semantics, make the migrated query `transaction:/dashboard is_transaction:true (transaction.op:pageload OR transaction.op:navigation)`, replace selected field `title` with `transaction`, keep `transaction.op` and the supported `measurements.*` web-vitals fields, and update display reads from `.title` to `.transaction`.
   - `dashboard-cold-tiers-8978.sh`: make the migrated query `transaction:"GET /dashboard" is_transaction:true span.duration:>15000`, select `transaction`, `timestamp`, and `span.duration` instead of `title`/`transaction.duration`, and update output reads accordingly.
3. Add a focused static URL-pin suite, `scripts/sentry-events-dataset-pins.test.sh`, with one manifest row per affected caller plus the two already-compliant controls. Each row binds the dataset assertion to the organization endpoint, not merely to file-level text: direct rows pin exact URL/query fragments and occurrence counts; `rotate-sentry-actions-ro-token.sh` counts exactly two organization `/events/` URLs carrying `dataset=errors` while its project-scoped URL is asserted unchanged; curl `-G` rows assert the `--data-urlencode dataset=<value>` argument in the request-builder block paired with the organization `/events/` `PATH_PART`/URL in that file. `sentry-issue.sh` is the multi-mode exception: one organization-events `PATH_PART` feeds both the `host-events` and `liveness` branches, so its pin and behavior assertions must cover both modes rather than assuming a single-mode builder. Update the small number of behavior suites whose seams already capture curl argv/URLs (`sentry-issue`, token rotation, CWV), and add a compact runtime harness for `dashboard-cold-tiers-8978.sh` because its jq field names change and it has no existing behavior harness.
4. Register both new suites explicitly in `scripts/test-all.sh` using its closed single-line `run_suite "<label>" bash <path>` shape; neither `scripts/*.test.sh` nor `scripts/followthroughs/*.test.sh` is auto-discovered by `SUITE_GLOBS`.
5. Verify with the focused suites, the affected-test gate, and a source census proving every migrated file carries a supported explicit dataset.

No shared client abstraction, Terraform change, production mutation, credential rotation, or Sentry configuration write is introduced. A narrow workflow-guidance amendment was added during review so future guard/scanner bypass remediation compares structural constraint rewrites before incremental hardening; it does not change runtime architecture.

## Technical Considerations

- **Architecture impacts:** none. The change is confined to operational shell probes and their tests. It does not alter the serving web platform, runtime TypeScript, Terraform, workflows, or Sentry entity configuration.
- **Query semantics:** `dataset=errors` is the vendor-supported replacement for error-event reads. `dataset=spans` is required for transaction/performance reads; appending `dataset=errors` to those two probes would be a semantic regression even if the request returned HTTP 200.
- **Field compatibility:** upstream Sentry's spans resolver exposes `span.duration`, `transaction`, `transaction.op`, `is_transaction`, and the standard web-vital measurements as `measurements.<name>`. The CWV probe therefore does not need a custom-tag rewrite for measurements. `title` and `transaction.duration` do need migration. The migration guide's `count()` → `count(span.duration)` rule is inert here because neither spans caller selects `count()`. `field=count()` aggregate selects in error callers such as `rotate-sentry-actions-ro-token.sh`, `sentry-issue.sh` liveness, `anthropic-admin-key-6297.sh`, and `git-data-rehearsal-evidence.sh` remain valid under `dataset=errors`; do not migrate them to `count(span.duration)`.
- **Error-event custom tags:** the merged #14246 bastion caller was live-verified with `dataset=errors` while selecting custom tag fields (`stage`, `host_name`, `host_id`, `detail`) and received HTTP 200 with `{"data":[]}`. That validates the bare custom-tag field shape used by sibling error probes.
- **Ordering/windows:** existing `sort=-timestamp` and `start=`/`end=` pins are part of the verdict logic and are preserved verbatim. `dataset=` is not an ordering bound.
- **Credential handling:** bearer tokens remain off curl argv through each caller's existing mechanism — stdin `--config -` for the probes that use it and the trap-cleaned `-H @file` mechanism in `rotate-sentry-actions-ro-token.sh`. A targeted verify-negative sweep of the 18 target files on `origin/main` found zero inline `-H "Authorization: Bearer` curl-argv construction sites. No token is added to argv, logs, fixtures, or test output. Existing `--disable`, `--noproxy '*'`, TLS/proxy-confinement, newline-token refusal, and pinned-host behavior remain unchanged.
- **NFR impacts:** the only positive NFR impact is observability operability: internal error/performance evidence readers become compatible with the vendor API again. There is no availability, privacy, data-retention, cost, or serving-path performance regression surface. Query parameter additions are negligible in size and count.
- **Branch state:** the work branch predates merged PR #14246. The first implementation step is a sync/rebase onto current `origin/main`; otherwise implementation would re-litigate or accidentally revert the already-fixed bastion caller.
- **Test compatibility:** existing suites were audited before choosing the edit list. `scripts/sentry-issue.test.sh` exercises issue/latest/tag-values modes rather than the host-events/liveness constructor; the discord, kb-semantic, zot, anthropic, git-data, and fresh-host suites use substring, wildcard, response-shape, or argv-shape assertions that remain compatible with inserting `dataset` as the first query parameter. They therefore need no planned edit and act as regression controls. The exact URL/argv fixtures that do need updates are limited to `rotate-sentry-actions-ro-token.test.sh`, `cwv-field-rum-9178.test.sh`, and `sentry-issue-discover.test.sh`.
- **Test conventions:** the two new bash suites must carry constructible anti-vacuity floors (literal `MIN_CASES` beside the check, call-site case counting, `printf`/`exit 1` floor reporting rather than routing through verdict helpers, and an instrument self-test). Both live under `scripts/`, so `guard-vacuity-floor.test.sh` treats them as covered suites and mutation-tests their floors.

### Attack Surface Enumeration (security-adjacent credential boundary)

This is not a security fix, but the touched scripts read credentialed production evidence. The credential-relevant paths are:

- curl argv construction for each probe — checked indirectly by existing argv-capture suites where present and by the new static pins for URL construction;
- bearer delivery through the caller's existing off-argv channel — stdin `--config -` for `cwv`, `kb-semantic`, `git-data`, and `sentry-issue`, and trap-cleaned `-H @file` for token rotation — unchanged and covered by existing suites;
- token-shape refusal before curl — unchanged;
- fixture data — synthesized only; no production event bodies, tokens, host ids, workspace ids, or user data are copied into tests.

Unchecked by design: scripts whose only coverage is the new static pin suite do not gain full end-to-end behavior harnesses. That is safe because the migration is a constant query parameter with no response-shape change for error events. `anthropic-admin-key-6297.sh` and `git-data-rehearsal-evidence.sh` each have one curl `-G` request-builder block, so the endpoint-bound static row is a direct pin; `sentry-issue.sh` branches across multiple modes and receives behavior-level argv assertions because its `QARGS`/`PATH_PART` pairing is the dynamic constructor most able to attach the parameter to the wrong mode. The two spans migrations receive behavior-level coverage because their response keys change.

## Implementation Phases

### Phase 0 — sync and RED pins

- Fetch and sync/rebase the work branch onto current `origin/main`; confirm `66bb23e33c4334d9802e98b441fb08f82773869a` is an ancestor.
- Create `scripts/sentry-events-dataset-pins.test.sh` and `scripts/followthroughs/dashboard-cold-tiers-8978.test.sh`; update `scripts/sentry-issue-discover.test.sh`, `scripts/rotate-sentry-actions-ro-token.test.sh`, and `scripts/followthroughs/cwv-field-rum-9178.test.sh` before editing callers. Generate the static suite's manifest from the post-rebase census rather than treating this plan's 18-row list as immutable if `origin/main` has drifted.
- Register the two new suites in `scripts/test-all.sh` using its closed single-line `run_suite "<label>" bash <path>` shape, and preview selection with `bash scripts/test-all.sh --print-selection` before relying on the registration.
- Run the new/updated focused suites and capture the expected RED failures caused by missing `dataset` / unmigrated spans fields.

### Phase 1 — error-event caller migration

- Add `dataset=errors` to the 16 error-event files listed below.
- For direct URL strings in migrated callers, put `dataset=errors` as the first query parameter immediately after `/events/?` so the static pin is endpoint-anchored rather than a file-wide text grep. For curl `-G` builders (`anthropic-admin-key-6297.sh` and `git-data-rehearsal-evidence.sh`), add it as a `--data-urlencode 'dataset=errors'` / `--data-urlencode "dataset=errors"` argument in the same builder style already used by that file. In `sentry-issue.sh`, add the entry once to the initial `QARGS` assignment inside the outer `host-events|liveness` mode gate, before the inner `host-events`/`liveness` split, so both organization-events modes inherit it; `issue`, `latest-event`, and `tag-values` modes are outside that gate and must not carry `dataset`.
- Do not add the parameter to the project-scoped URL in `rotate-sentry-actions-ro-token.sh` or the project-events fallback in `fresh-host-boot-trail.sh`.
- Update stale `discover` narrative comments or error strings that describe the retired dataset in touched callers so post-migration greps stay meaningful; preserve externally pinned output strings unless their tests are updated in lockstep.
- Run the static pins suite plus the behavior suites for `sentry-issue` and token rotation; iterate to GREEN.

### Phase 2 — spans caller migration

- Migrate `cwv-field-rum-9178.sh` and `dashboard-cold-tiers-8978.sh` as described in Proposed Solution, likewise placing `dataset=spans` as the first query parameter immediately after `/events/?`.
- Update only the jq display/read keys required by the spans response shape (`transaction` and `span.duration`); do not alter PASS/FAIL/TRANSIENT exit semantics, windows, page sizes, or denominator logic.
- Run the CWV suite, dashboard suite, and static pins suite; iterate to GREEN.

### Phase 3 — audit and regression verification

- Re-run the comprehensive census against the final diff: every target source file contains its expected dataset token; no target organization `/events/` construction remains without `dataset`.
- Run every directly touched/related suite named in Test Scenarios, then the affected-test gate (`scripts/test-all.sh --affected --jobs=auto` when the lock is available; otherwise the named focused suites plus CI's required `test` check on the pushed head).
- Confirm no bearer token appears in curl argv in the behavior suites and no golden/characterization output changed unintentionally.

## Alternative Approaches Considered

- **Only fix the three bullets named in the issue.** Rejected because the acceptance criterion says to audit all callers across four path roots, and the audit proves the bullets are incomplete.
- **Retire closed follow-through probes instead of migrating them.** Rejected as scope expansion/destruction of still-useful forensic tooling; retirement is a separate lifecycle decision.
- **Add a broad repo-wide lint for future `/events/` callers.** Rejected for this PR because dynamically assembled URL constructors require semantic exceptions; the acceptance criterion asks for caller-specific unit pins, and the static pins suite provides the minimal regression coverage. A future lint can be proposed separately if desired.
- **Use `/events/validate/` as the primary correctness gate.** Rejected as primary because it requires the same credentialed org access and network dependency as production; deterministic unit pins remain the RED→GREEN gate. A credentialed read-only validation may be run as supplementary evidence when the token is already available in the execution environment, never as a blocking manual step.

## Files to Edit

### Source callers — error dataset

- `apps/web-platform/infra/scripts/fresh-host-boot-trail.sh`
- `scripts/sentry-issue.sh`
- `scripts/rotate-sentry-actions-ro-token.sh`
- `scripts/followthroughs/ac10-workspace-reconcile-sentry-4246.sh`
- `scripts/followthroughs/ac8-founder-ambiguous-soak-5673.sh`
- `scripts/followthroughs/accounted-beacon-live-6462.sh`
- `scripts/followthroughs/anthropic-admin-key-6297.sh`
- `scripts/followthroughs/cron-machinery-soak-9272.sh`
- `scripts/followthroughs/discord-blog-webhook-fallback.sh`
- `scripts/followthroughs/egress-enforce-probe-11361.sh`
- `scripts/followthroughs/git-data-rehearsal-evidence.sh`
- `scripts/followthroughs/kb-semantic-oom-soak-13311.sh`
- `scripts/followthroughs/phase3-ga-soak-5274.sh`
- `scripts/followthroughs/reconcile-ff-only-sentry-4977.sh`
- `scripts/followthroughs/workspaces-luks-soak-6604.sh`
- `scripts/followthroughs/zot-soak-6122.sh`

### Source callers — spans dataset

- `scripts/followthroughs/cwv-field-rum-9178.sh`
- `scripts/followthroughs/dashboard-cold-tiers-8978.sh`

### Existing tests and registration

- `scripts/sentry-issue-discover.test.sh`
- `scripts/rotate-sentry-actions-ro-token.test.sh`
- `scripts/followthroughs/cwv-field-rum-9178.test.sh`
- `scripts/test-all.sh`

## Files to Create

- `scripts/sentry-events-dataset-pins.test.sh`
- `scripts/followthroughs/dashboard-cold-tiers-8978.test.sh`

## Open Code-Review Overlap

- `#7942: Two mutation batteries in plugins/soleur/test/ are named *.mutation.sh and run in no gate` mentions `scripts/test-all.sh`. **Disposition: acknowledge, do not fold in.** This plan adds two explicit `run_suite` registrations for new Sentry dataset pin suites; it does not touch the unrelated mutation-battery naming/registration/parser problem, which already has its own scope-out and requires CI-cost decisions outside this bugfix.
- `#14072: chore: workflow-consumer selector and lane ready flow, P3 residuals from the PR #13966 escalated review` mentions `scripts/test-all.sh` through residual CQ-E7 (no guard against new `source` sites in the runner). **Disposition: acknowledge, do not fold in.** This plan adds no `source` site and does not edit the workflow-consumer selector, ratchet lane, or runner-library architecture; it only registers two suites.
- Overlap scan method: 107 open `code-review` issues were fetched and their bodies searched for every planned file path and basename; the two rows above were the only hits.

## User-Brand Impact

- **If this lands broken, the user experiences:** no direct product UI, authentication, billing, workspace, or data-processing change. The worst direct effect is internal: follow-through probes continue to report TRANSIENT/HTTP 410 or a spans query returns no rows, delaying operator remediation of a separate incident.
- **If this leaks, the user's data/workflow/money is exposed via:** no new exposure vector. The diff adds constant dataset/field tokens to existing HTTPS GETs and uses synthesized fixtures. It does not create a new credential, log secret values, persist Sentry responses, or add user data to a third-party request.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** internal-only observability probe repair with no serving-path or user-data behavior change; indirect delayed incident response is operational risk, not a brand-survival incident by itself.

- **Scope-out override:** `threshold: none, reason: the diff is confined to internal shell probes and tests; although one path sits under apps/web-platform/infra/scripts/, it is an operator evidence reader rather than a serving, credential-minting, deployment, or user-data surface`

## Observability

```yaml
liveness_signal:
  what: "green required CI coverage for the Sentry dataset pins, plus the follow-through probes returning their intended PASS/FAIL/NOT YET verdicts instead of HTTP 410 TRANSIENT"
  cadence: "per PR for the pin suites; per follow-through sweep or manual probe run for runtime evidence"
  alert_target: "red required test check on the PR; follow-through issue comments for runtime probe failures"
  configured_in: "scripts/test-all.sh and the probe scripts under scripts/followthroughs/"

error_reporting:
  destination: "GitHub Actions logs and follow-through issue comments; no new Sentry reporting destination is introduced"
  fail_loud: "suite rows naming the file and missing dataset token; probe stderr lines such as 'TRANSIENT: Sentry API returned 410' when the API rejects a request"

failure_modes:
  - mode: "an organization events request omits dataset or selects an unsupported dataset"
    detection: "scripts/sentry-events-dataset-pins.test.sh plus behavior-suite argv assertions redden CI"
    alert_route: "red required test check on the PR"
  - mode: "a spans migration keeps retired title or transaction.duration fields"
    detection: "the static pins suite forbids those tokens in the spans callers; dashboard/cwv runtime fixtures exercise the migrated jq keys"
    alert_route: "red required test check on the PR"
  - mode: "Sentry API auth or network failure"
    detection: "each probe preserves its existing non-200 TRANSIENT branch and prints the HTTP status without exposing the bearer"
    alert_route: "follow-through sweep issue comment or operator-visible probe stderr"

logs:
  where: "GitHub Actions logs for test runs; stdout/stderr captured by the follow-through sweeper for probe runs"
  retention: "GitHub Actions log retention (90 days); follow-through evidence persists in issue comments"

discoverability_test:
  command: "git grep -h -o 'dataset=[a-z]*' -- scripts/followthroughs/kb-semantic-oom-soak-13311.sh | sort -u"
  expected_output: "dataset=errors"
```

## Encryption Posture

```yaml
at_rest: []

in_transit:
  - connection: "operator or GitHub Actions runner -> Sentry SaaS organization events API at sentry.io, de.sentry.io, and jikigai-eu.sentry.io (existing read-only HTTPS calls; only query parameters change)"
    enforced_at: "the existing curl invocations in the edited shell scripts; no new client or transport is introduced"
    tls: "HTTPS TLS 1.3 measured with hybrid X25519MLKEM768; TLS 1.2 fallback measured as negotiable for legacy curl/libressl clients"
    min_tls_version: "1.2"
    cert_verification: "on"
    pqc_kex: "hybrid-mlkem"
    pqc_evidence: "openssl s_client -groups X25519MLKEM768 measured TLSv1.3 negotiated group X25519MLKEM768 and Verification: OK for sentry.io, de.sentry.io, and jikigai-eu.sentry.io on 2026-12-16"
    does_not_defend: "a leaked Sentry read-only token or a malicious process that already controls the operator environment; query parameters do not authenticate or authorize the caller"
    disclosed_as: "not-publicly-claimed"
```

## Guard Contract

### Guard 1 — `sentry-events-dataset-pins`

**Property.** Every organization-scoped Sentry `/events/` request constructor migrated by this plan carries the correct explicit dataset token, and the two spans constructors carry the migration-critical spans query/field tokens.

**Assembly.** The structural unit is not “any occurrence of `dataset=` in a file”; it is the pairing of an organization `/events/` constructor with its query-parameter producer. The suite implements the three constructor shapes present in this migration: (1) logical-line URL literals, normalized across shell continuations and checked as exact endpoint+query fragments with occurrence counts; (2) curl `-G` builders, where the URL path variable and the `--data-urlencode` query arguments are separate, so the row checks the endpoint-paired builder block rather than the whole file — with `sentry-issue.sh` covering both its `host-events` and `liveness` modes; and (3) compliant controls, which prevent a migration-wide inversion from passing. The manifest is generated from the post-rebase census and is the finite regression corpus produced by those structural rules, with exact positive tokens, exact forbidden retired tokens for spans callers, explicit project-scoped negative controls where both endpoint shapes coexist, and an expected-row count floor. Migrated direct URLs use the first-query-parameter convention; the two compliant controls are pinned as-is even though `dataset=errors` appears later in their query strings. The suite is deliberately not a future-caller lint; the property is the complete migration of the audited corpus, not discovery of future files.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `dataset=errors` from any one inline URL constructor after a compliant first row | RED; output names that file/row, and evaluation does not stop at the first compliant row |
| 2 | Remove the `dataset=errors` `--data-urlencode` entry from `sentry-issue.sh`, `anthropic-admin-key-6297.sh`, or `git-data-rehearsal-evidence.sh` | RED; output names the dynamic-builder row |
| 3 | Remove `dataset=spans` from either spans caller | RED; output names the missing dataset row |
| 4 | Remove `is_transaction:true` from either spans query | RED; output names the missing transaction-scope row |
| 5 | Restore `field=title` in either spans caller | RED; output names the forbidden retired field |
| 6 | Restore `transaction.duration` in the dashboard caller's query or jq reads | RED; output names the forbidden retired duration field |
| 7 | Truncate the manifest to zero executable rows or delete the row-count floor | RED through the suite's anti-vacuity floor, never a zero-row PASS |
| 8 | Make one compliant control row and one noncompliant migrated row appear in either order | RED in both orders, proving the loop checks every member rather than only the first |

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Audit all callers of `/api/0/organizations/jikigai-eu/events/` across `apps/`, `scripts/`, `tests/`, and `.github/` to ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)." | Research Insights census; Proposed Solution items 1-2; Implementation Phases 1-3; all source files in Files to Edit; AC1-AC4 | mapped |
| 2 | "Add/update unit test URL pins for each updated caller (RED→GREEN)." | `scripts/sentry-events-dataset-pins.test.sh`; `scripts/followthroughs/dashboard-cold-tiers-8978.test.sh`; updates to `scripts/sentry-issue-discover.test.sh`, `scripts/rotate-sentry-actions-ro-token.test.sh`, `scripts/followthroughs/cwv-field-rum-9178.test.sh`; `scripts/test-all.sh`; Phase 0 and AC5-AC8 | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `apps/web-platform/infra/scripts/fresh-host-boot-trail.sh` | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| `scripts/sentry-issue.sh` | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| `scripts/rotate-sentry-actions-ro-token.sh` | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| `scripts/followthroughs/ac10-workspace-reconcile-sentry-4246.sh` | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| `scripts/followthroughs/ac8-founder-ambiguous-soak-5673.sh` | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| `scripts/followthroughs/accounted-beacon-live-6462.sh` | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| `scripts/followthroughs/anthropic-admin-key-6297.sh` | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| `scripts/followthroughs/cron-machinery-soak-9272.sh` | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| `scripts/followthroughs/discord-blog-webhook-fallback.sh` | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| `scripts/followthroughs/egress-enforce-probe-11361.sh` | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| `scripts/followthroughs/git-data-rehearsal-evidence.sh` | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| `scripts/followthroughs/kb-semantic-oom-soak-13311.sh` | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| `scripts/followthroughs/phase3-ga-soak-5274.sh` | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| `scripts/followthroughs/reconcile-ff-only-sentry-4977.sh` | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| `scripts/followthroughs/workspaces-luks-soak-6604.sh` | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| `scripts/followthroughs/zot-soak-6122.sh` | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| `scripts/followthroughs/cwv-field-rum-9178.sh` | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| `scripts/followthroughs/dashboard-cold-tiers-8978.sh` | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| `scripts/sentry-events-dataset-pins.test.sh` | "Add/update unit test URL pins for each updated caller (RED→GREEN)." | asked |
| `scripts/followthroughs/dashboard-cold-tiers-8978.test.sh` | "Add/update unit test URL pins for each updated caller (RED→GREEN)." | asked |
| `scripts/sentry-issue-discover.test.sh` | "Add/update unit test URL pins for each updated caller (RED→GREEN)." | asked |
| `scripts/rotate-sentry-actions-ro-token.test.sh` | "Add/update unit test URL pins for each updated caller (RED→GREEN)." | asked |
| `scripts/followthroughs/cwv-field-rum-9178.test.sh` | "Add/update unit test URL pins for each updated caller (RED→GREEN)." | asked |
| Phase 0 RED pins | "Add/update unit test URL pins for each updated caller (RED→GREEN)." | asked |
| Phase 1 error-event caller migration | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| Phase 2 spans caller migration | "ensure every one passes an explicit supported `dataset=` parameter (`errors` or `spans`)" | asked |
| Phase 3 audit and regression verification | "Audit all callers of `/api/0/organizations/jikigai-eu/events/`" | asked |
| `scripts/test-all.sh` registration edit | — | inferred — justification: neither `scripts/*.test.sh` nor `scripts/followthroughs/*.test.sh` is auto-discovered by `SUITE_GLOBS`, so the requested unit pins do not gate CI unless the new suites are explicitly registered |
| Branch sync/rebase step | — | inferred — justification: PR #14246 merged after this branch was created; syncing prevents reverting the already-compliant bastion caller and is required for the audit to reflect current `origin/main` |

### Split Assessment

- Subsystems touched: 2 — `apps` and `scripts`
- Planned files: 24 | Estimated changed lines: 520
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — the migration is repetitive but semantically atomic; splitting error and spans callers would leave part of the same acceptance criterion red and create two overlapping audits of the same endpoint census.

## Acceptance Criteria

<!-- founder-stated check: issue #14247 acceptance criteria are quoted verbatim in Scope Check ask rows 1-2. -->

- [ ] **AC1 — exhaustive caller audit.** After syncing onto current `origin/main`, the implementation records/verifies the complete executable organization `/events/` census across `apps/`, `scripts/`, `tests/`, and `.github/`; `.github/` has zero callers; project-scoped `/api/0/projects/.../events/` readers are explicitly excluded from the organization-endpoint census.
- [ ] **AC2 — error callers explicit.** Every error-event source file listed in Files to Edit contains `dataset=errors` in its organization `/events/` request construction. `git grep -L -E 'dataset=errors' -- apps/web-platform/infra/scripts/fresh-host-boot-trail.sh scripts/sentry-issue.sh scripts/rotate-sentry-actions-ro-token.sh scripts/followthroughs/ac10-workspace-reconcile-sentry-4246.sh scripts/followthroughs/ac8-founder-ambiguous-soak-5673.sh scripts/followthroughs/accounted-beacon-live-6462.sh scripts/followthroughs/anthropic-admin-key-6297.sh scripts/followthroughs/cron-machinery-soak-9272.sh scripts/followthroughs/discord-blog-webhook-fallback.sh scripts/followthroughs/egress-enforce-probe-11361.sh scripts/followthroughs/git-data-rehearsal-evidence.sh scripts/followthroughs/kb-semantic-oom-soak-13311.sh scripts/followthroughs/phase3-ga-soak-5274.sh scripts/followthroughs/reconcile-ff-only-sentry-4977.sh scripts/followthroughs/workspaces-luks-soak-6604.sh scripts/followthroughs/zot-soak-6122.sh` prints nothing. This grep is only a coarse file-level sweep; AC5's endpoint-anchored pins are the normative assertion.
- [ ] **AC3 — spans callers semantic.** `cwv-field-rum-9178.sh` and `dashboard-cold-tiers-8978.sh` contain `dataset=spans` and `is_transaction:true`; neither selects retired `field=title`; `dashboard-cold-tiers-8978.sh` uses `span.duration` rather than `transaction.duration` in both query and output reads.
- [ ] **AC4 — compliant controls preserved.** `tests/scripts/lib/bastion-host-replace-gate.sh` and `scripts/followthroughs/dispatch-recovery-sweeper-11211.sh` still carry `dataset=errors`; the project-scoped probe URL in `scripts/rotate-sentry-actions-ro-token.sh` and the project-events fallback in `apps/web-platform/infra/scripts/fresh-host-boot-trail.sh` are not rewritten.
- [ ] **AC5 — static per-caller pins.** `scripts/sentry-events-dataset-pins.test.sh` has one manifest row per migrated caller plus the two compliant controls, regenerated from the post-rebase census if `origin/main` drifted; it asserts exact positive/forbidden tokens, has a constructible anti-vacuity floor, and is registered in `scripts/test-all.sh` with the closed single-line `run_suite` shape.
- [ ] **AC6 — behavior pins updated.** `scripts/sentry-issue-discover.test.sh`, `scripts/rotate-sentry-actions-ro-token.test.sh`, and `scripts/followthroughs/cwv-field-rum-9178.test.sh` assert the dataset/migration-critical request tokens on their captured curl argv/URL seams; their pre-existing host, credential-transport, window, ordering, and exit-code assertions remain intact.
- [ ] **AC7 — dashboard behavior harness.** `scripts/followthroughs/dashboard-cold-tiers-8978.test.sh` proves zero-row PASS, positive-row FAIL, non-200/malformed-response TRANSIENT handling, dataset/spans URL construction, and the migrated jq output keys without network access or real credentials.
- [ ] **AC8 — RED→GREEN evidence.** The PR body or implementation notes record the focused suites failing before caller edits for the expected missing-dataset/retired-field reason and passing after the migration.
- [ ] **AC9 — existing invariants intact.** All affected probes preserve existing sort/window bounds, pinned Sentry hosts/orgs, curl transport confinement, their existing off-argv bearer-delivery mechanism (stdin `--config -` or trap-cleaned `-H @file`), token-shape refusal, and PASS/FAIL/TRANSIENT/NOT YET exit semantics.
- [ ] **AC10 — verification.** The following are green on the final head: `bash scripts/sentry-events-dataset-pins.test.sh`, `bash scripts/followthroughs/dashboard-cold-tiers-8978.test.sh`, `bash scripts/sentry-issue-discover.test.sh`, `bash scripts/rotate-sentry-actions-ro-token.test.sh`, `bash scripts/followthroughs/cwv-field-rum-9178.test.sh`, and either `scripts/test-all.sh --affected --jobs=auto` or a documented focused-suite fallback plus CI's required `test` check.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — internal infrastructure/observability tooling change. The diff is confined to shell probes and their tests; it does not change product behavior, user-facing copy, design surfaces, legal/compliance processing, finance, sales, or support workflows.

## Test Scenarios

- **unit — static census:** Given the pre-fix callers, when `scripts/sentry-events-dataset-pins.test.sh` runs, then it fails and names the missing dataset rows; given the migrated callers, when it runs, then every manifest row passes and the case-count floor is nonzero.
- **unit — manifest mutation:** Given a synthetic compliant first row and a noncompliant second row in either order, when the pins suite's checker evaluates them, then the result is RED both times; given an empty manifest, when the suite ends, then the anti-vacuity floor exits nonzero.
- **unit — sentry-issue argv:** Given `--host-events` and separately `--liveness`, when the stubbed curl argv is inspected, then both requests carry a `dataset=errors` data-urlencode argument, retain the pinned org/host path, retain the existing query/window tokens, and never expose the bearer on argv.
- **unit — token-rotation probes:** Given the rotation script's probe URL list, when compared to the pinned fixture, then both organization `/events/` URLs carry `dataset=errors` and the project-scoped `/projects/.../events/` URL is byte-identical apart from no added dataset parameter.
- **unit — direct follow-through pins:** Given each direct error-probe file, when its URL construction is inspected, then `dataset=errors` appears inside the organization `/events/?` query and the existing `sort=-timestamp` or `start=`/`end=` bound remains.
- **unit — CWV spans migration:** Given synthesized rows keyed by `transaction`, `transaction.op`, and `measurements.*`, when the CWV probe runs against stubbed curl, then vital-bearing pageload PASS, dark-pageload FAIL, navigation-only NOT YET, and non-200 TRANSIENT semantics are unchanged; the captured URL carries `dataset=spans`, `is_transaction:true`, `field=transaction`, the measurement fields, and no `field=title`.
- **unit — dashboard spans migration:** Given a synthesized row with `span.duration` above the threshold and `transaction` equal to `GET /dashboard`, when the dashboard probe runs against stubbed curl, then it exits FAIL and prints the migrated duration/transaction values; given zero rows, then it exits PASS; given a non-200 or malformed body, then it exits TRANSIENT without a verdict.
- **unit — credential transport regression:** Given a newline-bearing or otherwise invalid token fixture, when behavior-covered probes run, then they refuse before curl or degrade to TRANSIENT exactly as before, and no token appears in curl argv.
- **integration — registration:** Given the final branch, when the test runner enumerates registered suites, then both new suites execute rather than existing as orphan files.
- **integration — final census:** Given the final diff, when the file-level dataset census and focused suites run, then no migrated organization `/events/` constructor lacks an explicit supported dataset.

## Success Metrics

- Zero executable organization `/events/` caller in the audited source census relies on the retired implicit `discover` dataset.
- 16/16 error-event callers carry `dataset=errors`; 2/2 transaction/performance callers carry `dataset=spans` and the required spans field migration.
- All new/updated focused suites pass locally and in CI, with nonzero assertion counts and no orphan test files.
- No credential-transport, ordering/window, or verdict-semantics regression is introduced; existing related suites remain green without weakening assertions.

## Dependencies & Risks

- **Vendor semantics risk:** Sentry's spans dataset may reject a field or query shape despite the documentation, or `dataset=errors` may not positively return `captureMessage`/`event.type:default` boot beacons despite the upstream events-query-builder evidence. Mitigation: upstream resolver evidence is cited for every selected field; behavior tests pin the intended shape; if a credentialed validation is available, run a bounded read-only `/events/validate/` or single `per_page=1` query as supplementary evidence rather than weakening tests blindly. A negative live result for default-event visibility is a follow-up semantic issue, not permission to omit the explicit dataset required by #14247.
- **Branch staleness risk:** PR #14246 merged after branch creation. Mitigation: Phase 0 sync/rebase and AC4 control assertions.
- **Static-pin false-positive risk:** comments or documentation could mention `dataset=errors` without the runtime constructor carrying it. Mitigation: exact token/field rows plus behavior coverage for dynamic constructors and spans migrations; static rows are file-specific and paired with forbidden-token checks where applicable.
- **Closed-probe value risk:** many affected follow-through trackers are closed, so some edits repair dormant forensic scripts rather than active automation. Accepted because the acceptance criterion says every caller, and deletion/retirement would be broader scope.
- **Test-harness convention risk:** new suites can fail `guard-vacuity-floor.test.sh` if floors are unconstructible. Mitigation: implement literal `MIN_CASES`, call-site counting, instrument self-test, and `printf`/`exit 1` floor reporting from the start.
- **Registration risk:** neither `scripts/*.test.sh` nor `scripts/followthroughs/*.test.sh` is auto-discovered by `SUITE_GLOBS`. Mitigation: explicit `run_suite` registration in `scripts/test-all.sh` and an integration enumeration assertion.
- **Overlap risk:** `scripts/test-all.sh` is a hot file. Mitigation: keep the edit to two adjacent registration lines and acknowledge open scope-outs #7942 and #14072 rather than folding either in.
- **No production mutation:** this plan performs no Sentry write, deployment, host mutation, credential rotation, or workflow dispatch. All runtime verification uses local stubs; optional credentialed validation is read-only and non-blocking.

## References & Research

- Issue: #14247 — `fix(infra): pass dataset=errors to remaining Sentry org /events/ callers (HTTP 410)`
- Merged precedent: PR #14246 / commit `66bb23e33c4334d9802e98b441fb08f82773869a` — `tests/scripts/lib/bastion-host-replace-gate.sh` now uses `dataset=errors` (anchor: `dataset=errors` in the organization `/events/` query), pinned by the `dataset=errors` assertion in `tests/scripts/test-bastion-host-replace-gate.sh`
- Compliant sibling implementation: `scripts/followthroughs/dispatch-recovery-sweeper-11211.sh` (anchors: the two organization `/events/` URL literals carrying `dataset=errors`) and its test assertion `sentry URLs read the errors dataset` in `scripts/followthroughs/dispatch-recovery-sweeper-11211.test.sh`
- Sentry migration notice: https://www.sentry.help/en/articles/17632566-migrating-from-the-transactions-and-discover-api-datasets
- Sentry events API: https://docs.sentry.io/api/explore/query-explore-events-in-table-format/
- Sentry span properties: https://docs.sentry.io/concepts/search/searchable-properties/spans/
- Upstream spans resolver evidence: `getsentry/sentry` `src/sentry/search/eap/spans/attributes.py` and `src/sentry/search/eap/columns.py`
- Upstream prebuilt spans query evidence: `getsentry/sentry` `src/sentry/explore/endpoints/explore_saved_queries.py`
- Upstream errors-dataset evidence: `getsentry/sentry` `src/sentry/data_export/endpoints/data_export.py`, `src/sentry/search/events/builder/errors.py`, and metric-alert documentation treating `error` and `default` event types as error-volume inputs
- Ordering/window learning: `knowledge-base/project/learnings/2026-10-29-sentry-events-sort-optional-pin-it-for-coverage-arguments.md`
- Sentry host/routing context: `knowledge-base/engineering/architecture/decisions/ADR-031-sentry-as-iac.md`
