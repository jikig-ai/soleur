# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-wave-3b-pr2-customer-app-runtime/knowledge-base/project/plans/2026-12-17-feat-wave-3b-pr2-customer-app-runtime-split-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-wave-3b-pr2-customer-app-runtime-20261217T134748Z

### Errors
- D1: live bind-route identity gap (email-only callers) — CTO ruled separate hotfix PR off main merged first + draft private advisory.
- Wireframe .pen committed under specs/.../design/; work Phase 0 moves it to knowledge-base/product/design/.
- Suspended-installation lookup semantics undocumented; both readings fail closed.
- Context7 quota error; docs fetched directly.

### Decisions
- D2 session gate at agent-runner entry, cc-dispatcher before warm/cold branch, agent-on-spawn-requested before messages.create.
- Mint gate before tokenCache read; binding lookup on customer JWT; 403/other -> unknown (refused, never cached).
- D4 webhook hardening (shared verifyWebhookSignature, byte-counted cap, equal-secret 500, Sentry fingerprint).
- D3 offboarding: within 10 min per process or at redeploy.
- Census/sentinel fixes; CSRF exempt list; six-slice commit order.

### Components Invoked
- soleur:plan, soleur:deepen-plan, security-sentinel, learnings-researcher, framework-docs-researcher, soleur:engineering:cto (D1-D4)
run_health_dir: .soleur/runs/feat-one-shot-wave-3b-pr2-customer-app-runtime-20261217T134748Z
cto_spawns=1

## Operator Constraints

- constraint: Keep public text neutral; historical binding counts and identifiers stay private.
- constraint: Do not widen DOGFOOD_ACCOUNT_IDS.
- constraint: Operator holds F1b and G2a block PR-ready.

## Work Phase 0 — resumed 2026-12-18

- Rebased onto current `origin/main`; both required hotfix commits are ancestors of HEAD (AC18i precondition).
- Historical installation classification: `account.type = User`, non-dogfood. Disposition is Disconnect per S9; `DOGFOOD_ACCOUNT_IDS` was not widened.
- Customer App event set and bot id match the plan. Live installation and settings preconditions remain open; F1b and G2a are unchanged.
- Dogfood read found no held files or shared-repository conflict. Customer repository coverage remains unconfirmed because the installation precondition is open.
- Design subtask hit the session model-usage limit after writing the `.pen`; its valid edits were retained, checked inline, and the PNG exports and implementation brief were completed inline.

## Work Phase 2 — appKind split, 2026-12-19

- Required `kind` is threaded through the shared credential readers and callers; token cache and slug cache are partitioned, and the slug build arg is removed.
- TypeScript and both lint projects pass. All 53 GitHub App mock suites pass (1,674 tests), including the derived ops/customer source censuses.
- The first affected-gate attempt expired at its wall-clock budget and explicitly produced no evidence. Failed suites were re-run in isolation; terminated suites were re-run separately. The focused G1-HD12 mutation row passes all 494 checks after its anchor was updated for the new kind argument.
- One `git-auth` fixture failure is confirmed pre-existing: `/tmp/x` is a regular file predating this session, and both that test and `host-git.ts` are byte-identical to `origin/main`. It is tracked by open #13950 and is not counted as a regression from this diff.

## Work Phase 3 — binding gate and chokepoints, committed 2026-12-19

- Local commits `1860cbedfc`, `05dbbc3611`, and `55e710e08e` contain the design move, binding primitives, and appKind split. Commit `ea9fcdd598` contains the completed binding/chokepoint slice. Later slices remain uncommitted and unpushed.
- Route order is identity → binding → ownership, with shared typed 403 bodies and per-route/per-user throttles. S12: CTO ruled five requests per route per user per 60 seconds; the counter is module-scoped and pruned.
- Customer lookup malformed success payloads are `unbound` and cached ≤ 60 s per the plan; 5xx/network/403 and other statuses are `unknown`, refused and never cached. Repository listing filters through the asserting binding path so unbound and unknown refusals are mirrored. Detect and repos refuse an entirely unbound reachable set before listing or writing. Customer create 403 maps to `repo_create_unavailable`.
- Customer manifest now pins `members: read` and `/connect-repo`; the CLA allowlist includes the customer bot; the drift guard rejects customer slug substitution. Derived credential censuses still pass without allowlist changes.
- Verification so far: TypeScript clean; 11 repo-route suites (167 tests), eight route/limiter suites (137 tests), five credential-isolation suites (63 tests), three customer-config suites (92 tests), and ten bootstrap checks pass. These are targeted runs, not the full affected gate.
- The canonical write boundary now uses `writeRepoColsToWorkspace` itself for setup's combined credential/cloning lock, preserving 409/500 behavior. Writer/setup suites pass (101 tests), session-sync and real-git regressions pass (343 tests), and the three Inngest consumer suites pass (101 tests). Non-setup route/limiter suites pass after moving resets to file-local hooks (75 tests).
- A global rate-limiter reset imported Sentry before suite mocks and broke five existing observability cases; the global import was removed and file-local resets fixed it. Learnings were recorded. The cron suite's pre-existing pino transport listener warning was root-caused, tracked as #14411, and fixed with a named-export logger mock; all 54 cases pass with `--trace-warnings` and no warning.
- All three D2 session-entry gates and their behavioral/order tests are complete. The AST LLM-egress census covers query/sdkQuery/messages.create/messages.stream and engine cwd sites, with mutation controls and an import guard for currently unwired Codex/OpenCode dispatch. S13 records the CTO ruling that sandboxWrite-none is support-only and covered by the support-exemption row; normal, broker-on, null-effective-id, and warm command-center refusal rows pass. The derived affected run passes 44 files / 936 tests; final lint and commit are pending before webhook routes.
- GDPR gate (advisory, not legal review): 69 files examined, 5 regulated API routes matched. No schema/column/FK changes and no new non-EEA vendor, SDK, or credential, so no new Art. 6/5e/17/17-caller/9 or Chapter-V finding. Hook reported operator-attested mode because the cron timestamp was unverified.
- Separate schedule: all five R16 Better Stack 24-hour queries completed successfully on 2026-12-19. Results are stored only in `/tmp/opencode/r16-counts-private.json`; no counts were written to the PR, issues, or committed documents. F1b/G2a remain open and block PR-ready.

## Work Phase 4 — webhook routes, committed 2026-12-19

- Commit `21be658c9c` contains the shared signature/body helper, customer ingress, ops verify-and-drop route, and all route reachability tests.

- Starting from committed Phase 3 `ea9fcdd598`. Shared pure HMAC/byte-bounded body reading is implemented; the existing pipeline moved to `/api/webhooks/github-customer` with event/owner/binding gates before any DB work; the ops route now verifies and drops. ADR-036 dedup ordering and existing Inngest payload shapes are preserved.
- Combined verification in the main session passes 14 files / 259 tests, TypeScript, ESLint, and `git diff --check`. Customer-route oracle passes 53 tests; shared signature helper passes 29; ops route passes 12; founder/push/helper suites pass 42; middleware and CSRF pass 39. Logs: `/tmp/opencode/webhook-full-verification.log`, `/tmp/opencode/webhook-full-eslint.log`, `/tmp/opencode/webhook-full-tsc.log`.
- Required follow-up for the ops-only `repository_advisory` and `secret_scanning_alert` routines is filed as #14420 in milestone "Phase 4: Validate + Scale". No production defect was found by the delegated route suites.

## Work Phase 5 — rotation enrollment, committed 2026-12-20

- Commit `a58a593425` contains customer webhook-secret rotation enrollment and both bootstrap stages. Starting from committed Phase 4 `21be658c9c`. Enroll `customer_github_webhook_secret` in key rotation (18 gate rows, 8 keys, 9 copies, 5 redeploying keys), remove its parity exemption, and add bootstrap `--stage webhook-align` and `--stage resolve-binding` with secret-free argv/output and tmpfs cleanup.
- Both bootstrap stages are implemented and independently re-run in the main session: 40/40 checks pass, `bash -n` passes, and `git diff --check` passes. Coverage includes repeat alignment, 401-only three-attempt bound, non-401 no-retry, Doppler failures, exact non-secret resolve output, malformed/mismatched JSON, and cleanup. Log: `/tmp/opencode/bootstrap-customer-main-verify.log`.
- Rotation enrollment is complete and independently verified: 711 workflow tests, 627 parity tests / 6,612 assertions, and 40 bootstrap checks pass. Changed-scope infra lint passes five files. The unrestricted full scan still reports ten legacy prose violations in four files byte-identical to `origin/main`; that pre-existing debt is tracked as #14421, not counted as a rotation failure. Logs: `/tmp/opencode/phase5-main-workflow.log`, `/tmp/opencode/phase5-main-parity.log`, `/tmp/opencode/phase5-main-bootstrap.log`, `/tmp/opencode/phase5-infra-lint-changed.log`.
- Final Phase 5 checks also pass TypeScript, workflow YAML parsing, `bash -n` for all three scripts, and `git diff --check`. ESLint stdin mode reports 25 warnings, normalized rule-for-rule identical to HEAD; no new warnings. Logs: `/tmp/opencode/phase5-main-tsc.log`, `/tmp/opencode/phase5-main-yaml.log`, `/tmp/opencode/phase5-main-eslint-stdin.log`, `/tmp/opencode/phase5-head-eslint-stdin.log`.

## Work Phase 5b — connect page, committed 2026-12-20

- Commit `d4ae2ad56c` contains the Frame A refusal and Start Fresh removal. `installation_not_bound` now renders the Frame A Beta Tester refusal through the existing `FailedState`, with apply and uninstall links plus Continue to dashboard. All five typed-code sources check the code before status branches; identity still routes to `github-resolve`, mixed installations offer repository choice, and other failures keep interrupted state. Start Fresh is hidden while legacy pending-create callbacks remain covered.
- Main-session verification passes 78 tests across five connect/failed-state suites, TypeScript before and after `next typegen`, ESLint, and `git diff --check`. The new focused suite covers cleanup, timer cancellation, both hrefs, dashboard action, mixed installations, and no Resume/Try Again. Logs: `/tmp/opencode/connect-refusal-full-vitest.log`, `/tmp/opencode/connect-refusal-full-tsc.log`, `/tmp/opencode/connect-refusal-full-eslint.log`, `/tmp/opencode/connect-refusal-next-typegen.log`, `/tmp/opencode/connect-refusal-post-typegen-tsc.log`. Typegen emitted only the existing Sentry deprecation warnings from unchanged `next.config.ts`.

## Work Phase 6 — ADR, C4, runbook, legal, in progress 2026-12-20

- Starting from committed Phase 5b `d4ae2ad56c`. Flip ADR-350 to accepted with the final permission/runtime amendment, update and regenerate C4, document suspension/offboarding timing, obtain CLO scope and copywriter rulings, run the full-diff GDPR gate, and file the remaining milestone follow-ups.
- ADR-350 and both C4 sources are updated; the generated LikeC4 JSON is renderer-produced. Main-session C4 verification passes 13 count-parity checks, 4 freshness checks, 23 renderer assertions, 15 producer checks, 76 Bun tests / 170 assertions, and 37 Vitest tests. ADR `accepted` records the intended merge state, not a merged/deployed claim.
- The offboarding runbook now suspends with customer-only credentials before uninstall/revocation, verifies refusal read-only, requires redeploy health before clone reaping, and preserves premature-revocation and erasure ordering. It links #14422 and records #14380 as pending; installation identifiers stay out of committed evidence. Runbook lint, Markdown lint, and `git diff --check` pass.
- All required follow-ups are open in milestone "Phase 4: Validate + Scale": #14420, #14421, #14422, #14425, #14426, #14427, #14428, #14429, and #14430. Titles, states, and milestones were read back with `gh issue view`.
- Legal scope edits use `https://github.com/customer-terms/github-data-protection-agreement` and DPF and/or SCCs Module 2 or Module 3 as applicable. Public vendor text is limited to operator/legacy roles and asserts no customer-App Jikigai-sub-processor role. Schedule 2 no longer asserts customer-direct contracting; Article 30 has an append-only customer-App amendment. DPA acceptance, role, DPF coverage, and applicable module remain unverified; Gate A signature stays blocked and `P-4` stays reserved.
- Legal verification passes sub-processor parity (15/15), 31 parity mutations, 46 legal Vitest tests, 23 normalisation cases, 57 register assertions, 68 Article 30 reverification cases, 394 encryption-posture cases, the live encryption sweep, legal-corpus truth, scope placement, SHA pins, Markdown lint, and `git diff --check`. The mirror-drift ratchet passes with its pre-existing date warning tracked by open #7465; DEP0205 is the known toolchain warning.
- Refusal copy review returned no blocking changes. F1b/G2a remain open and block PR-ready. No push, ready, or merge is claimed.

## Work Phase 6 — full-diff GDPR adjudication, 2026-12-20

- The complete-diff heuristic pass examined 173 paths and found no schema/migration or Article 9 issue. Adjudication confirmed one stored-binding promotion bypass, now fixed in `resolveEffectiveInstallationId`: the STORED assertion precedes every account/owner probe and stays outside the fail-soft catch. Its nine focused tests pass, including unbound STORED + bound OWNER with zero probes/fallback. The `repos` throttle allegation was false under S12; webhook drop-log and malformed-payload allegations were false under the plan.
- Ordinary duplicated account fixtures now use synthesized IDs or `DOGFOOD_ACCOUNT_IDS[0]`; the intentional production declaration and required exact pin are unchanged. Eight focused files / 120 tests and TypeScript pass; the redacted literal scan finds only allowed production/pin/documentation occurrences.
- Unrelated synthetic-boot suites stub only the relevant binding assertion while preserving actual exports and dedicated refusal tests. Verification passes 21 files / 230 tests, then 16 files / 420 tests; related graphs pass 119 files / 1,748 tests for agent-runner and 131 files / 1,895 tests for effective-installation resolution.
- CTO S14 records the cache/telemetry ruling: S10 classifications and process-lifetime refusal dedup remain; physical expired-entry retention and the absence of size bounds are documented, not hidden. Raw `workspaceId` remains in existing typed telemetry, not webhook drops. Malformed-`unbound` expiry, cross-key independence, and all owner-pre-filter canary cases pass in 64 focused tests.
- The first approval-mutation battery was void because its unmodified allowed-tools control failed 48 tests. The suite-local binding isolation fixed that control (48/48). The final full battery then passed: 432 mutants selected, 426 killed, 4 documented equivalent survivors, 2 documented residual gaps, 0 unresolved, and all 925 checks passed. Route-level throttle evidence is complete: five focused files / 41 tests and TypeScript pass, with detect/install/setup/create each returning the shared 429 on request six before any DB/GitHub/write work. F1b/G2a, #14380, Gate A signature, and `P-4` remain open; no push, ready, or merge is claimed.
- The post-ADR legal sweep is complete; older research/audit claims remain historical and the new customer-App text stays pending. The affected selector chooses 414 of 882 registrations. Its Bun 1.4.5-versus-1.4.4 warning is an unchanged environment mismatch (`.bun-version` and lockfiles are untouched); `npx --yes bun@1.4.4 --version` verified the pinned runtime for the final gate.
- Secret-scan arbitration: the base-config scanner flagged a Pencil `fileToken` document UUID, not a credential. The finding commit already carried the exact path/line allowance and was unpublished; a head-config scan of the same 15 commits reported zero findings. The operator accepted the existing allowance on 2026-12-20, with no history rewrite or rotation. No document ID is recorded here.
- The first full affected attempt used an `npx -p` wrapper that broke nested Eleventy invocations and was stopped intentionally after provisional red suites; it produced no verdict and is not evidence. A direct pinned-Bun path now reports 1.4.4 and Eleventy 3.1.5 successfully. Reproducible harness/census failures are being isolated from contention-only timeouts before the rerun.
- Isolated diagnosis fixed five API/customer-binding mocks and the disconnect logger export. Two census harnesses now reuse immutable scan products without changing importer membership or mutation coverage. Main-session combined verification passes 9 files / 165 tests; decide-boundary passes 61/61, destroy-ask passes 102 mutants / 114 checks, and c4-render-boundary passes 10/10. The ambient `git-auth` failure remains #13950, not a new regression. The direct affected rerun uses two workers because other worktrees are running gates.
- Final GDPR re-check covered 214 paths and found no new issue. AP-02, drop-log, fixture, and throttle findings are closed; S10/S14 cache and typed-telemetry residuals are documented; only the external Chapter V/Gate A hold remains open.
- The direct affected run returned rc=1 with 261 passed / 5 failed and 148 suites declined at the 14,400s ceiling, so it is not green or complete. Orchestrator passes 616/616 in isolation. Mutation sandboxes moved inside the registered checkout after the orphan-reaper path was identified; the new guard passes 107/107, home-census passes 23 mutations with hardlinks intact, and destroy-ask passes 102 mutants / 114 checks with no restore failure. The full approval battery and infra-coverage rerun remain in progress. Fixture-baseline regeneration must wait until every mutation sandbox has exited; an earlier write raced an active sandbox and will be rerun.

## Work Phase 7 — resumed 2026-12-21

- Resumed after prior session exhausted credits. Verified prior registered-sandbox full approval mutation battery completed with `rc=0` (`mutants selected=432 killed=426 equivalent-survivors=4 residual-gaps=2 unresolved=0; checks=925 pass=925 fail=0`).
- Verified zero active/leftover mutation sandboxes and re-ran ratchets: `fixture-relative-assert.test.sh` 63/63, `fixture-dir-operand-assert.test.sh` 71/71, `ci-webplat-mutations-skip.test.sh` 107/107, `guard-vacuity-floor.test.sh` 32/32, `lint-shell-trace-credential-refusal.py --changed --base origin/main` 0/7, `lint-shell-capture-exit.py` 0/2233, `lint-infra-no-human-steps.py --changed --base origin/main` 0/7.
- Verified builds and core suites: `tsc --noEmit` rc=0, `next build` rc=0, `build:server` rc=0, `bootstrap-customer-github-app.test.sh` 40/40, `terraform-target-parity.test.ts` 627/627, `c4-count-parity.test.sh` 13/13.
- Ran all 110 touched Vitest suites plus C4 and CSRF coverage (112 files / 2,703 tests): 110 passed; 2 timed out at 16s under parallel CPU contention (`github-app-kind-isolation.test.ts` and `email-triage-tools.test.ts`). Memoized `sourceFiles()`/`sourceText()` and hoisted `APP_KIND_CALL_RE` in `github-app-kind-isolation.test.ts` (now passes in <5s); both suites pass 29/29 in isolation.
- Live F1b/G2a check confirmed `permissions.members` is still `null` and `soleur-customer` has zero org installations on `jikig-ai`; F1b/G2a remain open holds blocking PR-ready.

## Review Phase — 8-seat panel on `ef9a517661`, 2026-12-21

- Rebased cleanly onto `origin/main` (`d9692fff4d`), regenerated `model.likec4.json`, verified post-rebase `fixture-relative-assert` 63/63, `c4-count-parity` 13/13, 35 legal suites (1,015 tests), and head-config `gitleaks` (0 leaks); pushed draft PR #14324 (`ef9a517661`), where all 64 non-draft-skipped CI checks passed (`test` aggregate skipped solely due to `draft-light`).
- Ran dual `review-scan-gate.sh` (plugin + repo: `ok`, `files=174, scanned=10, unscannable=0`), `format-lint-gate.py` (`PASS`, 3 projects), and an 8-seat parallel review panel (`security-sentinel`, `user-impact-reviewer`, `observability-coverage-reviewer`, `test-design-reviewer`, `architecture-strategist` + structural enumeration, `data-integrity-guardian`, `typescript-reviewer` + `code-quality-analyst`, `performance-oracle` + `code-simplicity-reviewer`).
- Resolved all P1/P2/key P3 findings inline:
  - `agent-on-spawn-requested.ts`: enforce `assertCustomerInstallationBound(install)` even when `metadata.repo_url === null` before `messages.create`.
  - `cc-dispatcher.ts`: move `assertActiveWorkspaceBound` ahead of `messages.insert` and `persistAndDownloadAttachments`, and call `closeCcConversation` before `reportDispatchSoleurGoError`.
  - `app-private-key.ts`: add `AppCredentialsMissingError` + `op: "app-credentials-missing"` Sentry mirror, partition `pemShapeWarned` by kind, decouple `appCredentials("customer")` from malformed `GITHUB_APP_ID`, pass `envName` to `readAppId`.
  - `customer-bindings.ts`: encapsulate `isAllowedCustomerAccountId`, add in-flight promise coalescing, `redirect: "manual"`, non-200 `response.body.cancel()`, `account: null` → `op: "installation-parse"` mirror, and `_resetCustomerBindingStateForTesting()`.
  - `github-app.ts` & `reachable-installations.ts`: `_resetTokenCacheForTesting()`, `#8629` plain-object `reportSilentFallback` in `getAppSlug`, `verifyInstallationOwnership` maps `InstallationNotBoundError` to 403 `not-bound`, rethrow `InstallationNotBoundError` in `checkCallerRepoWriteAccess`/`checkCallerCanCreateRepoUnder`/`checkRepoAccess`/`checkFoundInstallationReachable`, prevent unbound personal install from shadowing a bound org install in `findInstallationForLoginDetailed`.
  - `agent-runner.ts`, `github-customer/route.ts`, `github-customer-pipeline.ts`, `verify-signature.ts`, `webhook-draft-ci-run.ts`, `repo-bind-rate-limit.ts`: handle `InstallationNotBoundError` from `session-sync`, fix `#8629` `inngest-send`/`inngest-send-push`/`draft-ci-lookup` Sentry mirrors, reject JSON `null`/non-object webhook payloads, add `reason` to owner pre-filter drop log, `log.info` for post-binding drops, safe `reader.cancel().catch`, `Retry-After: 60` on 429.
  - UI & routes: remove mount `no_github_identity` auto-redirect in `connect-repo/page.tsx`, handle `installation_not_bound` in `use-reconnect.ts`, catch `InstallationNotBoundError` in `today/[id]/undo`, `install`, `detect-installation`, `create`, and sanitize background clone `repo_error` in `setup`; switch `scripts/recheck-repo-bindings.ts` from `"ops"` to `"customer"`.
  - Shell & tests: fix `SC2071` in `scripts/bootstrap-customer-github-app.sh:65`, add mutation sandbox patterns to `.gitignore`, add Guard 1 Row 4 mint-path censuses + T10 per-mint table + `test/helpers/mock-github-app.ts`, fix vacuous T43 middleware passthrough assertion, add shorthand `cwd` + `app/`/`lib/` + normalized relative imports to `session-llm-egress-census.test.ts`, add `upsert`/`insert` to `workspace-repo-writer-census.test.ts`, memoize all three census suites, and update ADR-350 + `compliance-posture.md` header.
- Post-fix verification: `shellcheck` rc=0, `bootstrap-customer-github-app.test.sh` 40/40, `tsc --noEmit` rc=0, ESLint rc=0, `lint-subprocessors-parity.py` 15/15, `lint-encryption-posture.py` 28/33 PASS, 27 targeted Vitest suites rc=0, and 64 broader regression suites (1,056 tests) rc=0.
