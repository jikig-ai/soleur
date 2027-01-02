# Session State

## Work Phase

- Plan file: `knowledge-base/project/plans/2026-10-26-fix-codex-notice-rights-and-retention-plan.md`
- Status: plan structure and signoff records updated; plan review, implementation, legal clearance, qualification and shipping gates remain pending

### 2026-10-23 delivery and runner follow-up

- Notice marker recovery now works after reconnect using only the original
  nonce. The replacement-session path sends no new notice, turn, or provider
  request. The service marker locks the current run and conversation, checks
  owner, Codex engine, generation, membership epoch, nonce issuance, and prior
  consumption before setting `delivered_at`; tenant acknowledgment remains the
  only consume path. Marker recovery is shared while in flight and bounded.
- The runner now assembles every migration input fully before invoking psql, so
  a failed `cat`, `sed`, or SQL suffix producer cannot commit partial output.
  The migration 165 disposable fixtures now include the real guard tables and
  cover unsupported/null modes, tied latest runs, and a concurrent owner write.
- RED/GREEN: the final focused handler/migration/RLS set passed 43/43, including
  disposable PostgreSQL checks. Migration-ledger producer-failure tests passed
  5/5; scoped TypeScript passed; scoped ESLint had zero errors and the same
  three pre-existing fallthrough warnings. Semgrep scanned the nine changed
  production/test files with 235 rules, zero findings, and no parse errors.
- The full offline runner-admission tests still refuse the changed runner hash
  until independent review; the immutable historical blocked-runner fixture is
  pinned separately and is not executed. No shared database, provider, or
  production action occurred. Exact-head review, resync, CI, legal, runtime,
  authenticated QA, preflight, readiness, merge, and shipping remain pending.

### 2026-10-23 independent-review follow-up

- Independent review found that migration 170's committed grant revocation ran
  after fallible SQL assembly, leaving legacy 169 grants open if assembly
  failed. The barrier now runs before assembly; migration application still
  starts only after the complete SQL unit is prepared. Failure tests verify the
  revoke ran while no migration apply was attempted.
- Deployment review also found an ambiguous acknowledgment-commit gap. The
  handler now checks tenant acknowledgment state after an unsuccessful or
  ambiguous consume response, confirming a durable acknowledgment without
  replaying provider work. Replacement sockets can recover the confirmation
  after the issuance has already been consumed. A SQL case now reissues a
  synthetic nonce beside an existing acknowledgment to isolate the marker's
  consumed-ack refusal check.
- RED/GREEN on the follow-up: the new runner barrier cases and committed-ACK
  response-loss case failed before their implementation changes. The focused
  handler/migration/RLS/UI set now passes 44/44; runner producer tests pass
  5/5; TypeScript passes. ESLint has zero errors and three existing handler
  fallthrough warnings. The runner identity must be reviewed again after this
  update; SHA-256 is `4922a24ef83d13acb5a8cab2eaa0873909e78b9746889668fda8f62ddd196df3`,
  and no pin was changed. `test_rehearsal.py` ran 8 cases: 6 passed and the two
  reviewed-runner identity assertions refused this new hash as intended.
  Semgrep scanned nine changed production/test files with 235 rules, zero
  findings, and no parse errors. Main is 13 commits ahead of the prior feature
  base, and resync plus exact-head CI remain pending.

### 2026-10-23 resumed continuation

- CTO ruled that migration ledger compatibility must fail closed for legacy
  rows 143–145 when renamed rows 163–165 are absent; shared-dev reconciliation
  must treat legacy 145 and renamed 165 as forward-only. The runner now reports
  the exact legacy/new mapping before applying the renamed chain, and the
  reconciliation scanner/writer protects both names. No database reads or
  writes were performed for tenant integration; a live mapping dry run and
  separately authorized reconciliation remain required.
- PR migrations 143–152 and their focused tests were renumbered to 163–172 to
  follow current main. The member-facing provider acknowledgment now says only
  the resent and later messages go to the selected account; saved conversation
  history is not transferred.
- Verification on this continuation: migration parity 267/267; focused UI and
  migration tests 81/81; migration integration tests 11/11; typecheck,
  migration-ledger unit tests 4/4, RLS posture tests 29/29, and `git diff
  --check` passed. Changes are not yet committed or pushed.

### Errors

- An initial multi-file patch did not match the current RPC upsert clause, so `apply_patch` applied none of that patch. The exact migration and source ranges were reread, and the change is now split into smaller edits.
- A WebSocket test suite currently verifies synthetic Codex bridge composition through real handler branches, but production runtime composition intentionally fails closed: no live App Server launcher is supplied, managed credentials are not composed, and egress evidence is unverified.
- No Inngest consumer reads `engine_run_id`; `cron-daily-triage`, `cron-bug-fixer`, and `cron-content-generator` execute specialized Claude prompts. Keep Codex routine binding rejected.
- Durable native thread checkpoint/restart, client-turn idempotency, actionable approvals, usage persistence/presentation, actual transport egress, and provider lifecycle parity remain unimplemented or unverified.
- The authorized Soleur Workspace owner relationship was read-only verified. No valid OpenAI API key was present; no provider request or flag mutation was made.
- The owner confirmed on 2026-09-28 that changing Codex auth mode must affect existing conversations. Updated plan review found that switched conversations use each resumer's own user-scoped key, not the workspace owner's key; missing keys must fail closed. The switch must preserve transcript context, clear old provider recovery state, fence stale requests/checkpoint writes, and affect only an explicit auth-mode change (not an engine change). Codex is settings-selectable while execution rollout remains off; choosing it does not change the persisted workspace default.
- Workspace-wide Codex auth-mode rebinding remains dashboard-only in this rollout. The live `cc-dispatcher` exposes no platform MCP tools, and this operation needs an explicit owner confirmation; an agent equivalent remains deferred until the platform-tool allowlist supports the same identity, scope, and confirmation checks.
- The CLO assessment recorded separate PENDING/no-authorization dispositions for API-key and managed modes; neither qualifies for an internal synthetic cohort yet.
- The first bounded full suite exposed a DSAR allowlist completeness failure for migration 143. Added scoped attempt/checkpoint export metadata, then reran the full suite successfully: 15,315 passed, 385 skipped, 1 todo.
- Local Supabase migration probe initially caught a PL/pgSQL CASE-expression syntax error; the migration was corrected and then passed apply, duplicate-key/state-transition/erasure checks, and rollback on the loopback-only local database. No production migration was applied.
- The public repository check caught the owner's email in an uncommitted qualification edit; it was removed before staging and a learning was added.
- A shell inventory probe returned nonzero from a trailing `&&`; it was rerun with valid syntax.
- An early direct full-suite invocation was interrupted with exit 130 after fixture log volume overwhelmed the terminal; the captured rerun completed, and 130 was not a suite verdict.
- `db:status` returned 127 because `supabase` was absent from PATH; `npm exec --package=supabase` recovered the CLI and exposed the stopped local stack.
- The first async question-tool call used the wrong field name; the request was retried with the active `{title, options}` schema.
- One path probe guessed the rollout record directory from the plan slug; the actual `session-state.md` lives under `feat-one-shot-codex-web-live-paths/`. A broad inventory was noisy; scope `rg --files` to the known feature-spec directory before searching filenames.
- A plan-context search referenced `spec.md`, but this feature spec contains only `session-state.md` and `tasks.md`; the branch plan correctly records that no `spec.md` exists.
- Pencil automatic setup failed while building the optional headless adapter's `sharp` dependency (`Please add node-addon-api to your dependencies`). The installed Pencil CLI was detected, but this session has no Pencil MCP tools.
- The owner-settings browser navigation redirected to `/login`; no sign-in code was sent and no credentials were entered or exposed.
- Two implementation subagents hit the Codex usage limit; their incomplete findings were independently checked against source before proceeding.
- The current-main session-start cleanup could not pull because this worktree has uncommitted changes. It safely skipped the pull; a bounded `git fetch origin main` updated the ref to `ec5b2fcede99602edfee43961d77e4dd5677fb10` for deliberate reconciliation.
- An initial focused combined test run failed because the resumed-WebSocket synthetic stream ended without a terminal event. The fixture now emits `completed`; the same focused set passes 120/120.
- The TOM-4 mutation test first removed one trigger where a second trigger shared the same WORM function, so the gate correctly remained green. The mutation now drops a uniquely attached function and proves assertion 24 fails.
- Pencil format validation is unresolved: installed `@pencil.dev/cli@0.2.9` does not read the committed format 2.18 wireframe. Installing `@pen.dev/cli@0.3.9` failed during `sharp` setup (`Please add node-addon-api`), and the retry ended after repeated tar `Unknown system error -122` errors. No wireframe or screenshot was changed.
- One read-only discovery command ended with a dangling `&&` and returned shell syntax error; it was rerun successfully without the extra operator. An attempted fixture cleanup command using `rm -rf` was rejected by the shell command guard; no files were removed by that attempt.
- The resumed `test/ws-resume-by-context-path.test.ts` synthetic Codex stream failed the new terminal-status contract; the fixture now emits `completed`, and its full 14-test file passes.
- The first refreshed CI RLS run rejected a lifecycle object because the test supplied `JSON.stringify(...)` as a text parameter, which PostgreSQL cast to a JSON string scalar. Replaced it with `t.json(...)`; a local driver probe confirms `jsonb_typeof` is now `object`, and the refreshed CI RLS job passes.
- The rename guard detected a historical mainline rename inside an old merge commit. The feature branch was collapsed onto the latest main tree as one reviewable feature commit, removing that unrelated merge history; the refreshed rename-guard job passes.
- The affected local `bun-test` hook was explicitly excluded after the full run exceeded 50 minutes and the user approved relying on CI. Focused Codex tests, typecheck, server build, and all other applicable pre-commit hooks passed; required CI remains the full-suite gate.
- A search included a nonexistent `apps/web-platform/app/api/routines` path; the repository search reported that path absent. The current `runRoutine()` callers were then enumerated from existing server and dashboard route paths.
- One `apply_patch` hunk for the learning file omitted a `+` prefix and was rejected without changing the file; the patch was reread and applied correctly.
- An inspection guessed the affected runner lived at `scripts/test-all-affected.sh`; that path does not exist. The failing regression was traced through the tracked `scripts/test-all-affected.test.sh` fixture and current main's fix.
- A PR-check `jq` filter had incorrect pipeline precedence and tried to index a string; parenthesizing the name predicates fixed the query. The unfiltered `gh pr checks --watch` repeated the full check list and exceeded the output budget; it was stopped and replaced with bounded status queries.
- `gh pr view --json ... checks` returned `Unknown JSON field`; the supported field is `statusCheckRollup`. Recovered using the field list from the CLI error; the existing field-query guidance is updated in `knowledge-base/project/learnings/build-errors/2026-09-28-worktree-paths-and-issue-body-pretool-hook.md`.
- The initial pre-existing-CI issue command was blocked because it omitted the required milestone and attempted to write the body and create the issue in one shell call. Followed the separate-body-file and filing-exit contract, filed #10880, and verified it is OPEN.
- `gh run list --jq` rejected a jq `--arg` option; recovered with the CLI's exact `--commit <sha>` filter and recorded the command shape in the existing field-query learning.
- `python -m ruff` failed because Ruff is not installed in this Python environment; the isolated `uvx --from ruff ruff` invocation passed, per the existing qualification-path learning.

## Verification as of 2026-09-27

- Focused conversation, persistence, migration, and DSAR suites: 58 tests passed; legal-document suites: 43 tests passed.
- Full Web Platform suite: 1,163 files passed, 55 skipped; 15,315 tests passed, 385 skipped, 1 todo.
- `tsc --noEmit`, server build, legal SHA guard, legal mirror-drift ratchet, and migration FK precondition lint passed. ESLint reported three existing `ws-handler.ts` fallthrough warnings and no errors.
- Production runtime qualification, API-key and managed Web matrices, eligible routine consumer, and mode-specific authorization remain blocked or incomplete as stated above.

### Decisions

- Write failing tests through the real WebSocket and routine/Inngest paths first.
- Implement ADR-233 durable turn attempts, event sequences and protected checkpoints before qualifying multi-turn execution.
- Enforce egress at the actual App Server boundary, with separate API-key and managed qualification.
- Require mode-specific CLO disposition before any corresponding cohort change.
- Preserve fail-closed behavior where the real runtime or a routine consumer is absent; synthetic handler tests do not count as live qualification.
- Keep the PR draft until independent review, remaining code gaps, and mode-specific authorization gates are resolved; no flag or customer-processing state has changed.
- A workspace owner changing Codex auth mode updates existing Codex conversation runs, while the engine ID remains stable. Clear old-account recovery handles before dispatching with the newly selected credential source. Do not update Claude bindings or routine runs.
- An automatic auth-mode fallback caused by changing the selected engine must not be treated as an explicit auth-mode change or rewrite existing Codex bindings.
- Keep the visible workspace default distinct from local Codex settings selection; the settings-only Codex choice must not imply that new conversations will dispatch to Codex.
- Persist Codex auth mode separately from the active workspace default so reopening settings restores the mode applied to existing Codex conversations.

### Components Invoked

- `soleur:one-shot`, `soleur:plan`, `soleur:deepen-plan`, `soleur:spec-templates`, `soleur:gdpr-gate` advisory, and conditional CPO/CTO plan review.

## Verification as of 2026-09-29

- Previously completed focused Codex/legal Vitest set: 10 files and 120 tests passed, including two disposable-local-PostgreSQL migration/RPC cases and production-composition fail-closed boundary tests; both test databases were dropped. Separate Codex rebinding-focused tests passed 43/43, and the resumed-WebSocket file passed 14/14. `tsc --noEmit`, server build, legal SHA/mirror guards, migration FK precondition lint, and dev-ledger parity (256/256 at that point) passed.
- The complete local Web Platform suite is intentionally skipped at the operator's direction; prior full run passed 15,315 with 385 skipped and 1 todo. Current local verification for the review fix: `scripts/check-tom4-rls-posture.test.sh` passed 16/16 mutation cases, including the new disabled-WORM-trigger case; the posture gate passed 24/24 assertions; `git diff --check` passed. No current full-suite result is claimed.
- Current `origin/main` is `9198fc924292f7f92bee00b17749ba223b0d7bcf` (PR #9220), merged into the feature branch at `5bec1bcde1d527c747b6f380e18319f6beb8cb4d`. Latest pushed feature head is `39868fc638766dc2e4e982e3e95deb0bb9c0e192`. PR #9051 remains draft and blocked.
- CI on the earlier pushed head `131a7351a7ec7fd4a8cf0e951e088d582144b6d7` failed tenant migration-ledger parity because shared dev has orphaned `144_codex_auth_mode_rebind.sql` while this PR owns ordinal 145. No shared database mutation was made. Two smoke jobs failed the pinned Gitleaks 8.24.2 archive checksum; the pin is still present on current main and has not been changed. A fresh full CI run on the merged head is still required.
- Full CI on pushed head `c29eabcf71413fc8647c11dc7c5af99d5c293a90` passed `test-bun`, both Web Platform shards, all heavy script shards, six of seven regular script shards, build, E2E, RLS fuzz, CodeQL and other security checks. Regular script shard 3/7 failed because two `test-all-affected` assertions expected `tests/hooks/incidents` in the always-on selection (`s1`/`s2` reported `ran=0`). Current main's merged PR #9220 removed those two stale assertions; main has now been merged locally to the feature branch and CI must rerun on the new head. The tenant-integration parity check also failed on the orphaned migration described above.
- The complete CI test matrix passed on pushed head `39868fc638766dc2e4e982e3e95deb0bb9c0e192`: all seven regular script shards, all three heavy script shards, both Web Platform shards, `test-bun`, build, E2E and other code/security checks succeeded. Only `tenant-integration` and its required aggregate failed, both at the same shared dev-ledger parity refusal. PR #9051 is `BLOCKED` and remains draft; no admin merge was attempted because required CI is red and runtime/CLO qualification gates remain open.
- A dry run of `dev-ledger-reconcile.yml` for PR #9051 made no database changes and refused reconciliation: the paired down migration for `143_agent_engine_attempts.sql` is destructive/CASCADE while two later rows exist (`144_pending_checkout_sessions.sql` and `144_codex_auth_mode_rebind.sql`). Its diagnostic was posted to the PR. No `--execute` or `--allow-later-rows` dispatch was made.
- Doppler dev_scheduled names-only check found no secret names containing OPENAI or CODEX. No API key or managed credential was available, no provider request was made, no feature flag changed, and both CLO dispositions remain PENDING/no authorization.
- The reviewed persistence, terminal-attempt, auth-mode UI state, WORM disclosure/provenance and migration-lock findings are addressed. Repeated run/binding reads were reduced and covered by focused tests. The migration posture guard now models enabled/disabled WORM triggers; its new mutation test was shown red before the implementation and passes now. The real WebSocket test pins the auth mode/generation sent to the attempt-admission RPC and verifies stale-generation rejection emits no stream or Claude call; removing the fixture generation made both Codex-path tests fail, then restoring it passed the focused file 8/8. The push hook's Web Platform typecheck also passed.
- `runRoutine()` still rejects non-Claude persisted bindings, and no scheduled Inngest consumer reads `engine_run_id`; current scheduled crons have specialized Claude behavior and none is an eligible Codex routine. Do not synthesize routine semantics.
- The settings auth-mode mutation intentionally remains an authenticated owner UI/API action: it changes credential routing workspace-wide and already requires affected-count/provider/billing confirmation. Agent-tool parity is deferred until the same identity, scope and confirmation contract can be provided; this disposition is recorded in `decision-challenges.md`.
- Review panel, review trailer, screenshot QA, runtime composition, a qualifying routine consumer, separate API-key/managed synthetic Web matrices, and mode-specific CLO dispositions remain incomplete. Latest code-quality review found no actionable quality issues; test-design rated coverage 7.6/10 (B) and its handler-generation finding is resolved; latest Semgrep scan of 30 changed TS/JS files ran 218 rules with zero findings. No authorized runtime API key or managed synthetic credentials were available; no provider request or feature-flag change was made. Keep the feature default-off and customer processing blocked.

## Verification as of 2026-09-29 continuation

- The operator identified the authorized synthetic workspace as “Soleur Workspace” and confirmed browser sign-in. The headed browser session subsequently showed the sign-in page, so credential readiness could not be verified. No credential value was read, no provider request was made, and no runtime qualification is claimed.
- The operator clarified that neither API-key nor managed mode has CLO authorization yet. Both mode-specific dispositions remain PENDING; no cohort or feature flag may change.
- Current main advanced to `b1ad9fb0d6d5fee88f553791fd3604b5e0d4b34d` (#9201). It was merged without conflicts into `feat-one-shot-codex-web-live-paths`; the merge adds unrelated current-main Inngest pin and architecture updates. A fresh CI run is required for the new head.
- Before resync, all code/security checks on `1c772267229889f913a55c3c666c47b1ebe5d4fa` passed, including all seven script shards, all three heavy shards, both Web Platform shards, build, E2E, RLS fuzz and CodeQL. Only `tenant-integration` and `tenant-integration-required` failed, both at the shared dev migration-ledger parity refusal. PR #9051 remained draft and `BEHIND`; no merge was attempted.
- An agent-browser snapshot attempt was blocked by the credential-redaction hook because the command shape was not accepted as routed through the redactor. No unredacted snapshot was captured. Subsequent browser output used the approved redactor pipeline.
- CI completed on `80cec9301000dc869288cf1b9671652f41e52b97` with all code, security, and test checks passing. Only `tenant-integration` and `tenant-integration-required` failed on the same orphaned `144_codex_auth_mode_rebind.sql` parity violation. PR #9051 remains draft and blocked; no merge or shared database mutation occurred.

## Verification as of 2026-09-29 latest-main resync

- Current main `37bbb82361c086a1e907ed87b521e3687728b816` is an ancestor of the feature branch. Latest pushed head is `b712c4d6feee97fe850a1603abb23520c2ac4991`; GitHub PR #9051 now reports that head and base correctly.
- All 89 check runs on `b712c4d6feee97fe850a1603abb23520c2ac4991` completed: 87 passed, with only `tenant-integration` and `tenant-integration-required` failing on the dev migration-ledger parity check for orphaned `144_codex_auth_mode_rebind.sql`. RLS fuzz passed. An earlier run on head `814c2c2f04b0f2b05c46378c0cd1f40fafa685df` had an RLS test deadlock while dropping `conversations_engine_binding_state_insert`; it did not recur on the current head.
- The operator said they logged into Slack; that does not verify the Soleur workspace browser session or Codex runtime credentials. Both CLO dispositions remain PENDING, and no provider calls or feature-flag changes occurred.
- The required session-start `cleanup-merged` ran successfully. A previous sandboxed session could not acquire its cleanup lock because `.git` was read-only; no cleanup occurred then. The root `.mcp.json` hash matches `origin/main:.mcp.json`, so no refresh write was needed.

## Verification as of 2026-09-29 tenant-parity repair

- CI on `d651afc5110e8474d75d8d669631c48fcabe51b6` confirmed the only required failure was tenant-ledger parity: dev has `144_codex_auth_mode_rebind.sql` at blob `be38bcb39d313de4e24ba44f02cdb47aebc3f00b`, absent from the PR tree. All other reported checks passed.
- Restored that exact migration blob as `144_codex_auth_mode_rebind.sql`; changed `145` to apply only its follow-on schema/function delta and changed `145.down.sql` to restore the `144` schema and function contracts without dropping `144`'s generation columns.
- Added a Git-blob identity regression and adjusted the SQL extractor for `CREATE OR REPLACE`. Focused tests passed: 2 files, 7 tests, including disposable PostgreSQL tests. Migration immutability lint and `git diff --check` passed. The operator-authorized local affected-suite hook was stopped after running over 20 minutes; rely on fresh CI for the full suite and tenant-integration.
- Current `origin/main` is `f1d1dc017fb7822a424fd0c7e9e62190013fa8b6`; it has been merged into the feature branch after the repair. The latest repair commit still needs to be pushed.
- The repair did not write to shared dev or prod. CLO dispositions remain PENDING for both modes; no provider request or feature-flag change occurred.
- Session errors and recovery are recorded in `knowledge-base/project/learnings/workflow-patterns/2026-09-29-ledgered-migration-repair-starts-from-applied-blob.md`.

## Verification as of 2026-09-30 continuation

- All PR #9051 checks completed successfully on head `e37a7ab5d11de3e715cfa95d6e83e1e426957d84`, including `tenant-integration`, `tenant-integration-required`, the aggregate `test` check, all script shards, Web Platform shards, build, E2E, and security checks. That green head predates the latest main commit and does not cover the resync below.
- `origin/main` advanced to `41304fc887` (#9238). A clean merge into the feature worktree produced local head `12852ff7bd0eaa1036f923a3a7a56941715dd12c`; it has not been pushed yet. The PR still points at `e37a7ab5d1` and reports `BEHIND` until the new head is pushed and fresh CI completes.
- `pencil-setup --auto` exited 1: the CLI was detected, but its headless authentication failed; this Codex session exposes no Pencil MCP tools. The member history-transfer UI and its required wireframe remain blocked. The setup script printed `/home/jean/.local/node_modules/.bin/pencil login`; no credential was read or entered.
- No review panel or QA has run on the resynced head. PR #9051 remains a draft. Both mode-specific CLO dispositions remain PENDING/no authorization; no provider request or flag change occurred. Do not merge before the review, QA, member history acknowledgment, synthetic qualification and CLO gates are resolved.
- A diff check caught an extra terminal blank line in the check-run SHA learning. The working copy was corrected; the initial range check was against committed `HEAD`, so use `git diff --check origin/main` for the current working tree and `git diff --cached --check` after staging.

## Verification as of 2026-09-30 second main resync

- Current `origin/main` advanced again to `6d27cd17da6934c6c1eb5da2a931167cd56e3250` (#9236) while review preflight was running. It merged cleanly; local feature head is `80599b9279684f5d6553b02939fb3830dd7bf23d` before the documentation commit for this resync.
- The `e37a7ab5d1` CI result is still green for its exact head, but neither resync merge nor the subsequent documentation commit has fresh CI yet. Fetch and verify main ancestry immediately before push; then review the exact pushed head.
- The latest review setup has not spawned agents. The Pencil authentication/wireframe blocker and pending CLO/qualification gates above remain unchanged.

## Verification as of 2026-09-30 continuation

- Resumed local HEAD is `f4a807947baded5b182aaa014d1f083b2d70e5a4`, one commit ahead of pushed PR head `8ff2d25612a0aa5a78704eefb6e716fa30996829`. The PR still points at `8ff2d25`, targets base `4357d2722a870edee22c256f6157c9dfba7c392b`, and reports `BEHIND`. `origin/main` has since advanced to `37a06647a0845266806426346ea98b948f0e35df`; it must be merged before the next push.
- The latest completed tenant check on pushed head `8ff2d25` passed. Its earlier failure class was the shared dev migration-ledger mismatch for missing migration 144; the exact applied migration was restored in the feature tree. No shared database write occurred.
- The remaining failures on pushed head `8ff2d25` are two TOM-4 script shards and both Web Platform shards. The shard failure is caused by the new TOM-4 trigger model discarding `UPDATE OF` event coverage and rejecting an unrelated conditional application trigger. Local edits now count restricted UPDATE events for WORM coverage, limit conditional-WORM findings to WORM functions, and add MB-28 for the non-WORM trigger case. Bash syntax, embedded Python syntax, and `git diff --check` pass; local test suites remain skipped at the operator's direction, so this correction has not yet been test-verified.
- The local unpushed `f4a8079` fixes the prior Web Platform abort/lifecycle assertion failures. It also adds a failing real-handler requirement for per-member Codex history-transfer acknowledgment, but the acknowledgement persistence/response path is still not implemented. Do not push a knowingly red CI head; implement that fail-closed protocol and its client surface, or keep the PR draft and record the concrete blocker.
- The existing `.pen` file contains owner confirmation and member history-transfer acknowledgment screens, but Pencil CLI authentication is unavailable in this Codex session and screenshot QA is still pending. API-key and managed CLO dispositions remain PENDING/no authorization; no provider request or flag change occurred. Do not merge until required CI, design/screenshot QA, review, runtime qualification, and both mode-specific CLO gates are resolved.

## Verification as of 2026-09-30 CI continuation

- Pushed head `6931658f1a051cbe197a8eff8475ded312202a0b` includes the TOM-4 parser correction and latest-main merge. Bash guard fixtures, Web Platform build, CLA check, and one Web Platform shard passed. The other Web Platform shard failed on the new acknowledgment acceptance test.
- `tenant-integration` also failed because it runs the broader Vitest batch: 5,695 tests passed, 1 failed (`ws-handler-codex-production-boundary.test.ts`, switched conversation acknowledgment). The handler returned a generic error instead of the required hold frame. The tenant-isolation substrate and shared migration ledger were not the cause on this run. No shared dev write was made by this session.
- Local implementation now checks the persisted auth-mode generation's per-member acknowledgment through `codex_history_transfer_acknowledged` before credentials, attempts, transcript replay, or provider calls. Missing acknowledgment emits `codex_history_transfer_required`; RPC errors fail closed. The wire schema and client notice are wired. `bun run typecheck` and `git diff --check` pass. Local test suites remain skipped as authorized. This implementation is uncommitted and the RPC/table plus a member action for recording the acknowledgment are not yet present, so switched conversations still fail closed and the PR must remain draft.
- Current `origin/main` is `37a06647a0845266806426346ea98b948f0e35df`, already merged at commit `6931658f1a`. The PR currently points to `6931658`; push the acknowledgment gate after completing the persistent acknowledgment action, then arm and monitor fresh CI.

## Verification as of 2026-09-30 third CI continuation

- Merged current `origin/main` (`e7ee4fed78`) into the feature branch, then pushed `8b916314c60f6b831b252464fa7b8dbbec25294c`; fresh CI is running on that exact head. Commit `8b916314c6` makes the synthetic context-path suite's RPC mock explicitly acknowledge generation-bound Codex history. Typecheck and non-test commit hooks passed; tests are being verified by CI at the operator's direction.
- On the superseded head `4029d28884`, the acknowledgment hold acceptance test passed, but Web Platform shard 2 failed in `ws-resume-by-context-path.test.ts`: its Codex binding had generation 7 while the mock returned the default slot payload for the acknowledgment RPC. The production guard correctly withheld dispatch. Tenant-integration had not finished before the correction was pushed.
- The required durable acknowledgment storage/recording action and visible member acknowledgment control remain unimplemented. The guard fails closed if its acknowledgment RPC is unavailable, so switched conversations are not qualified. Keep PR #9051 draft; no provider request, shared database write, or flag change occurred. CLO dispositions remain PENDING for both modes.

## Verification as of 2026-09-30 durable-acknowledgment continuation

- Local feature head is `e02fa1e16b`, which merges `origin/main` at `5c356ce16a`; last pushed PR #9051 head remains `8b916314c60f6b831b252464fa7b8dbbec25294c`. GitHub reports all checks green on that pushed head, including tenant-integration and both Web Platform shards. Fresh CI is still required for this uncommitted slice.
- Added migration 149 for content-free per-member history-transfer acknowledgment keyed by conversation, auth-mode generation, and membership epoch; it has lock-checked authenticated RPCs, generation/membership purge triggers, account/conversation cascades, service-role SELECT for Art. 15 export, and no direct anon/authenticated table access. The member UI now records and confirms the acknowledgment; DSAR export and privacy, Article 30, compliance, and DPA records include it.
- The migration integration test now starts an isolated PostgreSQL 17 container in CI and checks both authorization and cleanup behavior. No Web Platform app tests were run locally. A commit hook unexpectedly ran `plugin-component-test` after only `bun-test` was excluded: 3,809 passed, 12 skipped, 1 todo; the hook mismatch and skill correction are recorded in the session learning. `npm run typecheck` passed in `apps/web-platform`; TOM-4 passed 25/25; the explicit migration FK-precondition lint, legal-mirror drift baseline, and `git diff --check` passed.
- The lawful basis remains a provisional Art. 6(1)(b) candidate pending CLO validation. Both API-key and managed CLO dispositions remain PENDING/no authorization. No provider credentials were read, no provider request or feature-flag change occurred, and no shared database was written by this session. Keep PR #9051 draft; do not merge or evaluate a cohort until design QA, independent review/QA, runtime Web qualification for both modes, and attributable CLO dispositions are complete.
- `npm run typecheck` must run from `apps/web-platform`. The PR-diff FK-precondition lint cannot see an untracked migration; pass the migration filename explicitly until it is committed.

## Verification as of 2026-09-30 Codex continuation

- The tenant-integration failure on `6931658f1a05` was the switched-conversation history acknowledgment test: the handler returned a generic error instead of `codex_history_transfer_required`. The durable acknowledgment RPC, member acknowledgment UI, and explicit context-path fixture acknowledgment are now present. Tenant-integration and tenant-integration-required both pass on the last pushed head `8b916314c60f6b831b252464fa7b8dbbec25294c`; those checks are green for that exact head only.
- Local feature head `294b352bff` adds the skill-hook correction and merges `origin/main` at `2f64e7459ae6ec7b21ae9e91e16fae0cd40026c8` (#9253). It is nine commits ahead of the pushed branch and requires a push plus fresh CI. `npm run typecheck`, TOM-4 25/25, the explicit migration FK-precondition lint, legal-mirror drift baseline, and `git diff --check origin/main` pass. No Web Platform app suite was run locally; one separate plugin component hook ran during an earlier commit and passed 3,809 tests with 12 skipped and one todo.
- The work skill now has a CI-only test-hook procedure and legacy-only Terraform remote-exec wording; the detailed offline security scan reports LOW-RISK with zero findings. Issue #9255 remains open to track the source skill guidance until this correction lands.
- PR #9051 remains a draft. API-key and managed CLO dispositions are still PENDING/no authorization. The “Soleur Workspace” synthetic credentials and runtime qualification are not verified; no provider request, shared database write, or feature-flag/cohort change occurred. The existing `.pen` wireframe is not screenshot-validated in this Codex session. Keep the PR draft until CI, design QA, independent review/QA, both runtime modes, and mode-specific CLO disposition are complete.

## Verification as of 2026-09-30 CI correction

- Pushed head `6165a3d30c21f707e78a6886dfb4328c3674db5d` merges current main `2f64e7459ae6ec7b21ae9e91e16fae0cd40026c8`; PR #9051 remains draft. Fresh CI exposed one `test-bun` failure in `fullsuite-merge-gate.test.ts`: the skill edit had removed a guarded prescription's exact text anchor. The remaining test matrix and tenant-integration were still running at the time of this note.
- Pushed correction `bc77a93d76169fc8b0e7aacaa0dd67d558ae56ce` restored the wording and kept the CI-only hook reference on that same line; `test-bun` passed on this head. The same CI run then found the privacy-policy SHA stale because the canonical legal disclosure changed. The matching hash is now updated locally and must be pushed for fresh CI.
- No app test suite was run locally. CLO, design QA, and both runtime qualification gates remain pending.

## Verification as of 2026-09-30 RLS coverage correction

- Pushed head `741646679c` refreshes the canonical privacy-policy SHA. CI on the superseded `bc77a93d` head passed `test-bun` and failed `tc-document-sha-guard` as expected; the RLS/authz-fuzz run independently found the new `record_codex_history_transfer_acknowledgment` and `codex_history_transfer_acknowledged` RPCs missing from the authenticated SECURITY DEFINER classification.
- Local test changes add both RPCs as tenant-B-versus-tenant-A attacks and seed a real A-owned Codex binding and acknowledgment with an owner positive control, avoiding a vacuous `false` from a missing row. These changes have not been run locally. They need a commit, push, and fresh CI; no shared database was changed.
- CI on `7bd3d16ce8` then failed while seeding that fixture because engine runs default to generation `0`, which acknowledgments reject. The fixture now explicitly inserts generation `1`; fresh CI is required to verify it.

## Verification as of 2026-09-30 WebSocket-type guard correction

- CI on pushed head `5e238a4b62370e35104cb0cc959b27050aa8c4a5` failed `test-webplat (2/2)` because the exact `KNOWN_WS_MESSAGE_TYPES` expectation did not include the three newly added Codex history-transfer acknowledgment lifecycle messages. The expected set now includes those three types; no Web Platform tests were run locally per the operator's CI-only validation authorization.
- The same pushed head's `tenant-integration` and `tenant-integration-required` both completed successfully, including dev migration apply and tenant-isolation tests. The shared dev-suite mutex was released cleanly.
- Current `origin/main` `c7bcf48d8077d1a3c29088ab63e4accdc1e3f0d7` was merged after the tenant run into local feature head `0374e42e3c2972d98cfdef8d7f4f3e1c4d406e8a`. PR #9051 remains draft and needs a push plus fresh CI for both this main sync and the WebSocket guard correction.
- API-key and managed CLO dispositions remain PENDING/no authorization. Screenshot design QA, independent review/QA, and separate API-key/managed Web runtime qualification remain incomplete. No provider request, feature-flag change, or shared database write occurred.

## Verification as of 2026-09-30 Codex Web continuation

- The branch was synchronized with current main and pushed as `6e55d879525af32c2992cdbb70cd210a331454d9` before independent review. PR #9051 remains draft. The review panel ran in waves: simplicity and architecture; history and patterns; security and performance; integrity and native UX; quality, migration, deployment, and test design. Findings on this reviewed SHA included a first-turn bind-row shape defect, same-workspace cross-owner history acknowledgments, disposal of factory-owned adapters, missing attempt index, misleading unsent-message UX, and an anonymization/checkpoint lock-order race. Fixes and focused regression coverage are in the current worktree; no Web Platform suite was run locally.
- Native Pencil QA is complete for the default engine view, Codex mode selection, owner mode confirmation, and member history acknowledgment. Four PNGs live in `knowledge-base/product/design/agent-engine-selection/screenshots/`; these are design captures, not screenshots of the running implementation. The .pen copy says no message was sent, describes the credential/billing arrangement, and asks for acknowledgment before manual resend.
- The migration 145 test now provisions its own disposable Postgres container under CI, rather than skipping unless a local container exists. New migration coverage checks owner-rebind scope, acknowledgment ownership and purge, adapter cleanup, and erased-run checkpoint rejection. Fresh CI is still required.
- The Codex browser session did not inherit the authenticated Zen Browser session. The isolated `codex9051` Chrome window remains unauthenticated, so authorized Soleur Workspace credential metadata could not be read. No secret was inspected; no provider request, shared database write, cohort, or flag changed.
- Synthetic Web qualification remains pending separately for API-key and managed modes. The CLO decision packet still records **PENDING — no authorization** for both. No eligible routine consumer was found. Keep the feature default-off and PR draft until review, implementation screenshot QA, a qualifying routine, both mode-specific Web matrices, and each mode's attributable CLO disposition are complete.

## Verification update — 2026-09-30 explicit resend review fix

- Added an explicit member “Resend message” action for the held text and attachments. It appears only after the exact conversation/generation acknowledgment; acknowledgment alone never sends. Resend reuses the held `clientTurnId` and does not create a duplicate optimistic bubble. The action is disabled while disconnected and refuses stale conversation/generation state.
- Added CI-only regression coverage for the resend affordance, exact turn ID/content/attachments, no automatic send on acknowledgment, and unchanged optimistic message count. No application test suite ran locally per operator authorization.
- `npm run typecheck` in `apps/web-platform` passes. `git diff --check` passes. A first typecheck found two fixtures using the replaced reducer action and one discriminated-union test access; all were corrected before the passing run.
- The independent SAST report was on the preceding pushed SHA and had two test-only warnings (URL-prefix assertion and fixed-name dynamic RegExp), neither in production paths. Focused review and fresh SAST still need to cover the resend change.
- Browser implementation screenshot QA and authenticated Web qualification remain pending; the isolated browser session must be read-only and verified separately. The user confirmed both CLO dispositions remain pending. Do not inspect or expose credential values, initiate provider calls, write shared state, change flags/cohorts, or mark the PR ready.
- After push `b28340c93c`, focused independent recheck found a multi-held-turn race: a single ref could overwrite earlier unsent turns before generation acknowledgment. The local follow-up now keys pending turns by `clientTurnId`, makes every exact conversation/generation match retryable on acknowledgment, and adds coverage for individually resending multiple retained turns. This follow-up is not yet pushed or CI-validated; the user asked to skip further local gates on the contended host.

## Verification update — 2026-10-01 Codex Web CI and resend continuation

- CI run `36747125628` on `9fcbdb92b341427a46e6859c6f679de4e80fb1f6` failed Web Platform typed mock assertions, socket/UI and fixture expectations, and stale script refusal pins; tenant integration `36747125633` passed on that exact SHA. Corrections landed in `06fbbba65ba4675d6cc06c99f41887b56adedc64` and main sync `8a48f59163c66606061de281bd16ad5d7a5f73e3`.
- CI run `36755974781` and tenant run `36755974779` target `8a48f59163c66606061de281bd16ad5d7a5f73e3`. On the last observation, build, E2E, `test-webplat (2/2)` and several security/script checks passed; other jobs remained running or queued and tenant integration remained queued. No final verdict is established. The branch is synchronized to `origin/main` at PR base `5e46a4736491ce8aa38f5efcd0660a5eb72ddc0f`.
- Focused follow-up review identified a post-acknowledgment same-mode ABA race. The local dispatcher compares run, engine, mode/generation, workspace, adapter and conversation identity to the WebSocket-verified context before starting an attempt. It also requires actual open socket send success before clearing a held draft. Reconnect stream replay does not bind a fresh WebSocket session to its conversation, so held retries remain disabled until the explicit recovery flow receives matching `session_resumed`/`session_started`. Regression definitions precede these source fixes; no local tests ran under the operator's CI-only direction. The reviewer read the focused diff and confirms no suites executed.
- Component screenshot QA is complete in `knowledge-base/product/design/agent-engine-selection/screenshots/` (12 synthetic desktop/mobile captures, 08–19). It verifies the real React components and compiled app CSS, but mocks WebSocket/server behavior. See the dated evidence report and limits in `2026-09-30-implementation-component-qa.md`. The visible `codex9051` browser on workspace 2 still shows Soleur login, so authenticated implementation QA and runtime qualification remain open.
- Cumulative GDPR heuristic report records open Important findings: migration 144 lacks a basis annotation (already applied; preserve its checksum), the member ACK basis is provisional, and provider/CLO evidence is absent. Scanner freshness is operator-attested. No legal approval is claimed.
- Both API-key and managed CLO dispositions remain PENDING/no authorization. No provider call, credential value inspection, shared database write, cohort or flag change occurred. Keep the PR draft and feature default-off. Do not run local suites; rely on CI. Independent security follow-up, routine qualification, authorized synthetic Web qualification in each mode, attributable CLO dispositions per mode, and final CI remain required before considering cohorts.

## Verification update — 2026-10-01 main resync and reconnect integration

- `origin/main` advanced to `feada5c8e311d28867ab4cba958303c5c26dc766` after push `f3eaa36eb2`. The PR showed `CONFLICTING`; the feature worktree merged current main and resolved `.gitleaksignore` and the refusal-set fixture by retaining both branches' entries. The resulting merge `8ac23e92745afc18d48343a1982c7016822c622f` was pushed. GitHub now reports `MERGEABLE`; PR remains draft.
- The independent security recheck found that `ChatSurface` could bootstrap a new session after auth recovery while a held draft awaited explicit recovery. The component now suppresses start/resume when an unconfirmed retryable user draft exists and records the explicit recovery click to avoid a second bootstrap after `session_resumed`. A component regression accompanies the hook socket regressions. Typecheck passed in the merge commit hook; local test hooks remained excluded under CI-only direction. Independent recheck on `8ac23e9` and fresh CI/tenant runs are pending.
- CI and tenant integration on preceding pushed SHA `f3eaa36eb21959f09e1a65d1d52c89cbd2c6ab70` completed successfully for those exact commits. CI on merge head `8ac23e9` began in run `36826819097`; tenant integration run `36826823193` was in progress at the last poll. Do not transfer the prior green verdict to `8ac23e9`.
- Current main adds forward migration `145_email_triage_statutory_archive_guard.sql` alongside the feature's `145_codex_auth_mode_rebind.sql`. The migration runner keys rows by filename and tolerates same-prefix collisions with a warning; no shared schema change was made here. The merged CI/tenant result must confirm the current runner path before any merge decision.
- The pre-push hook could not find its Lefthook runner on this push. Its client PII gate was run directly over files changed by the merge and passed; the repository pre-commit client PII gate had also passed on the preceding source commit. Treat this as a hook-runner environment issue, not evidence that the hook itself passed.
- The visible `codex9051` browser remains at the Soleur login page on workspace 2. The user sign-in step and authenticated Web QA remain pending. Both CLO dispositions remain PENDING/no authorization; feature default-off and PR draft. Do not inspect credentials or make provider calls, shared DB writes, cohort changes, or flag changes.

## Follow-up finding — unacknowledged reconnect drafts

- Independent security recheck on `8ac23e92745afc18d48343a1982c7016822c622f` found a remaining case: before transfer acknowledgment, the held draft is `unsent`, not `retryable`, and `reconnect()` cleared its acknowledgment notice. The earlier component fix therefore did not suppress auto-start or preserve the member's acknowledgment action for this path.
- Commit `36440e42ea` now contains that correction: `useWebSocket` exposes active-conversation held-transfer state, the component suppresses bootstrap in both acknowledgment states, correlated transfer notice survives explicit reconnect, and hook/component regression definitions cover resume → acknowledge → explicit resend. Direct TypeScript check passed. Test suites remain unrun at operator direction. Independent review and CI have not covered this SHA.
- The commit hook runner printed `Can't find lefthook in PATH` and skipped its work. Direct fixture scanning first found two older production-shaped UUID literals in this touched test file; they were replaced with a synthetic identifier and the fixture scanner now passes. Direct Gitleaks scan of `36440e42ea` and client PII scan passed. The Markdown lint scope explicitly excludes `knowledge-base/project`; no Markdown verdict is claimed for those files.
- The latest pushed head remains `8ac23e92745afc18d48343a1982c7016822c622f`. CI run `36826819097` and tenant run `36826823193` target that old SHA; do not treat them as covering the unpushed `36440e42ea` commit.

## Verification update — 2026-10-01 recovery correction and authenticated UI probe

- Latest pushed feature head is `bc136136f1b4c7188465f685a6c0fd33ad887649`, based on PR base `9c8b7d350808a2dc374c850d48affc6cd77acdba`. PR #9051 remains draft and GitHub reports `MERGEABLE` with `mergeStateStatus=BLOCKED`.
- The first fresh CI run on `a88a1b4c79cccd3dbca682c96fc3605123cbc783` failed the Web Platform first shard. Its chat-surface assertion exposed a duplicate automatic `resume_session` after the recovery button had already requested explicit Codex resume. The inherited attachment-only test fixture did not model the engine-run row returned by `bind_agent_engine_run`. The fix sets `sessionStarted` after any explicit recovery click with an active held history transfer, and updates that synthetic persistence fixture. Its UUIDs now use the linter's allowlisted synthetic values.
- Fresh full CI run `36829754579` and tenant integration run `36829754584` both passed on exact head `bc136136f1b4c7188465f685a6c0fd33ad887649`, including both Web Platform shards, E2E, build, script shards, RLS fuzz, secret-scan, CodeQL, and tenant-integration-required. The only failed PR check is `cla-check` (`36829749096`): CLA Assistant requests the contributor's public legal signing statement. No statement was posted. Lefthook was unavailable on commit/push; direct typecheck, fixture-content, client PII, staged Gitleaks, and diff checks passed.
- The isolated authenticated `codex9051` browser now reaches `/dashboard/settings`. That deployed main build has no Agent Engine section, and GitHub has no branch-preview deployment for this PR. The authenticated session therefore cannot capture the changed UI implementation; 12 component-only screenshots remain the available implementation evidence and do not substitute for authenticated preview QA.
- The source change after the independent `a88a1b4c` security recheck is one recovery-state condition; I reread that diff and CI exercised it, but no independent reviewer rechecked exact `bc136136f1`. Keep current-head independent review and implementation screenshot QA open.
- Routine consumer qualification remains blocked because no eligible Codex consumer exists. API-key and managed Web qualification lack verified authorized synthetic credentials; both CLO dispositions remain PENDING/no authorization. No credential values were inspected, no provider calls or shared DB writes occurred, and no flag/cohort changed. Keep execution default-off and the PR draft.

## Verification update — 2026-10-01 authenticated browser and exact-head CI

- The operator signed in to the isolated `codex9051` browser. Its authenticated `/dashboard/settings` page on `app.soleur.ai` shows the deployed main build's existing Agent Engine section, Claude Code selected, and Codex disabled as “Coming soon.” This corrects the prior note that the section was absent. The page is the deployed main build, not a preview of PR #9051; no deployment preview for branch `feat-one-shot-codex-web-live-paths` was found. Authenticated implementation screenshot QA remains incomplete.
- Full CI run `36832924141`, tenant integration run `36832924025`, and RLS fuzz run `36832924059` passed on exact pushed head `8057fcf6fb74c26707c828841ca17ab1d9a8239f`. Both Web Platform shards, build, E2E, all script shards, and required integration checks passed. The only failed PR check is `cla-check`: the contributor must read the Individual CLA and, if its representations are accurate, sign through the bot's requested statement; the action log also offers emailing its legal address. No statement was posted or sent here.
- This session-state clarification is documentation-only and needs fresh CI after push. Keep PR #9051 draft and feature default-off. Independent review on the exact current head, implementation screenshot QA through a branch preview, routine-consumer qualification, authorized synthetic API-key and managed Web qualification, and attributable CLO dispositions per mode remain outstanding. No credentials were inspected, no provider calls or shared database writes occurred, and no flag/cohort change or authorization is inferred.

## Verification update — 2026-10-03 Codex cancellation and held-draft safety

- The operator designated the same account used in their current session as the reference for synthetic credential qualification. This identifies the intended account reference only; it does not expose credentials or establish API project ownership, managed ChatGPT workspace identity, agreement, provider-transfer authorization, or CLO disposition. No provider call or credential-value inspection occurred.
- Current pushed PR head `413254b2a5bf51c32f19810c96335437bb43c921` has CI, tenant integration, PR quality guards, RLS fuzz, CodeQL, secret scan, and vendor-pin checks green. `cla-check` fails because four automation-attributed commits use `Soleur <soleur@users.noreply.github.com>`; do not change attribution without an accurate author record or post a CLA statement for the operator. PR #9051 remains draft.
- The uncommitted continuation adds cancellation fencing through App Server startup and conversation dispatch; prevents stale pending-session work from dispatching after session replacement; delays active-turn supersession until the attempt is accepted; preserves accepted requests on duplicate turn IDs; scopes Codex frames to their conversation; retains acknowledged-but-unsent user drafts in bounded tab memory for explicit resend; and includes the member-supplied history acknowledgment in Articles 15 and 20 exports and matching legal notices. Focused regression definitions were added, but local test suites remain skipped at operator direction.
- Typecheck first identified a `const` counter mutated while aggregating active and pending aborts; that source issue is corrected. Fresh `npm run typecheck` passes. Focused ESLint reports 0 errors and 9 warnings (unused imports/types, existing intentional fallthroughs, and one stale disable directive). Legal SHA and mirror-drift checks pass against the current base; the drift ratchet reports the pre-existing #7465 warning and 80 baseline drift lines. Semgrep ran 219 rules over 60 changed source files and reports 0 findings after replacing a URL-prefix assertion and a dynamic regex in tests.
- `origin/main` advanced to `5fe8a5d80125080ad0d3f9cacb37ad6a6390e8ad` and was merged cleanly as local commit `deb1373b396690d713abb8065cea7391cf562abc`. The implementation commit is `c76e1a5c85`; both it and the main merge are unpushed as of this note, and CI on the pushed head `413254b2a5` does not validate them. This host has no `lefthook` executable, so the commit completed without local hooks; required static checks were run directly. Push the synchronized branch, monitor fresh CI, then run the exact-head independent review panel. Keep the PR draft and feature default-off. No local test suites, production writes, provider requests, feature-flag/cohort changes, or authenticated implementation preview QA occurred.

## Verification update — 2026-10-03 pushed continuation and design review

- The synchronized branch, implementation, regression definitions, and learning update were pushed as `7da3ac7f896ed81285f32d1c35f84d54fbd1c12c`. The prior sentence saying the implementation and merge were unpushed is superseded. PR #9051 remains draft and default-off; GitHub reports `BLOCKED`.
- On this exact pushed SHA, CI `37106276158`, tenant integration `37106276187`, PR quality guards `37106276212`, RLS fuzz `37106276161`, secret scan `37106276173`, vendor-pin `37106276140`, and fix-constraints `37106276169` were queued at the last status check. CLA Assistant and cla-evidence were still in progress. No result from an older head substitutes for these runs.
- Design-validity review found one redundant `codexTurnClientTurnIds.delete` in `abortSession`, and an architecture documentation mismatch: BR-ENGINE-2 still claimed all run bindings were immutable despite the owner-confirmed Codex mode-rebind exception in ADR-233/migration 144. The pending local fix removes the duplicate delete and updates the domain-model register with generation, attempt, and member-acknowledgment invariants; fresh review and CI are required after push.
- Review path discovery errors (migration directory and held-turn-cache filename guesses) are recorded in the runtime-errors learning file. Local test suites remain skipped at operator direction. No credential values were inspected; no provider calls, shared DB writes, feature-flag/cohort changes, or preview deployment QA occurred.
- API-key and managed CLO dispositions remain PENDING/no authorization. No eligible routine consumer or authorized synthetic credentials have been qualified. The authenticated production settings page is not a preview; implementation screenshot QA remains incomplete. Keep the PR draft and feature default-off until exact-head review, CI, implementation QA, both authorized mode qualifications, routine-consumer qualification, and attributable per-mode CLO dispositions are complete.

## Verification update — 2026-10-03 user-impact review finding

- Exact pushed head `a0c1124505119c1ae4f7b22686c85930e98e5fa3` includes the abort cleanup simplification and BR-ENGINE-2/4/5 domain-model corrections. This supersedes the prior note that those changes were pending. Its workflow checks are still starting/running; required CI, tenant integration, quality guards, RLS fuzz and CLA must be checked by exact SHA.
<!-- lint-infra-ignore start -->
- The first review wave found a P2: if the 32-turn held-draft cache is full, the next message remains visible as unsent in the mounted chat but is not retained across remount/navigation; only Sentry reports the cache limit. The local fix adds a warning to the existing history-transfer notice asking the user to copy the draft before leaving/reloading, plus a 33rd-draft regression definition. No local suites were run at operator direction; push and exact-head CI are required.
<!-- lint-infra-ignore end -->
- The same review wave reported the historical dev-ledger reconciliation refusal: the 143 down migration is destructive/CASCADE and later rows exist. The old refusal made no database change; current tenant-integration status on the exact branch head remains the source of truth. Do not dispatch destructive reconciliation as a workaround.
- Security review of `a0c1124` found no actionable security issue. Full panel coverage is incomplete, and any continuation after this fix must be reviewed on its final pushed SHA. The CLA check still fails on automation-attributed commits; no signature statement or authorship rewrite has been made.
- Targeted review of the draft-cache fix concurred that its warning covers the reported failure and found no data-integrity regression. Test-design review noted the telemetry assertion did not prove only the 33rd insert overflowed; the regression now also requires exactly one `draft-cache-capacity` report across 33 turns. This is the second targeted fix-round change; it needs a final targeted check and fresh full-panel review after push.

## Verification update — 2026-10-03 current-main sync and review follow-up

- Current pushed head `1e2e2ef751a82044f57b2d306ef7bca0a32d0be8` includes the latest `main` merge; PR #9051 remains draft. Tenant integration `37107194785` and PR quality guards `37107194890` passed on that exact SHA. CI `37107194798` was still in progress at the last check. RLS fuzz, CodeQL, secret scan, vendor-pin and fix-constraints passed; CLA Assistant fails on four automation-attributed `Soleur <soleur@users.noreply.github.com>` commits. No author rewrite or legal signing statement was made.
- The follow-up adds bounded-cache tests for 32 turns, the exact 256 KiB UTF-8 boundary/replacement and 30-minute expiry, plus a first-turn cancellation race test. The plan now records cache overflow/expiry user impact and a required pre-release guard for migration 145's unconstrained source auth-mode value. Typecheck, targeted ESLint and `git diff --check` passed when run from `apps/web-platform` / the worktree; no local suite was run per operator direction. A root-level `npm run typecheck` attempt failed because that package has no such script; the correction and a failed filename guess are recorded in the runtime-errors learning file.
- Migration 145 has applied in the dev tenant integration run, so its historical SQL was not edited. A read-only production aggregate query returned zero Codex defaults with unsupported auth modes at query time. Migration 144's owner RPC still accepts any nonempty auth-mode string outside the existing-conversation branch, so that snapshot does not close the race before production migration 145. Treat the automated pre-migration guard and rollback-data-loss documentation as an unresolved release blocker; do not infer safety from the zero count alone.
- Independent code review also suggested consolidating new-conversation and existing-conversation binding lookup/dispatch. Keep the blocks separate for now: their first-turn creation/pending-session and established-turn cancellation fences differ, and both must be rechecked after every await. This is recorded as an intentional lifecycle boundary rather than an untracked refactor request.
- The user's nominated logged-in account is only an account reference. It does not establish provider API-key ownership, managed workspace identity, authorization to use synthetic credentials or provider-transfer rights, or CLO approval. Both mode-specific CLO dispositions remain PENDING/no authorization; no provider request or credential-value inspection occurred. No eligible routine consumer or preview deployment exists, so routine qualification and authenticated implementation screenshot QA remain open. Feature default-off; no cohort or flag change.

## Verification update — 2026-10-03 exact-head review on latest main

- The branch was merged with latest `origin/main` `c6ae165d0ea4fb041052ca6ab78bcdc5d0cea1b9` and pushed as `d328616aea576d9a9bd8a41291852c9c5493f4c0`. PR #9051 remains draft and GitHub reports `BLOCKED` (mergeable, awaiting checks). The current required run is `37108331418` (CI, queued); tenant integration `37108331344` is in progress; PR quality guards `37108331466` is queued. RLS fuzz, secret scan, vendor-pin, fix-constraints and Sentry infra apply passed on exact `d328616`. CLA Assistant `37108329266` fails because automation-attributed `Soleur` commits lack a contributor signature; no legal statement or authorship rewrite was made.
- The exact-head panel ran in waves with 11 seats: git history, pattern recognition, security, data integrity, agent-native, code quality, user impact, data migration, deployment verification, test design and Semgrep. Semgrep reported 0 findings across 83 source files with approximately 99.1% parse coverage and warnings in six files (including the new deferred-creation test and the migration parity shell script). Test-design scored 7.9/B with no actionable finding. Security and agent-native reviewers found no actionable issue; history review confirmed the migration has no value guard and supported leaving applied migration files unchanged.
- Data-integrity and migration review reproduced two blockers: migration 145 can fail when the pre-existing owner RPC stores an unsupported nonempty auth-mode string for a Codex default; its down migration also drops `codex_auth_mode` without recovery. A read-only production aggregate previously returned zero unsupported rows at query time, but that is not race-safe because the RPC can still write an unsupported value before migration 145. Do not edit migrations already applied in shared dev. Promotion remains NO-GO until a race-safe automated pre-migration guard is designed and rollback recovery/loss is explicitly addressed.
- The user-impact reviewer initially found the migration-blocked deployment failure missing from `## User-Brand Impact`; that paragraph now names the affected Codex settings/conversation availability and downgrade mode loss. This latest local plan edit is not yet pushed or independently rechecked. Code-quality and pattern reviewers again identified duplicate binding lookup/dispatch blocks in `ws-handler.ts`; keep them separate for now because first-turn pending-session cancellation and established-turn cancellation are distinct safety fences. This disposition is in the plan/session record, not a behavior-defect claim.
- The user-impact plan, runtime-errors learning entry, and this session record have local edits after `d328616` and require a commit/push, targeted user-impact verification, and fresh CI. Local suites remain skipped at operator direction. No production writes, provider calls, credential-value inspection, cohort or feature-flag change occurred. The nominated current-session account does not establish authorized API-key/managed credentials or CLO dispositions; both remain pending. No branch preview or eligible Codex routine consumer is available, so authenticated implementation screenshot QA and routine qualification remain incomplete. Keep the PR draft and Codex default-off.
- The coverage consult proposed accessibility and error/retry gaps as candidates. Direct review verified explicit labels/status roles in `agent-engine-settings.tsx` and resend/error coverage in `message-bubble-retry.test.tsx`; no additional defect was confirmed. A read-only GitHub deployments query for the branch returned an empty list. `gh pr view --json deployments` is unsupported and the first REST probe had an incorrect repository path; both command-shape errors are recorded in the runtime-errors learning file.

## Verification update — 2026-10-03 migration impact plan correction

- The migration-blocked deployment and downgrade-loss scenarios are now named in the plan's `## User-Brand Impact` section. The documentation change, learning-file update, and state record were pushed as `a3319baec07dc2c0794253d1672e9cd7b84814df`; this supersedes the prior note that they were unpushed. PR #9051 remains draft; CI `37109056157`, tenant integration `37109056154`, PR quality guards `37109056209`, secret scan `37109056214`, vendor-pin `37109056217`, and fix-constraints `37109056256` are queued/pending on this exact SHA. The targeted user-impact/data-migration/deployment-verification recheck remains pending.
- The data-safety findings themselves remain unresolved: an automated, race-safe pre-migration guard for the unsupported auth-mode source value and a recovery procedure for the lossy downgrade are required before promotion. Current production aggregate count zero is time-bounded evidence only. No historical migration was edited. Codex remains default-off; no production write, provider call, credential read, or feature-flag/cohort change occurred.

## Verification update — 2026-10-03 targeted documentation review

- Targeted review of pushed `e97a70cc47ca3b514bce375e223e626e5fb5f3ba` confirmed the migration risk and downgrade-loss requirements are explicit in the Engineering Gate, but the user-impact reviewer still found the impact section lacked the corresponding release-gate mitigation. Data-migration and deployment reviewers confirmed this was documentation only: the automated race-safe guard is not wired, the snapshot/recovery procedure is not concrete, and a separate count query is racy while migration 144's RPC can still write unsupported values. No reviewer treated either P2 as fixed.
- The plan's `## User-Brand Impact` now states that release remains gated on an automated pre-migration rejection check and that downgrade after an owner mode change is unsupported without a recoverable snapshot and restoration procedure. This follow-up was subsequently pushed; see the exact-head entry below. The production aggregate zero remains historical point-in-time evidence; migration files applied in dev remain unchanged.

## Verification update — 2026-10-03 exact head `03da417`

- The current pushed head is `03da417e9a1d51ab001185370f3953224bc83b63`, and `origin/feat-one-shot-codex-web-live-paths` matches. PR #9051 is still draft and GitHub reports `BLOCKED` (mergeable). The exact-head fix-round verifier confirmed the impact documentation now names the migration gate and downgrade risk; it also confirmed neither implementation blocker is fixed. It found no other documentation or maintainability defect in `e97a70c..03da417`.
- Exact-head PR quality guards (`37109303166`), RLS fuzz (`37109303229`), fix-constraints (`37109303557`), vendor-pin (`37109303233`), Sentry infra apply (`37109303253`), secret scan (`37109303354`), and `cla-evidence` (`37109300851`) passed. Tenant integration (`37109303176`) was in progress and CI (`37109303460`) was queued at the latest poll. CLA Assistant (`37109300732`) failed because automation-attributed commits lack a contributor signature. No author rewrite or legal statement was made.
- Full independent review covered the pushed head; targeted user-impact review concurred the enumerated failure modes are covered. Data integrity, migration and deployment review still say NO-GO for promotion: migration 145 has no race-safe pre-migration rejection wired, and downgrade recovery is not implemented. Do not edit historical migrations already applied in shared dev.
- No local suites were run per operator direction. No preview exists, so authenticated implementation screenshot QA remains incomplete. Routine-consumer qualification, authorized synthetic API-key and managed-mode qualification, and attributable per-mode CLO dispositions remain pending. The logged-in account reference alone grants none of these authorizations. No credential values, provider calls, production writes, flag/cohort changes, or feature enablement occurred; keep Codex default-off and the PR draft.

## Verification update — 2026-10-03 resumed CI and authorization

- Exact-head checks on `74150c3314a639e458592ab4c20572c9d2498a08` completed: 78 SUCCESS, 6 SKIPPED and 5 FAILURE. The failures were CLA, `lint-bot-statuses`, both Web Platform shards and their aggregate. Tenant integration passed. Failed CI exposed four stale conversation-frame assertions, a live-storage dependency in the archive unit fixture, and engine binding after pending-chat close. This continuation corrects those definitions/dependencies and fences creation before binding; fresh CI is required, with no local test-suite verdict claimed.
- Main `333d07691f` was merged at `1410146498b6a975e7628c0574b7ebc39615b915`. The migration runner now injects a bounded exclusive lock and invalid-source rejection before migration 145 in the same transaction as its unchanged body and ledger write. New CI definitions exercise runner wiring, invalid/supported modes and concurrent exclusion. The reconciliation writer refuses the lossy 145 downgrade even with the later-row override; recovery retains schema and admission evidence while reverting compatible application code. A recoverable snapshot/restoration implementation is not claimed. Historical forward/down SQL remains byte-identical.
- Typecheck passed after all new regression definitions. Targeted ESLint reported zero errors; three existing handler fallthrough warnings were checked against the committed source. Shell syntax, ShellCheck, four-document Markdown lint and scoped infrastructure-doc lint passed. Fixture lint passed after replacing historical UUID literals with existing allowed synthesized values. Semgrep scanned five changed TypeScript files with zero findings; it reported partial parsing of an unchanged inline import type in the handler, so full parsing coverage is not claimed. Anti-slop returned no findings for the handler. Local suites remain skipped at operator direction. New regression definitions still require CI execution and targeted independent review.
- The user explicitly confirmed neither provider mode is authorized and CLA representations are unconfirmed. The [current attributable CLO assessment](../../../legal/audits/2026-10-03-codex-web-mode-authorization.md) records API-key mode PENDING account permission/custody evidence and the existing managed hosted-auth path BLOCKED pending provider-permitted integration. Provider documentation distinguishes the approved Sign in with ChatGPT path from the existing hosted App Server authentication proposal. No account reference or prior local smoke authorizes Web processing.
- A fresh read-only branch-deployments query returned no deployments. Authenticated implementation screenshot QA, an eligible routine consumer, separate authorized Web qualification in each mode and both affirmative mode dispositions remain unresolved. Keep PR #9051 draft and Codex default-off. No credential values, provider calls, shared database writes or feature-flag/cohort changes occurred.

## Fix-round update — 2026-10-03

- Pushed substantive fix `e9378784d24a0dda9fc8d6c286dd1410894f85d2`, then synced main `4c6ddee38429dfebfcf58cd1dea9bac9b74675e8` at pushed `974172c295687f492867eebb764e3c48865aa558`. Both Web Platform shards, tenant integration, RLS fuzz and all heavy script shards passed at 974172c. CI found a new runner fixture unnecessarily named a token while clearing ambient environment; this tripped host-pin lint and its script-suite control. The fixture now admits only PATH, its synthetic database URL and its probe switch. The host-pin lint passes; no gate waiver was added for it.
- The scoped independent seats ran in waves: security, integrity, migration, deployment verification, quality, test design, performance and user impact. Security found an opaque SQL body could bypass classified downgrade refusal. The writer now refuses **every** paired down while migration 145 is anywhere in the ledger, independently of advisory classification; unrelated ledger-only cleanup remains allowed. Test design found a fixed lock sleep could expire before the competing writer started. The fixture now holds the transaction until the parent explicitly releases it after the writer result, with bounded teardown. User impact requested three explicit plan mitigations, now recorded. Targeted re-verification of these fixes remains required; this is not a new full-panel attestation or promotion approval.
- Current static checks cover the runner environment and controlled lock fixture. Content-free pre/post migration diagnostic queries are documented, not executed. Historical applied migration SQL remains unchanged. Schema downgrade has no snapshot/restoration implementation; compatible-code recovery still needs qualification before promotion.
- The rename guard sees a historical mainline copy from one-shot instructions to token-discipline.md in the first main merge. Both files exactly match current main with no feature diff. The operator explicitly authorized an attributable trailer for this audited inherited copy. The trailer does not authorize any future rename or legal representation; CLA remains unconfirmed/unresolved.
- API setup is conditionally authorized for one internal synthetic workspace, US$5 maximum and seven-day expiry after setup. Credits are operator-reported enabled. Browser verification looped at OpenAI; the regular desktop dashboard was opened without copying browser state. Account agreement/custody, project/secret references and cap enforcement remain unresolved, with no credentials created or inspected and no provider inference. Managed hosted-auth remains BLOCKED. The PR remains draft and Codex default-off; fresh exact-head CI is required after this fix round.

## Verification update — 2026-10-04 current head

- Main `7a58d1935b3b7262ce57b47344b141865411f8eb` was synced and pushed at `554e31c8db3fbf606ba683d20b865d993deb4cfe`. CI passed 66 checks at the latest probe; tenant integration and final RLS, eight script shards, Web Platform build/tests, E2E, type-analysis and lint checks were still running. CLA Assistant failed. PR remains draft and merge state is blocked.
- CI's first Web shard typecheck found the synthetic migration-runner test environment omitted required `NODE_ENV`. Added the explicit `test` value; scoped ESLint passed and `tsc --noEmit` then passed. The `554e31c` run still needs completion evidence for all regression definitions; push this correction for a fresh exact-head run.
- The user reports being logged into OpenAI and enabling account credits, and confirms Jikigai / Soleur as the agreement entity. The task-isolated browser still shows Cloudflare human verification; no API project or credential reference was observed or created. Preserve the US$5/following-seven-day synthetic-only authorization; do not infer account custody or a hard spending cap. CLO API-key disposition remains PENDING, managed hosted auth remains BLOCKED, and CLA representations remain unconfirmed.
- Direct branch deployment API query returned zero deployments. Authenticated screenshot QA, routine-consumer qualification and both mode-specific Web matrices remain pending. No local test suite, credential-value inspection, provider call, shared-database write or feature-flag/cohort change occurred.

## Continuation update — 2026-10-04 attribution and recovery

- The [exact-head migration review](migration-145-recovery-review-5cb81c9d.md) found no additional implementation defect in the admission lock, NULL-mode rejection, paired-down refusal or unrelated ledger-only control. This completes the scoped static review; a compatible application recovery build and rehearsal remain unqualified. No snapshot/restoration or schema downgrade is authorized.
- The owner approved the existing `soleur` account, then explicitly authorized correcting only four automation-attributed commits to `deruelle`, preserving a backup and pushing with an exact old-head lease. The [CLO record](../../../legal/audits/2026-10-04-codex-web-approved-contributor-account.md) distinguishes that correction from a CLA signature or a wider allowlist exemption. Backup branch `backup/codex9051-cla-5cb81c9d` retains the original head. The isolated correction changes head `5cb81c9d97196b7e29e4c4436edb26e77785a75e` to `2a084f5d667b724ded7cc6b84c8864d6cf0e4a13`; exactly four author/committer pairs and 31 descendant commit IDs change. A complete changed-parent traversal verified identical trees, messages, timestamps, unaffected identities and parent topology. This reading records local adoption; remote push and fresh exact-head CI must be verified separately.
- CI on the original `5cb81c9d` passed both Web Platform shards, build, E2E, tenant integration, quality guards, security checks and CodeQL. At the latest probe, `test-scripts (6/8)` was still running and CLA failed on the four original identities. This is not a complete CI verdict and does not substitute for CI on the corrected head.
- The authorized account-settings browser reached `auth.openai.com/mfa-challenge?error=totp`, then repeated human verification after the owner attempted it. Restarting only the isolated browser in visible mode made it accessible on desktop workspace 2 but did not clear authentication. Challenge retries stopped. No organization/project, credential reference, hard cap or retention control was verified; no credential values or provider calls occurred. The US$5 maximum and seven-day expiry after setup remain non-operational authorization limits. API mode remains PENDING and managed hosted-auth remains BLOCKED under the existing mode audit.
- The exact original commit's GitHub deployment query returned no deployment. Authenticated branch screenshot QA, compatible recovery rehearsal, routine-consumer qualification and separate permitted Web qualification remain incomplete. Local suites remain skipped at operator direction. No shared database writes, production writes, flag/cohort changes or feature enablement occurred. Keep PR #9051 draft and Codex default-off.
- A subsequent probe completed the original head's [CI run 37200221955](https://github.com/jikig-ai/soleur/actions/runs/37200221955) and [tenant run 37200221876](https://github.com/jikig-ai/soleur/actions/runs/37200221876) with `success`. The remaining failure on that original head was CLA attribution. Fresh checks remain required after the authorized correction and evidence commit.
- The guarded correction/evidence push succeeded at `384a9ad761afeb4d188018c0f12c25b0955f9558`; [CLA Assistant 37201350251](https://github.com/jikig-ai/soleur/actions/runs/37201350251) passed on that exact head. Main then advanced to `447da66a529ff0e257dbe1c7516b2cf290a18830`, producing a conflict only in three legal-document hash literals. The hashes were recomputed from the auto-merged canonical documents and the SHA guard passed. Targeted CLO merge review verified preservation of both Codex clauses and incoming email-routing disclosures across canonical/mirror notices, Article 30 and compliance posture; this does not re-attest the incoming implementation or live behavior. Fresh CI must cover the resulting main sync.

## Continuation update — 2026-10-04 access and main resync

- Session-start cleanup completed without reaping active worktrees. The root MCP registry hash matches `origin/main:.mcp.json`; no refresh write was needed. Sandbox-denied lock/browser/monitor operations were retried through approved escalation rather than treated as completed.
- Main `fa8bc5961f410c9503ceb181a728bea6c08bb87b` was 12 commits ahead of the supplied head. It merged cleanly and was pushed as `462df3ca1744bb08bee57d4fdfa8dcc703c76cc5`. The legal-document SHA guard and diff whitespace check passed. Fresh exact-head CI is being monitored; the prior green head does not validate this merge or subsequent evidence commit. Local suites remain skipped at operator direction.
- The read-only research agent verified zero branch deployment records and no runnable application artifact in the earlier CI artifacts. Its builder-only check cannot qualify preview screenshots or application recovery. A branch release with `skip_deploy:true` would still publish a release/image; it was not dispatched as a preview substitute. A compatible recovery build/rehearsal remains open.
- The operator confirmed credential references still need creation, then reported looping human verification in the account-setup browser. A redacted snapshot confirmed Cloudflare's challenge; retries stopped. Authentication and setup remain unverified. See the [qualification-record access/control addendum](../archive/20261013-051752-feat-one-shot-codex-web-rollout/codex-qualification-record.md#addendum--2026-10-04-access-and-control-recheck) for current provider-control documentation and remaining evidence requirements.
- Keep PR #9051 draft and Codex default-off. Provider calls, credential-value inspection, shared database/production writes, and flag/cohort changes remain prohibited. Authenticated branch screenshots, compatible recovery rehearsal, an eligible routine consumer, separate Web matrices and attributable mode-specific CLO dispositions remain pending.

## Continuation update — 2026-10-05 browser isolation correction

- Reverified source head `48905982ad5e7712bb4d30aa28ae88577dc4653f`: exact-head CI (`37223921041`), tenant integration (`37223920992`) and refreshed quality guards (`37224720822`) completed successfully. Main advanced by three documentation commits to `482d889cb2c453695390a7a74f1447163c2a41c3`; it merged cleanly. Those earlier checks do not validate this merge or the subsequent browser-skill correction.
- The installed browser skill incorrectly used `--session-name` for independent browsers. CLI 0.22.3 help and its ignored-headed warning established that this names persisted state rather than an isolated daemon. Corrected the tracked skill to use `--session`, distinguish persistence, and require a visible window before sign-in handoff. A fresh headed session `codex9051-verify-20261005` reached OpenAI sign-in and was confirmed separately from `default`; no account authentication is verified. Do not infer task isolation from the earlier persistence name.
- Bounded read-only research confirmed the CI builder discards its image and the inspected routine consumer calls Claude. The credential-free `dev-ledger-reconcile.sh --scan-down` probe classified migration 145's down as `later-row-sensitive,destructive,codex-forward-only`. This verifies refusal classification only; a compatible runnable recovery build, rehearsal and eligible Codex routine consumer remain unqualified.
- See the [qualification-record addendum](../archive/20261013-051752-feat-one-shot-codex-web-rollout/codex-qualification-record.md#addendum--2026-10-05-browser-isolation-and-remaining-evidence) for the account handoff and remaining gates. Local suites remain skipped at operator direction. No credential-value inspection, inference, shared database/production write or flag/cohort mutation occurred. PR #9051 remains draft and Codex default-off.

## Continuation update — 2026-10-05 renewed sign-in blocker

- Before this evidence-only update, PR #9051's remote head was `fd64d0800ef7176689288f8d4e8e35a1085a3f08`, draft and CLEAN. All required checks passed, including [exact-head CI](https://github.com/jikig-ai/soleur/actions/runs/37283301716), tenant integration and CLA. These results validate that source head, not this subsequent documentation commit. The observed remote main was `1ad302c07d9f301ae09597b28b870cca84d2ed61`; no source resync was performed.
- The nominated account's visible isolated session `codex9051-verify-20261005` initially remained at OpenAI Platform sign-in. The operator then reported looping human verification; one redacted inspection confirmed an unchecked Cloudflare challenge at `auth.openai.com`. Challenge retries stopped. Authentication, account controls, project/credential references and US$5/seven-day enforcement remain unverified. No credential value was inspected or provider inference requested.
- The branch deployment query again returned zero records. Exact-head CI artifacts contain timing files and a Docker build record; its builder-stage image is discarded. Neither authenticated branch screenshots nor a compatible runnable recovery build/rehearsal is established. The release workflow's `skip_deploy` input still publishes a release/image and was not dispatched as a preview substitute.
- Keep the PR draft and Codex default-off. Local suites remain skipped; provider calls, credential-value inspection, shared database/production writes and flag/cohort changes remain prohibited. Compatible recovery, authenticated screenshots, a qualifying routine consumer, separate Web matrices and attributable mode-specific CLO dispositions remain open. See the [sign-in recheck learning](../../learnings/runtime-errors/2026-09-30-codex-session-tool-and-diff-errors.md#sign-in-recheck-errors--2026-10-05) for the failed probe shapes and protected retry.

## Continuation update — 2026-10-05 regular-browser account evidence

- Main `1ad302c07d9f301ae09597b28b870cca84d2ed61` was resynced and pushed as `c968c74e0c8fe6c583f313c0b822701a3059bdbc`. Exact-head CI, tenant integration and required checks passed; the monitor settled with 84 passing checks and six skips. PR #9051 was draft and CLEAN, the worktree clean, and local/remote heads matched before this evidence update. Fresh checks are required after the documentation commit.
- The operator supplied regular-browser account evidence and reported lowering the project hard limit to US$5. The [CLO account-evidence addendum](../archive/20261013-051752-feat-one-shot-codex-web-rollout/clo-decision-packet.md#account-evidence-addendum--2026-10-05) owns the sanitized facts and disposition. Personal identifiers were not passed to the CLO delegate or committed. Seven-day expiry configuration remains unresolved; the current API-key and managed hosted-auth dispositions remain PENDING and BLOCKED respectively.
- Existing provider, credential-value, shared-write and flag/cohort prohibitions persist. Account access does not complete compatible recovery, authenticated branch screenshots, routine-consumer qualification or either Web matrix. Keep the PR draft and Codex default-off.

## Continuation update — 2026-10-05 seven-day maximum lifetime report

- The operator subsequently reports a configured seven-day maximum API-key lifetime for the project. The [CLO key-lifetime continuation](../archive/20261013-051752-feat-one-shot-codex-web-rollout/clo-decision-packet.md#key-lifetime-evidence-continuation--2026-10-05) owns this narrower control evidence; actual key creation/deadline, test-window expiry and live authorization are not established. The preceding configuration-gap note is historical.
- Scoped independent CLO documentation verification passed on pushed `daa7d9bc1e410d4ebb776e1b026e33b0e45d768d`, confirming the three-file addendum and safe references without independently rechecking remote CI. This subsequent documentation update requires fresh exact-head checks. No credential-value inspection, provider request, shared database/production write or flag/cohort change occurred; local suites remain skipped and the PR remains draft/default-off.

## Continuation update — 2026-10-05 public-source evidence

- Reverified supplied head `fa166b66d0695f5038d996613817ca686ce49d57`: local and remote heads match, the worktree was clean, and PR #9051 was OPEN, draft and CLEAN with 84 successful checks and six skips. `origin/main` remained `1ad302c07d9f301ae09597b28b870cca84d2ed61`, already incorporated. These results precede this evidence update; fresh checks are required after push.
- At the operator's request, official public agreement, DPA, custody and data-control sources were retrieved. The [public-source CLO reassessment](../archive/20261013-051752-feat-one-shot-codex-web-rollout/clo-decision-packet.md#public-source-clo-reassessment--2026-10-05) owns the attributable findings and remaining gaps. No live authorization is inferred from standard contractual text or reported account settings.
- Read-only recovery research found available local build dependencies, no current Next production build, and an unqualified older server bundle. The existing loopback Supabase stack was not established as exclusive to this task or wholly synthetic; it was not used. An isolated source-export Next build and custom server compilation subsequently passed without inherited credentials or runtime startup. The [offline compilation record](offline-build-fa166b66.md) owns artifact hashes, corrected build-wrapper failures and the Node 26/webpack limitation; retained-schema recovery and authenticated screenshots remain unqualified.
- Local suites remain skipped. No credential-value inspection, inference, authenticated provider-account inspection, shared database/production write or flag/cohort change occurred. Keep the PR draft, Codex default-off and customer content blocked.

## Continuation update — 2026-10-05 main conflict resolution and Node 22

- The supplied head `89c805a957f300d7d879a9c46a21fc5c778d3177` remained OPEN and draft with 97 successful checks and nine skips, but main had advanced and GitHub reported DIRTY. Session-start maintenance completed through the approved retry after sandbox lock denials; active worktrees were retained. Main `27f5bc84a509b7276ba16839e18fa22fefbd2b82` merged as `76c3da268b8bdf086b892e4ce4561f55bf6a0ba4`. Conflict resolution combines resend/activity props, preserves bounded/scoped frames and Codex history schemas, and adopts main's schema-derived admission rather than retaining its deleted duplicate allowlist/test.
- Local TypeScript passed after the earlier source export was relocated outside the app's recursive include. Scoped ESLint found zero errors and five inherited warnings; the anti-slop scan found none, and Semgrep ran 84 rules across six files with zero findings. Five independent scoped static lenses ran in two waves and found no resolution-introduced code defect. Two plan coverage omissions for cross-conversation activity and stale Working status were corrected using preserved controls and inspected regression definitions. Full-branch review and authenticated screenshot QA remain incomplete; no branch-level review attestation is added.
- Exact-source [CI 37331339874](https://github.com/jikig-ai/soleur/actions/runs/37331339874), [tenant integration 37331339782](https://github.com/jikig-ai/soleur/actions/runs/37331339782), CLA, secret scan and quality guards passed on `76c3da268b`. These verdicts precede this documentation commit. Main subsequently advanced to observed `a35f4fac4b4892e87f6de0c36290227790fc44cd`; resync with then-current main is still required before promotion.
- The [Node 22 record](node22-build-76c3da26.md) owns the isolated compilation results and artifact hashes. Custom-server and Next-config compilation passed on Node 22.23.3 with network disabled. The full Next build failed on its public Inter download and is unqualified. No runtime or database was started; the existing loopback stack remains unusable for qualification without proven exclusivity and synthesized contents.
- The remaining chain is unchanged: compatible application recovery and retained-schema rehearsal, authenticated branch screenshots, an eligible routine consumer, separate permitted Web matrices and attributable mode-specific CLO dispositions. API-key remains PENDING without live authorization; managed hosted-auth remains BLOCKED. Keep PR #9051 draft and Codex default-off. No credential-value inspection, provider/auth call, shared database/production write, flag/cohort change, browser-authentication copy or human-verification retry occurred. Local suites remain skipped at the user's direction.

## Continuation update — 2026-10-05 vendored-font resync and text repair

- Main advanced again after the preceding evidence push. Main `c35116046b2542eaec70d19d18a39b7e05ac59ea` merged as `6d67da6a9177f2fa14d5fe7222d3ce87d10f117c`. Conflict resolution retains Codex delivery/resend controls and adopts main's scoped OTP banner helper/regression. Main's vendored Inter eliminates the earlier offline font download dependency.
- Scoped review found a pre-existing lost-fragment defect and a new interaction with main's reasoning fold; [issue 9553](https://github.com/jikig-ai/soleur/issues/9553) tracks the repair in this draft PR. The per-turn Web mapper now accumulates translated item deltas and replaces replay snapshots, retaining separate items under a 32-item / 256 KiB aggregate UTF-8 cap. Overflow fails visibly without evicting earlier text. Routine output semantics are preserved. Synthetic regression definitions precede implementation, but local suites and local TDD execution remain skipped by user instruction. TypeScript, scoped ESLint and the custom Semgrep scan passed. Independent integrity and user-impact reviewers found no remaining scoped defect; full-branch review and authenticated QA remain incomplete.
- The [current Node 22 record](node22-build-6d67da6a.md) owns compiler controls, hashes and limits. The first default-heap build crashed in Next TypeScript after successful Webpack compilation. A fresh export with a 4 GiB Node heap and 8 GiB container cap passed the full Next build/typecheck/routes, custom server and config compilation, still with network disabled and synthetic configuration. The cached image's repository digest differs from the production Dockerfile pin; no runtime, retained-schema recovery or authenticated preview is qualified.
- Exact-source [CI 37352290494](https://github.com/jikig-ai/soleur/actions/runs/37352290494), [tenant integration 37352290431](https://github.com/jikig-ai/soleur/actions/runs/37352290431), CLA, secret scan and quality guards passed with 84 passing checks and six skips. These verdicts precede this evidence commit, whose checks must be observed separately. The earlier evidence head `034fabb804de2b871b2c520bff0f947941af8a1d` also passed its own CI; historical observations remain source-specific.
- Remaining chain: production-compatible recovery application and retained-schema rehearsal → authenticated branch screenshots → eligible routine Codex consumer → separate permitted Web matrices and attributable mode-specific CLO dispositions. API-key remains PENDING with no live authorization/key/deadline; managed hosted-auth remains BLOCKED. Reported US$5/seven-day controls do not authorize a provider call. Keep PR #9051 draft, Codex default-off and customer content blocked. No direct shared database/production writes, provider/auth calls, credential-value inspection, flag/cohort changes, authentication-state copying or human-verification retries occurred.

## Continuation update — 2026-10-06 published guidance and exact base pin

- Reverified supplied head `696a76dfb04726b68dfaa4d9edd87c328270fa87`: local and remote matched and PR #9051 was OPEN, draft and CLEAN. Exact-head [CI 37354795043](https://github.com/jikig-ai/soleur/actions/runs/37354795043), [tenant integration 37354794944](https://github.com/jikig-ai/soleur/actions/runs/37354794944), CLA, secret scan and [quality guards 37355081211](https://github.com/jikig-ai/soleur/actions/runs/37355081211) passed. The rollup included 89 successes, six skips and 11 cancellations; the earlier cancelled quality-guard run was replaced by the successful run, not counted as passing. These observations precede this documentation commit and require fresh checks after push.
- The operator requested published OpenAI evidence and guidance for account-only facts. The [public-source and account guide](account-evidence-guide-2026-10-06.md) owns the continuing attributable CLO assessment, official links, optional read-only account paths and prepared provider clarification. Published agreement/DPA discovery is discharged. Existing Jikigai/Soleur owner attestation is retained; any negotiated override, actual project controls and exact hosted-route permission remain distinct. No provider message or interest-form submission occurred. API-key remains PENDING without live authorization; existing managed hosted auth remains BLOCKED.
- The [exact-base Node 22 record](node22-pinned-build-696a76df.md) owns the successful isolated compilation at the supplied source SHA. Node v22.22.1 ran from the cached image matching the production base pin; Next/Webpack, TypeScript/routes, server and config compilation passed with network disabled and synthetic configuration. This resolves the prior base-image mismatch while leaving dependency/tool parity, application runtime, recovery rehearsal and authenticated preview unqualified. No existing database was used and no local suite ran.
- Session maintenance observed newer main `49d06d60a6ea9d8f68d3366e7c29f00ce06b0f0f`, eight commits beyond the incorporated `c35116046b2542eaec70d19d18a39b7e05ac59ea`. This source-specific evidence continuation performs no code resync; then-current main must be reconciled before promotion. The [session probe learning](../../learnings/runtime-errors/2026-09-30-codex-session-tool-and-diff-errors.md#continuation-probe-errors--2026-10-06) records failed probe shapes. The Markdown invoker excludes project evidence paths, so its no-files result is not a lint pass for these documents.
- Remaining chain is recovery application qualification and retained-schema rehearsal → authenticated branch screenshots → eligible routine consumer → separate permitted Web matrices and attributable mode-specific CLO dispositions, followed by full-branch review and promotion gates. Keep PR #9051 draft, Codex default-off and customer content blocked. Local suites remain skipped; no credential-value inspection, provider/auth call, shared database/production write, flag/cohort change, browser-authentication copy or human-verification retry occurred. Reported US$5/seven-day controls do not establish an actual key or deadline.

## Continuation update — 2026-10-06 main sync and scoped integration

- The pushed guide/evidence head was `d18c5a249e492da96dbe9d5a242e0f600490894c`. GitHub then reported BEHIND. Main `5b27b302c12da53ab2982fe34e161e0e3b4f5345` merged cleanly and was pushed at `9304505dbd263a5ccf1059300d7acdffc3df7336`. Local TypeScript and whitespace validation passed; no local suite ran. Main's later `1f3c7c2cc0441383cbafc13e9718f20af7f7ad7f` adds only two existing email-vendor documentation updates and also merged cleanly. Application/plugin/script source remains byte-identical to `9304505d`; later main movement still requires reconciliation before promotion.
- Scoped independent integrity review of pushed `9304505d` found no integration defect, verified both-parent preservation of Codex admission/mode/history/text/delivery controls and all four earlier evidence documents, and checked their local links and compiler hashes. Scoped user-impact review requested explicit completion-frame coverage; the plan now names replay-cursor and `inbox_item.read_at` risks, the existing before-cursor/before-card conversation guards and inspected foreign-frame regressions. Codex terminal dispatch does not invoke the new `notifyTaskCompleted` seam, so its completion-card/inbox parity remains unqualified, not silently covered by upstream's two-Claude-lineage tests. This is not full-branch review or authenticated QA.
- The [resynced exact-base compilation record](node22-pinned-build-9304505d.md) owns the fresh successful Node v22.22.1 Next/Webpack/TypeScript/routes, server and config compilation at `9304505d`. All four steps exited zero with the same network-disabled, synthetic-config controls. Compiler containers were removed. Exact base parity does not qualify production runner/dependency/tool parity, retained-schema recovery or authenticated preview.
- At the latest source-head probe, [CI 37426126628](https://github.com/jikig-ai/soleur/actions/runs/37426126628), [tenant integration 37426126611](https://github.com/jikig-ai/soleur/actions/runs/37426126611) and other checks were still running, while CLA, secret scan and quality guards had passed. The monitor reported 70 passes, six skips and 12 pending, with no fail/cancel at that probe; this is not a complete CI verdict. Fresh exact-head checks are required after this evidence/documentation merge commit. The GitHub push advisory was traced to 11 already-open default-branch Dependabot alerts, separately from this scoped review.
- Published OpenAI discovery/account guidance is complete at the documentary level. API-key remains PENDING and existing managed hosted auth BLOCKED; no live permission, key or deadline was established. Keep draft/default-off/customer content blocked. The recovery → authenticated screenshots → eligible routine consumer → separate permitted Web matrices → attributable mode-specific CLO disposition chain, full-branch review and promotion remain incomplete under the existing execution limits.

## Continuation update — 2026-10-06 recovery readiness

- Supplied head `8ad1754705e76153fd6f8a91698157305f89581c` was reverified OPEN,
  draft and CLEAN, with local/remote agreement and a clean worktree. Exact-head
  [CI 37427018802](https://github.com/jikig-ai/soleur/actions/runs/37427018802),
  [tenant integration 37427018889](https://github.com/jikig-ai/soleur/actions/runs/37427018889),
  CLA, secret scan and quality guards passed: 84 passing checks, six skips,
  no unresolved checks. These observations precede this documentation update.
- The [recovery readiness record](recovery-readiness-2026-10-06.md) names the
  current-source forward-recovery candidate, verifies its five retained hashes,
  records current cached dependency drift and scoped static invariant coverage,
  and prepares the exact isolated rehearsal scope. No runner parity or dynamic
  recovery is qualified. The existing non-CI migration fixture targets shared
  local Supabase and cannot be reused unchanged for this isolated rehearsal.
- Local suites and dynamic rehearsal remain held pending clarification of the
  local-verification scope. No credential-value inspection, provider/auth call,
  runtime/database startup, shared database/production write, flag/cohort change,
  browser-authentication copying or verification retry occurred. All subsequent
  qualification, full-branch review and promotion gates remain open; keep draft,
  default-off and customer content blocked.

## Continuation update — 2026-10-06 isolated recovery attempt

- User authorized one wholly synthetic disposable recovery rehearsal; local suites and other live/provider restrictions remained held. A fresh PostgreSQL container with `--network=none` created a disposable database. The 13 unchanged scoped migration bodies applied successfully, synthetic fixtures and setup assertions completed, and the initial snapshot command exited zero.
- The run stopped while checking PostgREST's container configuration: the harness's Docker network-mode assertion compared the requested container name with Docker's returned shared-network value and rejected it. The cleanup record confirms the PostgreSQL and PostgREST containers were removed. No application restart, post-state comparison, recovery scenario SQL, screenshots, auth/provider access or egress occurred. The rehearsal was not retried.
- The source-head locked Node 22 build also completed its eight offline steps, including app build/routes, server/config compilation, development-sign-in tripwire and native runtime resolution. [Build record](recovery-build-845d1455.md) carries the lockfile and artifact hashes. Install scripts and full runner tooling remain unqualified.
- [Recovery readiness](recovery-readiness-2026-10-06.md#isolated-rehearsal-attempt-incomplete) records the partial result and boundaries. The [earlier exact-source build record](node22-pinned-build-9304505d.md) and current [locked-dependency build record](recovery-build-845d1455.md) prove compilation only; this attempt does not qualify recovery, runtime parity or Web compatibility. A further recovery attempt would need its own authorization, followed by authenticated screenshots, an eligible routine consumer, separate permitted Web matrices, attributable mode-specific CLO dispositions, full-branch review and promotion gates.
- PR #9051 remains draft, Codex default-off and customer content blocked. API-key remains PENDING with no live permission/key/deadline; managed hosted auth remains BLOCKED. No credentials were inspected, no provider/auth call or shared database/production write occurred, no flag/cohort changed, and no browser authentication state was copied. Local suites remain held.

## Continuation update — 2026-10-06 latest-main resync

- Main advanced to `d58f804f78180e60e2e380a8f10b1c5d88ee8d1f`. The branch merged it without conflicts and pushed at `12c8c9b09f3217770dd651dba84ac6665af34708`. Main includes broad web-platform/runtime changes; the pre-resync candidate build above is historical and does not compile that merged source head.
- The exact pushed-head CI monitor settled at 84 passes, six skips, zero failures, zero cancellations and zero pending. The PR remained draft and CLEAN when queried. The PR description was updated to distinguish main-head CI from the pre-resync build and incomplete synthetic rehearsal.
- Local suites remain held. Full-branch review, authenticated screenshots, recovery app startup/retained-state scenarios, routine consumer eligibility, separate permitted Web matrices, attributable mode-specific CLO dispositions and promotion remain incomplete. Keep draft/default-off/customer content blocked. API-key remains PENDING and managed hosted auth BLOCKED.
- Main advanced again to `cf2c01f0a08b68fe460587511fee015decab56d8`; it merged without conflicts in `3ac2cb3be79d6b724416b51ff307b1e342212f50`. The prior exact-head monitor for `a5870b8bd4781ad44b6fbf2db6b13e84fd22b8da` had not settled and was stopped when this newer main commit was discovered. Fresh CI for the current merge head must settle before recording a verdict or refreshing the PR checks summary.
- Main advanced through six more commits to `ed6083309f2c769c50396f7521d4d47741ca8da6`, including the Anthropic credential sandbox-deny change. They merged without conflicts in `72d8125afe4497da51a1bde1fa4f6711582b226c`. The prior head `75f5eaeb37b120ebfcfb57ab8426fb564b3e222b` had 84 passes, six skips and no failures/cancellations/pending; this new merge head still needs exact-head CI. The PR description still points at `75f5eaeb` and must be refreshed after the new verdict.

## Continuation update — 2026-10-07 latest-main resync

- The recovery evidence commit `371fecb3e6d938db3171e2377f76eb19baf057be` was pushed. The push-time notice of 18 default-branch vulnerabilities was checked against GitHub's open Dependabot alert API; the current count is 18.
- GitHub reported PR #9051 BEHIND. Main advanced from `ed6083309f2c769c50396f7521d4d47741ca8da6` to `e4cd9bd48cdf529f8ef50fee6f917df32bd076f6`; the current `origin/main` merged without conflicts. This merge and the new evidence commit still need push and exact-head checks. Refresh the PR body only after recording the pushed head.
- A separately authorized synthetic recovery attempt is documented above. It ended before app process launch and did not qualify recovery. No further rehearsal is authorized. Local suites remain held; authenticated screenshots, eligible routine consumer, permitted Web matrices, attributable CLO dispositions, full-branch review and promotion remain incomplete. Keep draft/default-off/customer content blocked.

## Continuation update — 2026-10-06 separately authorized recovery attempt

- The user separately authorized one new synthetic recovery attempt after the first harness assertion failure. The corrected runner passed Docker's normalized container-ID check. On a fresh disposable `--network=none` PostgreSQL instance, database creation, all 13 scoped migration bodies, synthetic setup assertions and the pre-replacement snapshot passed. PostgREST and its local REST proxy started inside the isolated namespace.
- Candidate app startup failed before process launch: with the root filesystem read-only, Docker could not mount the plugin at `/app/shared/plugins/soleur` because that mountpoint is absent from the pinned candidate image. The harness confirmed removal of the app, proxy, PostgREST and PostgreSQL containers. No app health check, retained-state comparison, scenario SQL or external egress ran. This was the one separately authorized attempt and was not retried. Its pinned candidate source is `845d1455d55b76754c2cd4f3c9804a1f7d6888a1`, while the repository head observed was `d1cc746218c1437b4b61a77fca155453774df6c0`; current-source recovery remains unqualified.
- The bounded record is in ignored task scratch `.soleur/isolated-recovery-9051-attempt2/`; the tracked [recovery readiness record](recovery-readiness-2026-10-06.md#isolated-rehearsal-attempt-incomplete) records both incomplete attempts and the limits. Another rehearsal requires new explicit authorization and a source-current candidate. Local suites remain held, and authenticated screenshots, eligible routine consumer, separate permitted Web matrices, mode-specific CLO dispositions, full-branch review and promotion remain incomplete. Keep PR #9051 draft, Codex default-off and customer content blocked.

## Continuation update — 2026-10-07 account controls and candidate preparation

- Supplied head `66f424cb0a592a54ea33d12cc64a1cbbd627e8c6` and base `e4cd9bd48cdf529f8ef50fee6f917df32bd076f6` were reverified. All retrieved exact-head check records completed successfully or skipped, with no failure or pending record. These verdicts precede this evidence commit. PR #9051 remains OPEN and draft; no review, QA or promotion gate is discharged by CI.
- The operator reports no custom OpenAI contract override and no provider approval for the hosted integration. Organization screenshots show disabled sharing and per-call logging; the operator confirms the same selections after reload. The retention panel repeatedly cannot load storage, and General does not display region. The [sanitized intake](../archive/20261013-051752-feat-one-shot-codex-web-rollout/api-control-evidence-2026-10-07.md) records project binding/overrides, retention and region as unconfirmed and includes an unsent support-request template. Raw screenshots, local screenshot paths and account identifiers are excluded. This is factual intake, not a new attributable CLO disposition.

### Prepared application image

- The [source-current local candidate](recovery-build-66f424cb.md) passed all eleven preparation stages at source `66f424cb`, including full Next/TypeScript/routes, locked offline dependencies, server/config, local image assembly, read-only plugin mount and independent image/runtime hash verification. The missing-helper export, trace deadline, failed host-side registry metadata lookup and local commit deadline were diagnosed and preserved before corrected preparation. No OpenAI auth/provider call ran. The final assembly container was never started; filesystem probes started no Web app or database, and all task-owned preparation containers were removed. Production runner/tool parity remains unqualified.
- The one-use source-current recovery command is prepared but has not run. Its 13 selected migration bodies match source bytes; all 185 forward files are inventoried, and the other 172 remain unapplied by this fixture. No SQL executed this turn. The admission guard requires every named preparation stage, image identity and six named artifact hashes; static validation refused 20 incomplete variants.
- Another recovery rehearsal requires fresh explicit user authorization. Local suites, authenticated screenshots, eligible routine consumer, separate permitted Web matrices, attributable mode-specific CLO dispositions, full-branch review and promotion remain held. API-key mode stays PENDING; existing managed hosted-auth stays BLOCKED. Keep draft/default-off/customer content blocked. No credential-value inspection, direct shared database/production write, flag/cohort change or browser-authentication copying occurred. No provider message, interest form, release-image publication or deployment was performed.

## Continuation update — 2026-10-07 preparation main resync

- Evidence commit `7cf837c4075513943a83d8a65cf86ca8d2de77dd` was pushed and its CI watch armed. GitHub's push advisory was verified against the existing 18 open default-branch Dependabot alerts. Main advanced to `db99f2a261a3517879012955bebd4c0e719f34f7`, making the draft PR BEHIND; it merged cleanly as `387e36f75d730c1b8283c245d76263241412dff3`. Fresh checks must cover the next pushed head; no incomplete preceding-head verdict is called green.
- Git proved app/compiler/root-script/workflow/dependency bytes unchanged from compiled `66f424cb`. Only two plugin files changed; they were exported from merged `387e36f7` into a small local image layer. The assembly container never started. Fresh read-only plugin mounting and independent image checks passed, matching six app hashes and both new plugin hashes. Current image, source provenance and one-use command are in [the build record](recovery-build-66f424cb.md#main-resync-and-current-candidate). The original build remains distinct from the resync; no unnecessary app rebuild or local suite ran.
- Static fixture generation now binds to merged `387e36f7`; 13 migration bodies remain selected out of 185 files, and no SQL executed. The updated admission guard requires twelve named stages and refuses 21 incomplete variants. The new candidate has no recovery record and no rehearsal authorization. All existing customer-content, provider/auth, local-suite, QA/review and promotion holds remain unchanged.

## Continuation update — 2026-10-07 infrastructure main sync

- The preceding evidence head's advisory infra-document lint paired an account-report actor with the following automated image-proof description. A semantic heading separates the distinct subjects. The linter remains unchanged; its full changed-document scan passes across 20 files. The correction was pushed as `9a8639ca6b7292b20a0baa20c3567705f160075c`. The earlier watch reached its bounded deadline; fresh exact-head checks are owned separately and no timeout is a CI pass.
- Main advanced to `a0359450dddb6640144c712c231fab3e4aaceff4` and merged as `27c04a95ca007813847a17e4c765dc37e2d0aeb6`. Four deployment-guard shell files changed in the app; every other app file, compiler helper and dependency/workflow input is unchanged. Those production guard changes are outside this isolated renderer proof. The changed Soleur skill was refreshed in a small local image layer. [Current candidate scope](recovery-build-66f424cb.md#current-rendererplugin-candidate-after-infrastructure-main-sync) records the latest image, hashes and explicit runner/infrastructure limitation.
- Fresh read-only plugin binding and independent image checks passed for six renderer artifacts and three plugin files. All twelve required stages pass; the assembly container never started and every owned preparation container was removed. SQL generation remains static at merged `27c04a95`, selecting 13 of 185 files. The current one-use recovery command has not run and still requires fresh explicit authorization. All other execution, legal, review and promotion holds remain.

## Continuation update — 2026-10-07 authorized synthetic recovery

- The user explicitly authorized one synthetic rehearsal of the reviewed `27c04a95` candidate. The exact prepared command ran once with the recorded script digest; source/image/artifact admission passed against observed head `aeedc0ced9dfdf2d40e0fd312a3c3d85ffd05efa`. The [result record](recovery-build-66f424cb.md#separately-authorized-rehearsal--2026-10-07) owns candidate identity, timing, hashes, scope and warning analysis. Historical preparation statements above precede this new authorization.
- Fresh isolated database creation, 13 scoped migration/setup assertions, connected health and graceful stops for both app instances, exact retained-state comparison, scoped generation/owner/member/tenant/erasure SQL and result ledger all exited zero. Both app processes exited zero without OOM. Pre/post snapshot hashes match. Four application fetches stayed within local synthetic REST; no prohibited fetch was observed. All five owned containers were removed and an exact-prefix inventory was empty. No OpenAI provider/auth call, real credential, shared database/production write, customer content, flag/cohort change or browser-auth copy occurred.
- The one-use authorization is consumed. Production runner/tool/infra/workspace/observability parity, full historical schema, concurrency and live Codex-process recovery remain unqualified. Synthetic startup logs explicitly show absent production tools and configuration; a connected health response is not a full readiness attestation. Local suites, authenticated screenshots, eligible routine consumer, permitted separate Web matrices, attributable mode-specific CLO dispositions, full-branch review and promotion remain held. Keep PR #9051 draft, Codex default-off and customer content blocked.
- The preceding CI watch timed out while replacement checks were queued/running; it was not a pass. A fresh bounded watch owns the effective current-head checks. Account facts remain no custom override/no hosted approval, with project retention, overrides and storage/processing regions unconfirmed; the unsent support template remains available. No new CLO disposition or live API-key authorization is asserted.

## Continuation update — 2026-10-07 post-rehearsal main sync

- The rehearsed/evidence head `aeedc0ced9dfdf2d40e0fd312a3c3d85ffd05efa` settled with 84 effective checks passing, six skipped, no failures/cancellations/pending, and the draft PR CLEAN. This verdict precedes the new evidence/main-sync push and is not its CI result.
- Main advanced to `8bcbe0379aeddaec86d51e084276e643d1d84bd8`, containing API provider/cost-accounting hardening and Cursor adapter/plugin additions, and merged cleanly. Git confirms app and plugin source now differ from the rehearsed `27c04a95` candidate; the 13 selected migration bodies are unchanged. The [post-rehearsal scope](recovery-build-66f424cb.md#post-rehearsal-main-sync) preserves the successful source-bound proof while recording current-head recovery as unqualified. No rebuild or second rehearsal ran; the authorization is consumed. Fresh CI must cover the next pushed head.
- All subsequent suites, authenticated QA, routine eligibility, permitted Web matrices, attributable mode-specific CLO dispositions, full review and promotion remain held. Keep draft/default-off/customer content blocked and retain every credential/provider/shared-write/flag/browser-auth restriction. Account controls still need project-bound retention/override and storage/processing-region evidence; no hosted permission or custom override is reported.
- During new-head CI, main further advanced to `8b43d09caa6582a4abcf2216be4b486116cd4ad6` with sandbox-canary capture/projection and sandbox-config changes. That exact inspected SHA merged cleanly; the merge input was pinned to avoid a shared-ref race. Current-head recovery/tool parity remains unqualified, and no new rehearsal or local suite ran. Fresh checks must cover this additional sync; superseded workflow cancellations are not passes.
- The bounded watches of pushed `d9130c8014edb55cddd4aa71604707f3c61f40e7` ended with 83 effective passes, six skips and one pending aggregate `test` context, with no failures/cancellations. Direct run metadata confirmed that aggregate job queued at this exact head. This is incomplete CI, not a green verdict. Main `791c4244d860d66f8b350e06c64b706402419ecf`, containing Inngest infrastructure/workflow controls, was inspected, pinned and merged cleanly to resolve BEHIND. No rehearsal or local suite ran during this sync; the successful `27c04a95` synthetic proof remains source-bound and the remaining gates held. Fresh exact-head CI is required after push.

## Continuation update — 2026-10-07 exact-head CI and test-fixture main sync

- Supplied remote head `8933a41453d2e05b86e089bb1e8d386f42d487d1` settled with 84 effective passes, six skips and zero failures, cancellations or pending checks. [CI 37623346432](https://github.com/jikig-ai/soleur/actions/runs/37623346432) and [tenant integration 37623346427](https://github.com/jikig-ai/soleur/actions/runs/37623346427) both report `success` at that exact SHA. An earlier quality-guard run was canceled and replaced on the same head; its historical raw check records are not effective successes. The final required aggregates were queued without assigned runners before completing. The bounded watch exited after poll 29 with a measured green result; PR #9051 remained OPEN, draft and CLEAN. This verdict does not cover the following merge or evidence commit.
- Main `21d2a414806f4cf6695425861772a203ff7a39dc` was verified, inspected and merged cleanly as `1ee8ee647f3f6160c6be9e959d35b762eb8a5c75` after GitHub reported BEHIND. Its delta is the grandchild-liveness test fixture and documentation. An explicit diff verdict confirms unchanged application runtime, migration and plugin source relative to supplied `8933a414`; no application rebuild or recovery rehearsal ran. Fresh exact-head CI is required after pushing this merge and evidence.
- The successful `27c04a95` synthetic rehearsal remains source-bound and its one-use authorization consumed. Current-source and full-production recovery remain unqualified. Local suites, authenticated screenshots, eligible routine consumer, separate permitted Web matrices, attributable mode-specific CLO dispositions, full review and promotion remain held. Keep draft/default-off/customer content blocked. Project-bound sharing/retention inheritance or overrides and storage/inference-processing regions remain unconfirmed; no custom override or hosted approval is reported. No credential inspection, provider/auth call, shared database/production write, flag/cohort change or browser-auth copying occurred.

### Continuation environment diagnostics

- The prior temporary go-gate driver was absent. The three canonical shell gates were extracted from the verified installed go command into a new task-scoped driver; readiness and local classification passed. Sandbox-denied cleanup/tally locks and GitHub monitor access were retried through approved escalation. The failed network watch was stopped before replacement. Cleanup preserved the dirty root MCP registry, cleaned two independently classified merged worktrees and did not pull over the root's uncommitted change.
- The installed work skill does not carry the branch's CI-only test-hook reference. The committed project reference was read instead, with `bun-test` and `plugin-component-test` excluded under the continuing operator instruction and all non-test hooks retained. Truncated context reads were followed by focused reads and read-only context retrieval; no full review or execution gate is claimed from that retrieval.
- Commit output contained no hook verdict: the existing `core.hooksPath` is `/dev/null`, so retaining non-test hooks in the exclusion settings did not execute them. No Git hook configuration was changed. The documentation infra-step linter passed, and redacted Gitleaks scanning of the merge/evidence range found no leaks. The canonical Markdown selector explicitly excludes this session record, so its zero exit is a scope exclusion, not a Markdown lint pass. New-head CI remains the authoritative full gate; no local suite ran.
- A combined static-check/staging call could not write the sandbox-protected Git index. The following amend completed without the unstaged diagnostic note; the note remained intact. Staging was retried as a separate approved Git command and checked before the final amend. Future dependent Git writes must wait for a verified staging result; a successful later command does not repair an earlier failed write.

## Continuation update — 2026-10-07 navigation and collector main sync

- Evidence/main-sync head `6e982bfba9aec4016846e18d350ad3ea85a7b2c1` was pushed, the PR body updated and its bounded watch armed. That watch was deliberately stopped after poll 9 when newer main required another sync: its partial reading was 31 passes, four skips, 41 pending and 11 canceled quality-guard checks whose replacement remained pending. No complete CI verdict is claimed for `6e982bfba9`. GitHub's push advisory was checked against the existing 18 open default-branch Dependabot alerts; no dependency input was changed by this continuation.
- Main `5b0b1b004b49c5d645d73bad1ddb9ce12c0cb502` was verified, its delta inspected and merged cleanly as `0a11f2ad929352089fca95d6ee04add1c0f34530`. It brings the navigation-pending episode race fix, compact community collector output and associated definitions/documentation. Application and plugin sources change again; current-source recovery remains unqualified. The Article 30 word diff only adds the community collector's non-secret compact flag to its environment count and does not change the Codex amendments. This merge inspection is not a new CLO disposition or full review.
- Fresh exact-head CI must cover the next push. No rebuild, recovery retry, local suite, authenticated screenshot, routine execution, provider/auth call, credential inspection, shared database/production write, flag/cohort change or browser-auth copying ran. The one-use rehearsal authorization remains consumed, all later gates held and Codex default-off/customer content blocked.

## Continuation update — 2026-10-07 workflow-level CI failure and infrastructure sync

- Pushed `20f85ee39b8a23f0413476032f3786699125c82e` and its PR body were verified, with a clean worktree and zero unpushed commits. Its watch without explicit network escalation lost GitHub access after the initial probes and timed out without a measured final state. An approved external watch then reported 83 effective passes, six skips and no non-pass check records. This is a check-list result only, not a successful CI workflow verdict.
- [CI 37638922063](https://github.com/jikig-ai/soleur/actions/runs/37638922063) is completed with `failure` at exact head `20f85ee39b`. All 35 returned jobs have `success`; the required `test` aggregate is absent from both the job and check-run APIs. GitHub's public run page reports an internal server error. Failed-job log retrieval returned no failed-job log. Tenant integration and replacement quality guards succeeded, but current-head CI remains failed/unqualified. No local test failure or code cause is inferred from GitHub's workflow error.
- The [CI-only procedure](../../../../plugins/soleur/skills/work/references/ci-only-test-hook-exclusions.md) now requires successful exact-head workflow conclusions and the configured required aggregates, plus explicit handling when Git commit hooks did not run. This closes the verification guidance gap; the installed monitor still grades reported checks only, so its green line requires the additional run-level probe. No full review or promotion gate ran.
- Main `7bb0fbffc23939f305cc6effb39aace66489a2a7` was inspected and merged cleanly as `046ecda01a387a84579bb33c66405c815798c50f` to resolve BEHIND. It includes the Inngest bootstrap pin, NIC/egress grep conversions and founder acceptance-check skill additions. No production apply or deployment ran. Fresh exact-head CI is required after pushing this sync and evidence. Current-source/full-production recovery remains unqualified; the source-bound rehearsal authorization is consumed and every existing execution, QA, Web/CLO and promotion hold remains in force.

## Continuation update — 2026-10-07 authorized settings inspection

- Remote head `102713678834e8cb8a8142d97653693c1190f090` was reverified OPEN, draft and CLEAN with 84 effective passes and six skips. Exact-head CI, tenant integration and the latest body guards completed successfully; both required aggregates were present and successful. The worktree was clean with zero unpushed commits. This verdict precedes the new evidence update.
- The operator explicitly authorized read-only nominated-account settings inspection. The [access result](../archive/20261013-051752-feat-one-shot-codex-web-rollout/api-control-evidence-2026-10-07.md#read-only-inspection-authorization-and-access-results--2026-10-07) owns its scope, the independently observed Cloudflare gate, limited names-only access-reference discovery, the failed public support intake and unexecuted Admin API alternative. Both isolated browsers were closed; no challenge retry, credential-value inspection, browser-auth copying, inference, account change or external message occurred.
- The inspected newer main `411f034290ccc7a4e728ed36e7a8ad1a97c03569` contains scratch/cache cleanup changes and the approval-gated `.github/workflows/web-host-reboot.yml`. GitHub still reports CLEAN; these two commits were not merged during account inspection. No infrastructure workflow was dispatched.
- Current-source/full-production recovery remains unqualified and the `27c04a95` rehearsal authorization consumed. Local suites, authenticated QA, routine eligibility, permitted Web matrices, attributable mode-specific CLO, full review and promotion remain held. Keep draft/default-off/customer content blocked. The narrow account-read authorization does not authorize any of those gates.
- Evidence head `c449b2f885229f4e0278de7731349d4a095aa54f` was pushed and its PR body updated. GitHub then reported BEHIND. Its superseded watch was deliberately terminated before a complete verdict; no green CI result is asserted for that head. Pinned main `411f034290ccc7a4e728ed36e7a8ad1a97c03569` merged cleanly as `6e0a4c6c2e99e7f92eb9438b7d26c7b70c920a17`. The server delta is the Git-lock telemetry helper, with no migration body change. Fresh checks must cover the ensuing pushed head.
- The existing Git hook path is `/dev/null`; no hook configuration was changed and no hook verdict is claimed. Relevant documentation and fixture-content checks were invoked directly. The canonical Markdown selector excludes all three evidence/learning files, so that result is a scope exclusion. The infra-step linter initially flagged adjacent historical prose; its filename citation was corrected and the check passed, with the scanner behavior recorded in the existing [learning addendum](../../learnings/workflow-patterns/2026-07-04-human-in-the-loop-infra-steps-are-an-automation-bug-not-a-runbook-step.md#addendum--2026-10-07-historical-workflow-citations). Staged redacted secret scanning found no leaks before the evidence commit. No local suite ran.

## Continuation update — 2026-10-07 stock-gate main sync

- Pushed account-evidence head `a1c81e8b3cab3cabbc3c540a28ca09a234991928` reached 82 effective passes, six skips and one pending script-test shard at the final bounded-watch timeout, with no reported failures or effective cancellations. [Tenant integration 37675287305](https://github.com/jikig-ai/soleur/actions/runs/37675287305) and [replacement body guards 37675313010](https://github.com/jikig-ai/soleur/actions/runs/37675313010) completed successfully at that exact SHA; the required tenant aggregate succeeded. [CI 37675287248](https://github.com/jikig-ai/soleur/actions/runs/37675287248) was still running with its required `test` aggregate absent. This is incomplete CI, not a green verdict. All three bounded watches exited; no workflow was rerun.
- GitHub then reported BEHIND. Inspected, pinned main `eabd265ac8e7d6d8fb267c970ae1950072d6c212` merged cleanly, bringing class-aware infrastructure stock-gate closing messages and post-failure recovery diagnostics, plus their tests and documentation. This sync changes no Web application or plugin source and no migration body. No infrastructure workflow was dispatched. Fresh exact-head CI must cover the ensuing push; the prior verdict does not cover it.
- The authorized account inspection remains blocked by the observed human-verification loop. Actual project retention/inheritance and configured storage/processing regions remain unconfirmed; the documented read-only Admin alternatives remain unexecuted and the support request unsent. Current-source/full-production recovery remains unqualified, the `27c04a95` rehearsal authorization consumed, and every local-suite, QA, routine, Web/CLO, full-review and promotion hold remains in force. Keep the PR draft, Codex default-off and customer content blocked.

## Continuation update — 2026-10-07 support-handoff main sync

- Direct reinspection after the preceding timeout confirmed [CI 37675287248](https://github.com/jikig-ai/soleur/actions/runs/37675287248) completed successfully at `a1c81e8b3cab3cabbc3c540a28ca09a234991928`, with its required `test` aggregate present and successful. This later result supplements the earlier incomplete reading; it does not qualify a newer head. The initial monitor immediately after the next push briefly read old check records before new jobs appeared. That reading was rejected as new-head evidence and a replacement watch was armed after exact-head runs were visible.
- Stock-sync head `6bda4f0207849e2e984b495d62e2d6948d0fac56` and its PR body were pushed. Main advanced again while checks ran. Its watch was deliberately stopped at poll 14, with 48 effective passes, three skips, 36 pending and no failures or effective cancellations; no complete CI verdict is claimed. No test workflow was rerun.
- Inspected, pinned main `4bccac7269a37551abb005f0846a8c51f973ccf1` merged without conflicts. It brings support-handoff repository-connection state and composer query prefill, including application changes, tests and a committed design wireframe. The chat-surface merge preserves this branch's pending-session and resend behavior alongside the added prefill. This is limited merge inspection, not full review or authenticated QA. Migration bodies and plugin source are unchanged. Current-source/full-production recovery remains unqualified; no rebuild or rehearsal ran and the one-use authorization remains consumed. Fresh CI must cover the ensuing push. All account-access, qualification, QA, review and promotion holds remain as recorded above.

## Continuation update — 2026-10-07 credential and watchdog main sync

- Support-sync head `7d37f11c852f72c272286511453a3582024e6e1a` settled with 84 effective passes, six skips and zero failures, effective cancellations or pending checks. [CI 37681660821](https://github.com/jikig-ai/soleur/actions/runs/37681660821), [tenant integration 37681660853](https://github.com/jikig-ai/soleur/actions/runs/37681660853) and [replacement body guards 37681660756](https://github.com/jikig-ai/soleur/actions/runs/37681660756) completed successfully at that exact SHA, with both required aggregates present and successful. Superseded stock-head CI was explicitly canceled to release its PR workflow slot; no test workflow was rerun. An extra poll after the watch exited returned a closed-session error. The completed result was retained and independently verified; the [polling addendum](../../learnings/2026-09-07-every-instrument-i-built-to-check-my-own-work-could-not-tell-clean-from-never-ran.md#addendum--2026-10-07-completed-polling-sessions) records the correction.
- Documentation head `27b92f390e887a956b5bec1b3f43a02c13405408` added only that learning. Its bounded watch timed out at 81 effective passes, six skips and two pending script shards, with no failures or effective cancellations. [Tenant integration 37686999547](https://github.com/jikig-ai/soleur/actions/runs/37686999547) and [replacement guards 37687045721](https://github.com/jikig-ai/soleur/actions/runs/37687045721) completed successfully at that SHA; the required tenant aggregate succeeded. [CI 37686999745](https://github.com/jikig-ai/soleur/actions/runs/37686999745) remained in progress with its required `test` aggregate absent. This is incomplete CI, not a green verdict for that head.
- Main advanced to pinned `cc4fa34d9d03a67d1a3554fedbb144cdb6c556fa` and merged without conflicts. It includes test-runner watchdog debounce/reaping changes and credential-argument transport/scanner changes, including a value-free credential-refusal telemetry marker and community/plugin guidance. Migration bodies are unchanged, but application and plugin source differ again from the rehearsed candidate. Limited source inspection is not full review, new CLO evidence or current-source recovery qualification. No community script, infrastructure workflow, local suite, account read, credential-value inspection, provider call, recovery rebuild or rehearsal ran during this sync. Fresh CI must cover the ensuing push. The account access blocker, consumed rehearsal authorization and all qualification, QA, review and promotion holds remain unchanged.

## Continuation update — 2026-10-08 RLS setup timeout

- Head `fe5ac8ec33753a03dcac5268cdc3b17a0f7aac79` settled at 83 effective passes, six skips and one cancellation, with zero pending. [CI 37689946742](https://github.com/jikig-ai/soleur/actions/runs/37689946742), [tenant integration 37689946780](https://github.com/jikig-ai/soleur/actions/runs/37689946780) and [replacement guards 37692541964](https://github.com/jikig-ai/soleur/actions/runs/37692541964) succeeded at that SHA; both required aggregates succeeded. Overall checks were not green: [RLS 37689946758](https://github.com/jikig-ai/soleur/actions/runs/37689946758) exceeded the 25-minute job deadline during package-index retrieval. Migration bootstrap/application, fuzzing and parity never ran; this cancellation provides no security-harness or recovery proof.
- The same unconditional PostgreSQL-client installer was verified on main. [Issue #9740](https://github.com/jikig-ai/soleur/issues/9740) was filed and verified OPEN before replacing the installer with an unconditional runner-client version assertion. Static workflow validation passed before the change. Fresh exact-head CI must prove the changed workflow executes migration application and the actual fuzz harness; the loopback guards, parity conditions and deadline are retained.
- Main is included through `cc4fa34d9d03a67d1a3554fedbb144cdb6c556fa`; fetched `f2ffb7bfb2d305cc65c7398a3a47c92d98990c13` remains unmerged. The maintenance-scope question is unanswered. After allowing time for a reply, the stated assumption is to finish validation of the account-evidence/CI-fix head without beginning another main-sync cycle. This is not a user selection or a current-main/promotion verdict.
- Cloudflare still blocks the authorized read-only account inspection. No challenge retry, credential-value inspection, browser-auth copying, inference, settings/key change, recovery rebuild/retry, direct shared-database/production write or flag/cohort change occurred. Local suites, recovery qualification, authenticated QA, routine eligibility, permitted Web matrices, mode-specific CLO, full review and promotion remain held. Keep draft/default-off/customer content blocked; the one-use rehearsal authorization remains consumed.

## Continuation update — 2026-10-08 draft maintenance resumed

- Direct reinspection confirmed [CI 37694245115](https://github.com/jikig-ai/soleur/actions/runs/37694245115) completed successfully at `9ba7a60e8b28e8f9ebabb22529cc411bfc10bbcd`, including the final script shard and required `test` aggregate. [RLS 37694245340](https://github.com/jikig-ai/soleur/actions/runs/37694245340) and [tenant integration 37694245197](https://github.com/jikig-ai/soleur/actions/runs/37694245197) succeeded at that SHA; production parity was skipped. The updated PR description's [guards 37821549044](https://github.com/jikig-ai/soleur/actions/runs/37821549044) succeeded. All 25 configured required checks were green, and the bounded watch settled at 84 passes, six skips and no failures, effective cancellations or pending checks. The worktree was clean with zero unpushed commits; this verdict does not cover the ensuing main sync.
- The operator's subsequent “continue” was interpreted as resuming main-sync/CI maintenance while retaining every explicit qualification and promotion hold. PR #9051 was verified OPEN, draft and outside the merge queue, with auto-merge disarmed. Inspected, pinned main `6f72b32e580bb8b7a79d7d328c6964b075c83004` merged without conflicts as `b904fc91cb426dda72fd088c110fa2df3e64c465`. Its 15 commits include constant-parent sandbox tenant denial, the plugin destructive-command guard, Inngest bootstrap/heartbeat changes, origin-log deduplication, test-harness conversions and merge-queue-aware ship tooling. Migration files are unchanged. Limited merge inspection is not full review, authenticated QA, CLO disposition or current-source recovery qualification. Fresh exact-head CI must cover the ensuing push.
- The existing Git hook path remains `/dev/null`; no hook execution or current local-suite result is claimed. No account read, challenge retry, credential-value inspection, provider call, recovery rebuild/retry, shared-database/production write, infrastructure dispatch, flag/cohort change or browser-auth copying ran. The source-bound `27c04a95` rehearsal remains the only successful synthetic recovery evidence and its one-use authorization is consumed. Keep draft/default-off/customer content blocked; all later execution, QA, routine, Web/CLO, full-review and promotion gates remain held.
- `git diff --check` and the applicable infra-documentation check passed. The canonical fixture-content selector excludes this historical session record; the matching new learning file passed its content check. The [direct-validation learning](../../learnings/workflow-patterns/2026-10-08-direct-validation-must-respect-hook-selectors.md) records the overbroad initial checker invocation, the read-only Git-index sandbox refusal and a corrected linter-path guess. These are validation/process observations, not current-source runtime qualification.

## Continuation update — 2026-10-08 infrastructure convergence main sync

- Maintenance head `a8fddddc65f07c59905213fcfec1541cd5380fcc` completed [CI 37824865510](https://github.com/jikig-ai/soleur/actions/runs/37824865510), [tenant integration 37824865562](https://github.com/jikig-ai/soleur/actions/runs/37824865562) and [RLS 37824865726](https://github.com/jikig-ai/soleur/actions/runs/37824865726) successfully, including both required aggregates, migration application and actual fuzzing. Production parity was skipped. Replacement guards 37825119010 and final description guards 37828332892 succeeded at that head; initial guards 37824865709 were canceled and superseded. The bounded primary watch settled with 84 effective passes, six skips and no failures, effective cancellations or pending checks. Fresh reinspection confirmed all 25 required checks successful, a clean worktree and zero unpushed commits. That verdict precedes this new sync.
- The subsequent “continue” resumes draft maintenance without lifting execution or promotion holds. PR #9051 was verified OPEN, draft, outside the merge queue and with auto-merge disarmed. Inspected, pinned main `3ed3e4e6da7c4e55e40daa687d604034df544ffe` merged without conflicts as `0c1103ef43acd635ca91f751b198fd1ffce177b9`. Its two commits bring the Sentry declared-pending detector audit fix and workspace-plaintext-retirement infrastructure convergence, including sole-copy volume/attachment protection and retired destructive paths. Application runtime, components, libraries and migration bodies are unchanged from `a8fddddc`; infrastructure and recovery assumptions change. Source inspection and inherited legal records do not constitute new live infrastructure verification, full review, CLO disposition or production recovery qualification. No infrastructure workflow was dispatched. Fresh exact-head CI must cover the ensuing push.
- Keep draft/default-off/customer content blocked. Local suites, recovery qualification, authenticated screenshots, eligible routine consumer, permitted Web matrices, attributable mode-specific CLO, full review and promotion remain held. The successful `27c04a95` synthetic rehearsal remains source-bound and its one-use authorization consumed. Account sharing/retention inheritance and configured storage/processing regions remain unknown; challenge retries remain stopped, Admin alternatives unexecuted and the support request unsent. No credential-value inspection, provider call, browser-auth copying, settings/key change, recovery rebuild/retry, shared-database/production write or flag/cohort change occurred.

## Continuation update — 2026-10-08 resolver budget and test conversion sync

- Documentation head `19583600ca64fcfa8036e0428f4386fc793d01d5` completed
  [CI 37835550689](https://github.com/jikig-ai/soleur/actions/runs/37835550689),
  [tenant integration 37835550859](https://github.com/jikig-ai/soleur/actions/runs/37835550859)
  and [RLS 37835550793](https://github.com/jikig-ai/soleur/actions/runs/37835550793)
  successfully, with both required aggregates, migration application and
  actual fuzzing. Production parity was skipped. Final description
  [guards 37838597606](https://github.com/jikig-ai/soleur/actions/runs/37838597606)
  succeeded. All 25 required checks passed; the final bounded watch exited
  with 84 passes, six skips and no failures, effective cancellations or
  pending checks. Worktree cleanliness and zero unpushed commits were
  reverified. This verdict precedes the ensuing main sync.
- The operator's subsequent “continue” resumes draft maintenance without
  releasing execution or promotion holds. PR #9051 was verified OPEN, draft,
  outside the merge queue and with auto-merge disarmed. Inspected, pinned main
  `fd1c4d5cac6f0129fa5682333fd12ccd2e7974a4` merged without conflicts as
  `4b550847be205ba5170d014733cb8a9f81008955`. Its two commits bring the
  cumulative DNS-resolution tick budget with additive-only retention of
  unattempted hosts, companion boundedness tests and fixture-baseline updates,
  plus the S2 shell-test grep conversion and a tightened sweep deferral.
  Application runtime, components, libraries, migration bodies, dependency
  manifests, plugin skills/agents and workflow files are unchanged from
  `19583600ca`. Infrastructure and recovery assumptions change.
- Limited read-only merge-scope inspection used pinned diffs and a repository
  research agent; it was not full-branch review or a promotion sign-off.
  Incoming S2 dated planning snapshots retain differing hand-edit counts
  and operand descriptions; this sync uses final code and conversion evidence
  rather than treating those historical snapshots as current instructions.
  No correction of those dated records is part of this maintenance change.
  Shell syntax and whitespace checks passed. Git hooks remain disabled at
  the existing `/dev/null` path; no local-suite or hook-execution result is
  claimed. Fresh exact-head CI must cover the ensuing push.
- Keep draft/default-off/customer content blocked. Local suites, current-source
  and production recovery, authenticated screenshots, routine eligibility,
  permitted Web matrices, attributable mode-specific CLO, full review and
  promotion remain held. The `27c04a95` rehearsal remains source-bound and
  its one-use authorization consumed. No account read, challenge retry,
  credential-value inspection, provider call, browser-auth copying, recovery
  rebuild/retry, settings/key change, shared-database/production write,
  infrastructure dispatch or flag/cohort change ran. Project controls and
  regions remain unconfirmed; Admin alternatives are unexecuted and the
  support request unsent.

## Continuation update — 2026-10-08 watchdog failure evidence

- Head `a127f03be37c5ade6099a7a6d91865f12c19b76d` completed
  [CI 37840920141](https://github.com/jikig-ai/soleur/actions/runs/37840920141)
  with a failed script shard 5 and failed required `test` aggregate. Its C.9
  fixture intentionally killed its runner, then observed no watchdog announce
  within 20 seconds and a surviving fixture child after another 10 seconds.
  All other CI jobs passed. This is a completed assertion failure, not an
  unexplained runner crash or a green verdict. RLS 37840920994 succeeded with
  migrations and actual fuzzing; production parity was skipped.
- The runner and C.9 test are byte-identical at that head, included main
  `fd1c4d5cac` and subsequently fetched main
  `d0b5d2e35b16e49a5a968534e82e149332464509`. Main's shard 5 passed in runs
  37835632720 and 37840201709. This establishes shared source, not root cause.
  Limited research found that the fixture discarded its private output log.
  [Issue #9791](https://github.com/jikig-ai/soleur/issues/9791) was filed and
  verified OPEN before adding watchdog-only tracing to the copied synthetic
  C.9 sandbox and printing bounded private-log/trace tails on failure. The
  production runner is unchanged. A future green CI result alone does not
  resolve the unexplained failure or close that issue.
- Pinned main `d0b5d2e35b16e49a5a968534e82e149332464509` merged without
  conflicts. Its changes are confined to ADR-277 and archived decision notes;
  they do not repair this failure. The queue-state read confirmed OPEN,
  not queued and auto-merge disarmed before the merge. Shell syntax and
  applicable static documentation checks cover this maintenance patch;
  local suites and hook execution remain held. Fresh exact-head CI must
  verify the diagnostic fixture change and ensuing push.
- All execution and promotion holds persist: default-off/customer content
  blocked; no current-source or production recovery retry, authenticated QA,
  routine qualification, permitted Web matrices, mode-specific CLO, full
  review or promotion. The `27c04a95` rehearsal authorization remains consumed.
  Project controls/regions remain unknown, challenge retries stopped, Admin
  alternatives unexecuted and support unsent. No provider call, credential
  inspection, browser-auth copying, shared-production write or flag change ran.

## Continuation update — 2026-10-08 RLS shared-schema deadlock workaround

- Diagnostic head `91e12825f9` and documentation-only follow-up `bd00501b25`
  were superseded before their CI completed; their watches were deliberately
  stopped and superseded workflows canceled. They carry no green verdict.
  Head `d445c1159cd843de7588ed7ef92800b053cd055f` then failed
  [RLS 37844980733](https://github.com/jikig-ai/soleur/actions/runs/37844980733)
  after successful migration application. The actual harness reported 130
  passes and one PostgreSQL 40P01 failure at the repair test's trigger drop;
  parity did not run. Main CI 37844980534 and tenant integration 37844980572
  remained in progress during diagnosis. No green verdict is asserted.
- The same repair test exists on pinned main. Existing
  [issue #9779](https://github.com/jikig-ai/soleur/issues/9779) was verified
  OPEN and a separate active draft initially had no changed files. Limited
  read-only inspection established parallel files sharing one disposable
  schema, including transactional DDL; backend/OID identities were not
  recovered. The workflow now appends `--no-file-parallelism` only to its
  standalone RLS invocation, retaining test bodies, positive controls,
  loopback restrictions, migrations, parity conditions and deadlines. This
  CI-only workaround does not close the issue or alter the package script.
- `actionlint` without its ShellCheck integration, whitespace checking and
  the learning-content gate passed. Fresh exact-head CI must verify the
  actual serialized harness and both required test aggregates. The C.9
  diagnostics remain; issue #9791 remains open because tracing is not a
  demonstrated root-cause correction. No local suite, provider call,
  recovery rebuild/retry, credential inspection or shared-database write ran.
  All existing qualification, account/browser, flag/cohort, full-review and
  promotion holds persist; keep draft/default-off/customer content blocked.

## Continuation update — 2026-10-09 sandbox and RLS retry main sync

- Head `2fc7bc84ad0fa8cec3638423b0199e9573b31c21` completed
  [CI 37846192187](https://github.com/jikig-ai/soleur/actions/runs/37846192187),
  [tenant integration 37846192195](https://github.com/jikig-ai/soleur/actions/runs/37846192195)
  and [RLS 37846192219](https://github.com/jikig-ai/soleur/actions/runs/37846192219)
  successfully, including both required aggregates and script shard 5. The
  RLS log confirms the serial-file command, nine passing files and 131 passing
  tests; production parity was skipped. Replacement guards 37846243544 passed.
  All 25 required checks passed. The primary watch exited at poll 66 with 84
  passes, six skips and no failures, effective cancellations or pending checks.
  The worktree was clean with zero unpushed commits. This verdict precedes the
  following merge; a green C.9 retry does not close issue #9791.
- Newer main made PR #9051 conflict. The queue-state read confirmed OPEN,
  outside the queue and auto-merge disarmed. Inspected, pinned main
  `01d2b5a0d840d2ec5fc5b43851d1540726ea97cb` brings ten commits, including
  sandbox proc/dual-root isolation and support credential gates, RLS retry
  boundaries, registry/rehearsal pins, credential-argument transport, test
  tier/grep conversions and secret-scan relevance gating. Application
  runtime and infrastructure inputs change; migration bodies and dependency
  manifests are unchanged. Limited source inspection is not full review,
  current-source recovery, new CLO evidence or authenticated QA.
- The only merge conflict was the shared RLS fixture. Resolution preserves
  the Codex engine, generation, history acknowledgment and returned context
  inside main's new retried committed transaction, using its `t` handle.
  The feature's three expected-error savepoint catches now rethrow transient
  SQLSTATEs to the whole-transaction retry before treating expected 55000
  errors as assertions. Main's census and retry boundaries remain; the
  workflow's serial-file option and bounded C.9 diagnostics remain. Issue
  #9779 was independently closed by merged PR #9793 before this sync; no
  duplicate closure is claimed. Fresh exact-head CI must cover the merge.
- Shell syntax, workflow actionlint without ShellCheck and whitespace checks
  passed. Type checking covers the merged application; no local suite or
  hook execution ran. Keep draft/default-off/customer content blocked. All
  recovery, authenticated QA, routine/Web qualification, mode-specific CLO,
  full-review and promotion holds persist. Rehearsal remains bound to
  `27c04a95` with authorization consumed. No recovery retry, provider call,
  credential inspection, browser-auth copying, shared-production write,
  infrastructure dispatch or flag/cohort change occurred. Project controls
  and regions remain unknown; challenge retries are stopped, Admin
  alternatives unexecuted and support unsent.

## Continuation update — 2026-10-09 resumed local fixture suites

- The user's subsequent `continue` followed the direct question asking whether
  to resume local test suites. This releases the local-suite hold only. Recovery
  rebuild/retry, provider calls, authenticated screenshot QA, routine/live Web
  qualification, mode-specific CLO, full review and promotion remain held.
  Keep PR #9051 draft, Codex default-off and customer content blocked.
- At source `f9a4d27205b25cb39c1fc7cde0b87f79adea4543`, the selected local
  Vitest set passed: 25 unit files / 255 tests and five component files /
  66 tests, with no skips, failures, timeouts or unhandled-runtime warnings.
  JSON reports matched the exact selected file sets. These are fixture results;
  the routine bridge test does not qualify an eligible Inngest consumer.
- Main advanced to inspected, pinned
  `ceb1c6c1ba745b2dfcb90121d994a3650c843ec8`. Its twelve commits include
  tenant filesystem outer wrapping and the bundled-server path fix, Haiku
  model/CLI changes, autonomous-consent disclosure, Inngest backstop retirement,
  infrastructure transport/apt changes and test/knowledge-base maintenance.
  The merge completed without conflicts as
  `a84311e936fb970afce0d9dec3d4d10b42f8d1b5`. This changes runtime,
  dependency, infrastructure and schema inputs; source inspection is not
  production verification, full review or a new CLO disposition.
- The same 30-file set was rerun at that merged source and passed again:
  **255 unit tests and 66 component tests**, zero skips/failures/timeouts.
  Unit and component process exits were both zero; their JSON reports confirmed
  success and exact file membership. Earlier source results remain distinct.
  Node 22 TypeScript checking of the merged application also exited zero.
- Both runs used Node v22.22.1 and the worktree's own Vitest installation,
  separate `unit`/`component` projects, `forks`, one worker and no file
  parallelism. A temporary config imported the real repository config and set
  `envFile: false` and `envDir: false`; the child environment contained only
  runtime/path/test/git controls, with isolated HOME, scratch and workspace
  directories. No inherited provider credential or environment file was loaded.
  The selected adapters, repositories, transports and child processes use
  injected fixtures/mocks. No browser or live provider was invoked.
- Existing local dependencies were retained. The installed Claude CLI reports
  `2.1.280`, while merged source pins `2.1.293`; the selected tests do not launch
  that CLI. These results make no dependency/tool/production-runner parity claim.
  Full local battery, database integrations, RLS/parity, E2E, recovery and
  authenticated screenshot runs were not performed. No hook verdict is claimed;
  the existing `core.hooksPath` remains `/dev/null`. Fresh pushed-head CI is
  required after this sync and evidence update.
- The selected unit files are `codex-app-server-event-bridge`,
  `codex-app-server-event-buffer`, `codex-app-server-handshake`,
  `codex-app-server-launcher`, `codex-app-server-lifecycle-source`,
  `codex-app-server-protocol`, `codex-app-server-rpc-client`,
  `codex-app-server-session`, `codex-app-server-stdio`, `codex-code-adapter`,
  `codex-code-message-translator`, `codex-conversation-dispatch`,
  `codex-credential-provider`, `codex-held-turn-cache`,
  `codex-history-transfer-ack`, `codex-routine-dispatch`, `codex-web-runtime`,
  `codex-web-transport`, `codex-ws-events`, `agent-engine-dispatch`,
  `agent-engine-persistence`, `agent-engine-registry`, `agent-engine-route-guard`,
  `server/ws-handler-codex-production-boundary` and
  `ws-handler-session-started-capabilities`, each under
  `apps/web-platform/test/` with suffix `.test.ts`.
  The component files use the same directory and suffix `.test.tsx`:
  `agent-engine-settings`, `chat-surface-codex-history-transfer`,
  `error-card-confirm`, `message-bubble-retry` and `ws-client-resume-history`.
- Current-source/full-production recovery remains unqualified; the successful
  `27c04a95` rehearsal remains source-bound and its one-use authorization
  consumed. Account controls/regions remain unconfirmed, challenge retries
  stopped, Admin alternatives unexecuted and support unsent. All credential,
  browser-auth, shared-write, deployment and flag/cohort restrictions persist.

## Continuation update — 2026-10-09 second main sync

- Exact-head CI `37945413686`, tenant `37945413574` and RLS
  `37945413483` passed at `ad8e182e4962d5ca7ec7c9f7ceb9814a504f085c`,
  including both required aggregates. All 25 required checks passed; the
  completed watch reported 85 passes, six skips and no failures, effective
  cancellations or pending checks. RLS applied 186 migrations and passed
  11 files / 153 tests; production parity was skipped.
- Main then advanced by PR #9808 to pinned
  `32b2fe2abb6cb57b2badf0faf8efca0ac51990c0`. The conflict-free merge is
  `0e052b24dad93e34e695183bf420110e764ef3fd`. This changes CI push deduplication,
  structural tests and documentation. Codex application/UI files, Vitest
  configuration and setup files are unchanged, so the prior scoped fixture
  results remain applicable to those unchanged inputs; they were not rerun.
- Workflow actionlint without ShellCheck and whitespace checks passed.
  The focused `scripts/ci-push-dedupe.test.sh` passed with 139 assertions,
  47 of 47 mutants caught and 78 battery rows. It ran with a sanitized,
  credential-free environment, a fake GitHub CLI and temporary fixture writes.
  No live CI-elision variable was changed or inspected. Fresh pushed-head
  CI must cover this second merge; the previous head's success is not its verdict.
- Keep draft/default-off/customer content blocked. Recovery, authenticated
  screenshots, routine/live Web qualification, mode-specific CLO, full review
  and promotion remain held. The source-bound rehearsal authorization remains
  consumed; no recovery retry, credential inspection, provider invocation,
  shared-production write, deployment or flag/cohort change occurred.

## Continuation update — 2026-10-10 production candidate and egress sync

- Exact source `a2ff13ca8d567b30db1afd261c0ad31d51442a9a` passed all 25 required
  checks: CI `38084153918` and test aggregate, tenant `38084153892` and required
  aggregate, RLS `38084153889`, final description guards `38084195005`.
  Watch exited zero: 85 passes, seven skips, no failures/effective cancellations/
  pending. RLS applied 186 migrations with none skipped and passed 11 files /
  153 tests; production catalog parity was skipped.
- After presenting the exact source/digest-bound command, the user's `continue`
  approved one production-Dockerfile image build with public downloads/install
  scripts, a dedicated privileged builder and filesystem-only admission probes.
  It passed in 10m40s. [Executed result](production-image-build-a2ff13ca-2026-10-10.md)
  records the immutable runner/image/artifact/tool provenance, 1,345-file plugin
  admission, UID 1001, warnings and complete owned cleanup. The image remains
  labeled `a2ff13ca8d`; authorization is consumed and cannot be retried/repinned.
- Main advanced through `3ef5aa6e12c3f3c35db84d828441907cb6358646`, changing
  GitHub webhook draft-CI handling and 23 filtered plugin files, then through
  `149a5d3b4e10c1b62232004035185fd8ce66a87c`, adding default-off open-web-egress
  runtime/gateway/Dockerfile/compiler contracts and migration 158. The built
  image cannot establish parity with either synced source. Source inspection
  found `CI_DRAFT_LIGHT` absent; the next draft head still owes a full battery.
  No repository variable or account setting was changed.
- The egress sync conflicted only in the canonical/mirrored privacy bullet and
  legal hash map. Both Codex and web-access disclosures were preserved and
  canonical hashes regenerated; legal hash guard and final feature whitespace
  passed. Main's dispatcher, environment, sandbox and egress implementations
  were preserved. RLS cases retain both web-egress attacks and Codex generation/
  history-ack seeding within retried transactions and transient propagation.
- A pre-existing-main forwarder/default-path packaging mismatch is tracked as
  [Ref #9952](https://github.com/jikig-ai/soleur/issues/9952), verified OPEN.
  Source predicts zero-egress degradation for an entitled session; no runtime
  failure was observed. No payload fix, image rebuild or startup was performed.
  Existing Ref #9791 remains unresolved; green retries do not establish the
  watchdog root cause. Included #9793 addresses the closed #9779 tracker.
- The persistent selected30 local-suite authorization was recovered. Those
  fixture files were unchanged on main sync, but shared imports and tsconfig
  changed, so they were rerun. At `c1856ee92e8ff4ffd91db51ea91d506d7e693edc`,
  all 255 unit tests passed, but one component test dispatched before its
  selector's initial load completed; a missing observability hash mock also
  made the real logger print a formatter warning. Both fixture defects were
  fixed at `ce2be174179358eb44cacfc0d5e24c0eaa9546ad`, retaining the failed-save
  rollback assertions and asserting synthetic user-hash use.
- At that corrected source, the complete same 30-file set passed: 25 unit files /
  255 tests and five component files / 66 tests, exact file sets matched, no
  failures, skips, TODOs, timeouts or unhandled-runtime warnings. Focused checks
  of both changed fixtures passed first. Local Node v22.22.1 was recovered from
  the already-built image via one created-but-never-started container, removed
  before testing; no download/install/build ran. Node binary SHA-256:
  `243fd8938011479f41b3de101842150fa990f33fbbb3f7aabd330857f2d79e1d`.
  Sanitized environment, env-file loading disabled, fake adapters/processes,
  one fork worker, no file parallelism and 2 GiB heap remain. Broader local,
  database integration and authenticated browser suites were not run.
- Corrected local record:
  `.soleur/codex9051-local-fixtures-20261010T215600Z/verdict.json`, SHA-256
  `0033aeafadb415e3efdd48e744c4bae5edc1d1f4c5a0c66ecb0d166a131acaac`.
  The initial failing record remains separately preserved. Staged path-aware
  redacted secret scan passed; main's existing wireframe waiver is unchanged.
  Existing hooks remain disabled; no hook verdict is claimed. The following
  evidence change is documentation-only; fresh pushed-head CI remains required.
- Keep PR #9051 draft/disarmed and Codex default-off/customer content blocked.
  Current-source/full-production recovery, authenticated screenshots, eligible
  routine consumer, permitted Web matrices/mode-specific CLO, full review and
  promotion remain held. API-key mode PENDING, managed hosted-auth BLOCKED.
  Account-read persists; sharing/retention/inheritance/regions remain unresolved.
  Cloudflare retries stopped, admin alternatives unexecuted and support unsent.
  Credential/provider/browser-auth/shared-write/deployment/flag/cohort/image-
  publication restrictions persist. Both earlier one-use build/rehearsal
  authorizations and this production build authorization are consumed.

## Continuation update — 2026-10-11 canary image ownership sync

- Main through `5da9ad060e1c12037f17785971184c0630b98c93` merged cleanly at
  `9ef652dad922a90f06ef29a5678e24b692e1a063`. Its four-file delta creates
  soleur-owned `/app/node_modules/.vite-temp`, adds image ownership assertions,
  and updates standalone canary comments/runbook. Incoming and feature-range
  whitespace checks passed. This is source inspection, not canary execution.
- The delta changes no selected30 files, normal Vitest setup/helpers, imported
  app implementation, dependency or TypeScript inputs. The 321-test result at
  `ce2be17417` remains attributable to those unchanged inputs; it was not rerun
  for this delta. The image at `a2ff13ca8d` predates the new ownership contract,
  so it remains source-bound and cannot qualify current-source recovery or
  the current canary. No rebuild or application startup occurred.
- At superseded pushed head `278b51a154`, RLS `38089699223` succeeded:
  187 migrations applied, zero skipped, 11 files / 155 tests passed; production
  catalog parity skipped. Its CI image check also passed, but the full CI/test
  aggregate and remaining guards were still pending when main advanced.
  This does not establish a complete green verdict for the next synced head.
- Ref #9952 remained OPEN on the scoped source inspection; its forwarder
  payload/default-path mismatch remains present. No runtime failure or fix
  was observed. All draft/default-off/customer-content, credential/provider,
  account-write/browser-auth/shared-write/deployment/cohort and recovery/QA/
  routine/Web/CLO/full-review/promotion holds persist. Account-read and the
  persistent selected30 local-suite authorization remain distinct from the
  consumed image-build and synthetic-rehearsal authorizations.

## Continuation update — 2026-10-11 archive and shell-fixture sync

- Main advanced through `514ec3cd0e54cee38c130f7842e1c75bb97c8da9` with
  five byte-identical KB archive renames, merged and pushed at
  `1b947b48d66f1249b947f792a89720cccb400216`. It then advanced through
  `6a86eae0ec2cdb8c758bf06f1b38c2ec45c459e1` with 38 shell-test files and
  nine KB artifacts, merged cleanly at `4a30eb8fda13a9b56941720f789bd743bdcae77b`.
  Incoming and feature-range whitespace checks passed. The overlapping
  migration-ledger shell fixture retained the feature changes on auto-merge.
- Neither delta changes the selected30 fixture set, its imported application
  source, normal Vitest setup/helpers, dependencies or tsconfig. The 321-test
  result at `ce2be17417` retains those unchanged inputs; no additional selected
  rerun occurred. Broader shell/local suites remain held.
- Superseded head `d87b52a11b` RLS `38091236010` and head `1b947b48d6` RLS
  `38092041972` each passed 187 migrations / zero skipped and 11 files /
  155 tests. Production catalog parity was skipped in both. The latter head's
  CI `38092041939` Dockerfile builder and CLI-tools checks and final guards
  `38092041998` passed; its full test aggregate and tenant integration were
  still pending at the latest main advance. These partial verdicts are
  historical and do not establish the next pushed head's complete CI result.
- The approved full-production image remains bound to `a2ff13ca8d`; its
  authorization and the earlier build/rehearsal authorizations are consumed.
  No image rebuild, application startup, recovery, provider/browser operation,
  shared production write, deployment or flag/cohort promotion occurred.
  All existing qualification, review and promotion holds persist.

## Continuation update — 2026-10-11 current-head CI C.9 recurrence

- CI `38093374040` at `eec87fb0378e4655933549548c78d791848d2c14` failed one
  shell shard and its required aggregate. The failed test scripts shard ran
  66/67 scripts; the failed suite was `scripts/test-all-orphan-log-retention`,
  C.9. The remaining check rows passed or skipped, with seven declared skips. All
  other required checks passed; RLS `38093374091`, tenant
  `tenant-integration-required`, final guards, Dockerfile builder and CLI-tools
  build succeeded. Main `38093191550` passed the same scripts shard.
- C.9 failed both bounded observations: no “runner died untrappably” notice
  appeared within 20 seconds after killing its synthetic runner, and its
  fixture child remained after the reap deadline. Its captured trace shows
  three parent/runner `kill -0` liveness-read warnings and then the
  “parent process gone” path while later trace observations still listed the
  parent and runner PIDs as sleeping processes. Source inspection explains
  the path: C.9 starts `test-all.sh` in the wrapper's foreground and follows
  it with a bare `wait`; once SIGKILL ends that foreground command, the bare
  `wait` has no background job to retain the wrapper. The wrapper therefore
  exits while the test expects its parent to stay alive, steering the watchdog
  into parent-death handling before the runner-death branch can use its saved
  child snapshot. This is the best-supported explanation for this recurrence,
  but no correction or workaround has been verified. The complete shard log
  is retained under ignored `.soleur/test-scripts-5-of-8-38093374040.log`.
- Ref #9791 was verified OPEN. Its acceptance still requires explaining the
  underlying failure and verifying a correction/workaround; a green retry
  does not close it. No local broader-suite rerun or recovery qualification
  was authorized or performed. User-held local-suite, credential, recovery,
  browser, routine consumer, Web/CLO, review and promotion gates persist.

## Continuation update — 2026-10-11 main sync after C.9 failure

- Main advanced through `31ada28352b05733d409aebc24276647462f4904` and merged
  cleanly at `21f5214c3ac0b5d5332c8962fa7d37a5b6724ef6`. The C.9 test source
  remains byte-identical to main; the watchdog implementation is unchanged.
  Main's shell-test registration moves C.9 to a different shard, which is not
  a correction. The merge and evidence were pushed at
  `c233db7b4e4e56fff192c0a1d751708e007fd51d`; fresh-head CI was then observed.
- The incoming main range contains unrelated committed whitespace findings in
  `knowledge-base/project/plans/2026-10-10-feat-dormant-integration-ci-plan.md`
  and `knowledge-base/project/specs/feat-one-shot-grep-q-wave-b-s7-codemod-guard-cleanup/evidence.md`;
  the feature-range whitespace check passes. These findings were preserved as
  upstream main content.

## Continuation update — 2026-10-11 integration-gate CI finding

- Exact-head CI run `38130936736` for `c233db7b4e4e56fff192c0a1d751708e007fd51d`
  failed `lint-bot-statuses` and the required `test` aggregate. The lint failure
  was attributable to this PR: `CODEX_TEST_REPORT_DATABASES === "1"` only
  enabled optional logging of synthetic disposable-database names, but the new
  integration-gate lint interprets that syntax as a CI suite gate and flagged
  the root-level fixture as not collected. Both reads now use a truthy-presence
  check, preserving opt-in logging without creating a suite gate. This change
  is in pushed head `a608dc62e8e5`; its CI verification was still running when
  the next main advance required another sync.
- The `test` aggregate failed because the PR is draft: its run showed the
  scripts and Web-platform test legs skipped and emitted `draft: full battery
  owed at ready`. This is the workflow's deliberate draft guard, not a test
  assertion or a new C.9 recurrence; no additional test suite ran. The monitor
  had not yet settled all required checks at the time of this note.
- The `gh run view` step query used an unsupported top-level `steps` JSON field;
  the supported shape is `jobs[].steps[]`. The job-log API response also
  required `--allow-escape-sequences` before redirecting. No credentials were
  printed or inspected. Broader local suites and all recovery/qualification
  holds remain unchanged.

## Continuation update — 2026-10-11 hosted-destroy main sync

- Main advanced through `ee87693972eee78260a99de95bcf04c061752bf8` (#9977),
  adding the hosted autonomous-mode destroy confirmation lane and its tests
  across 45 files. The PR was stale against this main; the only merge conflict
  was an appended test block in `cc-dispatcher-real-factory.test.ts`. Kept the
  upstream block intact and preserved the feature-side body. Main sync commit
  `6ef029ee45d8d8eeb8a1fde17f4de7b25a08c482` and evidence commit
  `8165e9b6e9b626a6b4895f4d265af4fce6bd4e5c` are pushed.
- This delta includes a new confirmation UI and backend lane through main.
  The PR remains a draft; promotion/default-on changes and all user-held local
  suites, recovery, authenticated QA, routine consumer, Web/CLO, review and
  promotion gates remain held. No local test was run for this sync.

## Continuation update — 2026-10-11 synced-head CI settled

- Exact pushed head `8165e9b6e9b626a6b4895f4d265af4fce6bd4e5c`, including main
  `ee87693972eee78260a99de95bcf04c061752bf8`, settled at 69 passes, 11
  declared skips, zero cancellations/pending, and one failure: required
  aggregate `test` in [CI 38132125664](https://github.com/jikig-ai/soleur/actions/runs/38132125664).
  The E2E, tenant integration, web build and integration-gate lint passed.
- The aggregate log confirms the intentional draft guard: `test-webplat`,
  `test-scripts` and `test-scripts-heavy` were skipped and it emitted
  `draft: full battery owed at ready`. No local suite or C.9 recurrence ran
  on this head. Keep the PR draft under the existing user hold; #9791 remains
  open pending focused verification and a verified correction/workaround.

## Continuation update — 2026-10-11 sole-copy infrastructure main sync

- PR #9051 was verified OPEN, draft and with auto-merge disarmed at supplied
  head `ca42d3aa0852822f92ba74781abc0908c5861a2c`. The continuation retains
  main-sync/CI maintenance scope; no held gate was released. Session-start
  cleanup completed after the sandbox lock-denial retry; its temporary sweep
  reported lock contention. The root's tracked `.mcp.json` was preserved.
- Pinned main `67cb281e4f866f51398422ec41dba591edc58081` merged cleanly at
  `5fe84bd3510dd87b2546050e5df572584f918b19`. Five incoming commits cover
  rung-2 boot evidence, the Inngest bootstrap Zot probe, encryption-ledger
  routing, web-2 egress connection timeout and Inngest sole-copy protection.
  Application server/components/libraries and migration bodies are unchanged
  by this sync. The two internal legal records merged automatically, carrying
  upstream protection disclosures; this is not a new attributable CLO
  disposition or live protection verification. Workflow actionlint with
  ShellCheck disabled and feature-range whitespace checks passed. Hooks remain
  disabled; no local suite, C.9 fixture, infrastructure dispatch or recovery
  rebuild/retry ran. Fresh exact-head CI must cover the ensuing push.
- Encryption-posture static scan passed: 22 stores, 10 connections, zero
  unledgered/failing checks. Six inherited exception-expiry warnings name
  2026-10-22; their ledger references were checked (#6897 OPEN, #7772 CLOSED).
  This scan does not verify live encryption or renew an exception.
- Ref #9791 was verified OPEN; its cause and correction/workaround remain
  unverified. Draft test-leg skips cannot establish C.9 coverage. The remaining
  acceptance chain is current-source/full-production recovery, authenticated
  screenshots, eligible routine consumer, permitted Web matrices and
  attributable mode-specific CLO, then full review/promotion. All execution
  and promotion holds persist, including credential/provider/browser-auth,
  shared-write, deployment and flag/cohort restrictions. Keep draft/default-off
  and customer content blocked. Project sharing, retention/inheritance and
  configured regions remain unknown; challenge retries remain stopped.

## Continuation update — 2026-10-11 runner-maintenance main sync

- Resumed supplied head `a64c665574da6b2b08c06803e6f28935a4ff1e7a` with
  PR #9051 OPEN, draft and auto-merge disarmed. No held gate was released.
  Prior-head checks settled at 69 passes, 11 skips, zero pending/cancelled,
  and the draft-only required `test` failure; these are historical evidence.
- Pinned main `47c38a19da2e12262f7fb9d861cd7aac6e05f3c2` adds 12 commits
  through Inngest bootstrap v1.1.50. Merge commit
  `ae3d5b2f3f4e6646d94a1f15ed718debab00668c` incorporates 99 changed paths,
  including infrastructure/forwarder fixes, web-2 encryption records,
  liveness-threshold copy/test alignment and the local weight-drift detector.
  The only conflict was C.9's runner invocation. Its resolution retains
  feature-side watchdog tracing and main's `TEST_TIMING_LOG=/dev/null`.
  The foreground-runner/bare-wait structure remains; this is not a verified
  correction for Ref #9791, which was verified OPEN. No C.9 execution occurred.
- Workflow actionlint (ShellCheck disabled), runner/C.9 shell syntax and
  feature-range whitespace checks passed. Migration bodies are unchanged by
  this sync; `scripts/test-all.sh` matches the pinned main body. The encryption
  static scan passed: 22 stores, 10 connections, zero unledgered/failing
  checks. Its six inherited 2026-10-22 expiry warnings retain existing
  references (#6897 OPEN, #7772 CLOSED); no exception was renewed and no live
  encryption verification is claimed. Hooks remain disabled and no local
  suite, image build/retry, recovery or infrastructure dispatch ran.
- Incoming application source, client copy, Dockerfile and test-runner changes
  mean earlier selected30/image evidence cannot qualify the current source.
  Fresh pushed-head CI and description checks must be observed separately.
  Current-source/full-production recovery, authenticated screenshots, eligible
  routine consumer, permitted Web matrices, attributable mode-specific CLO
  and full review/promotion remain pending under the existing user holds.
  Preserve credential/provider/browser-auth, account/shared-write, deployment
  and flag/cohort restrictions; keep draft/default-off/customer-content blocked.
  Project sharing, retention/inheritance and configured regions remain unknown.

## Continuation update — 2026-10-11 first watch and final pinned sync

- Exact pushed head `3d7641a56eedb609f41fb2344066129503e61b0f` settled with
  69 passes, 11 skips, zero pending/cancelled and one failed required `test`
  aggregate in [CI 38152359028](https://github.com/jikig-ai/soleur/actions/runs/38152359028).
  The aggregate log confirms `draft: full battery owed at ready`, with Web
  and both scripts legs skipped. Build, RLS, tenant and final guards passed.
  This establishes neither C.9 coverage nor current-source recovery.
- Main then advanced by two commits to
  `f801bbb943bde861864f009a3f692f1d3cf462bb`, merged cleanly at
  `0ac74424ad91285a8c8d7dff92a88159cb24296b`. This imports the registry/apply
  workflow credential-channel hardening and ADR-276's adopting status.
  Workflow actionlint (ShellCheck disabled) and feature-range whitespace
  checks passed again. A final pushed-head and description watch remains
  required; the preceding settled verdict does not apply to this new head.
- Ref #9952 was verified CLOSED after main's forwarder packaging fix; it no
  longer represents an open source-level blocker. That fix is not runtime
  recovery evidence for this draft. GitHub's push-time dependency advisory
  was checked against 24 existing open main alerts (one critical, ten high,
  ten medium, three low); no dependency change was introduced here.
- The Markdown invoker excluded both evidence paths, so it ran no Markdown
  lint. No local suite, image/recovery retry, browser/provider operation,
  shared-production write, deployment, review or promotion gate ran. All
  previously recorded holds remain in force; the PR stays draft and disarmed.

## Continuation update — 2026-10-11 sandbox and Vitest maintenance sync

- Resumed `aae99b6eb87626edd23e2ceeef380adf3bbbe87e`: PR #9051 was
  verified OPEN, draft and auto-merge disarmed; Ref #9791 was verified OPEN.
  Final prior-head description guards
  [38169731465](https://github.com/jikig-ai/soleur/actions/runs/38169731465)
  completed successfully. No held gate was released.
- Pinned main `ac26dd4ff796318b95e81229bccef553b28b520a` merged cleanly
  at `944c95e5a5ff7e87f5768953019bc2cdccb55bb2`: four commits, 44 paths.
  Incoming changes cover the procfs-neutralizing sandbox shim and literal fd
  mounts, egress loader delivery/self-heal, local Vitest related selection
  and the weekly weakness digest. Workflow files and migration bodies are
  unchanged by this sync. The inherited compliance-posture addendum is source
  documentation, not a new mode-specific CLO disposition or runtime finding.
- Shell syntax for the changed runtime/selection scripts, workflow actionlint
  with ShellCheck disabled, feature-range whitespace and the encryption static
  scan passed. The latter measured 22 stores, 10 connections, zero unledgered
  stores/failing checks; six inherited 2026-10-22 expiry warnings remain
  (#6897 verified OPEN; #7772 verified CLOSED). No exception was renewed.
  Git hooks remain disabled at `/dev/null`; no hook verdict is claimed.
  The infrastructure-step documentation lint passed; the Markdown invoker
  excluded both documentation paths, so no Markdown lint was executed.
  Fresh pushed-head CI and description guards must cover the ensuing push.
- Session-start cleanup completed after retrying the sandbox lock denials
  outside the sandbox. Its temporary sweep reported lock contention. The
  session gate generated stale local-main MCP bytes in this worktree; those
  edits were reversed after the yielded gate finished, and the config was
  verified identical to branch HEAD. No browser or credential operation ran.
  Session errors and prevention are appended to the existing
  [MCP guard learning](../../learnings/2026-10-06-a-guard-folded-its-probe-error-into-untracked-and-my-fix-broke-the-bare-root.md).
- Earlier selected30/image evidence cannot qualify this changed source.
  No local suite, C.9 rerun, recovery rebuild/retry, infrastructure dispatch,
  authenticated QA, routine qualification, Web/CLO matrix, full review or
  promotion ran. Credential/provider/browser-auth, account/shared-write,
  deployment and flag/cohort holds persist. Keep draft/default-off and
  customer content blocked. Remaining AC: current-source/full-production
  recovery → authenticated screenshots → eligible routine consumer → permitted
  Web matrices and attributable mode-specific CLO → full review/promotion.
  Project sharing, retention/inheritance and configured regions remain unknown.

## Continuation update — 2026-10-11 maintenance CI verdict

- Exact pushed head `51ee6225f4d2c02d1a6c95d0a1b3204fd74ff9cc`, including
  main `ac26dd4ff796318b95e81229bccef553b28b520a`, settled with 69 passes,
  11 skips, zero pending/cancelled and only required `test` red in
  [CI 38170644077](https://github.com/jikig-ai/soleur/actions/runs/38170644077).
  The aggregate's executed log confirms Web and both scripts legs skipped
  with `draft: full battery owed at ready`. All other exact-head workflow
  conclusions were successful, including RLS, tenant integration and guards.
- This is draft maintenance evidence, not C.9 verification, full-suite
  validation or recovery qualification. The ensuing documentation-only push
  requires its own exact-head and final-description watches. Every execution
  and promotion hold remains in force; PR #9051 stays draft and disarmed.

## Continuation update — 2026-10-11 remaining acceptance work

- The user requested `continue remaining ACs`, releasing the general workflow
  holds on local suites, QA and review. Separate credential/provider/browser-auth,
  account/shared-write, deployment and flag/cohort restrictions persist. Consumed
  one-use build/recovery authorizations are not renewed by this continuation.
- Before this continuation, exact pushed head `89bc908f3b3cb865bd77e6de332a97630c63f640`
  settled with 69 passes, 11 skips and only the draft required `test` aggregate
  red in [CI 38171662276](https://github.com/jikig-ai/soleur/actions/runs/38171662276).
  Final description guards
  [38172198896](https://github.com/jikig-ai/soleur/actions/runs/38172198896)
  succeeded; superseded description run 38171662283 was cancelled.
- Pinned main `e5ee9d577f2ea64580c17c314d0153bfe427d1de` merged cleanly at
  `3c3ba13b29053071b690598325362b343299bc1a`. Its eight-path delta corrects
  egress loader/deny-file delivery and live-IP enforcement probes. No infrastructure
  workflow or host mutation was executed. Feature whitespace and the changed-file
  credential-refusal scan passed (six files, zero findings).
- At that merge, the selected synthetic fixture set passed: 25 unit files /
  255 tests and five component files / 66 tests. Both process exits and JSON
  reports passed with exact file membership and zero failures/skips/TODOs;
  log inspection found no runtime warnings. Node v22.22.1 was reused with its
  recorded hash, sanitized environment, isolated scratch/HOME, disabled env-file
  loading and one worker. No installation, credential read or provider/browser
  invocation occurred. This is fixture evidence, not production dependency parity.
- The complete orphan/log-retention fixture suite passed **54/54**, including
  C.9, in an allocator-owned sandbox under a verified PID namespace; process and
  allocator-cleanup exits were zero. The printed SIGKILL notice is the deliberate
  C.9 stimulus. No runner/test fix was made. This isolated pass does not explain
  the earlier CI failures or verify a root-cause correction; Ref #9791 remains
  OPEN and unverified. Raw logs remain ignored task scratch, not committed streams.
- The [runtime audit](remaining-ac-runtime-audit-2026-10-11.md) identifies concrete
  missing production composition, protected synthetic conversation identity,
  request-boundary authorization and actionable approval routing. No existing
  routine consumer qualifies; the plan requires retaining its rejection.
- A [fresh production-image proposal](production-image-proposal-2026-10-11.md)
  and separate source/digest-bound runner passed read-only preview. No marker was
  consumed, source exported, image built or application/database started. Its
  exact clean-head command requires fresh approval; historical Supabase recovery
  is a separately reviewable startup/SQL action after candidate verification.
- Current-source/full-production recovery, authenticated implementation screenshots,
  a real eligible routine, permitted mode-specific Web evidence and full review /
  promotion remain incomplete. Keep PR draft and auto-merge disarmed, Codex
  default-off and customer traffic blocked. Project sharing, retention/inheritance
  and configured regions remain unknown. Fresh pushed-head CI remains required.
- The attributable [CLO continuation](../../../legal/audits/2026-10-11-codex-web-mode-continuation.md#mode-decisions-and-smallest-safe-evidence)
  preserves API-key PENDING and existing managed hosted-auth BLOCKED. Official
  protocol availability does not settle hosted-route permission; no new live
  execution allowance or account/control finding was granted.

## Continuation update — 2026-10-12 fixes and remaining blockers

- The approved one-use production build at `2b826822c086d4348ada891e15fde2aa7b62eac3`
  completed with filesystem/default-UID/owned-cleanup admission. Image
  `sha256:0914d1f1a6ec00fe79129531eac7d6e7aeb9507548e8f6207649d5915fa25420`
  is retained; the build marker is consumed. No startup, recovery SQL, provider
  or browser authentication was admitted. Its build-only frontend key and lack
  of Codex payload cannot qualify authenticated/live execution.
- Exact-head [CI 38173783103](https://github.com/jikig-ai/soleur/actions/runs/38173783103)
  settled at 69 passes, 11 skips, zero pending/cancelled, only required `test`
  red. Its executed aggregate confirms draft-skipped Web/scripts legs. Final
  description guards [38174335334](https://github.com/jikig-ai/soleur/actions/runs/38174335334)
  succeeded. These verdicts precede the source fixes and next push.
- Design validity retained the required attempt/generation/acceptance/acknowledgment
  state. Two P1 control-flow defects and the text/settings defects were corrected;
  [validation](acceptance-fix-validation-2026-10-12.md) records 275 unit plus
  17 component passes, independent fix verification and a private lock-matched
  all-source TypeScript pass. Earlier cached dependencies were not replaced.
- Required SAST scanned zero files and crashed; Ref #10082 was freshly verified
  OPEN. Full applicable review remains incomplete, with no ship handoff. The old
  candidate excludes these fixes. The CTO ruling declines an old-candidate
  rehearsal as the next acceptance step and requires fresh source/auth-browser
  configuration before a new current-source build/rehearsal proposal.
- The full-187-migration recovery harness was prepared and tested offline, but
  remains unexecuted. Technical review identified reserved-name ownership and
  exec-payload admission defects; repair must precede any runtime approval.
  No image pull, shared-stack action, SQL, storage write or renderer startup ran.
- The user's provider-restriction question was answered from current primary
  sources. The [new CLO supplement](../../../legal/audits/2026-10-12-codex-web-hosted-auth-restriction.md)
  blocks the proposed hosted App Server authentication route for both modes.
  A concretely specified different API-funded route remains PENDING; owner
  approval does not override provider restrictions. No exception was supplied.
- Keep draft, auto-merge disarmed, Codex default-off and customer content blocked.
  Credential/provider/browser-auth, account/shared-write, deployment and flag/cohort
  restrictions persist; consumed build/recovery permissions are not renewed by
  `continue`. Current-source recovery → authenticated screenshots → eligible
  routine → permitted Web/CLO matrices → full review/promotion remains incomplete.
  Project sharing, retention/inheritance and configured regions remain unknown.

## Continuation update — 2026-10-12 post-fix main sync and withdrawn recovery

- Commit `db6fb7cb5b84d1a6d3619dbdbe06b9646ae3857e` retains the verified retry,
  obsolete-turn delivery, complete-answer and settings-reconciliation fixes.
  Thirteen main commits through `dfb9e2dba52c60244eb856716462f50ca6b74aae`
  merged cleanly at `74381e9baffa1b5bca64afd1e16faf7ca139d899`; affected
  fixtures passed 275 unit plus 17 component tests again with exact membership,
  zero failures/skips/TODOs and both exits zero. The private compiler pass
  predates this main merge. Logs contain the expected pepper notice and deliberate
  settings error stimulus; no warning-free or full-suite verdict is claimed.
- Two further main commits through `67dec0d7c6f9cdb36c98381c9312d3d7f5881788`
  merged at `aa45feb8b5bcb35635467ea84d0d5c8f98ec9ee0`. Their seven paths
  contain operations evidence and the heartbeat manifest; application test/source
  files are unchanged from the tested merge. No infrastructure operation ran.
- Ruled by CTO agent: do not consume a rehearsal against the stale, browser-auth
  incompatible candidate. The [historical recovery proposal](recovery-proposal-2026-10-11.md)
  is WITHDRAWN, and its old entrypoint refuses unconditionally. Its original
  bytes/digest are archived. A separate draft-only prototype repairs registered-ID
  admission and exec privilege/environment controls; 51 ownership/exec, 12
  collision transport and seven hijack checks passed and were independently
  repeated. No Docker/SQL/provider calls or runtime authorization occurred.
- No eligible routine consumer was found in the current producer paths; the
  fail-closed rejection remains. Proposed hosted App Server auth is BLOCKED for
  both modes under the October 12 CLO supplement; a different concrete API-funded
  route is separately PENDING. Required SAST remains VOID (Ref #10082), full review
  incomplete and all promotion/credential/deployment/cohort restrictions intact.
- The ensuing push requires its own exact-head CI and final-description watches.
  These records do not release current-source recovery, authenticated screenshots,
  routine qualification, permitted Web matrices or review/promotion.

## Continuation update — 2026-10-12 egress-bootstrap sync

- Exact pushed head `d6deb11b6db0b4d1f76fb0a064663346564f645d` completed
  [CI 38227615220](https://github.com/jikig-ai/soleur/actions/runs/38227615220)
  with successful Dockerfile builder/cli-tools stages, including Next TypeScript
  checking. The required `test` aggregate is red; its executed log confirms
  draft-skipped Web and both scripts legs. Whole-head/description watches were
  armed; their ensuing supersession is not a final-source qualification verdict.
  Build logs retain SDK/tracing, dependency/action deprecation and pepper notices,
  cache-only output warnings and npm's 17-vulnerability summary. The push's
  24 default-branch Dependabot alerts were verified live (one critical, ten high,
  ten medium, three low); existing alerts remain tracked, with no security clearance.
- Main then advanced to `67ebbbeb4e46c04280125cc0d3d94358daecbe91` and was
  merged cleanly at `5dcddcaf205c1a60bccdbb17cf97728fdae80511`. Its two-path
  change guards false-evaluating shell test/AND lists and failed Docker metadata
  reads in the egress bootstrap. Shell syntax, changed-file credential refusal
  (two files, zero findings) and the static egress drift suite (69/69) passed.
  The suite contacts no Docker daemon. Web server/lib/component/test/config and
  lock inputs are unchanged; no deployment, bootstrap or C.9 runtime ran.
- A new push and final-description watch must cover this merged source. Every
  recovery/auth/provider/routine/review/promotion blocker above remains intact.

## Continuation update — 2026-10-12 safe qualification preparation

- PR head `457623c28850c862de3e47fb50384cf4e6f163eb` was verified draft,
  disarmed and BEHIND. Main `0dc19ef389e9a8f064fa5837bfecc911cc7c941c`
  merged cleanly at `09bf6a4f68053db6405d75174d22f53a0d818d1b`. The incoming
  thirteen-path delta changed infrastructure/evidence only; the static Inngest
  suite passed 451/451 and fake-log capture passed 36/36. No infrastructure
  operation or C.9 runtime ran.
- The [new preparation record](safe-qualification-preparation-2026-10-12.md)
  binds 5,035 full-production/plugin inputs, all 187 forward migration bodies
  and matching synthetic local browser configuration. Original production
  URL/JWT guards pass that generated fixture and reject the old candidate's
  placeholder configuration. No image is built; TLS/namespace orchestration,
  full-schema scenario review and independent review remain pending. The
  preparation tool has no operational command or approval-consumption path.
- New committed boundary components repair network/volume ownership and
  cleanup provenance, close additional privilege/environment fields, and allow
  registered cleanup after refusal without admitting execution. The registered
  offline wrapper passed 18 creation, 51 ownership/exec, nine resource-policy,
  12 collision, seven upgrade, seven resource-transport and six preparation
  checks. Five guard-removal mutants failed. Fixture ratchets passed 62/62
  and 71/71; shell capture/credential refusal lints passed. This is preparation
  evidence, not production composition, full-suite, recovery or Web evidence.
- One specialist errored on the harness usage limit; the second remained pending
  initialization and was interrupted. Root examined the preparation sequentially;
  no independent review or new CTO ruling is claimed. Required SAST stays VOID;
  Ref #10082 and Ref #9791 were freshly verified OPEN. Full panel and C.9
  root-cause clearance remain incomplete.
- Session gates succeeded on escalated retry after sandbox maintenance-lock
  refusal. They cleaned three merge-evidenced local worktrees and retained dirty
  or unproven branches; this task's MCP config stayed clean. Socket fixtures also
  required sandbox retry. Missing Node at `/usr/bin/node` was corrected by
  resolving the available test interpreter; a mutation oracle was corrected to
  accept syntax-valid behavioral ERROR results. A synthetic HTTP 204 body caused
  BrokenPipe noise and was corrected, with thread-error assertions added.
  No failed step or printed warning is treated as passing evidence.
- User `continue` renewed no build/recovery/credential/provider permission.
  No Docker daemon, image pull, application/database startup, SQL, browser login,
  account/shared write, deployment or flag/cohort action occurred. The old runner
  remains withdrawn. Planned hosted App Server auth is BLOCKED in both modes;
  an alternative concrete API-funded route is separately PENDING. Keep draft,
  auto-merge off, default-off and customer content blocked. Current-source recovery
  → authenticated screenshots → eligible routine → permitted Web/CLO matrices
  → full review/promotion remains open. Project sharing, retention/inheritance
  and configured regions remain unknown. The ensuing push needs exact-head CI
  and final-description watches.

### Safe-preparation subsequent main sync

- Nine further main commits through `6a01e728cf416a9bb5f90eb150270ec3a7ec4fd3`
  merged at `0691158c2016928f802d699d3d3efb7664e0c24b`. The affected-index
  conflict retained all three declarations. Incoming application/schema changes
  invalidate the preceding 5,035/187 fingerprints; a fresh contract derives
  5,039 runtime inputs and all 188 forward migrations. The offline preparation
  suite passed again; registration census passed 669 covered / zero orphaned.
- Empty 204 writes still caused a detectable fixture thread race; both proxy
  and fake-backend writes now skip empty bodies, and fixture cleanup runs before
  thread-error assertions. An incorrect SHA supplied to preview was refused;
  the exact Git SHA was reread and used. Committed preparation components and
  CLI provenance are now bound alongside source/schema/auth configuration.
- No build, recovery, SQL, credentials/provider/browser-auth, shared write,
  deployment or cohort action ran. No independent review is claimed. Historical
  preparation fingerprints remain explicitly source-bound; final-head preview,
  CI and final-description watches cover the ensuing push separately.

### Focused review fix round

- Capacity reset allowed a focused independent security review of pushed
  `030275281d747227338cfd2e5fd71e1219914979`. Five dormant boundary findings
  were fixed with failing regressions first. Test-design returned three fixture
  findings before its final turn failed on model capacity; these were corrected,
  with no full-review verdict or scoring claim. The preparation record owns details.
- Corrected offline wrapper passes under `PYTHONOPTIMIZE=1`: 18 creation,
  51 ownership/exec, 14 resource-policy, 12 collision, three receive-helper,
  seven upgrade, ten resource-transport and six preparation checks. No Docker,
  database, provider, browser/login, credentials or shared-write operation ran.
- Exact-head CI 38267759335 settled with 68 pass / 11 skip / zero pending or
  cancelled, and `test` plus `lint-bot-statuses` red. The lint's three negative
  token-name fixture false positives were resolved through its dated non-caller
  mechanism; the guard passes locally with zero violations. No real caller is
  exempted. The changed fix source still needs its own push/watch and final
  description guards; full panel, required SAST, recovery and matrices stay open.

- The executed prior `test` aggregate confirms draft-skipped Web/scripts legs.
  Focused-fix source `6428d58575376cddd49de8a37ce1527e8c8cf76c` was pushed;
  security-sentinel independently verified the fixes with no remaining concrete
  issue in that scope. Fresh preview binds the same 5,039 runtime inputs and
  188 migrations, plus the changed preparation components. CI 38270626162 is
  watched separately. The following evidence-only head needs fresh final checks;
  this is not full panel, SAST, image, recovery or Web qualification completion.

### Final safe-preparation main sync

- Evidence head `a4f05882791a71f3f7aa3840646491e10497a5fd` settled with
  69 pass / 11 skip / zero pending or cancelled and only required `test` red
  in CI 38272142276. The negative-token fixture lint is green. These are draft
  checks; no full-suite, C.9 or runtime verdict is asserted.
- Main then advanced by one sandbox-parity commit to
  `c7ab8838f3fd41b3b0a0558e92723a0d523fdd35`, merged cleanly at
  `3705a84b4ff1db3843ea68c927655ad5e20fb336`. The preparation code, URL/JWT
  validators and migration bodies are unchanged. Incoming application/shim
  edits change explanatory comments; added tuple/argv fixtures and test helpers
  change the production input fingerprint. No incoming Docker runtime suite,
  deployment, host action or production candidate build ran locally.
- The offline wrapper passed again with optimization enabled in the parent
  environment. Fresh preview derives 5,046 complete runtime/plugin inputs and
  all 188 forward migrations. Preparation-component hash remains
  `6c0d88a3e4a626591b1237e738066dbc6d349986456b97af23f252bbbf95a7b5`;
  schema hash remains `baeb4ee9428e8187d98743d6fe84dd84a20c98162a5440f140df9891edc9f172`.
  Earlier source pairings remain historical. The following evidence-only commit
  changes no prepared runtime or boundary input and still needs exact-head CI.
  No execution permission is renewed; all rollout/provider/account holds persist.

### Reviewed preparation and offline export — 2026-10-13

- [Current preparation record](safe-qualification-preparation-2026-10-13.md)
  owns the 5,061-input / 188-migration source binding, actual 6,781-leaf file
  export, independent source verification and remaining operational controls.
  All seven focused findings are closed within their documented scope. The
  candidate assembler has ten independently repeated fixtures and starts no
  builder, daemon, application, database or authentication flow. No full PR
  panel, SAST, C.9, image/auth qualification or promotion is claimed.
- Main through `446afcb727394e3abf721e6aaa3edcb72616ec3a` is included. Hash/
  instruction conflicts retained both obligations; main's rollout archival
  retained the added account-control evidence and active references were
  repaired. Fresh source pairing follows this evidence-only commit; exact-head
  CI and final-description checks are owed separately.
- The runnable operational candidate/rehearsal remains incomplete: builder/
  resource/network admission, concrete role image configurations, namespace/
  session controller, retained file-byte manifests and immutable image/auth
  evidence are still required before fresh exact execution approval. Build
  authorization stays consumed; the withdrawn command stays unavailable.
  Draft/disarmed/default-off/customer-blocked, hosted auth BLOCKED in both
  modes, API alternative PENDING, SAST VOID, Ref #10082 OPEN, Ref #9791 OPEN/
  unverified and no current-source C.9 remain. All credential/provider/browser-
  auth/account/shared-write/deployment/flag/cohort restrictions persist; sharing,
  retention/inheritance and configured regions remain unknown.
- Final handoff main sync includes `f7a0e2a4435ec6dbab67c2b43d2d4b00e9c3d1a1`.
  The complete offline wrapper passed after the clean merge; preview still
  counts 5,061 runtime inputs and 188 migrations. Runtime manifest is now
  `94a080e8e549335ab1eb6e4d652c55e56180ecd36465a32507d485f9f73abb3c`;
  schema and preparation components are unchanged. Final exact-source export,
  pairing and CI/description receipts belong to the PR description and local
  ignored evidence. No build, recovery, auth or operational approval occurred.

### Safe operational-controller preparation — 2026-10-13

- [Operational preparation record](operational-controller-preparation-2026-10-13.md)
  owns the CTO direction, pure builder/role/namespace/evidence requirements,
  descriptor-relative retained-byte collector and bounded injected-session race
  state machine. No operational adapter or execute CLI was added; actual role
  profiles, daemon/dependency/route/trust/ownership/quiescence observations and
  immutable image/auth receipts remain pending.
- Three focused independent seats found and reverified three implementation
  gaps and two test-oracle gaps. All are closed at pushed
  `eb7492d138c00ed92217d681f3ed613aa366b34d`; each repeated 52 unit tests,
  original fault/mutation probes discriminate, and the complete offline wrapper
  passed under inherited optimization. This is scoped source verification;
  full PR panel, SAST and current-source C.9 remain incomplete.
- Main `274fdd4a51c544ad6586fb011fec23b4c54d21da` is included; its sole incoming
  path changed public infrastructure evidence only. Fresh preview still binds
  5,061 production/plugin inputs and 188 forward migrations. The new record
  owns reviewed-source hashes; final evidence-only head pairing, export,
  exact-head draft CI and final-description guards remain separately attributable.
- Local hooks are configured to `/dev/null`, so explicit checks own the evidence.
  Registration census passed 679 covered / zero orphans after its sandbox retry;
  false derivative diagnostics from a failed enumerator were not findings. No
  real Docker/build/recovery/retry/SQL/browser login/credentials/provider/account/
  shared write/deployment/flag action occurred or received renewed authorization.
- Keep draft, auto-merge off, default-off and customer content blocked. Build
  approval remains consumed and the withdrawn command unavailable/unexecuted.
  Hosted auth BLOCKED in both modes; alternative API route PENDING. SAST VOID;
  Ref #10082 OPEN; Ref #9791 OPEN/unverified; no latest-source C.9. All existing
  credential/provider/browser-auth/account/shared-write/deployment/cohort holds
  persist. Sharing, retention/inheritance and regions remain unknown. Remaining
  AC: approved current-source/full-production recovery, authenticated screenshots,
  eligible routine, permitted Web/CLO matrices, then full review/promotion.

### Controller input specifications — 2026-10-13

- [Controller input preparation](controller-input-preparation-2026-10-13.md)
  owns the fresh CTO ruling and source-only profile/builder specifications,
  adapter requirements and retained ownership/quiescence consistency checks.
  Executable role Configs/profiles, operational adapters, runtime observations
  and immutable image/auth receipts remain pending; no hold or approval changes.
- The complete offline wrapper passed under inherited `PYTHONOPTIMIZE=1` with
  explicit exit zero. Controller-input tests add 19 cases to the preceding 52
  operational/retained/session cases. These are synthetic unit observations;
  pushed-source focused review and exact-head CI remain separately owed.
- Main remains included through `274fdd4a51c544ad6586fb011fec23b4c54d21da`.
  The new module is part of the operational required-component census and its
  executing bytes must match the source reference. Final pairing/export and
  draft CI/description receipts will be recorded after the committed source.

- Three focused seats independently reverified pushed
  `aece621a998b9967a9c2cda9b6a9e566cdb71104` and repeated all 74 targeted cases.
  The original contradictory writer-birth reproduction now refuses; all three
  oracle gaps are closed. Test design scores 8.5/10, Grade B. The complete
  corrected offline wrapper passed under inherited optimization with explicit
  exit zero. Independent mutations remain unverified after allocator refusal.
- Main `b2d842729accb31d2c830379d7a87a8cdac95411` is now included; it added five
  unrelated documentation files only. Final evidence-only source pairing,
  file-only export and draft CI/description remain separately attributable.
  Actual executable profiles/adapters/observations, immutable image/auth
  receipts, fresh exact-command approval and all remaining AC stay pending.

### Callable controller implementation — 2026-10-13

- The operator authorized expanding source implementation. The preceding
  source-only adapter restriction is superseded only for callable implementation
  and synthetic tests; every operational, credential/provider/account/shared-write,
  build/recovery/retry, deployment/flag/cohort and promotion hold persists.
- [Implementation record](controller-adapter-implementation-2026-10-13.md)
  owns the CTO ruling, four injected-transport adapters, exact export-plus-metadata
  validation, identity-bound race sequencing and retained collection/release guards.
  Production transport wiring and runtime admission remain absent. Config/profile/
  transport review, authenticated provenance, context-writer isolation and hard
  timeout/resource/network enforcement remain pending.
- Delegated code/test workers failed on capacity and usage limits. The coordinator
  completed both scopes sequentially. Reviewed-Coverage: sequential-fallback;
  no independent review or full PR panel is claimed. New adapter tests pass 37
  unit cases; candidate tests pass 12 cases including two new metadata controls.
  The complete offline wrapper passed under inherited optimization with explicit
  `OFFLINE_RC=0`. Fixture-relative/directory, guard-vacuity, temporary-file and
  plan gates passed 63/71/23/120/41 assertions after exact sandbox retries where
  required. Registration evidence requires its own successful enumerator receipt.
- GitHub reobservation confirms SAST Ref #10082 OPEN and C.9 Ref #9791 OPEN;
  SAST remains VOID and no latest-source C.9 clearance is claimed. Hosted auth
  stays BLOCKED in both modes; alternative API route PENDING. Keep draft/disarmed/
  default-off/customer-blocked. No operational build/recovery or withdrawn-command
  action is authorized or executed. Independent review and final exact-head
  pairing/export/CI receipts remain separately owed after committing this source.

### Focused adapter completion — 2026-10-14

- [Implementation record](controller-adapter-implementation-2026-10-13.md#addendum--2026-10-14-focused-source-completion)
  owns the corrected findings, exact reviewed sources, current main inclusion,
  test receipts and unresolved tenant CI diagnosis. The injected adapters are
  implemented and independently reviewed in the focused scope. Production
  transports, profiles, authenticated observations and runtime admission remain
  pending; no execution authorization changed.
- Security and integrity closed all their source findings at pushed
  `c68e85afc97335bc5c8e04788a2ce3ef6c99897e`, passing 78/104 targeted cases.
  Test-design gaps closed at preceding `d4c10055`; independent mutations remain
  unverified. All 53 adapter tests and the complete offline wrapper passed,
  including the wrapper after main `b6d745fe787251a2d16e39e7a7dcbc37edc236c5`
  inclusion. Current census: 681 covered / zero orphans.
- Draft CI's full battery remains owed. The reviewed head also has unresolved
  tenant teardown/deletion timeouts; identical test source on main does not prove
  their cause. No live rerun, SQL, credential discovery, Docker/build/recovery,
  provider/browser-auth/account, shared operational write, deployment/flag/cohort
  operation or withdrawn-command execution was issued by the agent.
- Keep draft/disarmed/default-off/customer-blocked and every existing hold.
  SAST VOID; Ref #10082 OPEN; Ref #9791 OPEN/unverified; hosted auth BLOCKED in
  both modes; alternative API route PENDING; sharing/retention/regions unknown.
  Build approval is consumed. Source-only continuation permission does not
  authorize recovery/rebuild/retry or an operational transport. Remaining AC:
  reviewed real transports/profiles/observations and fresh exact-action approval,
  current-source full-production recovery, authenticated screenshots, eligible
  routine, permitted Web/CLO matrices, full review/QA/preflight and promotion.

### Dormant real namespace transport — 2026-10-14

- The user explicitly authorized expanded source implementation and independent
  review, with synthetic tests only. The [transport record](namespace-transport-implementation-2026-10-14.md)
  owns the CTO direction, committed interface, Unix HTTP source, first focused
  review, oracle corrections and local receipts. This supersedes injected-only
  source scope; every operational hold remains. No build/recovery/retry, daemon
  or SQL observation, credential/provider/browser/account/shared write,
  deployment/flag/cohort action is authorized or performed.
- Source security and integrity reported no blocking finding at pushed
  `9c24ddc76c0caa9fbcb55bdce1d4c7740123ea69`. The corrected synthetic suite
  passes 23 cases; independent correction review remains pending. This is a
  focused source panel, not full PR review/SAST/runtime qualification. Actual
  profiles/observations and builder/session/retained wiring remain pending.
- Keep draft/disarmed/default-off/customer-blocked. Build authorization consumed;
  never execute the withdrawn command. Hosted auth BLOCKED in both modes;
  alternative API route PENDING. SAST VOID; Ref #10082 OPEN; Ref #9791 OPEN/
  unverified; no latest-source C.9. Sharing/retention/regions remain unknown.
  Remaining AC: complete reviewed transports/profiles/observations and fresh
  exact-action approval → current-source full-production recovery/screenshots
  → eligible routine/permitted Web/CLO matrices → full review/QA/preflight and
  promotion. The GET-only observation collector/action manifest is the next
  source boundary; no operational approval is ready to consume.

- Pushed correction `8db5c652a77e55fc9a3c78e08e6153239b166f78` independently
  closes all four test-design findings, with 23 cases, process exit zero and
  8.9/10 Grade B. Transport bytes are unchanged from the security/integrity
  review. Corrected complete wrapper passes after main `755dfdc6a3`, with its
  own `CORRECTED_OFFLINE_RC=0`. Generated legal hashes resolve the combined
  prose and pass; the existing Ref #7465 drift warning remains OPEN. Runtime
  fingerprints changed with incoming plugin/infrastructure inputs; the record
  owns them. The final evidence-only commit needs fresh pairing/export and
  exact-head/description receipts. No full panel, SAST/C.9, profile, recovery,
  screenshot, Web/CLO or promotion clearance is implied.

- Evidence head `d7feb8528f` settled with only intended draft aggregate red,
  successful tenant/infra/final-description runs, and matching file-only export
  receipts. Main then advanced through `8578cb32cc90380c8f25bed8e533a6e4dba24823`;
  the inspected exact SHA is included cleanly. Qualification/server/schema bytes
  are unchanged; incoming static Vector/emitter checks pass 42/34 cases. Their
  inclusion changes complete runtime fingerprints and requires fresh final-head
  pairing/export/watches. All source/runtime/legal/approval holds above remain.

### Finite image observation source — 2026-10-14

- Added `image_observations.py`: source-bound, one-pass image Config collection
  using only deduplicated GETs for explicit immutable IDs, one shrinking deadline,
  bounded complete Config checks and no retry. The exclusive mode-0600 file
  manifest binds exact GET paths to pairing/operational hashes and carries no
  endpoint or Config data. It has no execution path and grants no
  profile/issuer/ownership/quiescence/review authority.
- Nine synthetic image-observation cases plus 23 namespace transport cases
  pass (32/32). Operational and callable adapter suites pass 66/66. Full
  registered offline wrapper passes with `IMAGE_OFFLINE_RC=0`; current-source
  census/export and independent review remain pending. No real image, daemon or
  profile was observed.
- Exact-head CI at `4d19eff759f2a0da75de2d207ad867baff7fd11f` settled non-pass:
  tenant integration failed during fixture teardown when the dev anonymization
  RPC returned Cloudflare 502; its summary was 6,532 passed, eleven skipped,
  one todo, with one suite failed. No live retry was issued. Deploy shard 3
  failed `cutover-inngest-workflow.test.sh`; the job log named its leg artifact,
  but the uploaded artifact lacked that suite transcript, so the assertion is
  unknown. CI also reported the PR behind main. These gates remain unresolved.
- PR #9051 remains draft with auto-merge disabled. Source-only permission allows
  synthetic implementation/review; it does not authorize CI live retries,
  database changes, build/recovery, provider, browser/account/shared writes,
  deployment, flags or cohort operations. Build authorization is consumed;
  never run the withdrawn command. All prior holds, legal/SAST/C.9 dispositions
  and customer block remain unchanged.

### Image observation review corrections — 2026-10-14

- Independent security/integrity review at `d5394149a7fe2fe7a69ebbce5bfa89b913186363`
  reproduced a manifest parent-swap write redirection and unsanitized transport
  property lookup exception. Independent test-design review requested stronger
  negative oracles for manifest tampering/write cleanup, deadline failures and
  exception sanitization. The source patch pins parent traversal/leaf writes to
  a no-follow directory descriptor, binds writer input to expected hashes,
  sanitizes and captures the request callable, and adds synthetic regressions.
  A second integrity pass reproduced a close-after-fsync failure that could
  leak raw errors and leave a partial file. Descriptor ownership now transfers
  before close; new synthetic tests cover file and directory close failures.
- Current local focused result: image observations 17/17 and namespace
  transports 23/23. The current changes are unpushed and require review at the
  exact pushed head, then full offline/census/preparation/export and CI refresh.
  No Docker/build, SQL, real endpoint, credential/provider, browser/account,
  shared operational write, recovery, retry, deployment, flag or cohort action
  occurred. Draft/disarmed/default-off/customer-blocked and all existing holds
  remain. Build authorization is consumed; the withdrawn command remains
  forbidden.

### Final observation review and main resync — 2026-10-14

- Test-design re-reviewed pushed `c11477cb66dd75da9f77966b60bcfda6a726b08a`:
  17/17 synthetic tests pass, all prior oracle findings are closed and no new
  finding remains (8.4/10, Grade B). Its descriptor test now observes each fd
  opened during traversal and confirms cleanup after an injected close fault.
  Integrity confirmed its source findings remain closed at that head; code is
  unchanged through documentation-only `9677f964a3f7b9dcfeb456a1040585636663cd23`.
- A bounded read-only PR check watch observed BEHIND. Current main advanced to
  `e461325f84d996888d35f0764bdda76367598bc6` (#10283). The canonical ship sync
  script merged and pushed it as `d48e50624fe9e15eb7341fa2e81b1813c1858b00`;
  only two Inngest bootstrap pin lines changed. The previous monitor was
  interrupted to stop polling after the BEHIND reading; exit 130 records that
  intentional cancellation, not a CI verdict.
- The registered offline wrapper passed after this sync with
  `POST_BEHIND_OFFLINE_RC=0`; final-source pairing/export and hosted checks are
  refreshing. PR #9051 is still open, draft, auto-merge off and customer-blocked.
  Source review does not authorize real image observations, build, Docker/SQL,
  provider/credential/browser/account operations, recovery/retry, deployment,
  flags/cohort changes or any other existing hold. Build authorization is
  consumed; the withdrawn command remains unavailable.

### Second bounded watch and main resync — 2026-10-14

- The first six-poll watch timed out with 19/73 passing, 54 pending, 3 skipped
  and no failures. A second watch advanced to 41/75 with no failures, then
  reported BEHIND. It was stopped at the stale head; one in-flight poll printed
  afterward, also with zero failures. The monitor timeout is pending CI, not a
  failed check.
- Current main was `9e0518c07ccf08109aeb7586e9f65e8e51016b82`, a single inert
  feature-tweet draft addition under marketing content. The canonical
  `plugins/soleur/scripts/sync-pr-behind.sh 9051 --step` merged and pushed it as
  `d139016d8879cf4cf1be2f0cccc56ed9e28c4407`. No qualification, application,
  migration or operational source changed.
- PR #9051 remains open, draft, disarmed and customer-blocked. This merge makes
  the prior exact-source pairing/export and PR description historical; the
  replacement documentation commit, pairing/export, description and check
  watch must bind to the new final head. All authorization and operational holds
  persist, including consumed build approval and the withdrawn command.

### Exact-head draft CI settled — 2026-10-14

- At `159676abfa03ab98034e54c46602e5dfcae3cb27`, required checks settled at
  82 pass, 12 skipped and one red aggregate `test`. The aggregate log reports
  `DRAFT_LIGHT=true`, skips `test-webplat`, `test-scripts` and
  `test-scripts-heavy`, and says `draft: full battery owed at ready`. The head
  verdict is `never-ready`; this is the designed draft red and does not clear
  the full battery gate.
- Tenant integration and all four deploy-script shards completed successfully.
  There are no other failing or pending checks. The monitor returned its settled
  non-pass result; no automatic or manual ready/merge action followed. The PR
  remains draft, auto-merge off and blocked.
- A newer docs-only commit and exact-source pairing/export/PR-body refresh are
  still required after this record. All operation and authorization holds
  remain in force.

### Third main sync and offline verification — 2026-10-14

- The exact-head watch again reported BEHIND. Main advanced to
  `df6b1ebc3e986692be07339dc71e4479011846d5` (#10269), a CI/test registration
  change for the Inngest bundle mirror. `git merge-tree --write-tree` was clean;
  `plugins/soleur/scripts/sync-pr-behind.sh 9051 --step` merged and pushed it as
  `e8f325e28d1c42e78e116a9aea9270b5e17ff3ff`. Qualification runtime, app and
  migration files were not changed by this sync.
- The complete registered offline wrapper passed on the merged head with
  `POST_MAIN_7243_OFFLINE_RC=0`; all logged operations remain zero. The first
  invocation yielded without a captured process exit, so a second bounded run
  recorded the explicit zero exit. No live services or build command ran.
- PR checks for the new head need a fresh watch. A final documentation record,
  source pairing/export and PR description also remain due. Draft, disarmed,
  default-off, customer-blocked and every authorization/operational hold persist.

### Latest main input inventory and export — 2026-10-14

- The merged main change adds `plugins/soleur/test/inngest-config-bundle-mirror.test.sh`
  under a source root that the candidate exporter includes and vendors. Exact
  preview/assembly at docs head `110d2d43da3f2894dce9228f808f5c8527fac663`
  therefore binds 5,084 runtime inputs, 1,729 vendor inputs and 6,815 export
  leaves (6,818 including three generated metadata files). The first verifier
  incorrectly expected the previous head's counts and refused; the refreshed
  dynamic checks proved the new source mapping appears in both export paths,
  preview equals receipt, operations remain zero and execute authority is false.
- That successful export is historical after this documentation update. Refresh
  exact-source pairing/export and PR description after the resulting commit;
  keep the draft check watch on the pushed head. All existing holds persist.

### Fourth main sync and source retest — 2026-10-14

- The next bounded watch observed BEHIND while main moved to
  `29c58982941f6be6f9565db44d40a4034011c8d7` (#10185). The 31-file change
  covers community setup scripts/shared shell helpers, server telemetry and
  corresponding tests/docs. A clean merge tree preceded canonical sync; the
  exact main was merged and pushed as `735c74b55e5ed26cd9ed11e9a5187bdf794146dc`.
- The complete offline qualification wrapper passed after sync with explicit
  `POST_MAIN_10185_OFFLINE_RC=0`; no operational counts changed from zero. The
  source input set changed, so the preceding exact-head export and PR body are
  historical. Refresh source pairing/export and body after this record.
- PR #9051 remains OPEN, draft, disarmed and default-off. Customer content,
  live operations, recovery/retry, build, deployment and promotion remain held.
  Build authorization stays consumed and the withdrawn command stays forbidden.

### Draft maintenance and legal-hash conflict resolution — 2026-10-15

- At pushed `4b3c49e8e623feda96f5f3a35f9949b6c68f4923`, GitHub reported
  95 successful checks, 15 skipped, no pending and only aggregate `test` red.
  Its executed log in CI `38626306550` confirms `DRAFT_LIGHT=true` and
  `draft: full battery owed at ready`. This is historical draft evidence,
  not full-suite clearance. The PR was OPEN, draft and disarmed.
- Main advanced to `6a5d639c1ffb8ee689d9b6ca265384c920f895df`; GitHub
  reported DIRTY. Canonical `sync-pr-behind.sh 9051 --max-attempts 1`
  classified one genuine conflict in `lib/legal/legal-doc-shas.ts` and
  refused automatic resolution. Its prescribed merge/resolution path produced
  `ec578e3525831eba7cdd3a6c7aa5c0f4daeca52e`. Both branches' legal prose
  remains; the two conflicting SHA entries were recomputed from the merged
  canonical raw bytes. The nine-document SHA guard and mirror-drift ratchet
  pass. The existing 80-line drift/expired-target warning remains tracked by
  Ref #7465, verified OPEN; no legal disposition or deadline was changed.
- The incoming main delta spans 198 files, including infrastructure, CI/test
  tooling, legal disclosures and ADRs. Qualification components, the registered
  offline wrapper, all forward migration bodies and the production Dockerfile
  are byte-identical to the preceding source. The sole incoming application
  server delta changes comments in `cron-inngest-config-drift.ts`.
- The complete registered offline wrapper passed on the merged source under
  inherited `PYTHONOPTIMIZE=1`, with explicit `CODEX_20261015_OFFLINE_RC=0`.
  Synthetic socket/file/transport fixtures establish source behavior only;
  no real image, daemon, database, provider or browser operation ran. The static
  registration census reports 690 covered suites and zero orphans. Whitespace
  and staged secret scanning passed. Refresh exact-head pairing/export and PR
  description after this documentation commit, then watch that pushed head.
- Ref #10082 and Ref #9791 were verified OPEN. SAST remains VOID and C.9
  remains unverified without a latest-source execution. Hosted authentication
  stays BLOCKED in both modes; the alternate route remains PENDING. Sharing,
  retention/inheritance and regions remain unresolved. Actual reviewed profiles
  and observations, fresh exact-action approval, recovery/screenshots, routine
  qualification, permitted Web/CLO matrices and full review/QA/preflight/promotion
  remain pending. Keep draft/disarmed/default-off/customer-blocked; build
  authorization is consumed and the withdrawn command remains forbidden.
- Session errors: the initial Git status probe ran at the bare root and was
  corrected to the supplied worktree; sandbox lock/network refusals were
  retried only through exact approval prompts. A guessed offline-suite path
  and a removed cached hook-reference path did not exist; the current README
  and skill identified the registered wrapper and hook policy. Prevention:
  set the worktree on every command, discover paths before reading them, and
  check producer exits rather than a trailing pipe's status. The session-start
  cleanup completed without reaping any branch or worktree; Docker pruning
  remained off. These process corrections confer no operational authorization.

### Continued draft maintenance — 2026-10-16

- Pushed `6d6e72028a18a3a3354c9aa195e8f03f31c0bb40` settled with 94
  successful checks, 15 skipped and three red checks. Aggregate `test` in CI
  `38714399844` is the intentional DRAFT_LIGHT result. Deploy shard 4/4 in
  `38714399958` failed three source checks: the bootstrap pin was v1.1.53
  while the latest merged tag was v1.1.54, and a baked Vector carrier differed.
  `deploy-script-tests-done` propagated that real shard failure. No old CI job
  was retried. The PR was OPEN, draft and disarmed.
- Canonical sync classified conflicts against main
  `ee8644bded6cb21bfc4720a479bd0c4c2c833213`. Its prescribed resolution path
  produced `587f6ebb99ef75e3f61c420c6bb7e3803ca6d052`. Both privacy surfaces
  retain the branch's exact engine/acknowledgment paragraph and main's exact
  web-access/egress-audit paragraphs. DPA TOM 4 retains both service-only table
  classes and the acknowledgment RPC exceptions, superseding main's now-false
  exclusive RPC-read claim. The static checker includes both table names.
  Three canonical legal hashes were recomputed from merged bytes. Two incoming
  EOF-only whitespace warnings were removed without changing behavior.
- The source RLS gate passes 25 assertions; its synthetic mutation suite passes
  29 cases. Nine-document hashes and the mirror-drift ratchet pass. The existing
  80-line drift/expired-target warning remains tracked by Ref #7465, verified
  OPEN. These are mechanical source checks, not a new legal disposition.
- The complete offline wrapper passes under inherited `PYTHONOPTIMIZE=1`, with
  explicit `CODEX_20261016_OFFLINE_RC=0`. No qualification component, registered
  wrapper or production Dockerfile changed. Incoming main adds two complete
  forward migrations (191 total); their existing shared 162 prefix and original
  bodies remain untouched. No SQL was executed. New DSAR/account-erasure and
  dark egress-ingest source remains subject to full review and qualification.
- The scoped advisory GDPR gate checked lawful-basis annotation, retention,
  erasure/caller wiring, vendor disclosure and special-category column names;
  no new scoped finding was identified. This is not legal review. Existing
  mode-specific CLO and broader privacy gates remain pending.
- Main's v1.1.54 pins still trail the merged v1.1.56 tag. A bounded local
  static/mocked bootstrap suite reports 266/269, with two pin mismatches and
  baked `inngest-bootstrap.sh`/`vector.toml` drift. All offending pins, carriers
  and checker source match main exactly. Existing bot PR #10420 supplies the
  two-file v1.1.56 pin update; it was verified OPEN, armed and awaiting CI. This
  continuation does not alter that PR, deploy its change or observe an image.
- Carrying the existing fix into this branch changes exactly the four pin
  replacements from PR #10420 (v1.1.56, published digest
  `a7557da673788bcc793eb5c96a4bdc8983f7197ba37b3e1765af7b8798bd6ca1`).
  The bounded static/mocked suite now passes 269/269, including the rendered
  checks; its unconditional floor is 192/192. This reads source and runs fake
  peers only: no image pull/build/inspection or live infrastructure change.
  The source-registration census also passes: 700 covered, zero orphans.
- Ref #10082 and Ref #9791 remain verified OPEN: SAST VOID and latest-source
  C.9 unverified. Keep draft/disarmed/default-off/customer-blocked. Actual
  reviewed profiles/observations, fresh exact-action approval, recovery and
  authenticated screenshots, routine qualification, permitted Web/CLO matrices
  and full review/QA/preflight/promotion remain pending. Sharing, retention/
  inheritance and regions remain unresolved. Build approval is consumed and
  the withdrawn command remains forbidden.
- Process corrections: old shell-session IDs had expired; current GitHub reads
  replaced them. Standard unified-diff hunk coordinates were rejected by the
  patch tool and converted to its native hunk syntax before any file changed.
  An overbroad paragraph selector matched an unrelated retention bullet; exact
  paragraph prefixes then positively verified both privacy surfaces. Prevention:
  rediscover sessions, honor the tool's patch format, use exact semantic scope
  and stop on each producer failure before consuming its output.

### Bounded watch, main sync and fixture recurrence — 2026-10-16

- Reobserved `35e94dad0ab0318e834eb5080da3d59b23cf07c3`: effective checks
  settled at 82 passes, 13 skips and only intentional DRAFT_LIGHT `test` red.
  Earlier cancelled guard rows were superseded by successful description runs.
- Main advanced during the watch to `abbd36a69651a7adae197d99d272507cfc2c0450`.
  Canonical sync merged/pushed `ee178134323f9d2da030fcd95af830684fbed948`
  without conflicts. Its 31-file delta adds git-data wipe/workflow and internal
  legal/architecture records; the prior bootstrap pin repair is now in main.
  Application server, complete forward migrations, production Dockerfile,
  qualification components and offline wrapper remain byte-identical to
  `35e94dad`. This is source identity, not new runtime or legal clearance.
- Infra Validation `38912655808` failed shard 3/4 and its aggregator. Its saved
  suite artifact ends at the empty-emitter fixture with `printf: write error:
  Broken pipe`, before a complete suite verdict. Ref #9325 was verified OPEN
  and already documents this exact early-consumer-exit flake. Three refusal
  fixtures now supply here-strings instead of racing pipe writers; their
  assertions and exact floor remain unchanged. No production script changed,
  local suite reran or old CI job was retried; new-head CI remains required.
- Bash syntax, whitespace and the staged secret scan pass. ShellCheck emits
  the same 103 diagnostics before and after the fixture repair, with zero new
  diagnostics; this is no-new-diagnostics evidence, not a clean lint verdict.
  Both evidence Markdown paths are excluded by the canonical Markdown invoker.
  Git hooks resolve to `/dev/null`; no commit-hook execution is claimed.
- The complete static registration census passes with explicit
  `CODEX_POSTSYNC_CENSUS_RC=0`: 700 covered, zero orphans. Its first sandboxed
  enumeration was refused by `/var/tmp` permissions, not a registration defect.
- Ref #10082 and Ref #9791 remain verified OPEN, SAST VOID and latest-source
  C.9 unverified. All profile/observation, hosted-auth, alternative-route,
  approval, recovery, screenshot, routine, Web/CLO and promotion holds persist.
  Refresh exact-head pairing/export, description and CI after this source edit.

### CTO-owned prebuild acquisition preparation — 2026-10-16

- Resumed `bec74df32f1b318305a699a04292f3a77f831b02`: 83 effective checks
  passed, 14 skipped, only intentional DRAFT_LIGHT `test` red. Main remains
  `abbd36a69651a7adae197d99d272507cfc2c0450`; draft/disarmed, no sync required.
  Required session-start maintenance completed with Docker pruning off.
- The operator directed consultation with the CTO. Ruled by CTO agent:
  actual profile/provenance acquisition is agent-owned. Historical October 11
  renderer and six dependency provenance records exist, but do not qualify
  the current source or establish current local immutable image IDs. Separate
  prebuild evidence acquisition from the final eleven-role profile gate so
  an unbuilt current renderer does not block its own build preparation.
- Added a dormant explicit prebuild prepare/execute boundary, source/retained
  byte and endpoint/output identity bindings, a fixed persistent replay
  marker, private projected receipts, and a finite metadata/pinned-image GET
  allowlist. Marker/digests do not authenticate human approval. Registered
  the synthetic tests and operational source inputs; actual execution needs
  fresh approval of its separately reviewed exact command.
- New tests ran RED before implementation, then 16/16 passed with fake
  transports and synthetic files only. Related source preparation/candidate/
  operational tests pass 31/31; syntax and whitespace pass. Focused source
  review, final source pairing/export/description and new-head CI remain
  pending. See `prebuild-acquisition-2026-10-16.md` for scope and corrections.
- Focused CTO/security review found optional raw Config keys were incorrectly
  required and endpoint replacement detection was overstated. Acquisition now
  preserves exact bounded Config dictionaries without defaults; the document
  names persistent-replacement detection and the trusted namespace/peer-auth
  limitation. Output owner/mode/identity is rechecked around requests and
  before receipt creation. Synthesized omission and mode-change cases ran
  RED before correction; all 18 acquisition cases pass on both the session
  interpreter and explicit system Python 3.14. Focused CTO/security rechecks
  at pushed `663256a8947aec73065a7d3e09d2a2f21a835d73` close both findings
  with no further concrete finding in the correction delta. This evidence
  update changes no acquisition component bytes. Actual file-only action
  preparation, binding review, source refresh and fresh approval remain pending.
- No acquisition execution, image observation, Docker/buildx executable
  invocation, build, SQL, provider, browser/account, recovery or retry ran.
  Filesystem-only reads identified candidate socket/tool paths and hashed
  selected local executable bytes; these do not attest daemon identity or
  admission. All prior approval, runtime, legal and ship holds persist.

### Continued main sync and unused action refresh — 2026-10-18

- Resumed pushed `741ae4081ddc85f1d5e13c5ce3c5fc0d635daf9d`; its effective
  checks remain 83 pass, 14 skip and intentional DRAFT_LIGHT `test` red. The
  worktree was clean, draft and disarmed. Main advanced to
  `62183a40eb1e67bfef09d61cff95042dc33c2e43`, and canonical sync merged/pushed
  `7bd60c3be8d69f896a0ea68527ae69ec024dfaca` without conflicts. Its 31-file
  incoming delta concerns affected-CI evidence tooling and internal records.
- Application server, production Dockerfile, complete forward migrations,
  acquisition/qualification components and registered offline wrapper are
  byte-identical to `741ae408`. No tests or operational action reran; the
  new-head CI watch is armed. Prior results remain source-attributable and
  do not establish a full-suite or runtime verdict for the merged head.
- The prior file-only action manifest was independently reviewed by the CTO
  at `741ae408`, but never approved for execution: both its consumption marker
  and receipt remain absent. It is historical after the source change. Refresh
  source pairing/export, action bindings, focused manifest review and PR
  description before requesting fresh approval for a new exact action.
- Ref #10082, Ref #9791 and Ref #9325 were verified OPEN. SAST remains VOID;
  latest-source C.9 remains unverified. Hosted auth remains BLOCKED, alternate
  route PENDING, default-off/customer-blocked, build approval consumed,
  withdrawn command forbidden, all recovery and ship gates held.

### Approved metadata attempt consumed; source diagnostics pending — 2026-10-18

- Source pairing and file-only preview/export at pushed
  `177b981cb6ee8e067c2db645e49a7d6f57c42fa0` match: 5,118 production/plugin
  inputs, 191 migrations, 53 components, 6,855 export leaves and 1,735 vendored
  plugin inputs. Pairing is
  `297ba5be3a39fc9363e7bee21b4f1119d1cddab30600f8413e04efddc6f44b2b`;
  operational is
  `e1ba4778c53743df994f1b2ad602399cca0aacf2614f58ee5b0b92245c6cb6ef`.
  Export operation counts remain zero; no image was built.
- CTO independently reverified the exact host-context manifest
  `7a03a4ae685500e197d3cb1281d0c88335f345d6aefe95530901308e0dfea4eb`.
  The exact timeout-wrapped command was freshly approved and executed once.
  It exited incomplete after three requests were attempted, retaining daemon
  version/info projections and no image Configs. Its marker is spent and the
  private incomplete receipt exists; checksum
  `459d2cf6a3641b134558b54628900ab4a8462191ee1b6b0e804d2c17460f86a3`.
- The receipt has no failure status/cause. Do not infer missing images, 404,
  transport failure or validation mismatch. CTO ruled the source diagnostic
  gap must be repaired inline with fixed-enum phases/reasons, action/reference
  hashes and returned status, then independently reviewed. No exception/error
  body or failed Config contents may become diagnostics. The old receipt and
  marker must remain immutable; no retry is authorized.
- The PR description records this incomplete result. New-head CI and latest
  description guards remain watched. No image pull, Docker/buildx executable,
  build, SQL, provider, browser/account, recovery or follow-on action ran. All
  profile/provenance/runtime/legal and ship holds persist.
- The diagnostic source repair ran RED, then passes 28 synthetic cases under
  explicit system Python 3.14 with warnings as errors. Status crosses the
  transport boundary before deadline/binding checks; failed image projections
  remain excluded. Tests cover fixed reasons, action/reference hashes,
  checksum, no sensitive sentinel, stopping and no replay. CLI output checks
  now use an explicit collector callback with the same private write and
  owner/mode/identity guards. Focused review remains pending; no live retry ran.
- Focused CTO and security review at pushed
  `6c9489d37ee7101df8133700bc5245ec46c4ef88` found no code blocker or
  actionable security finding. Their shared documentation correction is
  applied: fields are null before action selection, while a binding failure
  may identify a prospective action with zero requests sent. This record
  update changes no acquisition code. Prepare/review a new source-bound
  manifest before requesting fresh exact approval; the prior failure remains
  unexplained and its receipt/marker unchanged. No retry is authorized yet.

### Canonical sync and second approved metadata attempt — 2026-10-18

- Canonical sync resolved BEHIND at `ff1e7aa9ee6f28f3df785763423d354d95059a86`,
  including main `840dc667fce537b8e99a8d96047a7ceaa2fdfb95`. Acquisition
  components are unchanged from focused reviewed `6c9489d37e`; main changes
  runtime telemetry, infrastructure diagnostics, tests and vendored plugin
  sources. File-only preview/export match: 5,155 inputs, 191 migrations,
  53 components, 1,770 vendored inputs and 6,927 source leaves plus metadata.
- File-only v3 preparation refused changed executable bytes before creating
  output. New filesystem bindings were independently verified by the CTO;
  no executable was invoked. CTO reviewed actual v4 manifest
  `daf5143a1e6ec02c5b93f3a9890d60f12e48a24190b1c23c440e4b4fc91788fe`.
  The operator freshly approved its exact host-context command, executed once.
- The attempt stopped incomplete after three requests. Its sanitized receipt
  reports approved action 3, response_validation/http_status **404**, for the
  pinned Mailpit lookup. Two daemon projections and zero image Configs were
  retained. Receipt checksum
  `e0ff00ee3005bca0f26ff168305e55c10a6c1773e85b0b664927cc9d03dddb30`
  and file digest
  `702e937112281ba57651c2d4e3953b4105e2f638f7145fe35023dbe02c1e82e9`
  verify. Marker spent; first receipt unchanged, first cause still unknown.
- HTTP 404 alone does not prove absence versus digest-reference resolution.
  CTO is assessing the source-only next path. No automatic retry, pull or
  follow-on operation is authorized. Actual profiles/observations and all
  build/recovery/auth/runtime/legal/full-review/QA/preflight/ship holds persist.
- Current-head CI and refreshed-description guards remain watched. The exact
  aggregate log confirms intentional DRAFT_LIGHT red. Ref #10082, Ref #9791
  and Ref #9325 were reverified OPEN; SAST VOID and latest-source C.9 unverified.
  Keep draft, disarmed, default-off and customer-blocked. Build approval stays
  consumed and the withdrawn command forbidden.

### Separate diagnostic and newly merged lint gate — 2026-10-18

- CTO ruled a separate Mailpit-only resolution diagnostic before any pull
  proposal. Added source-only prepare/explicit execute over five fixed GETs:
  version/info, short repository/platform spelling and retained platform and
  registry Config digests as lookup candidates. Candidate 404s alone advance;
  valid 200s keep membership/profile admission pending. The existing
  acquisition request/stop behavior is unchanged. No live diagnostic ran.
- New tests ran RED for the absent module, then eight methods pass with
  synthetic transports/files and persistent replay checks. New main's Ruff
  gate found 18 earlier feature findings and two new-file findings. Corrected
  unused imports, explicit directory collision checks, nonraising adapter
  failure recording, snapshot failure invariants and fixed receipt-write
  refusal without a baseline waiver. Manifest cleanup now reports failure
  after final-close errors; the proxy refuses unexpected half-close errors.
  Both discriminating cases ran RED first. Expected peer errors are recorded
  separately in fixtures. New component hashes require focused source review
  and fresh source/action bindings.
- Focused Python 3.14 verification with warnings as errors passes 164 tests
  across eight affected modules; the synthetic Unix-peer input/half-close
  suite passes three. Its sandbox EPERM was a socket setup restriction, and
  the exact approved host-context rerun passed. No actual Docker/provider/
  browser/account/SQL/recovery/build/pull/retry occurred. Both live metadata
  attempt markers remain spent. All runtime/legal/ship holds persist.

### Diagnostic consumed and registry-only metadata preparation — 2026-10-18

- Focused CTO and security review at pushed `3f2b5979eb` found no remaining
  source blocker/actionable security finding in the diagnostic/cleanup delta.
  Canonical Ruff passes (62 baseline findings, 110 files), staged secret/
  whitespace checks pass, and seven positive proxy checks use fake peers
  with zero Docker calls. Combined affected unit verification totals 224 tests;
  the ownership script separately passes 51 checks. Full PR/runtime/SAST/legal
  and shipping gates are not cleared.
- Refreshed file-only pairing/export at `3f2b5979eb` match: 5,155 inputs,
  191 migrations, 55 components and 6,927 source leaves plus metadata. The CTO
  independently verified actual diagnostic manifest
  `157090b6fd705e99db260a47f049cc7b6b99c6ef8ed8df826c6b05323c1dae0a`.
  The exact command was freshly approved and executed once, completing
  statuses 200/200/404/404/404 with zero Config observations. Receipt checksum
  `9eb1b3e3df86f773291171002b48de52ada756efb7d22bc0d66cbe6d4ef4617f`
  and file digest
  `8800e359d9a343a40956b4bb901d44167c2b9d29235c82d0d5d00f04c1d03bf1`
  verify. All three approved immutable forms failed to resolve; layer absence
  and shared-host ownership remain unestablished. Marker spent, earlier
  receipts unchanged, no follow-on operation authorized.
- CTO ruled the next source-only boundary: three finite HTTPS GETs for an
  anonymous in-memory bearer, retained Mailpit platform manifest and exact
  Config blob in private task storage. No shared Docker pull/mutation. Bind
  raw digests, exact URLs/headers/scope, CA-bundle/source/retained/output bytes;
  verify Config descriptor/platform; disable redirects/challenges/retries and
  fetch no layers. All source/actual-manifest reviews and fresh exact-action
  approval remain required. No registry request has run during preparation.
- Owned image-store/import design remains required after actual metadata
  review. Build approval is consumed, withdrawn command forbidden, hosted auth
  BLOCKED and alternate route PENDING. Keep draft/disarmed/default-off/customer-
  blocked, with all recovery, routine, Web/CLO and promotion gates held.
- The dormant registry metadata module and tests are implemented. Initial RED
  was the missing module; ten methods pass on explicit system Python 3.14
  with warnings as errors, using fake HTTPS/SSL and synthesized files only.
  Cases cover exact requests, token exclusion/aliases, 401/307 stopping,
  digest-before-parse, descriptor/platform/media/size, private staged outputs,
  CA bindings, marker replay and failure diagnostics. Local two-file Ruff
  passes. Combined registry/reference/acquisition/operational/preparation/
  candidate verification passes 77 tests; canonical Ruff passes (62 baseline
  findings, 112 files), staged secret/syntax/whitespace checks pass. Independent
  source/actual-manifest review and fresh exact-action approval remain required;
  no registry request has run.
- Focused security review of pushed `6632033252` found the collector's final
  post-publication check could reject current metadata after the sink released
  ownership, leaving its final file. The source correction must retain exact
  created-inode rollback through final acceptance, preserving foreign files
  and prior accepted platform metadata. Synthetic schedules, pushed correction
  and independent recheck are required. Earlier file-only source contract/
  preview preparation is historical after that correction; no actual registry
  action manifest or network request exists.
- On October 19 the parent verified the written rollback correction after
  its implementation agent hit a usage limit: 11 registry methods pass, and
  the new tempfile regression fails six rejection schedules against the old
  committed source. Rollback remains bound to the exact created inode through
  final acceptance, preserving foreign replacements and prior accepted
  platform evidence. Pushed correction/independent recheck remain pending.
  Synthetic browser preparation expired at 00:00 UTC; CTO must rule a source
  refresh before fresh contract/export preparation. No expiry bypass, new
  registry manifest or network request exists; all approval/ship holds persist.
- CTO ruled renewal of the existing deterministic fixture to attempt
  `codex9051-oct19-local-auth-preparation-v1`, issued October 19 and expiring
  October 26 at 00:00 UTC, preserving the current contract/export chain.
  Valid observation clocks are inside the new window; tests derive acceptance
  just before expiry and refusal at/after it. The old fixture first refused
  the new valid clock as expected. Setup cleanup is now registered before
  preparation, addressing the temporary-directory warning from that RED run.
  This grants no browser/account/build/runtime permission; all source/action
  artifacts need regeneration after commit and canonical main sync.
- Combined affected verification passes 78 methods; latest focused registry/
  operational rerun passes 25 (12/13), including explicit sanitized cleanup
  failure and exact expiry boundary controls. A cleanup-failure survivor stays
  private and absent from accepted Config evidence. Ruff passes against the
  existing baseline. No registry network operation or action approval ran.
- Canonical sync resolved BEHIND at `213826863942ca1cf5c194010b3c282d4695e65b`,
  including main `65c0ad6fb9f38e01edbe4ff20d5e4615d12ef602`. Main changed
  runtime sandbox source, not qualification/Dockerfile/migration components.
  Security closed P1 but found a remaining inode-reuse hazard. The new
  correction holds the created file descriptor through acceptance/rollback,
  closes once on either path and never deletes a foreign replacement after
  release. The descriptor-retention regression ran RED (EBADF), then all
  13 registry methods pass; canonical Ruff passes against main's 44-finding
  baseline/113-file census. Pushed independent recheck remains required.
  No registry action manifest, network operation or new approval exists.
- At pushed `8ff7ad82c2db45c14255d20edb4c3d77f5006bc4`, both focused
  reviewers closed P1/P2. CTO reviewed the actual registry manifest
  `42d1b2dbba51d0daaf6ab4f7873f1d3646278bf9e1b6a1cb047f01013b4d99a7`;
  its exact command was approved once and stopped during TLS setup with the
  fixed incomplete refusal. Marker, receipt and metadata files remain absent.
  That approval is consumed. File-only reproduction identified whole-CA ASCII
  decoding of a UTF-8 comment, before any network request or collector call.
- CTO ruled strict PEM projection after hashing the entire original bundle.
  Preserve all blocks/order/duplicates, ignore only ASCII blank lines and
  valid UTF-8 comments outside blocks, refuse other/malformed content and
  keep explicit trust. The synthetic case ran RED (six failures/four errors);
  all 14 registry methods now pass. Local TLS construction loaded all 121
  original certificates with zero connections. Ruff passes with 44 existing
  baseline findings/113 files. New pushed review, source/export bindings,
  actual manifest review and fresh exact-action approval remain required.
- Settled CI at `8ff7ad82c2` has 82 passes, 14 skips and two failures:
  expected draft `test` plus unattributed `e2e` (51 connection-refused cases,
  48 passes, one skip). No rerun or local browser/build occurred. Canonical
  monitor also reports BEHIND; sync after committing the current correction.
- Canonical sync pushed `9d24f8f256a92075ab0917de6738d1676535fd34`, including
  main `310eab957ff57a475e4a5a979f42af87b664edcc`. CTO/security cleared CA
  projection; exact-head file-only preview/export match (5,163 inputs,
  191 migrations, 57 components, 6,938 source leaves plus three metadata).
  Pairing `6f6d5907b9cb80f8694b70dd29b5d76de241137ef57833df82c46d29d555d572`,
  operational `eed995f99d777262a8654859ef7fa0466a0689713a027e5465ccbb5cad941e1e`.
- CTO reviewed actual replacement manifest
  `f57a8892b64a512b7b4ad59d9c13d74c66c63ba1a08252c28aac3d7cf7eba92c`.
  Freshly approved command ran once: token HTTP 200, platform HTTP 200 then
  transport unexpected_failure, Config not attempted; zero retained metadata.
  Marker spent; receipt checksum
  `49bedd650a8ddda6fff8484f844a780f9c99425d1e8dc0733fe7e4dcb0a801d0`
  and file SHA `d3cdbd7fb5bcd1bc7f42635b168aa1426fa7e121ca93d84846227d6c43e2df19`
  verify. Original cause remains unknown; no retry or follow-on authorization.
- Independent CTO/security inspection found a source fixed-length close
  defect: final read1 can release a closing socket before the next settimeout.
  The CTO's minimal stop-at-exact-length correction preserves EOF handling
  for other framing, deadlines, caps and truncation checks. Actual stdlib
  in-memory framing regression ran RED; all 15 registry methods now pass,
  including seven success/refusal schedules and once-only cleanup. Ruff
  remains green (44 baseline findings/113 files). Pushed focused review and
  new source/action bindings are still required; the live cause is unproven.
- E2E passed on automatic `9d24f8f256` CI; complete counts 83 pass/14 skip,
  only intentional DRAFT_LIGHT aggregate test red, verified from executed log.
  Earlier existing trace JSON confirms connection refusals without process
  cause; no browser/images opened or workflow rerun. Ref #8785 is CLOSED and
  describes a different failure. All runtime/legal/shipping holds persist.
- CTO/security cleared framing at `74da79933c3dd081de71b0f0026935cf21150684`.
  Canonical sync resolved BEHIND at `960d04e249a2711081fb4f5021b784c2814a1abb`,
  including main `cb8423745d9035e3990229d9b12930a96fda1571` (KB-only).
  Fresh file-only preview/export match; CTO reviewed actual replacement
  manifest `bdbbca6cd97413b8003a39b752274d2a582ea7d242a206a62e022d828f29fdd5`.
- One freshly approved exact command observed 200/200/307 and retained the
  pinned 864-byte platform manifest. Config descriptor is OCI, 2,646 bytes,
  digest `sha256:3f56e44ddc1a5655b8f288a2aa812db567b2f5f0b8bc18ef3da63b94a95608d5`.
  No Location/body retained, redirect followed, Config/layer download or local
  image observation. Marker spent. Receipt checksum
  `75f22c9010fd371939ec4afc0aca40d710651c2429f51d43cb126a0f86427c37`
  and file SHA `7a3c40e1a55cbeadc8c9f5310140a22310bfa554a1b5604faf3bb16940f84e81`
  verify, as do actual raw platform bytes/descriptor/private modes. CTO
  independently verified actual evidence; all admission remains pending.
- CTO ruled separate two-GET redirect-header diagnostic as the next source-
  only phase: unchanged anonymous token and pinned Config endpoint only;
  require 307/one bounded Location, reject malformed/capability-bearing unsafe
  shapes, retain only safe routing/hash projection, no body/full URL/query/
  bearer/destination fetch. Detailed fields/bindings/limits are recorded in
  `prebuild-acquisition-2026-10-16.md`. Implementation, synthetic verification,
  independent source and actual-manifest reviews and fresh exact-action
  approval remain pending. No CDN host or permission is inferred. All hosted-
  auth, runtime, profile, legal and shipping holds persist at phase boundary.

### Redirect diagnostic source and manifest — 2026-10-19

- Pushed `043776242618daf4e6a3c32fe234adf0f428449f` after fixing the
  incremental response-header count cap and adding synthetic regressions for
  early refusal and Config-200 body non-consumption. The focused diagnostic
  suite passes 10/10; full offline Codex-qualification discovery passes
  318/318 with `RC=0`; Ruff ratchet passes (44 findings baselined, 115 files).
- Targeted security, code-quality and test-design reviews concur on the latest
  source. CTO ruled DNS cooperative under the spec-required 90-second outer
  timeout plus five-second kill grace; the eventual exact-action command must
  include that wrapper. Semgrep ran 324 rules on both changed Python files and
  found zero findings; its JSON reported one non-blocking taint-analysis
  fixpoint timeout at the collector entrypoint.
- Prepared a new file-only manifest bound to exact source `0437762…`, a fresh
  attempt, current CA hash, the retained 864-byte platform bytes and exact
  Config descriptor, and a private output directory. Canonical manifest SHA
  `391151cab47b60ae1e263013aa2168397fae7e9c96d1d737c2d304ce04ffbaed`;
  directory/file modes are 0700/0600. Only the anonymous token GET and pinned
  Config GET are listed; Config response maximum is zero and permitted status
  is 307. All authority flags remain false/pending.
- The first preparation invocation used relative paths and was refused before
  creating an output directory; the absolute-path file-only preparation then
  succeeded. No diagnostic request, redirect follow, destination request or
  layer fetch occurred. Independent review of this actual manifest is pending;
  no exact-action approval has been requested or granted. PR #9051 remains
  open/draft, disarmed and customer-blocked; fresh CI is pending on this head.
- Independent actual-manifest review found `route_class` exceeded the exact
  projection fields allowed by the spec, so that manifest is superseded and
  cannot be approved. Added a test asserting the exact nine permitted fields;
  it failed on `route_class` before the source removed it. The 10 focused and
  318 offline qualification tests now pass on the corrected worktree, with
  Ruff/compile/diff checks green. Fresh source review, new manifest binding
  and independent actual-manifest review are required before requesting any
  exact-action approval. No diagnostic request or follow-on action occurred.

### Projection allowlist correction — 2026-10-19

- On pushed source `c16cc9dea7`, removed `route_class` so the projection has
  only the nine spec-enumerated fields. The actual manifest from `0437762…`
  remains superseded. Independent security and code-quality reviews concur;
  the test reviewer requested explicit false assertions for the accepted
  fragment/userinfo flag, now added to the tests.
- Focused redirect tests pass 10/10. Ruff, compile and diff checks pass. Full
  discovery first reported a synthetic Unix-socket `BrokenPipeError` in
  `test_resource_transport` with an unclosed-socket warning; the isolated test
  passed, then full discovery passed 318/318 (`RC=0`). Semgrep ran 324 rules
  across the two Python files with zero findings and one taint fixpoint-timeout
  warning. Current PR CI is pending with no failures observed at poll 33.
- Regenerate all current-head source/input/CA/platform/output bindings after
  the test-only refinement is pushed. Obtain final review of the corrected
  tests and actual manifest; execution remains prohibited until a fresh exact-
  action approval includes the 90-second timeout and five-second kill grace.
  No diagnostic request, redirect follow, destination request or layer fetch
  has occurred.

### Approved redirect diagnostic and classified-refusal preparation — 2026-10-19

- Independent actual-manifest review passed for canonical manifest `9a23cd9c…`
  at source `8f2700ed`. The operator freshly approved the exact command with
  `timeout -k 5 90`; it ran once, exited 1, and consumed the attempt marker.
- Separate evidence review passed integrity of the incomplete receipt
  `834c8ba7b1d6f306511d2d05034c67031ac4fc28c4986d61fc89e3a2af71c550`.
  It records one token request, HTTP 200, `transport/header_shape`; Config GET
  was not attempted. No application token body, Config body, Location, destination
  request or layer fetch occurred. The particular header predicate is unknown.
  See `redirect-manifest-review-8f2700ed-2026-10-19.md` for exact bindings.
- Ruled by CTO agent: fixed diagnostic-local classification only, preserving
  framing acceptance and the shared failure vocabulary. Plan and rationale are
  in `prebuild-acquisition-2026-10-16.md`, “Classified token-header refusal”.
- Added synthesized tests first: 14 refusal cases failed on missing categories,
  and the category-construction test errored on the missing class. After the
  narrow implementation, focused tests pass 12/12; full offline discovery passes
  320/320 (`RC=0`); Ruff passes (44 baselined findings, 115 scanned files).
  Full discovery required an approved sandbox escape for local fixture sockets;
  it ran no live registry diagnostic.
- Independent source review and fresh bindings/actual-manifest review remain
  required. Approval of the original diagnostic is spent. All build, Docker,
  SQL, provider/browser/account, recovery, qualification, Web/CLO, promotion and
  ship holds persist. Hosted auth BLOCKED, alternate route PENDING.

- Targeted security, code-quality and test-design reviews passed pushed source
  `674b28a93f`. Security independently compared 5,760 synthesized header cases
  against the old predicate with identical acceptance/refusal results. Added
  the test reviewer's optional assertions for size-before-media precedence,
  successful-receipt category absence and each category boundary restriction;
  focused tests remain 12/12. Semgrep completed with one worker: 200 applicable
  rules, two Python files, zero findings and no JSON errors. Its earlier parallel
  engine failed allocating io_uring memory; `--jobs 1` is the verified workaround.
  Final test refinement review and replacement-manifest review remain pending.

### Classified observation and bounded token framing — 2026-10-20

- Final refined-test, CTO conformance and actual-manifest reviews passed source
  `deb0f086bc`. The operator freshly approved its exact timeout-wrapped command;
  it ran once and consumed the attempt. Separate evidence review passed receipt
  `6d70e81f2b4e11a6d1c74dceb3063e3d274dce22a8281315291be5257b5c0ad8`.
  One token HTTP-200 response failed `content_length_count`; absence versus
  duplication is unknown. No application token body, Config request, Location,
  destination request or layer fetch occurred. Exact evidence is recorded in
  `redirect-classified-manifest-review-deb0f086-2026-10-19.md`.
- Ruled by CTO agent: source-only bounded length/chunked/clean-TLS-EOF token
  compatibility, with duplicate and ambiguous framing still refused. Complete
  constraints, tests, references and dissent are in
  `prebuild-acquisition-2026-10-16.md`, “Bounded token framing”.
- Synthesized framing tests were written first: 20 failures and one error on
  the old reader. Focused parser tests now pass 20/20. Full discovery initially
  reproduced the resource-cleanup fixture's BrokenPipeError; tracked #10621
  before repairing its bounded request coalescing and exception cleanup.
  That fixture regression failed first, then its suite passed 13/13. Full offline
  discovery now passes 329/329 (`RC=0`). Production proxy code is unchanged.
- Ruff passes with 44 baselined findings across 115 files. Single-worker Semgrep
  passes: 200 applicable rules, all three changed Python files, zero findings
  and no JSON errors. Source parser/fixture reviews and fresh bindings plus
  actual-manifest review remain required before another exact-action approval.
- Both prior diagnostic approvals are consumed. Build, Docker/SQL, provider/
  browser/account, recovery, qualification, Web/CLO, promotion and ship remain
  held; hosted auth BLOCKED, alternate route PENDING, PR draft and disarmed.

### Reviewed redirect observation — 2026-10-20

- Parser/fixture source reviews, CTO conformance and fresh actual-manifest
  review passed pinned source `7764f6c91e`. Its 329 offline tests passed.
  After fresh approval, the exact `timeout -k 5 90` diagnostic ran once, exited
  0 and consumed its marker. Separate security evidence review passed receipt
  `4a4d754d0ac5d0da89d9a4c8895d831064b08498b22db23863f9685ff79fdc32`.
- Two requests completed: token HTTP 200, pinned Config HTTP 307. Sanitized
  routing identifies HTTPS `production.cloudfront.docker.com:443`, query
  present, userinfo/fragment absent, literal expected Config digest in path
  false. No destination, Config body or layer request occurred. Only the
  permitted sanitized projection was retained. This does not establish
  destination ownership, provenance or Config contents/integrity.
- Exact binding and evidence hashes, source review results and limitations
  are in `redirect-framing-manifest-review-7764f6c9-2026-10-20.md`. All three
  historical approvals are spent. A separate engineering/security ruling
  must precede any constrained destination-acquisition proposal.
- Live PR remains OPEN/draft/disarmed and DIRTY/CONFLICTING. Six reported
  checks passed, not a full CI verdict. CTO permitted only this pinned
  diagnostic before resync; resync and full CI remain required before later
  integrated qualification/shipping. All broader operational and ship holds
  persist. Hosted auth BLOCKED; alternate route PENDING.
- Separate CTO ruling closes the approved diagnostic as routing observation
  only. The next gate is a source-only Config-acquisition proposal resolving
  primary origin evidence, exact-host security acceptance, credential/network
  isolation, exact Config length/digest/schema, tests and fresh review/approval.
  It authorizes neither implementation nor execution. Full constraints and
  dissent are in `prebuild-acquisition-2026-10-16.md`, “Reviewed redirect evidence
  and next boundary”. No new transport or destination request was made.

### Config-only proposal accepted; source authorization pending — 2026-10-20

- [Proposal and acceptance record](config-acquisition-proposal-2026-10-20.md#independent-proposal-acceptance--2026-10-20)
  owns the primary Docker/OCI evidence, exact-host inference, credential/network
  isolation, exact Config checks, receipt contract and review decisions.
- Independent security re-review and CTO confirmation passed pushed design
  `b7bd072a877279932df5e083cc06fb4c94774481`. Initial OCI-null and undefined
  receipt findings are corrected. These were scoped proposal reviews only.
- Ruled by CTO agent: next obtain explicit permission for transport source and
  synthesized offline boundary/mutation tests only. No real-origin requests,
  action manifests, markers or acquisition are included. No source implementation
  or action preparation occurred; historical spent evidence remains untouched.
- Documentation whitespace, local link-target and staged secret checks passed;
  Markdown paths are excluded from the repository lint selector. No new runtime
  test result, source review or full CI clearance is claimed.
- PR #9051 remains OPEN/draft/disarmed and CONFLICTING. Main resync/full CI,
  full review/QA/preflight, build/Docker/SQL/provider/browser/account, recovery,
  qualification, permitted Web/CLO, promotion and ship remain held. Hosted auth
  BLOCKED; alternate route PENDING. Source review → separately authorized
  preparation → actual-manifest review → fresh exact-command approval → separate
  evidence review → profile/recovery/qualification remains the acceptance chain.

### Config source approved, implemented and reviewed — 2026-10-20

- Operator approved transport source and synthesized offline tests only.
  Pushed source `714f48c3e4dd245367ff12ee39e4c31cbc8ec486` implements the accepted
  acquisition boundary in four new modules plus four test files. Historical
  acquisition/diagnostic source and spent evidence remain unchanged.
- [Source review record](config-acquisition-source-review-2026-10-20.md) owns
  the implementation/limitation details, 394 full offline tests, 65 focused
  tests, Ruff 44-baseline/123-file and Semgrep 151-rule/eight-file results.
  Independent security, code-quality and test-design re-reviews PASS at that
  source; initial receipt/test findings and publication-error leak are fixed.
- Ruled by CTO agent: scoped source conformance accepted. Next obtain separate
  operator permission for file-only source/input/CA/platform binding refresh
  and one fresh unused Config manifest in a new private directory. Permission
  excludes marker consumption, receipts, DNS, network and execution. It remains
  ungranted. Main resync remains held; bind the final clean committed pushed
  HEAD and repeat affected gates after any later source/input/runtime change.
- No operational preparation/acquisition was performed. Synthesized test-only
  manifests/markers/receipts are temporary fixtures, not operational evidence.
  All three historical diagnostic approvals remain spent. Actual-manifest
  review → fresh exact-command approval → acquisition → separate evidence review
  → profile/recovery → qualification → permitted Web/CLO → resync/full CI/full
  review/QA/preflight/promotion remains pending. PR draft/disarmed/conflicting;
  hosted auth BLOCKED; alternate route PENDING; no ship authority granted.

### Explicit resolver-only proposal scope and acceptance — 2026-10-20

- Operator explicitly authorized proposal-only planning to supersede STOP solely
  for a bounded independently reviewed proposal. All operational holds persist.
- [Resolver-only proposal](resolver-only-proposal-2026-10-20.md#independent-proposal-review)
  received engineering and security PASS at pushed
  `d63d82a43306d4d04134bd02e8a571616d6c3678`. Initial security findings on helper
  containment and OS/NSS exposure were corrected and independently re-reviewed.
- The design proposes a separate one-use action passing `auth.docker.io` once to
  one resolver helper, with no application connection/TLS/HTTP, retained addresses
  or automatic continuation. This is unimplemented prose, not runtime evidence.
- Ruled by CTO agent: next request separate permission for source changes and
  synthesized offline tests only. Permission remains ungranted. Source review,
  separately authorized preparation, actual-manifest review, fresh exact-command
  approval and independent evidence review remain distinct future gates.
- No source/test/operational artifact changed; historical evidence was untouched.
  No new operational hash verification or test result is claimed. Whitespace and
  staged secret checks passed for the proposal documentation; hooks resolve to
  `/dev/null`, so no hook execution is claimed. Automatic draft-check observation
  grants no full CI verdict; the branch remains draft/disarmed/conflicting.
- Main resync/full CI, full review/QA/preflight, build/recovery, qualification,
  permitted Web/CLO matrices, promotion and ship remain held. Hosted auth BLOCKED;
  alternate route PENDING; all attempts/approvals spent and bindings unrefreshed.

### Source and offline-test authorization update — 2026-10-20

- Operator separately authorized source implementation and synthesized offline
  tests only. The corrected source candidate now has provisional-only receipts
  and supervisor completion evidence; its 61-test focused suite and scoped Ruff
  pass are recorded in [the source-review record](resolver-only-source-review-2026-10-20.md).
- Engineering, security and test-design source re-reviews passed at
  `218e092ef098016243a10b9651b398eb6783efc4`. One unexplained fixture-absence
  failure was followed by 100 isolated passes and a full 61-test pass; see the
  source-review record. Real resolver/helper execution, diagnostics, preparation,
  DNS/network, retries, resync/full CI, full review,
  QA, preflight, recovery, qualification, promotion and ship remain held.
  Historical evidence and hashes are unchanged; no operational artifact exists.

### Expanded continuation — 2026-10-21/22

- The operator approved all remaining work and said not to ask for each step.
  Earlier per-phase operator holds are superseded within that scope; do not
  re-request preparation/review/non-production execution permission. Technical
  gates, provider restrictions and exact destructive shared-production approval
  remain applicable. The [continuation and completed resolver record](resolver-only-source-review-2026-10-20.md#expanded-continuation-authority-and-completed-resolver-action--2026-10-21)
  owns the authority and independently accepted successful resolver evidence.
- Fresh Config preparation was reviewed but not executed: helper containment
  blocked it before execution. The [Config containment record](config-acquisition-source-review-2026-10-20.md#config-helper-containment-finding--2026-10-21)
  owns Ref #10760, source correction and offline checks. The prepared manifest
  remains unused and stale. Engineering/security accepted production source at
  `77324397ddefc620c018b07bdd0fb193eae05d09`; test-design acceptance remains blocked
  until mutation execution itself is isolated and fixture ownership is corrected.
- The [fresh CLO audit](../../../legal/audits/2026-10-21-codex-web-hosted-auth-recheck.md)
  preserves both hosted-authentication blocks and alternate-route PENDING. Do not
  convert owner consent into provider permission or drop retained feature phases.

### Completed Config observation — 2026-10-22

- Final containment source and instrument accepted by engineering, security and
  test-design at `63fef0d2687c9510cdf9dcba2ccfab7600622de9`; complete offline
  discovery passed 487 tests. No correction findings remain.
- Fresh actual manifest/command at `52c4fc8a03a5e7b0d05bd5848f9561cb15c880c8`
  passed engineering/security review, then the once-only acquisition exited 0.
  Separate evidence reviews passed: HTTP 200/307/200, 2646 bytes, length/digest/
  schema true. See the [successful Config record](config-acquisition-source-review-2026-10-20.md#successful-config-integrityschema-acquisition--2026-10-22)
  for exact hashes, private artifacts and limits. The marker is spent. Raw Config
  was discarded; no profile, publisher, runtime or qualification authority exists.
- Ruled by CTO agent: draft and review a separate dormant Config-snapshot
  retention contract, then RED/GREEN source tests and independent source review.
  Fresh actual bindings/command and separate evidence review follow. Preserve
  all original feature phases and both hosted-authentication legal blocks.

### Continuation verification — 2026-10-22

- Closed the Web text accumulator's unkeyed-event resource-limit bypass. An
  architecture design review found that the event contract does not establish
  neutral text as a complete snapshot. The fix preserves direct pass-through,
  caps each unkeyed event at 256 KiB and cumulative unkeyed output at 8 MiB,
  failing visibly at the limit without replacing keyed accumulated content.
  RED-first regressions cover the output budget and mixed keyed/unkeyed order.
- Migration 145 now independently rejects NULL or unsupported legacy Codex
  auth modes before schema changes. The migration integration test covers this
  refusal. The DSAR cross-tenant test now seeds synthetic runs/attempts/checkpoints
  and asserts the export contains only requester-owned run IDs.
- `npm run typecheck` passed. Focused Codex mapper/dispatch and migration tests
  passed: 47 passed, 3 skipped; the opted-in cross-tenant DSAR integration test
  ran against the verified dev project and passed 3/3. Python qualification
  tests passed 27 tests and 28 subtests; Ruff passed. No production database
  write or provider request occurred.
- Preflight Check 4 resolved dev ref `mlwiodleouzwniehynfz`; `api.soleur.ai`
  resolved by the prescribed `resolvectl` fallback to prd ref
  `ifsccnjhymdmidffkzhl`. The refs are distinct. `dig` is not installed on this
  host; the DNS result came from system resolver and is not an authenticated
  DNSSEC observation.
- Commit `2b4f97fc9f` records the first local delta; `origin/main` was merged
  cleanly afterward. Design-validity review found and corrected the neutral
  text semantics regression in subsequent commit `243867622d` (not yet pushed).
  CI run `39827130486` targets `681b3fad14`, not the fix. A fresh pushed-head CI,
  full review/QA, preflight completion and shipping gates remain pending. Hosted
  auth remains BLOCKED, alternate route PENDING, and no profile admission or
  qualification authority is claimed.

### Targeted post-panel review — 2026-10-22

- The design-validity pass on pushed `01cd24fcf45e17e385836f841ffb10f8428bc714`
  found that unkeyed text events have no snapshot/delta identity contract. The
  pass-through correction is committed as `243867622d`; neutral events no
  longer clear keyed fragments or produce an inferred terminal answer.
- Targeted performance review found oversized strings were UTF-8 encoded before
  the 256 KiB rejection. The mapper now rejects by UTF-16 length before encoding,
  then still enforces the byte limit; a spy regression proves oversized keyed
  and unkeyed payloads are rejected without calling `TextEncoder.encode()`.
- Targeted data-integrity review found the DSAR child-row loop could pass when
  attempts or checkpoints were absent. The test now requires exactly one row
  for each seeded requester-owned run before checking all exported ownership.
  Targeted security review found no actionable issue.
- The first follow-up typecheck found the new spy lacked an explicit Vitest `vi`
  import. That was corrected. Typecheck and focused mapper/dispatch suites pass
  (40 tests); the development-only DSAR integration test passes 3/3 with the
  stronger row-presence assertions.
- The fixes were committed and pushed as `474375e31601a8df3a652c4abbab4a99316d3f51`.
  Targeted performance and data-integrity reviews at that exact SHA found no
  actionable findings; the quality reviewer found only this stale status text.
  Fresh-head CI, Semgrep, QA, preflight, full fix-round verification/trailer,
  qualification, legal, and shipping gates remain pending.

### Migration-ledger correction — 2026-10-22

- Tenant integration CI found that migration 145's committed bytes differed
  from the already-applied dev-ledger body. Restored the exact ledger blob
  `18282434482be03df053d014aa94ad0f153a631b`; its fail-closed owner-choice
  check remains injected by `run-migrations.sh` from the separate SQL guard
  inside the same locked transaction.
- Updated the isolated PostgreSQL integration test to exercise that guard
  rather than requiring mutable logic inside the applied migration. Focused
  migration tests pass 18/18. This code-only correction performs no shared
  database write; fresh-head CI and remaining review/QA/ship gates are pending.

### Continuation after migration correction — 2026-10-22

- The Config-snapshot correction delta (`a63839a4..b95c4844`) received
  independent security and engineering review with no findings. Test-design
  review found the bool/int test could refuse before its intended comparison.
  Replaced it with validly sealed, noncanonical JSON; the focused snapshot
  suite passes 52/52, and a sandbox mutation replacing canonical-byte equality
  with dict equality is now killed by that test. The test correction and this
  continuation note are not yet pushed or independently re-reviewed.
- Re-ran the migration correction suites: 18/18 passed; Ruff and
  `git diff --check` passed before the latest test-only adjustment. The temp
  browser E2E file was removed; no browser QA or screenshot is claimed because
  Chromium 145 installation remained stuck after a full download and was
  stopped after 23 minutes. Existing cached browsers are newer than the pinned
  Playwright build.
- Pushed-head CI at `b95c48444d2eb7fb29e22b3f4f547f25b8675f62` reports
  `rls-fuzz` failure from GHCR `toomanyrequests`; tracked by issue #10868.
  CodeQL also fails with one critical, one high, and two medium annotations in
  new Python files, while warning that the JavaScript/TypeScript configuration
  present on main was absent. These annotations are not resolved or waived.
- The reviewed spent Config manifest is not reusable. No fresh snapshot
  manifest was found in the inspected private temp/home locations; source
  correction review, current private inputs, actual-manifest review, exact
  command and separate evidence review remain gates. Existing acquisition
  evidence and legal/provider restrictions are unchanged.
- GDPR scope for the migration correction is unchanged: restored applied
  migration bytes plus a guard-ordering test add no data fields, PII surface,
  processing purpose or retention path. This does not replace CLO/legal review.

### Config snapshot continuation and qualification-boundary delta — 2026-10-22

- Fresh private source-bound manifest `96f8650bdde397a6a75f0fcca679a3209a0a643a510fc3ba6380d6510b2b8226`
  for attempt `codex9051-snapshot-ea3eff07-20261022-01` was reviewed read-only,
  separately approved, and executed. The fixed action returned the expected
  bounded success output. Receipt, spent marker, sanitized tool-result record,
  and field report passed local binding/privacy checks. Independent engineering
  and security reviews passed local consistency only; no provenance, authority,
  profile, runtime, or qualification claim is inferred. The private field report
  remains owner-only and expires with its manifest.
- The full offline qualification wrapper passed after the current edits; focused
  role-admission/TLS tests passed 20/20, isolated Ruff checks passed, and
  `git diff --check` passed. The new regressions prove role bind sources are
  canonicalized before forwarding and Unicode path/query text is percent-encoded
  before the fixed private TLS request. The TLS mutation oracle was updated to
  target the admitted-target assignment.
- `soleur:qa` scenario execution is skipped per its contract: the plan's
  scenarios are Given/When/Then prose without executable Browser/API/Cleanup
  steps. Its structural `nav-states` condition is also false for the diff
  (no dashboard components or `layout.tsx`); existing committed implementation
  screenshots remain the visual evidence. No authenticated live QA is claimed.
- CTO ruling for CodeQL alerts 288–292 is recorded in `decision-challenges.md`.
  The path check now reads only reviewed role-profile binds and rewrites admitted
  absolute sources to their canonical contained paths. The TLS proxy now sends
  only the encoded origin-form target returned by admission. Exact-head CodeQL
  must be rerun before deciding whether the remaining bounded header guards
  need a supported false-positive disposition.
- At `ea3eff077f87f40d2a1c2afa0555d596d35ebb55`, CodeQL still reported four
  findings (one critical, one high, two medium); RLS fuzz failed because GHCR
  throttled the pinned Supabase image pull, tracked by OPEN issue #10868. CI's
  aggregate test failure is the intentional draft-light gate (`draft: full
  battery owed at ready`), not a full test-suite verdict. The new source delta
  is not yet pushed, so these remote results do not cover it.
- Review command-path and fixture-name lookup errors, the intentionally red
  regression runs, and the Ruff PATH mismatch are recorded in
  `knowledge-base/project/learnings/build-errors/2026-10-22-qualification-review-paths-and-fixtures.md`.
- PR #9051 remains OPEN, draft, BEHIND, and auto-merge disarmed. Hosted auth
  modes remain blocked without mode-specific CLO clearance; the API-funded
  alternative remains pending. Recovery, authenticated QA, profile/runtime
  qualification, promotion, preflight, full review, and shipping stay held.

### Targeted review fixes — 2026-10-22

- Dedup ledger for the panel findings and this fix set:

  | raw finding | canonical defect key | reporting seat(s) | planned fix commit |
  |---|---|---|---|
  | Failed/cancelled terminal lifecycle append and fallback transition failures were swallowed | observability::terminal-persistence-fallback-errors | pattern | d317ad0ea6 |
  | Migration 150 rollback restored workspace-only ACK RPC scope | migration-safety::rollback-ack-owner-scope | data-integrity, data-migration | d317ad0ea6 |
  | Migration 152 rollback could recreate checkpoints after erasure and restored unsafe lock order | erasure::rollback-checkpoint-lock-and-anonymized-run | data-integrity, data-migration | d317ad0ea6 |
  | Telemetry failure could suppress terminal fallback and mask the original dispatch error | observability::telemetry-failure-interferes-with-terminal-persistence | pattern | pending commit |
  | Uncertain provider outcome may cost a repeated billable turn | user-impact::provider-turn-retry-cost | user-impact | pending commit |

- The first focused run exposed a test assertion that counted reports from prior
  tests sharing the mocked module. The assertion now clears its mock and selects
  the two named terminal operations. The fix-round pattern re-review then found
  that a throwing telemetry helper could block fallback persistence; a RED test
  reproduced this, and a guarded reporting helper now keeps telemetry failures
  from replacing dispatch errors. The first agent-definition lookup used the
  wrong directory (`agents/`); `rg --files` located the canonical definitions
  under `plugins/soleur/agents/`. Focused dispatch/rollback migration suites
  passed 31/31 before the newest regression, and typecheck passed before the
  assertion-only adjustment. Follow-up checks now pass: four focused files,
  60/60 tests, plus TypeScript. Same client turn IDs are unique in the durable
  attempt claim; duplicate claims fail before provider invocation, and the explicit
  retained-draft resend preserves its original clientTurnId. User-impact review
  found an ambiguous `turn/start` authorization error could trigger a refresh
  and second provider request before any event arrived. A RED test reproduced
  two starts; the adapter now surfaces errors from billable `start`/`continue`
  without retry, while read-only cursor replay retains bounded auth recovery.
  The plan records that future retry requires provider idempotency or native
  thread reconciliation. Two regressions cover start and continue; an existing
  dispatch assertion was updated to match the no-retry contract. A fresh
  test-design review also found the telemetry test needed to assert reporting
  was attempted and the rollback test needed to guard lock ordering; the former
  now asserts the report call, and a syntax-anchored lock-order test kills
  mutants removing either ordered lock. The migration static test applies its
  own removal mutations.
- One review-agent prompt used a guessed Codex `INSTRUCTIONS.md` location; the
  agent recovered by reading the installed canonical path at
  `plugins/soleur/local/codex/INSTRUCTIONS.md`. Future review prompts use the
  canonical file path.

### CodeQL boundary continuation — 2026-10-23

- Added `tls_proxy_from_receipts()` to construct the fixed-destination `TLSProxy` only after `namespace_recipe()` validates the owned network and Kong receipts. Its regression changes the valid observed Kong IP and asserts the proxy follows that receipt, keeps port 8000 across adversarial origin-form paths, and refuses a mismatched receipt. Existing HTTPS listener tests assert fixed-IP forwarding and refusal of unsafe response-header bytes before forwarding.
- The focused namespace/TLS suite passes 12/12. `python -m py_compile`, Ruff via `uvx`, `git diff --check`, and the complete offline `scripts/lib/codex-qualification.test.sh` wrapper pass. Exact-head CodeQL reanalysis is still required; the three alerts on 869f098 are not dismissed.
- The CTO addendum is preserved as `CodeQL alerts 288–292 in qualification boundaries-r` in `decision-challenges.md`. The remaining disposition depends on the new exact-head CodeQL result.
- CI at 869f098 reports the intentional draft aggregate (`draft: full battery owed at ready`) and a separate mainline-preexisting failure in `cloud-init-inngest-bootstrap.test.sh` Guard A (`vector.toml` differs from the pinned `vinngest-v1.1.57` carrier). The main-based failure is tracked in OPEN issue #10880. Do not attribute that failure to the Codex qualification code.
- Code commit `ec72c0fc02e68054b05d693ba5c4f5e05426e3bd` is pushed to PR #9051. Exact-head checks for the new source are pending; `origin/main` is two commits ahead. The PR remains OPEN/draft, auto-merge off; resync, full review, QA, preflight, recovery/qualification, and legal/provider gates remain pending.

### Continuation — migration exposure and request-boundary hardening, 2026-10-23

- Reproduced the scanner diagnostic loss with a RED fixture for a backslash-containing Codex migration filename; fixed `scan_down` to retain both `backslash` and `codex-forward-only`. The full migration parity suite passes 268/268.
- Hardened the local TLS proxy by allowlisting API v1 route shapes, rejecting path traversal/encoded traversal and refusing unsafe response-header values before forwarding. The focused suite passes 9/9.
- Added the migration 169/170 barrier in `run-migrations.sh` without changing either migration file. A committed revoke runs before pending migration 170; an in-transaction revoke remains defense in depth; grants return only after owner-scoped definitions. The focused runner suite passes 10/10, including preflight failure and owner-scope apply failure cases. Python migration-ledger/rehearsal tests and migration schema probe are being verified separately.
- CTO ruling, 2026-10-23: if migration 170 fails, the separately committed revoke must remain active until a successful retry. No shared database apply or qualification is authorized in this session. The tenant integration path is currently blocked by legacy-ledger parity before apply.
- The Node `DEP0205` warning was traced with `--trace-deprecation` to the installed `@tailwindcss/node` package calling deprecated `module.register()`; no repository change was made for that dependency warning. The read-only `/var/tmp` report found 21 quarantined entries and changed nothing; no drain was run.
- PR #9051 remains draft with auto-merge off. These source and artifact edits are uncommitted and require review, full applicable validation, push, exact-head CI/CodeQL, and the outstanding privacy, runtime, qualification and legal gates.

### Full review and fix preparation — 2026-10-23

- The pushed review head was `9df5c82f76534fa9e7200ebc5b18d94444cdb2e8`; PR #9051 was OPEN/draft/BLOCKED with auto-merge off. The full panel ran in bounded waves under the Codex three-child limit: 31 review seats total, including the design pass, structural enumeration in place of pattern recognition for the migration runner, conditional migration/deployment/test-design lenses, user impact, and Semgrep. Semgrep scanned 90 changed source files and 79 isolated test files; its six reports were inspected false positives (policy text, verified TLS context, and repository-owned mutation fixtures). GDPR review was heuristic/static only, not legal review.
- Dedup ledger for the actionable findings carried into this fix round:

  | raw finding | canonical defect key | reporting seat(s) | planned fix commit |
  |---|---|---|---|
  | CodeQL response splitting from dynamically forwarded upstream headers | security::upstream-header-response-splitting | security-sentinel, semgrep-sast | pending |
  | CodeQL partial SSRF at the fixed-private TLS request boundary | security::fixed-private-origin-form-request-boundary | security-sentinel, semgrep-sast | pending exact-head CodeQL |
  | Renumber protection enumerated only three migration pairs | migration-safety::renumber-guard-hardcoded-pairs | structural-enumeration | pending |
  | Malformed raw 145/165 ledger row lost forward-only protection | migration-safety::malformed-protected-ledger-row | structural-enumeration | pending |
  | Migration 165 could select arbitrary auth mode on tied latest timestamps | data-integrity::auth-mode-backfill-latest-timestamp-tie | data-migration | pending |
  | Plan/tasks implied saved-history replay and duplicated scenarios | product-contract::resend-only-history-wording | simplicity, code-quality | pending |
  | Plan impact coverage omitted direct RPC/foreign-conversation acknowledgment | user-impact::acknowledgment-rpc-owner-scope | user-impact | pending |

- Fixes now in the worktree: slug-driven old/current migration matching; raw protected-row detection and refusal before reconciliation work; read-only preflight refusal before pending migration 165 on conflicting auth modes at the latest timestamp; no upstream response-header reflection and refusal of redirects; corrected resend-only plan/task language, removed duplicated scenarios, and recorded the owner-scope RPC risk. Migration 165/145 bytes were not changed.
- Focused verification: migration runner 12/12; local TLS listener 9/9; `dev-ledger-parity.test.sh` 269/269; Shell syntax, Ruff, and `git diff --check` pass. The offline qualification wrapper ran but remains red at two source-identity assertions because its runner pins await independent fix-round review; all preceding offline fixture suites passed. No shared DB query, migration, reconciliation, provider request, or feature-flag mutation occurred.
- Exact-head CI at `9df5c82` previously failed the expected draft-light aggregate, shared dev tenant parity for legacy rows 149–152 vs renamed 169–172 (10 violations, no write), and CodeQL alerts (critical partial SSRF and medium response splitting in `local_tls.py`). Fix commit `03fbd401fb01378abcce1aa8c805a3d847267297` is pushed. Its exact-head CodeQL run is still in progress; tenant parity again failed before any preflight/apply step, preserving the no-write hold. The path-based fix review remains the next required gate.
- Remaining holds: shared-ledger parity/reconciliation, exact-head CodeQL and full CI, source-bound review-pin refresh only after independent review, authenticated QA, recovery, runtime/profile qualification, mode-specific CLO/legal review, preflight, final full review/ship gates. Keep PR draft and auto-merge disarmed.

### Continuation — transactional latest-run tie guard and acknowledgment issuance — 2026-10-23

- CTO ruled that migration 165's timestamp-tie refusal must be repeated inside
  the migration transaction after `workspace_engine_settings` is locked, with
  `agent_engine_runs` locked in SHARE mode. The shell preflight remains an early
  diagnostic; applied migration 165 bytes stay immutable. The injected guard
  now locks both tables and rejects conflicting latest auth-mode ties. A new
  test runs through the migration runner using the real migration-165 bytes and
  asserts lock ordering, SQL tie predicate, and execution before the body.
- The correct validation invocation passed: 32 files / 106 tests for the
  configured Vitest run, shell syntax, ShellCheck on the runner, and diff check.
  Earlier invalid relative paths stopped before tests; the lookup guidance is
  recorded in the workflow learning.
- CLO assessment found authenticated owner RPC calls can record acknowledgments
  without notice issuance, and the plan's member wording exceeds today's
  owner-only dispatch contract. CTO ruled to add one-use server-side notice
  issuance keyed by member, conversation, and auth-mode generation, created
  only when the server sends the notice and consumed by acknowledgment. Keep
  owner-only while dispatch remains owner-only. Issuance is service-role-only;
  authenticated users cannot create the receipt directly. The issuance proves
  server delivery, not visual reading. The legal gate stays closed.
- Implemented migration 173 with private one-use issuance storage, service-role
  issue RPC, and atomic issue-consume-ack flow; updated the WebSocket server to
  record issuance before sending the notice. The disposable PostgreSQL integration
  verifies authenticated issue is denied, service-role issue succeeds,
  acknowledgment without issuance fails, the issued acknowledgment succeeds once,
  replay fails, and owner/membership/generation fences remain intact. Focused
  acknowledgment/handler suites pass; migration integration passes 1/1;
  `dev-ledger-parity.test.sh` passes 269/269 after reviewing and pinning the new
  rollback's refusal classification. TypeScript, ShellCheck, syntax, and diff
  checks pass. The focused integration used an isolated temporary database and
  cleaned it up; no shared-data query or mutation occurred.
- Second targeted fix round addressed review findings with nonce-hash-bound
  pending/delivered issuance, one-use authenticated consumption, cleanup on
  generation and membership-epoch changes, and a corrected RLS positive control
  that issues under `service_role` before acknowledging under `authenticated`.
  The nonce is generated with 256 bits of entropy and appears only in the notice
  frame; storage and the authenticated RPC receive its SHA-256 hash. PostgreSQL
  integration confirms acknowledgment is false before delivered marking, true
  once after delivery, and stale issuance is purged on generation/membership
  change. The nonce is retained only in the bounded browser-memory held-turn
  cache so acknowledgment remains possible after component remount; it is
  discarded on auth-scope change, expiry, or reload. Focused Vitest passed 57
  tests with 50 integration skips; disposable PostgreSQL, handler/client/cache
  coverage, and `tsc --noEmit` passed. The RLS integration file
  was skipped in this local focused run, so hosted RLS CI remains required. The
  nonce proves payload possession, not visual presentation; CLO's release hold
  therefore remains.
- The second targeted fix round is implemented locally; it still needs a fresh
  exact-range review before commit/push. No shared database migrations, provider
  calls, or qualification occurred. PR remains draft with auto-merge off;
  hosted-data parity, exact-head CodeQL/full CI, CLO/legal, recovery, QA,
  qualification, preflight, remaining full-panel review, and shipping gates
  remain held.

### 2026-10-23 Codex continuation — acknowledgment overload and migration lint

- Exact pushed head before this continuation: `2400c7aecb94411cfc169a0e762e720e019bff36`.
- Security review found migration 173 left the legacy authenticated two-argument acknowledgment overload executable. Commit `ee989fbe963c781244cb07c4bde8f2d4c1d4167c` explicitly revokes and drops that overload, asserts it is absent in disposable PostgreSQL, and updates the RLS positive control to issue with four arguments, mark delivery, and acknowledge with the nonce hash. Focused migration tests passed (3 tests); RLS fuzz is gated off locally; TypeScript passed.
- Exact-head tenant integration then failed the FK-precondition lint because migration 173 referenced `conversations`, `users`, and `workspace_members` without explicit `to_regclass` guards. Commit `e52b315c26208537d4f623f03094407d3e2fe483` adds those preconditions and records the root-relative script path correction in the workflow learning. The lint passed for 11 migration files, migration integration passed, TypeScript and diff checks passed, and dev-ledger parity passed 269/269.
- CI on superseded `ee989fbe96` reported the expected FK-precondition failure and a separate critical CodeQL partial-SSRF alert at `scripts/codex-qualification/local_tls.py:196` (`connection.request(self.command, target, ...)`). The CodeQL alert is not fixed or dismissed. Fresh CI is running on `e52b315c`; PR #9051 remains OPEN/draft/BEHIND with auto-merge off.
- Keep shared-ledger parity/reconciliation, shared database access or migration, provider requests, recovery, authenticated QA, runtime/profile qualification, CLO/legal, preflight, full review, readiness, merge, and shipping held. No production or shared-data action occurred.

### Continuation — complete proxy targets and recoverable notice delivery — 2026-10-23

- Rechecked remote head `92f46566c0246c4c33476ede2ac48fec1b3eda1c`: OPEN/draft/BEHIND,
  auto-merge off, no pending checks. CodeQL failed; RLS fuzz failed because the
  private notice-issuance table was absent from the coverage registry. Tenant
  integration failed before apply at shared-dev ledger parity (10 violations).
  The CI aggregate refused the intentionally skipped draft-light test legs.
- Proxy RED cases reproduced malformed query escapes and raw DEL bytes reaching
  upstream construction. The complete origin-form target now passes a direct
  `re.fullmatch` control-flow guard before parsing. Eleven synthetic TLS tests
  pass; no upstream request is made in those tests. Exact-head CodeQL must still
  judge the pushed fix; no alert was suppressed or dismissed.
- Delivery RED cases reproduced a fast acknowledgment racing the marker and
  marker errors replacing the usable notice with a generic error. A session-
  and nonce-scoped barrier now waits for the marker; two bounded marker attempts
  tolerate ambiguous responses. The same-nonce marker is idempotent, and a
  persistent failure retains the notice for explicit acknowledgment retry.
  Wrong nonces, replacement sessions and failed socket sends remain closed.
  Acknowledgment remains one-use and does not dispatch or resend content.
- Added the private ledger's explicit RLS exclusion rationale. Disposable SQL
  integration verifies a nonempty issuance, no direct table privileges for
  anonymous/authenticated/service roles, authenticated read denial, idempotent
  marking, wrong-nonce denial, membership/generation fencing and one-use ack.
  No shared database was queried: the test created and dropped its own database
  in the local test container after a separate fresh-container image download
  timed out before creation.
- Local validation: 20 handler cases pass; the combined handler/schema/census
  run passes 28 tests in 3 files; disposable SQL integration passes; pinned app
  TypeScript passes; scoped ESLint has zero errors and the same three existing
  fallthrough warnings; FK-precondition lint, client-PII, fixture and diff checks
  pass. `core.hooksPath` is `/dev/null`, so these are direct checks, not hook
  evidence. The lint ratchet reports not adopted; no adoption was performed.
- The affected-test gate first failed before execution on sandbox `/var/tmp`
  access; its approved rerun refused (rc 4) because branch-level runner changes
  degrade selection to full while sibling suites are active. It is not green.
  The offline qualification wrapper passes preceding fixtures and stops on the
  two runner-admission identity assertions already recorded above. Independent
  review is required before changing those pins. Local Bun is 1.4.3 while this
  branch pins 1.4.2; exact-head CI uses the pinned version. All source pairing,
  qualification, legal, recovery, authenticated QA, data and final ship holds
  remain; no shared-data or production action occurred.

### Worktree and evidence recovery — 2026-10-25

- Recreated the missing worktree at `a4cd9861eefedef458727c28cef2e0f57c6db7fb`;
  approved GitHub metadata reads confirmed the same remote head, draft state
  and disabled auto-merge. The later operator instruction `approved to all`
  renews non-production investigation/preparation without per-read questions;
  explicit draft, provider/legal and destructive-production gates remain.
- Collected fresh, attributed dev schema/ledger/session metadata with verified
  target separation, provider CA and hostname checks, explicit read-only
  transactions, zero application rows and zero database mutations. The latest
  capture found an advisory holder correlated with a main tenant-integration
  run; this supplies no writer clearance. Missing historical capture origin
  remains unverified. The dated recovery record owns the private evidence
  digests and summarized comparison.
- Independent review found inherited credential-tracing and blob-hash fallback
  defects, tracked before fixes in issue 11096. Synthetic runner regressions
  ran RED before minimal GREEN changes. Database-URL linter coverage surfaced
  six additional scripts; early tracing guards and nonvacuous regressions were
  added without baseline expansion. Current full validation, final pin refresh,
  source resync, commit/push and exact-head CI remain pending at this entry.
- CTO ruled a separately reviewed filename-only reconciliation for ten proven
  byte-identical legacy bodies, after resync and strict mapping/ledger/schema
  evidence. No replay, downs, hash/timestamp rewriting or false application of
  notice issuance is allowed. The live legacy acknowledgment overload requires
  coordinated containment before qualification. All live reconciliation,
  runtime/profile, authenticated QA, legal, full review/preflight and shipping
  gates remain open. See `recovery-evidence-2026-10-25.md` and the dated CTO
  ruling in `decision-challenges.md`.

### Recovery continuation — 2026-10-26

- Exact pushed head: `912d84902027b7f37cfdb575f44ed97f77b8323b`; PR #9051 remains
  draft with auto-merge off. The repeated worktree disappearance is tracked in
  #11162; current branch work is protected by a Git worktree lock at
  `.worktrees/pr9051-recovery-20261026`.
- Renumbered 21 SQL migrations and six numbered tests from provisional 163–173
  to 165–175, preserving SQL bytes. Updated runner/reconciler and active
  references. The exact old→new filename mapping, manifest and source digests
  are local in `.soleur/renumber-20261026/`; changes remain uncommitted pending
  independent exact-runner review and the source-cited legal re-review.
- The current tenant-integration result at the pushed SHA is a fail-closed
  ten-row old-filename mismatch, not a live mutation. The draft-light CI
  aggregate is red by design because the full battery is owed at ready. No
  reconciliation or current live-catalog re-read occurred.
- TOM4 now passes 28/25 source assertions and 36 mutation cases after
  classifying nonce issuance as shape (iv), RPC-only, outside WORM.
  `tsc --noEmit` passes.
  Focused migration Vitest is 47 pass / 1 DSAR-completeness fail / 10 isolated
  SQL skips. Internal CLO classification attestation is saved, but processing
  clearance is withheld; the final focused CLO recheck found no remaining
  DPA/TOM4 mismatch but did not clear processing. Rights/retention is tracked
  by #11170. CPO approved the single-user incident threshold and P1 planning
  priority; the user-impact reviewer concurred after role-by-role review. The
  advisory GDPR gate recorded an Article 5(e) retention finding and no Article
  9 match. The plan is saved at
  `knowledge-base/project/plans/2026-10-26-fix-codex-notice-rights-and-retention-plan.md`;
  it now includes the Property List, Cut List, six-ask mapping and split
  assessment. CLO purpose/basis, Article 15/20, post-consumption, and maximum-
  retention decisions remain pending. The plan makes no independent CTO ruling.
- Next: finish plan review after reviewable changes are committed and pushed;
  preserve/push implementation only after the required source/legal gates;
  finish DSAR and bounded-retention implementation, obtain current shared
  capture and writer coordination under the established approval boundary,
  complete the filename-map validator and isolated transaction rehearsal, then
  repeat qualification, recovery and QA, exact-head review/preflight, legal/data
  clearance and readiness/ship gates. Provider-hosted auth modes remain blocked;
  customer content remains blocked. Do not ready or merge the PR.

### Recovery continuation — 2026-10-27

- Operator approved the single Pencil `fileToken` scanner false-positive
  exception at historical commit `7e473494e634`; the scanner must continue to
  report FINDINGS and its rules/waivers stay unchanged. Operator also approved
  the CLO legal-risk policy for implementation and isolated testing only:
  30-minute nonce, deletion within five further minutes in the primary table,
  request-receipt-time non-secret Article 15 projection, eligible Article 20
  activity, no permanent notice history, and contract basis only for verified
  contracting subjects. This did not authorize capture, reconciliation,
  provider/customer processing, readiness, merge or shipping.
- The plan now records CTO resend semantics: stable logical turn ID, definite
  pre-admission retry only after explicit member action, ambiguous outcomes
  remain unresolved until authenticated scope-bound status reconciliation,
  and no replacement ID or automatic retry. Spec-flow confirmed the P2 fixed
  at `b3e5ba4c2f`; code simplicity found no unnecessary mechanism. Pencil UX
  design remains pending because this Codex session has no Pencil MCP tools;
  no new `.pen` wireframe or independent UX review is claimed.
- Push `b3e5ba4c2f` exposed a tenant-integration static failure in migration
  API-role lint for frozen migrations 165 and 175. It stopped before the DB
  suite; no shared DB operation occurred. CTO ruled to preserve both migration
  files byte-for-byte and use exact path+SHA-256-bound contracts that name only
  the affected relations and intended privilege scope. The 175 issuance table
  stays INTERNAL with zero API privileges. The two 165 DSAR-read relations
  require only service-role metadata columns via a later forward correction;
  checkpoint payloads and attempt keys remain private. RLS-fuzz remains the
  effective-privilege authority and its run was cancelled under the hold.
- Added a narrow historical declaration path to the migration API-grant
  linter; exact frozen files still scan all three relations, and unrelated
  relations, changed digests, blanket grants and sequence checks remain
  enforced. Focused linter suite passes 33 assertions; direct migration scan
  reports 2 files / 3 relations / no violations. PR remains draft with
  auto-merge off at `c1a6c6a5fbe3a97043c55f97c69833ab8464d242` before this
  guard fix is pushed. A later exact-head review and CI cycle are required.
- Tenant integration and RLS fuzz runs for the pushed heads were cancelled and
  verified; the `c1a6` Sentry apply job was skipped on the pull-request event.
  The earlier Tenant integration run failed in the static migration grant
  lint, not the database suite. No current shared catalog capture,
  reconciliation, writer clearance, provider request or processing clearance
  exists. Full qualification, QA, code review, preflight and readiness/ship
  remain held. Keep the PR draft and do not merge.
- At pushed head `b2ba81f6d63536dc92679ec2f34c7f3a8748b9a5`, the focused
  design-validity pass found no simplification finding. Architecture review
  identified a P1: RLS-fuzz `table-grants.ts` does not yet classify the two
  migration 165 tables or migration 175 issuance table. The reviewer also
  identified that ADR-303 still states the strict in-file-only static rule.
  Amended ADR-303 to describe the exact path+digest static declaration while
  retaining RLS registry parity as authoritative, and updated the notice plan
  to require the three classifications and the column-scoped 165 grants in the
  stacked forward correction before qualification. This resolves the ADR
  consistency gap; the registry/grant correction and live parity remain open.
  The P1 is deliberately not treated as passed or verified by the cancelled
  RLS run.

### Recovery continuation — 2026-10-27, pushed preview and CI holds

- Pushed exact-column clarification in `98e255c7e8d00fa51f6dd7d7abd01bcce960a92b`.
  The PR remains open/draft, auto-merge off, mergeable but blocked. `git diff
  --check` passes and the worktree was clean. Pre-push scan again reported only
  the previously approved historical Pencil UUID false positive; scanner
  configuration and rules remain unchanged.
- A default-mode catalog preview bound to `98e255c7e8d00fa51f6dd7d7abd01bcce960a92b`
  returned `preview-no-external-actions`, application_rows=0, mutations=0,
  writer_clearance=false, 60-second work bound and 4 MiB output bound. It
  confirmed the collector, resolver and lockfile hashes, the pinned postgres
  3.4.9 archive integrity and CA hash. The first invocation used a wrong full
  SHA and was refused at source binding; the second used a relative output
  path and was refused because the collector requires an absolute path. The
  corrected invocation succeeded and wrote no files. Earlier shell startup
  failed when mise attempted to install `gh` read-only; subsequent commands
  used login-disabled shell startup. One transient GitHub API network failure
  was retried successfully.
- Tenant integration run `40486485340` and RLS authz fuzz run `40486485344`
  for this head were cancelled and verified completed/cancelled. The first
  cancellation verification raced with GitHub's transition and showed queued
  or in-progress; subsequent status checks confirmed both cancelled. No
  reconciliation, catalog execution, provider request or customer processing
  occurred. Fresh shared capture still requires a separate exact-action
  approval; writer coordination/clearance, filename-map validation, isolated
  rehearsal, RLS registry correction, qualification, QA, exact-head review,
  preflight and readiness remain incomplete.
- Recorded a second branch-head preview at `514741497ff87f6750de21e349722195ebfd69b6`;
  it again returned `preview-no-external-actions` with the same pinned inputs
  and bounds. The initial attempt used a mistyped full SHA, failed at source
  binding and performed no external action; the corrected SHA succeeded.
- Fetched `origin/main` and verified it is `2e9874cdf65e9ca5fd086f3728fd0c2105d0cae5`,
  already an ancestor of this branch (0 behind, 431 ahead); no reconciliation
  merge/rebase was needed. A no-action preview at `ee8fde2c2e1cc5dcfb6c23a796e230cd7be44846`
  again passed with the same fixed source/CA/driver bindings. The operator
  approved exactly one bounded read-only capture at that SHA. It exited
  `catalog_capture:credential_read` before capture: Doppler `whoami` returned
  nonzero, the `dev_scheduled` config metadata was unavailable, and no
  DOPPLER_TOKEN was present in this process. No secret values were printed;
  no catalog output directory was created and no database metadata was read.
  The approval is consumed and does not authorize another invocation.
- Exact-head plan recheck found the named table/column sets and migration 175
  INTERNAL classification are explicit. A low-severity gap asked the plan to
  define privilege parity surfaces and role set; the local plan now specifies
  the existing RLS-fuzz `API_ROLES`/`TABLE_VERBS`, effective table and column
  privilege checks including `PUBLIC`/inherited grants, current-catalog scope,
  and separate RPC execution coverage. Pushed this clarification at
  `56c62dd6783f6878baf65a6b88229249feba2aaf`; the focused exact-head recheck
  found no remaining plan registry/grant criterion gap. The review was
  plan-only and did not verify live privileges.
- The ordinary commit hook misidentified this feature worktree as main/master
  twice while recording the preview; `git -C <verified worktree> commit`
  succeeded and kept the commit on the feature branch. No wrong-branch commit
  occurred.

### Recovery continuation — 2026-10-27, approved metadata capture

- Fresh no-action preview and independent CTO source/binding review passed at
  `4225c68a3eb1e9bdb917f899ae85618848b2c691`. Doppler authentication succeeded
  outside the sandbox, including the collector-equivalent restricted
  environment; `dev_scheduled` metadata resolves to `dev`. The operator then
  approved exactly one capture; it succeeded and consumed that approval.
- Private capture at `2026-10-27T10:27:19.021Z` has SHA-256
  `6b3f42ccba6a1f48d0f1a4aa1a0188fa8f5d52e3f24223f24c4e7866a49bd158`,
  199 ledger rows and 66 relations, zero application rows/mutations, and
  `writer_clearance:false`. Receipt hash and private permissions were checked.
  See `recovery-capture-2026-10-27.md` for bindings, map and evidence limits.
- Independent offline comparison validates all ten 143–152 to 165–174 mappings
  against original committed bytes, current blobs and captured ledger hashes.
  All 119 same-name non-null hashes match; 68 null hashes remain unverifiable.
  Migration 175 remains unapplied. Historical `051` down-ledger and separately
  owned `164` records remain untouched and outside the map.
- Collector source tests pass 26/26 under available Node 26 after subprocess
  escalation. Independent fake-Git/psql tests pass 8/8 and six pin-independent
  rehearsal tests pass 6/6. No actual reconciliation rehearsal or runtime
  qualification has passed. Complete-runner review, contract/auth renewal,
  full-schema equivalence and owned execution prerequisites remain open.
- Ruled by CTO agent, 2026-10-27: writer clearance requires a separately
  authorized enforced window covering the three shared-dev mutators, drained
  runs and direct credential holders; existing fail-open mutex acquisition and
  a snapshot without a holder are insufficient. No workflows were disabled or
  cancelled; no shared writer was cleared and no ledger change was executed.
- A local Slice A grant/registry precursor is being prepared on
  `fix-codex-notice-rights-slice-a` at
  `/data/git-repositories/jikig-ai/soleur/.worktrees/fix-codex-notice-rights-slice-a`.
  CTO ruled this retains two PR slices, with a dedicated grant migration,
  later snapshot migration and Slice B migration. Full rights/retention AC
  remain pending; the precursor does not complete Slice A. Keep it unpushed
  while its shared-dev CI would exceed the current authority.
- PR #9051 remains draft with auto-merge off. Final processing/data-lifecycle
  clearance, provider requests, shared reconciliation, qualification, QA,
  exact-head review, preflight and readiness remain withheld or incomplete.

### Recovery continuation — 2026-10-27, local grant precursor verified

- Companion commit `4f0c8407aba51fdd9c846c252e8d1edceb1cb3d1` on
  `fix-codex-notice-rights-slice-a` implements the dedicated 179 column-grant
  correction, verifier, registry and non-vacuity fix. Eight focused tests,
  scoped ESLint, Node 26 TypeScript and twenty actual disposable PostgreSQL
  17.6 checks pass. The synthesized database was dropped. Frozen migrations
  165/175 are unchanged. See the companion's
  `slice-a-grants-2026-10-27.md` report and reusable
  `apps/web-platform/scripts/test-codex-dsar-column-grants.py` harness.
- Both branches remain unpushed: the recovery evidence was checkpointed
  locally, and CTO's ruling retains the companion's local-only scope because
  its shared-dev integration would exceed current authority. GitHub still
  reports PR #9051 open/draft with auto-merge off and remote head
  `4225c68a3eb1e9bdb917f899ae85618848b2c691`.
- No new capture is authorized: the successful invocation consumed its exact
  approval. Writer exclusion/control-plane authorization, live-schema
  comparison, full recovery rehearsal, full RLS-stack parity, qualification,
  formal exact-head review, QA, preflight, rights/retention completion and
  final CLO processing/data-lifecycle clearance remain open. Readiness is
  not established; retain the draft hold.

### Recovery continuation — 2026-10-27, writer-window preparation

- Read both October 27 checkpoint records and verified the supplied recovery
  and companion heads. Read-only GitHub inspection confirms PR #9051 remains
  open/draft, auto-merge off, at remote `4225c68a3e`.
- Prepared `writer-window-preparation-2026-10-27.md`: exact workflow-ID pause
  and conditional restoration commands, bounded natural drain, partial-failure
  handling and direct-holder evidence requirements. Commands are proposals;
  no pause, cancellation, restoration, capture retry or shared write ran.
- Activation remains unavailable. The CI mutex is fail-open; workflow pause
  does not fence direct holders. Complete holder/fence evidence and a rehearsed
  independent restoration controller are prerequisites to an exact approval
  request. No writer clearance, push, readiness or processing authority changed.
- Ruled by CTO agent, 2026-10-27: the concrete local proposal and this append
  are accepted as preparation only; no blocking text finding, dissent none.
  This does not complete formal exact-head PR review. Offline command identity,
  order and shell-syntax checks pass; no operational transition was exercised.

### Recovery continuation — 2026-10-27, holder-evidence preparation

- Added `holder-evidence-preparation-2026-10-27.md` as an offline proposal
  covering GitHub workflow/App paths, database effective privileges and active
  sessions, Supabase/Doppler metadata, persistent consumers, limitations of
  credential-holder inference, and private minimized retention. No collection
  command or live provider query ran; the October 27 capture approval remains
  consumed.
- Session-start cleanup ran after approved escalation, but the sandboxed
  attempt first failed on read-only lock paths. The cleanup then reported
  contended locks and multiple GitHub metadata-query failures while preserving
  affected branches/worktrees. No target feature worktree was reaped. A
  separate post-cleanup PR probe hit mise's read-only install error; retrying
  with login initialization disabled succeeded and confirmed PR #9051 remains
  draft with auto-merge off. The gate ran `git worktree list`; its required
  `.mcp.json` refresh was handled by the canonical gate.
- The canonical Markdown invoker excluded the new project-spec document, so
  its exit is not a lint result. A direct whitespace and relative-link scan
  passed for all 147 lines; `git diff --check` passed for tracked edits. The
  new document still needs independent Markdown/content review. The scoped
  CTO agent could not return a review after hitting the agent usage limit.
- PR #9051 remains open/draft with auto-merge off at remote head
  `4225c68a3eb1e9bdb917f899ae85618848b2c691`; both feature branches remain
  unpushed. The companion's remote-tracking ref is absent and its local head
  remains `4f0c8407aba51fdd9c846c252e8d1edceb1cb3d1`. Collection approval,
  writer clearance, restoration rehearsal, exact-head review, QA, preflight
  and final CLO clearance remain incomplete.

### Recovery continuation — 2026-10-27, independent proposal review

- Independent read-only review found the holder proposal is not ready for an
  exact collection approval: no executable bound collector or synthetic
  failure tests exist, and coverage, minimization, deletion and visibility
  requirements needed strengthening. The proposal now records those findings,
  requires filtering before persistence and sets an absolute capture-based
  deletion deadline. Its local discoverability command now matches the
  untracked artifact. These edits do not constitute legal clearance.
- No live collection, provider query, writer fencing, push or shared operation
  was performed in this continuation. The consumed capture approval remains
  consumed; the collector, GDPR gate and CLO review remain prerequisites.

### Recovery continuation — offline projection prototype

- Added an offline-only GitHub run-page projection and synthetic tests in
  `apps/web-platform/scripts/holder-evidence-core*.mjs`. No provider calls,
  credentials, receipt files, collection or shared state changes are involved.
  A complete supplied-page walk does not establish a stable census or writer
  clearance. The full collector, durable cleanup, independent review and
  GDPR/CLO review remain open.
- Corrected the preparation record's claim that the prior catalog collector was
  untracked: `capture-codex-dev-catalog.mjs` exists in the branch. Its consumed
  approval does not authorize any new collection.

### Recovery continuation — bounded offline reader

- Extended the synthetic-only prototype with an injected paginated reader,
  a deadline and a source-state summary. It makes no provider calls, reads no
  credentials and writes no receipts. Missing source states are `unsupported`;
  overall holder coverage remains `unknown` and writer clearance remains false.
  A real adapter must enforce transport byte limits and cancellation itself;
  an uncooperative reader may continue after the local deadline.
- Eleven local Node tests pass. Three targeted mutations of the missing-page,
  redaction and unknown-coverage guards were detected. These tests do not
  validate real provider pagination, source bindings, database coverage or
  independent deletion. No collection approval is requested or implied.

### Recovery continuation — GitHub response prototype

- Added a dormant GitHub workflow-run response parser and injected transport
  reader with stream-size, endpoint, redirect and link checks, plus a bounded
  page walk that refuses changing totals and duplicate IDs. Only run ID and
  status are projected; actor, ref, event and conclusion coverage is not yet
  implemented. No real provider request, authentication or receipt occurred.
- Eighteen synthetic tests pass. Page traversal and matching counts are interval
  observations, not a stable inventory or writer exclusion. Source manifest,
  actual authenticated transport, other sources, durable cleanup, privacy/CLO
  and independent reviews remain open. The collector is not approval-ready.
- Targeted stream-cap, next-link and changing-total mutants were detected after
  repairing a vacuous changing-total fixture. See the synthetic stream
  cancellation addendum in the engine-brief tooling learning.

### Recovery continuation — workflow admission prototype

- Added a bounded, injected GET reader and projection for workflow metadata,
  tied to the three known numeric IDs and exact paths. Unexpected identity,
  path or state refuses the result; no live transport or credential was used.
  Twenty-one synthetic tests pass; isolated identity, path and state mutations
  were detected after improving a vacuous identity fixture.
- This is not a finished holder collector: current run projection still omits
  actor, ref, event and conclusion; provider/database source coverage, source
  binding, independent cleanup, GDPR/CLO and independent review remain open.
  A complete response or page walk grants no writer clearance.
- Added a synthetic per-workflow interval observation with admission checks
  before and after the page walk and independent drift/failure states. A test
  exposed a late request after timeout from an uncooperative transport; phase
  abort checks corrected it. Twenty-four synthetic tests now pass. This does
  not guarantee cancellation of an already-started uncooperative transport.

### Recovery continuation — minimized run details

- The offline GitHub prototype now projects numeric actor/triggering-actor IDs,
  allowlisted event and conclusion classes, and a SHA-256 digest of a bounded
  branch name. Unknown and absent fields stay unknown. A digest is potentially
  identifying and cannot recover the requested ref; detail coverage remains
  `partial` regardless of projection status. The representation requires
  independent privacy/CLO review before any live use.
- Twenty-six synthetic tests pass; targeted raw-ref, raw-event and false
  detail-coverage mutations were detected. No provider request, credential,
  receipt, shared operation or push occurred. Other sources, source/command
  binding, durable cleanup and the remaining review and qualification chain
  are still open.

### Recovery continuation — synthetic PostgreSQL catalog arms

- Added separate read-only query prototypes for role attributes, membership
  and SET ROLE, effective table/column write privileges, and function EXECUTE
  privilege. These are potential privileges, not proof of a usable route or a
  fence. They omit session visibility, direct ACL/ownership detail, triggers,
  policy evaluation, non-public schemas and other required catalog arms.
- A synthetic local PostgreSQL 17 test exercised inherited and PUBLIC grants,
  column-only INSERT/UPDATE, non-inheriting SET ROLE, RLS state and a
  security-definer function. Its uniquely named database was dropped and its
  deletion checked. Five isolated mutations were detected with a green baseline.
  The SQL has no live runner: source binding, read-only transaction enforcement,
  timeout, per-arm status and cap handling still need implementation and review.
- No shared-development database connection or collection occurred; no push,
  writer clearance or collection approval was requested.

### Recovery continuation — session visibility prototype

- Added a session metadata query that classifies application names instead of
  returning them, omits SQL text, client addresses and backend IDs, reports
  statistics visibility and a cap sentinel, and leaves write capability and
  future reconnects unknown. It is a query prototype, with no live runner.
- A disposable local database test used a separate synthetic restricted login
  and a second backend. It found that filtering `backend_type` silently removes
  restricted rows; the filter was removed, and the test now verifies that such
  sessions remain visible with unknown state. Seven mutations, including that
  filter and raw application names, were caught. The DB test verifies removal
  of its synthetic database and login.
- A failed earlier fixture left one synthetic database while its sleeping peer
  backend was still active. After verifying owner and zero connections, that
  exact local test database was dropped. The fixture now waits for its bounded
  peer to exit before deletion. No shared-development connection occurred.

### Recovery continuation — ACL and schema prototypes

- Added direct relation/column ACL inventory, including PUBLIC and grant
  options, and effective schema and database privileges. Effective table and
  function queries now cover non-system schemas. A disposable local test
  verifies direct and inherited grants in a synthetic non-public schema.
- The local database test and twelve targeted mutations passed, including
  PUBLIC column ACL, grant option, schema access and non-public table/function
  coverage. The test verifies deletion of each synthetic database and login.
- The prototypes still lack direct database/schema ACL detail, sequence and
  materialized-view ownership/operations, trigger/policy evaluation, runner
  enforcement, source binding, complete provider coverage, independent cleanup
  and review. No live collector, shared-development operation or push occurred.

### Recovery continuation — control ACLs and object metadata

- Added direct database/schema ACL metadata, trigger identities, and RLS policy
  metadata without policy expressions or function bodies. Policy effect is
  always `unknown`. Synthetic tests cover PUBLIC policy roles, expression
  presence, trigger mapping and direct grant options.
- Added separate effective sequence privilege and materialized-view MAINTAIN
  arms with ownership and schema usage. The updated synthetic local test and
  two targeted object mutations pass; sixteen earlier targeted mutations also
  passed before the object arm was added. Each test verifies deletion of its
  disposable database and login.
- Direct sequence ACLs, actual policy behavior, dependency/reachable-route
  analysis, per-arm runner enforcement, binding, remaining provider sources,
  independent durable cleanup and reviews remain open. No shared-development
  connection, live collection, writer clearance or push occurred.

### Recovery continuation — sequence ACL and result-state prototype

- Added direct sequence ACL inventory and a synthetic grant-option assertion;
  the local test and targeted mutation pass, with disposable resources removed.
- Added synthetic-only per-arm count/status handling with a total deadline,
  missing-arm and failure states, generic caps, and session-specific summary,
  restricted-visibility and overflow checks. It outputs counts and fixed
  statuses only, keeps overall holder coverage unknown and grants no clearance.
  Thirty-three Node tests and four targeted status mutations pass.
- This is not a database runner: it has no source binding, transport, read-only
  enforcement, row-schema validation or receipt output. Actual policy behavior,
  reachable routes, remaining providers, durable cleanup and independent/privacy
  reviews remain open. No shared-development collection or push occurred.

### Recovery continuation — read-only role runner prototype

- Added an injected-adapter role-count runner that compares local runner/query
  digests, opens a repeatable-read read-only transaction, verifies transaction
  settings, validates role row shape and emits only counts. A local synthetic
  PostgreSQL test passes, including a rejected write in a read-only transaction;
  its disposable database was removed and deletion checked.
- Forty Node tests pass. Six targeted runner mutations detected removed query
  binding, read-only validation, deadline guard, row-shape validation, row cap
  and decoded-byte cap. A deadline prevents later SQL from starting but does
  not cancel an already-running adapter operation.
- This is not a collection-ready command: it handles only role counts; its
  file self-check occurs after module loading and is not independent execution
  identity proof; driver/transport buffering is not bounded before allocation;
  connection identity, read-only principal, remaining arms and providers,
  durable receipt cleanup and independent technical/GDPR/CLO review remain
  unproven. No live collection, shared-development connection or push occurred.

### Recovery continuation — cursor and cancellation probe

- The injected role-count runner now consumes one-row PostgreSQL cursor batches,
  stops on the row or decoded-byte cap, and refuses later batches after its
  deadline. Nine focused Node tests pass; row-cap, byte-cap and late-batch
  mutations were detected. The synthetic PostgreSQL integration also verified
  early cursor closure and a subsequent query in the same transaction.
- A separate dedicated synthetic local connection cancelled an active sleep;
  the server returned SQLSTATE 57014 and an independent local connection saw
  no active probe afterward. This is one successful case, not a cancellation
  guarantee: the installed driver's documentation explicitly notes races.
  The runner does not yet perform cancellation or prove exclusive ownership.
- Independent execution identity, driver/transport byte bounds before row
  decoding, read-only-principal verification, remaining arms/providers,
  durable cleanup and independent reviews remain open. No shared-development
  connection, live collection or push occurred.

### Recovery continuation — role and membership snapshot

- The synthetic role runner now projects numeric role IDs and attributes
  without role names. Catalog prototypes include matching IDs for membership,
  effective privileges, sessions and direct ACL grantees. OIDs are scoped to
  their observed database cluster and are not durable identity guarantees.
- Added an injected role/membership runner using one repeatable-read read-only
  snapshot and separate savepoints. It projects numeric IDs and fixed flags,
  reports each arm separately and leaves coverage unknown. Synthetic fake and
  local PostgreSQL tests pass, including a membership query failure isolated by
  a real savepoint. Five targeted roster mutations and four cross-catalog ID
  mutations were detected. The local synthetic database was removed and checked.
- A full Node run exposed an arm-deadline race allowing a later arm to start in
  the remaining fractional interval. A timeout now prevents any later arm from
  starting; 49 tests and ten repeated full runs pass. This does not prove that
  an already-running adapter operation stopped.
- Source self-check still runs after module loading; transport cancellation,
  independent execution identity, live principal verification, remaining
  catalog/provider arms, receipt retention, technical review and GDPR/CLO review
  remain open. No shared-development collection, writer clearance or push ran.

### Recovery continuation — independent deletion and provider preparation

- Expanded synthetic database IDs and principal classification, a dedicated
  connection lifecycle model, and GitHub collaborator projection. Monotonic
  deadline guards now reject results after synchronous event-loop stalls; they
  do not preempt stalled code or prove cancellation. Role IDs are cluster-scoped,
  not durable identities; policy effects and actual principal authority remain
  unknown. Provider design records unresolved Supabase and Doppler coverage.
- CTO ruled independent storage, cleanup and verification must be established
  before collection; local RAM alone is insufficient. The retention design
  records the candidate controls and R2 lifecycle timing limitation, without
  claiming a deployed service or real deletion proof. A read-only infrastructure
  investigation found the existing locked CLA bucket, workspace GC and DSAR
  expiry sweep do not provide this deletion service; an object-only candidate
  would need renewed review of the current directory/file storage contract.
- A focused independent review found operation binding, authenticated job
  readback, correlated dependencies and deadline-boundary gaps in the synthetic
  retention model. Tests and model checks now bind claimed operation identities,
  freshness and distinct dependency labels, and reject verification exactly at
  the deadline. Labels and asserted authentication are not proof of independent
  infrastructure. A synthetic Ed25519 attestation check was added, and follow-up
  independent review identified missing owner binding and stale signatures;
  regression tests and fixes cover both. The model does not consume verified
  attestations, and signatures alone do not establish the underlying claims.
- Eleven offline Node test files pass. An initial broad glob also directly ran
  the local database helper without its harness and failed its required database
  name assertion before connecting; the corrected offline selection excludes it.
  The local integration was previously exercised through its Python harness.
- No full bound collector, independent deletion service, reviewed Terraform or
  executable live command exists yet. Collection approval is not ready to ask;
  exact-head review, GDPR/CLO, fencing, writer-window approval, reconciliation,
  qualification, QA, preflight and final clearance remain pending. The PR is to
  remain draft, auto-merge off, and push held. No live collection or shared
  operation occurred in this continuation.

### Recovery continuation — synthetic attestation expiry boundary

- A focused regression exposed that the offline signature checker accepted an
  attestation at its exact expiry instant. The checker now rejects that instant;
  a synthetic test also verifies acceptance one millisecond before expiry.
  This is only a signature check: it does not establish real infrastructure,
  deletion, collection admission, or writer clearance.
- The holder collector, independently operated retention service and their
  reviews remain incomplete. No live collection, shared operation, push or
  approval request occurred. PR 9051 was observed open and draft with auto-merge
  off and remote head `4225c68a3eb1e9bdb917f899ae85618848b2c691`.

### Recovery continuation — pagination review and Supabase projection

- An independent focused security review reproduced a collaborator-page
  completeness defect: a `last` link to a later page without a `next` link
  was ignored. The collaborator and workflow-run parsers now reject
  contradictory pagination relations. Tests reproduced both failures before
  the fixes and pass afterward; removing the collaborator last-page guard
  caused its regression test to fail in an isolated synthetic mutation.
- Added an offline Supabase organization-member projection with bounded
  synthesized inputs and output allowlisting. It always reports partial
  coverage. The documented example does not specify an identity format or
  pagination; the current UUID-only restriction and role mapping are
  conservative prototype assumptions and require review against the actual
  source contract before use. No transport or receipt writer is present.
- These checks do not establish real collector or retention readiness. No
  provider collection, shared operation, push or approval request occurred.

### Recovery continuation — follow-up pagination and preliminary CLO assessment

- A second independent security review identified inconsistent last-page bounds
  across collaborator pages and repeated traversals. The synthetic collector now
  retains and compares observed bounds; the reproducer failed before the fix
  and the eight focused tests pass afterward. No completeness claim extends
  to unobserved provider changes or credential holders.
- A preliminary independent CLO assessment keeps collection blocked. It calls
  for source-specific purpose, controller capacity, affected persons and lawful
  basis; notice and rights handling; register/disclosure assessment; actual
  destination, recipients, transfer and copy controls; and demonstrated
  deletion and separately justified retention of minimized records. Numeric
  identifiers and ref digests may remain personal data. This is not final CLO
  clearance, and no live collection or shared operation occurred.

### Recovery continuation — 2026-10-28 technical ruling

- The independent reviewer found a further collaborator pagination mismatch:
  equal row sets could hide different page counts. The prototype now rejects
  an empty subsequent page and compares page membership across traversals.
  The regression failed before the fix, the nine focused tests pass, and a
  synthetic mutant removing those checks was detected. Follow-up review found
  no further concrete pagination defect in the examined logic; this remains an
  interval observation, not collection or writer clearance.
- The CTO selected a candidate independent retention architecture and identified
  the single-vault host-loss and copy-verification gaps. The ruling and provider
  references are recorded in `holder-retention-controller-design.md`. It does
  not establish account availability, cost approval, legal clearance or a
  functioning service. No provisioning or live collection occurred.
- Twelve offline Node test files passed before the last pagination refinement;
  its focused test file passed afterward. A follow-up CLO agent hit its usage
  limit; the earlier preliminary CLO review remains valid only for its stated
  scope, and the follow-up and final clearance remain open.

### Recovery continuation — CLO follow-up and offline suite

- The retried independent CLO follow-up completed. PA-8 is a candidate for
  amendment but does not currently establish coverage for this holder roster
  or vault. Source-specific legal gaps and proposed assessment work are recorded
  in `holder-evidence-preparation-2026-10-27.md`. This preliminary assessment
  is not final legal or GDPR clearance.
- After the pagination refinement, all twelve explicitly selected offline Node
  test files passed. The bound collector and real independent retention service
  are still unimplemented, so a collection command remains unready for review
  or approval. No live collection, provisioning, writer operation or push ran.

### Recovery continuation — synthetic arming order

- A new regression demonstrated that the synthetic retention model accepted an
  armed ledger timestamp earlier than a worker job readback or verifier
  readiness. The model now requires both job readbacks and verifier readback
  and readiness to precede or coincide with arming. Separate cases cover each
  input and refusal before capture; the regression failed before the fix and
  the model and attestation test files pass afterward.
- This is an offline model correction, not a durable ledger, independent
  service, attestation integration, or proof of deletion. The collector,
  infrastructure, reviews and separate collection and writer-window approvals
  remain outstanding. No provider collection, provisioning, shared operation
  or push was performed.

### Recovery continuation — independent model review

- Independent offline reviews found that the principal model could report
  complete coverage without a bound role-by-target census, and that the
  retention model could attribute cleanup to a scheduled worker before its
  scheduled time. Regressions failed before the changes; coverage now remains
  unknown until a census can be checked, and modeled scheduled execution must
  follow the attributed worker's scheduled time. The principal, retention and
  attestation test files pass. These models do not grant live clearance.
- The collector review also identified that hashing a module pathname after
  import cannot prove the bytes already executing. A live collector must bind
  its complete executable dependency closure in a fresh isolated execution;
  this concern has not yet been remediated or independently reproduced.
  Infrastructure investigation found existing Hetzner patterns, but the
  proposed independent multi-cloud workers and verifier need new provider,
  account, identity and network contracts. No deployment was performed.
- Independent follow-up verified the two model fixes and mutation-tested the
  retention ordering guards. A scheduled time and asserted worker ID still do
  not prove scheduler execution; the real service needs a bound execution
  receipt and durable ordering. All twelve selected offline Node test files
  passed. The principal model was subsequently adjusted to retain valid
  positive signals from partial or malformed arms while retaining unknown
  coverage; its focused regression passed.
- The operator expressed approval for live collection and the writer window.
  Their exact commands and independent reviews are still unavailable. The
  explicit per-command authorization and technical/legal prerequisites remain
  unsatisfied; this general approval is not a reviewed command set.
- Added a disposable SQLite transition experiment and ten synthetic tests for
  compare-and-swap, stale generation, process interruption and chronology. A
  subprocess crash rolls back its direct uncommitted SQLite update; this does
  not test a crash inside the transition or recovery after host loss.
  An independent review caught backward timestamps and incorrect pre-capture
  arming; both were fixed and the focused test passes. It relies on caller
  claims and has no scheduler, authentication, vault, deletion or automatic
  deadline enforcement; its explicit due-sweep must be called externally. An
  independent review exposed and prompted a fix for stale capture after an
  expired armed record. The experiment has no trusted global clock or
  admission-time proof and is not a service or a basis for collection.

### Recovery continuation — synthetic source handoff

- Independent source-binding investigation proposed bundling the complete
  executable closure and SQL, then separately verifying and passing the same
  in-memory bytes to a fresh process. Added a synthetic-only experiment that
  exercises that byte handoff, final-component symlink rejection, digest and
  size refusal, filtered environment, and child failure. Six tests pass; an
  independent review mutation confirmed that replacing child input with empty
  bytes is detected. The experiment executes caller-supplied code and is not
  a sandbox, reviewed launcher, complete bundle, or live collection command.
- The runtime, launcher, parent directories, executable dependency closure,
  independently approved digest, credentials, provider boundaries and retention
  service remain unbound. A timeout does not establish descendant termination.
  The existing database prototypes' post-import pathname hashes remain
  insufficient for execution identity; the experiment does not change them.
  No live collection, shared operation, provisioning or push was performed.
- Re-ran the dormant role/roster runner against its isolated, uniquely named
  local synthetic PostgreSQL database; its harness passed and verified the
  database was removed. This does not test the live collector or clearance.
- A CTO review selected Firestore `eur3` as a candidate independent control
  ledger, with signed operation capsules for a proposed ledger-outage cleanup
  path. Independent security review identified unresolved replay, authority,
  revocation, rollback and clock risks; cleanup stays refused when authority
  cannot be established. A synthetic signature-only capsule prototype and tests
  were added; its signatures never grant cleanup or collection authority.
  No cloud account, ledger or scheduler has been provisioned or tested.
- A focused independent capsule review found unsigned extra fields and an
  in-memory getter capable of changing a claim between validation and signature
  verification. Tests reproduced both; the synthetic checker now rejects
  unknown keys and snapshots data descriptors before validating and verifying.
  The actual cleanup capsule's broader authority and replay contract is still
  unimplemented.
- Independent follow-up mutation tests detected removal of the capsule's
  schema and snapshot guards. Thirteen selected offline Node test files, six
  source-handoff tests and ten synthetic-ledger tests passed. These are not
  provider, infrastructure, host-loss, deletion, privacy or final PR gates.

### Recovery continuation — query bundle and ledger design

- Split the role and roster query execution from their offline file loaders.
  The execution cores copy and digest-check supplied SQL before opening a
  transaction, reject invalid UTF-8, BOM, NUL and shared-memory inputs, and
  preserve the read-only transaction and unknown holder clearance. Removed
  post-import self-path hashes from the loaders; they never established
  executing-code identity. An independent review mutation detected removal of
  the SQL digest check.
- The independent review found unbounded local reads after `stat`; the shared
  fixture loader now uses bounded positional reads with an extra-byte growth
  sentinel and nonblocking, no-follow open. Synthetic growth, truncation,
  nonregular and invalid-size tests pass; an isolated mutation detected removal
  of the growth sentinel. One synthetic PostgreSQL integration initially failed
  without a diagnostic; five sequential retries passed. The harness now reports
  a fixed, sanitized fixture-line marker rather than arbitrary child errors, but
  the original failure's cause remains unconfirmed. A later instrumented failure
  identified an immediate post-cancel server-activity assertion; the fixture now
  waits for a bounded server-side stop observation. Five sequential runs passed
  afterward. The earlier uninstrumented failure is not attributed to it.
- A new offline query bundle embeds the two SQL snapshots and the roster core.
  It returns a digest for the actual compiled bytes, rejects unexpected build
  inputs and external imports, and has no provider transport, credentials or
  receipt writer. The bundle passed against the disposable PostgreSQL fixture.
  A reviewer demonstrated that esbuild metadata alone misses computed imports;
  the builder now parses bounded JS snapshots for direct dynamic loading and
  compiles those same snapshots. An independent isolated mutation and a
  persistent end-to-end regression both confirmed refusal of the demonstrated
  computed import. This syntactic check is not proof against all computed
  execution. The final executable, launcher, runtime, dependency
  closure, target identifiers and independent retention controls still require
  full review and binding; this bundle is not a live collector or authorization.
- An independent Firestore design review specified persistent per-transition
  receipts for ambiguous commit outcomes, exact update-time comparison, and no
  side effects in retryable transactions. Firestore's historical version window
  and asynchronous TTL are recorded for CLO review. The real ledger adapter,
  infrastructure, trusted clock, vault and independent cleanup service remain
  unimplemented; no live provider collection or shared operation was performed.
- A new independent preliminary CLO assessment found that the existing Google
  posture entry does not establish Firestore's terms for this flow. The Article
  30 scope, lawful basis, provider/transfer contracts, notice and rights across
  historical versions and copies, DPIA screening, and deletion proof remain
  open. The assessment is recorded in the holder preparation and is not final
  clearance. Fifteen selected offline Node test files and the disposable
  PostgreSQL bundled-query test pass.

### Recovery continuation — isolated PostgreSQL substrate

- Independent review found that the previous fixed-loopback fixture could have
  connected to an existing local cluster. Both PostgreSQL harnesses now create
  a uniquely labeled container with a random synthetic credential, no network
  and no published port. The Python catalog test uses Docker exec against its
  verified ID; the Node test uses a Docker-exec socket into that same container.
  Both inspect ownership, requested and actual tmpfs mounts and isolation before
  use, and cleanup is scoped to the random label and verified ID. A lost startup
  is reported as unknown with a nonsecret ownership locator, not as cleanup.
- Independent review and mocked tests covered no host-port fallback, the actual
  postgres.js custom-socket startup, refusal, mount checks and owned cleanup.
  After a separately approved test-image pull, the bundled runner and catalog
  suites each passed in their own network-isolated container; a healthy Docker
  listing showed no remaining containers with the fixture label. A targeted
  table-insert mutation also failed as expected after its isolated baseline
  passed. Sixteen selected offline Node test files passed. This tests a local
  synthetic substrate only, not live fencing, provider identity or
  retention. Host Node and the Docker daemon remain trusted test components.

### Recovery continuation — restricted Firestore persistence boundary

- Added an unwired Firestore REST persistence boundary with fixed endpoint
  construction, conditional create/update requests, bounded response contract,
  closed metadata schema and retained transition receipts. Offline mocks cover
  concurrent attempts, lost responses, delayed commits, malformed responses,
  conflicting IDs and time boundaries. It has no credentials or live transport;
  its results explicitly deny capture authority and deletion verification.
- Independent review found that an arming commit can return unknown after its
  post-commit time check while another caller sees the persisted record. Until
  durable readiness and trusted monotonic-time evidence are implemented, the
  boundary refuses every transition except unarmed-to-armed and labels any
  observed arming receipt `persisted_unverified`. An isolated mutation detected
  removal of the transition guard. Source checks and advisory GDPR screening
  do not replace the outstanding technical, CLO and compliance reviews.
- Added an unwired HTTPS transport with a streaming response cap, fixed Google
  host and project/database, and a snapshotted expected operation and immutable
  base. It rejects non-ledger writes and does not follow redirects. The ledger
  likewise pins its expected base; offline mocked integration and security
  regressions pass. These caller-supplied bindings are not proof of approval.
  An abort does not prove an in-flight commit stopped. Firestore account/IAM,
  credential wiring, authoritative clock, durable readiness, vault, workers,
  rollback recovery and deletion verification remain unimplemented. No
  provider request, live collection, writer window or push was performed.
- A follow-up independent review hit its model usage limit and produced no
  result; a retry was requested. This does not discharge the review gate.
- A further review demonstrated that a holder of the raw Firestore write
  credential could construct a structurally valid forged commit or roll back
  state: schema validation and unkeyed hashes are not authorization. The
  prototype transport now refuses every POST before token acquisition. A
  synthetic regression exercises a valid-looking forgery. A CTO ruling requires
  a separate authenticated ledger authority to hold the sole write credential,
  plus independent vault fencing and current authority checks. These controls
  are not implemented. An independent reviewer confirmed refusal before token
  acquisition and network access, and an isolated mutation removing the POST
  guard failed the regression. A credentialed GET can still read a real record;
  caller-injected transport and direct credential use remain trust boundaries.
  Nineteen selected offline Node test files passed. A broad glob also invoked
  the PostgreSQL helper without its Python fixture and failed its initial
  synthetic-database assertion before connecting; the helper must run through
  that fixture. No live provider request or collection was performed.
- The CTO supplied a candidate Cloud Run authority contract with per-role
  identities, typed commands, independent vault epoch and revocation checks,
  conservative time bounds and real-substrate acceptance tests. Cloudflare
  federation, identity propagation, the independent epoch and time substrates,
  provider configuration and legal terms remain unverified. The design records
  these as implementation gates. Five mocked fixture, ten synthetic ledger
  and six synthetic source-binding Python tests passed; none is infrastructure
  or retention proof. The PR remains open and draft, auto-merge disabled, with
  remote head 4225c68a3eb1e9bdb917f899ae85618848b2c691.

### Recovery continuation — 2026-10-29 offline boundaries

- Nineteen previously selected offline Node test files passed. New synthetic
  authority, manifest and POSIX vault experiments remain non-authorizing.
  Independent review found and prompted fixes to shared-memory and byte-bound
  checks; follow-up adversarial checks and the focused tests passed. This does
  not bind an executing launcher or runtime.
- Independent review reproduced a lock-replacement race in the fixture vault
  when its directory can be modified by another actor. The fixture documents
  that trust boundary and does not establish a real vault or deletion fence.
- The v1 ledger and proposed authority use different receipt hashes, and v1
  has no exact prepare receipt. The integration assessment and CTO's bounded
  v2 reservation ruling are recorded in `holder-authority-ledger-integration.md`.
  A new in-memory v2 fixture is under review; it does not establish durable
  persistence, trusted time, identity, incident delivery or deletion. The v1
  transport still refuses POST before acquiring credentials.
- Independent public-source research did not establish an ambient Cloudflare
  scheduled-worker issuer for the proposed Google identity path. A preliminary
  CLO assessment also leaves the v2 control records, incident channel and copies
  without final processing, retention or transfer clearance. No provider
  account was queried or changed.
- The v2 fixture review found its synthetic verification could be recorded at
  or after the deadline, or even before capture start, under a misleading
  terminal state. A correction and follow-up review are in progress. No live
  collection, fencing, writer window, shared operation, push or ship gate ran.
- The implementing agent hit its usage limit during timing-test follow-up; its
  final status is not a test verdict. Its on-disk edits are being checked and
  independently mutation-tested before relying on them.

### Recovery continuation — offline review follow-up

- The v2 fixture now reports only `verification_asserted_unverified`, marks
  asserted deadline-or-later results late, and rejects asserted crossing or
  backward clock intervals. Independent synthetic mutations detected removal
  of timing, late and replay guards. Asserted clocks and fixture receipts do
  not prove trusted time, authority or deletion.
- Independent review found and prompted fixes for shared-memory/size spoofing,
  mutable asynchronous chunks and options, unbounded empty chunks, endpoint
  coercion and raw cleanup errors in the offline adapters. A Firestore abort
  regression now checks the token supplier is not called after immediate abort;
  an already-running supplier is not proven stopped. Independent targeted
  mutations checked the latest endpoint, parser and pre-supplier guards; the
  Firestore POST guard remains in place.
- Twenty-five selected offline Node test files passed sequentially after edits
  were frozen. The query bundle also passed its isolated synthetic PostgreSQL
  fixture, and a same-host SIGKILL fixture test passed three cases. The latter
  does not establish fsync durability, host-loss recovery or deletion scope.
  The combined run that overlapped an agent's deliberately failing test was
  not a stable-tree verdict; its cause was identified before the frozen rerun.
- The real bound collector, separate authority, independent vault and workers,
  fencing, restoration and privacy clearance remain incomplete. No live
  collection, provider write, shared writer window, push or shipping occurred.

### Recovery continuation — 2026-10-30 identity and clock preparation

- The conditional-store fake validates its full asserted v2 history and refuses
  malformed IDs, chronology, sticky-late values and reserved-slot exhaustion;
  independent review found and prompted a pre-parse type and byte-cap fix. It
  remains a fake without provider durability, trusted identity, clock or epoch.
- The local IPC fixture's strengthened lock test observes the child waiting on
  the actual lock device and inode in Linux `/proc/locks`, and confirms no
  fixture appears while the lock is held. Independent mutation checks caught
  lock and identity changes. It does not establish hostile same-UID safety,
  actual deletion, independent scheduling or host-loss durability.
- The CTO selected gated candidate identity and epoch/time substrates; the
  retention design records their correlated dependencies and unresolved
  proof. Independent public-source research found the Cloudflare certificate
  requires an uploaded private key and that revocation behavior is unproven.
  The bounded STS request builder hard-refuses transport; its certificate and
  request checks are not proof of trust or account configuration.
- The signed-time evidence verifier samples elapsed time after verification;
  it cannot fence a later operation or prove the source's accuracy. Independent
  review and targeted mutations checked fixed error handling and STS pre-parse
  byte caps. Twenty-nine selected offline Node test files passed sequentially.
  Provider credentials, infrastructure, legal clearance and live actions remain
  unverified and unperformed. PR 9051 was observed open and draft with
  auto-merge off, remote head 4225c68a3eb1e9bdb917f899ae85618848b2c691.

### Recovery continuation — Google identity preparation

- Public source inspection established that Wrangler and the examined
  Cloudflare Terraform provider expose the same account mTLS certificate API.
  Provider private-key state, plans, failure copies, access and retention still
  require review and a dedicated apply serializer. No Terraform root was
  drafted or applied. Google documents that service-account ID tokens cannot
  be revoked; the authority and vault need their own current revocation fence.
- `jose` 6.2.3 is declared directly in the app; npm and Bun lockfiles were
  regenerated. An unwired Google ID-token verifier, bounded JWKS reader and
  explicit fixed-host HTTPS transport passed synthetic RSA and mocked transport
  tests. Injected keys/transport and the host clock do not establish Google key
  provenance, trusted time, replay protection or authorization. Thirty-four
  selected offline Node test files passed before the subsequent HTTP-boundary
  work. No real provider request was made.
- The unwired HTTP intent-preparation boundary was corrected after independent
  review to separate administrator, collector, worker and verifier actions and
  to reject ambiguous framing and post-parse deadline overruns. Follow-up review
  found a hung request stream was not destroyed; a fix is in progress. This is
  not a live authority, wire-framing proof, durable replay store or writer
  clearance. All real collection and shipping prerequisites remain open.

### Recovery continuation — authority and receipt-store boundaries

- The HTTP preparation handler now destroys refused or timed-out requests;
  independent synthetic review detected removal of that guard. Destruction
  cannot prove an already-running dependency stopped or that a response was
  delivered. An injected-transport Firestore v2 adapter now binds canonical
  history and exact conditional preconditions; its whole-operation deadline
  blocks a new POST after a slow read. An already-submitted POST may still
  complete after an unknown result. Mock tests and independent mutations pass;
  provider identity, strong reads, durability and rollback remain unproven.
- The new unwired POSIX receipt-store candidate accepts bounded supplied bytes
  behind injected authority, clock and epoch checks that refuse by default.
  It does not delete. Independent review reproduced an orphan receipt when a
  write crossed the deadline: refusal does not remove already-written bytes.
  Follow-up tests cover that residue, hardlinks, tampering and local process
  contention. Do not put live evidence in it before independent cleanup,
  ownership, revocation, host-loss and copy controls are demonstrated.
- Firestore's actual transport continues to refuse POST, and no provider was
  contacted, shared writer fenced, live evidence collected or code pushed.

### Recovery continuation — creation reservation

- An independent deletion-contract review added parent-directory sync, mapped
  and forked-handle inventory, and strict verification-time bounds. The CTO
  selected a fixed, empty exclusive entry and an externally bound inode as a
  gated creation candidate. Local `O_TMPFILE` observations are documented as
  an alternative, not proof of target-platform behavior.
- The unwired receipt store now syncs a pending reservation before invoking
  its injected authority, creates and binds an empty inode before receipt bytes,
  and rechecks the reservation-bound epoch and held/named entries. Independent
  review reproduced and prompted fixes for lost reservation acknowledgment,
  stale-epoch reopening and marker replacement; the 27 synthetic tests pass,
  and targeted mutations detected removal of the revised guards.
- Callback echoes do not prove independent authority or durable binding. The
  marker and state can roll back together, same-UID path races remain, and
  deadline-crossing writes can leave bytes. Deletion remains hard-refused;
  no live receipt, provider request, writer window, push or ship gate ran.

### Recovery continuation — reservation integration decision

- The reservation integration gap now specifies a separately bounded
  conditional reserve/bind record, exact canonical receipt comparisons and a
  cross-runtime encoding with decimal filesystem identifiers. It requires an
  admission and drain barrier because a separate epoch read cannot fence an
  already admitted mutation. This is a local decision, not an independently
  reviewed implementation or proof of provider behavior. A prior independent
  CTO review attempt stopped at its usage limit without returning a ruling.
- The receipt-store synthetic suite passed all 27 tests. The authority client,
  durable reservation integration, deletion, drain protocol and real substrate
  remain incomplete; the Firestore live POST hard-disable remains in place.
  PR 9051 was observed open and draft, auto-merge off, with remote head
  4225c68a3eb1e9bdb917f899ae85618848b2c691. No live collection, writer
  action, infrastructure change, push or ship gate was performed.

### Recovery continuation — reservation encoding prototype

- Added unwired Python and JavaScript reservation shape validators with exact
  canonical JSON ordering, uint64 decimal strings, bounded windows and a bind
  digest tied to the complete reserve. Cross-language synthetic vectors passed,
  including changed binding fields and integer overflow; the existing 27
  receipt-store tests also passed. The Node/Python vector runner required an
  approved unsandboxed invocation after sandboxed spawning failed.
- This is a proposed encoding, not an authenticated protocol, durable record,
  independent review, fencing mechanism or integration into the receipt store.
  Keep the live POST disable and collection hold. Independent review and the
  remaining authority, retention, legal and shipping gates remain open.

### Recovery continuation — reservation encoding review

- Independent review found that Python accepted an explicit null second
  argument for a reserve where JavaScript refused it. A failing cross-language
  test reproduced the mismatch; Python now distinguishes omission from null.
  Frozen canonical byte and SHA-256 vectors also pin both request purposes.
  The cross-language suite and 27 receipt-store tests pass after the fix.
- Independent integration assessment recommends an unwired bounded reservation
  record before transport integration. Reserve and bind currently share a
  command ID, so replay checks must distinguish purpose and reject changed
  requests within each purpose. The receipt-store encoding and callbacks are
  not yet compatible with or authenticated by the authority. Inode replay,
  durable admission and drain, provider behavior and privacy clearance remain
  unresolved. No collection, provider write or writer window was performed.
- An unwired in-memory reservation-record experiment now retains canonical
  requests and digests and models conditional creation, binding and delayed
  commits. Independent review found input exceptions, missing stored digests
  and an inadequate delayed-write race model; fixes and synthetic tests are
  present. Follow-up independent review verified the fixes and the added
  competing delayed-bind and uncontested-bind scenarios. This fake proves no provider or
  authorization property. A combined Node test invocation produced no output
  and was interrupted; both suites passed when run separately. No live POST
  guard was changed.

### Recovery continuation — offline reservation builder

- Added an unwired Python builder for the versioned reservation encoding.
  Frozen byte and digest vectors cover reserve and bind with uint64 values;
  malformed and oversized input is rejected before serialization. Four
  synthetic tests and the existing reservation-record fixture test passed.
  Independent review found the initial missing pre-serialization validation;
  a failing regression reproduced it and the builder was corrected. This is
  encoding only, not an authenticated client or an integrated vault.
- A preliminary independent technical assessment identifies the sole vault
  executor as the necessary admission/drain serialization point; restart,
  old instances, blocked writes and uncertain sync remain unresolved. The
  preliminary CLO assessment keeps collection blocked pending actual data
  flows, contracts, transfers, retention, notice and rights evidence. Neither
  assessment is final clearance. Firestore POST remains hard-disabled; no live
  collection, provider write, writer window, push or ship gate was performed.

### Recovery continuation — synthetic drain experiment

- Recorded a preliminary vault-executor barrier candidate in the reservation
  integration gap. Actual sole-executor enforcement, durable acknowledgment,
  external epoch reconciliation, bounded latency and restoration remain open.
- Added an unwired in-memory drain fixture and adversarial tests covering
  admission closure, pending work, handles, uncertain outcomes, restart and
  conflicting barriers. An independent reviewer reproduced a changing getter
  that could falsely complete modeled work; a failing test and descriptor
  snapshot correction followed, and the reviewer confirmed that narrow fix.
  Focused tests pass. Isolated mutations detected removal of admission closure,
  seal, outstanding-work and restart checks, plus combined loss of ambiguity
  preservation and reintroduction of getter reads. A mutation of the redundant
  uncertainty check alone survived because the separate per-mutation unknown
  state still blocks acknowledgment; similarly an accessor-presence check alone
  survived the independent value-type check. Neither surviving single mutation
  establishes a real-world property.
- The fixture's ordered calls, seal and results are assertions. It has no real
  mutex, durable store, exclusive executor, authenticated peer, clock, deletion
  or recovery authority. No live capture, Firestore write, writer window, push
  or ship gate was performed.
- Independent design review then found that the first fixture permitted a seal
  while a mutation was active, inconsistent with the proposed single exclusive
  mutation gate. The fixture now permits one active mutation and refuses a
  seal until its work and handles finish; the candidate explicitly assumes a
  queued barrier and admission closure while waiting. That queue, its crash
  behavior and its ordering are unimplemented assumptions. Mutation results
  above predate this revision and must not be treated as coverage of it.
- A further independent review reproduced a reentrant Proxy during result
  inspection that could obtain a modeled acknowledgment before the outer
  completion returned. A failing regression and non-reentrant transition guard
  corrected it; follow-up review confirmed the narrow fix. The revised tests
  pass, and isolated mutations detected loss of admission closure, modeled
  exclusivity, seal, busy-seal refusal, restart closure, ambiguity preservation,
  accessor handling and the inspection guard. These results concern only the
  ordered synthetic model and establish no actual vault fence.

### Recovery continuation — reservation persistence adapter

- Added an injected-transport reservation CAS adapter with a pinned operation,
  generation and document path, exact reserve/bind bytes and digests, absent
  creation and update-time binding preconditions, full bounded record checks,
  and readback. It returns only unverified states and is not wired to the vault
  or live Firestore transport. Google's documented conditional-write semantics
  are recorded in [Precondition](https://docs.cloud.google.com/firestore/docs/reference/rest/v1/Precondition).
  Mock results do not verify an account or provider behavior.
- Independent review found an unresolved-write race, reversed document-time
  acceptance and duplicate JSON keys. Regressions and fixes now cover them;
  re-review found no further concrete issue in this narrow injected boundary.
  A local latch blocks conflicting attempts only in one running adapter; it
  does not survive restart or coordinate multiple instances. A timeout cannot
  interrupt synchronous injected code. A timestamp-ordering mutation first
  survived because the test checked only the final result, not whether a POST
  was attempted; the test now explicitly asserts no POST and kills the mutant.
  Removing only the first unresolved check also survived because the later
  unresolved read-only branch still blocks the write; removing both was caught.
- Hetzner documents three physical block copies per volume. The material
  inspected does not establish an individual-file replica-erasure deadline;
  unlink and local readback are not proof of the required 24-hour all-copy
  deletion. The retention design records this as an unresolved substrate and
  legal question. No live collection, provider write or writer window ran.
- A CTO candidate and independent security review describe a durable guard
  that races an atomic reservation effect against a state-changing fence at
  the same guard revision. The integration gap records the required stable
  guard identity, exact history, direct-writer exclusion and rollback controls.
  Ambiguous initial guard creation and restart recovery remain open; the
  current process-local latch is not an implementation of this candidate.
- Added an unwired guard commit-body builder and an injected-transport
  orchestrator. The builder encodes the ready, pending, committed and terminal
  fence transitions and atomic two-document reservation effect. Independent
  review found a caller could pair fabricated payload bytes with a real
  revision; the builder is explicitly non-authorizing, and the orchestrator
  now obtains the name, payload and revision from its own read instead.
  Independent review found no further concrete issue within this mocked scope.
  Tests cover competing bootstraps, delayed claim/effect versus recovery in
  both orders, lost fence response, timeout and late completion, substituted
  pending state, bind predecessor changes, and unchanged fence revisions.
  Targeted mutations detected omitted bootstrap, effect and reservation
  preconditions and several orchestration checks. One mutation removing only
  the wrapper's ready-content check survived because the builder independently
  rejects non-ready content. The timeout and injected provider remain untrusted;
  authentication, sole-writer IAM, actual persistence, rollback and vault
  fencing are not implemented by these components.
- The authority tests were extended with explicit no-POST assertions, real
  pending-Promise timeout and late-release cases, two recoverers, a delayed
  bootstrap, a fence losing to an effect, and an unchanged fence revision.
  The first unchanged-revision mutation survived; a new regression now detects
  it. These are synthetic transport tests, not a verified service or proof
  that provider credentials and configured permissions enforce this protocol.
- Added non-listening reservation identity preparation with scoped vault
  subject, operation, generation, manifest, controller, epoch, vault inode and
  time-window checks. It validates the canonical request and derives separate
  caller/audience digests; Python and JavaScript tests pin the same vectors.
  It never invokes a guard or provider and returns only unverified, explicitly
  non-authorizing results. Independent review found that the original result
  omitted the request digest and attempt ID; regressions and a correction now
  retain both. The bearer signature is not over either value, the result is
  forgeable, and neither supplied JWKS nor host clock is trusted. The eventual
  authority must authenticate and replay-check the exact request itself.
  Targeted mutations detected caller/audience digest, scope and output-attempt
  checks. Removing the duplicate subject comparison alone survived because
  the verifier independently pins that subject; it was not counted as a
  detected mutation.
- Added read-only, exact-committed-record reconciliation to the guarded
  injected authority. Independent review found it needed a consistency filter
  for guard and reservation revisions. The code conservatively requires equal
  timestamps, with tests for older and newer mismatches and an actual timed-out
  response after a synthetic commit. Google documentation inspected does not
  prove timestamp equality identifies a shared commit, nor that every real
  atomic commit exposes equal document timestamps. Separate reads, injected
  provider, direct writers and restore remain untrusted; results stay
  unverified. A legitimate later bind currently makes reserve reconciliation
  unknown, and no production or vault authority follows.
- Extended the actual offline PostgreSQL bundle with the function-privilege
  SQL and an isolated per-arm projection. It selects only OIDs and flags,
  never names, and explicitly reports filtered-query scope and unknown
  function coverage. Independent review found and corrected a false-completeness
  risk and null/throwing option failure; role/membership cross-reference is
  now labeled as referring only to returned rows. The bundled runner passed
  in a uniquely owned, network-isolated synthetic PostgreSQL container with
  allowed/denied function execution, a forced per-arm SQL failure, and a
  controlled SQL privilege mutation. This is local synthetic behavior, not
  evidence of provider coverage, valid retention or writer clearance.

### Recovery continuation — additional catalog arms

- The extended bundle now embeds name-free schema, table/column, session and
  relation-ACL queries in the same bounded read-only transaction as the roster
  and function arms. Each reports filtered scope and unknown coverage; other
  arms are explicitly unsupported. Column privileges use attribute numbers,
  and the principal interpreter recognizes these without suppressing valid
  positive signals when sibling fields are malformed. Independent review
  found and prompted fixes for sparse and changing-length array inputs.
- Session observation is limited to visible rows in the current database;
  capped/restricted/unclassified cases are partial, and freshness, future
  reconnects, write capability and holder coverage stay unknown. Independent
  review prompted explicit cap reasons and consistent failure fields. The
  relation-ACL projection includes PUBLIC and column grants, drops names and
  rejects privilege types invalid for column scope. Independent review found
  and prompted the latter validation.
- Focused bundle/principal tests and the isolated synthetic PostgreSQL runner
  pass, including direct/inherited grants, denied privileges, SQL fault and
  mutation probes. The prior shared SQL is preserved for its existing
  consumers; projected queries are separately bound. No live data, provider
  write, collection, writer window, push or shipping action was performed.
- All thirteen currently enumerated database arms now have filtered bundled
  query walks, including policies, triggers, sequences, materialized views and
  sequence ACLs. Each preserves unknown coverage; a `MAINTAIN` capability is
  explicitly unknown even when an empty walk succeeds. Independent focused
  review and the synthetic isolated PostgreSQL fixture cover relevant grants,
  RLS metadata, arm errors, limits and redaction. This is not a complete
  provider-holder inventory or a writer fence.
- The GDPR advisory review found no literal mandatory v1 trigger in the scoped
  changes, but identified role and membership names entering the bundle's
  process. New separately pinned projected queries omit these names; an
  independent recheck confirmed this narrow bundled-path change. The offline
  legacy fixture loader still uses name-bearing queries and must be excluded
  from any eventual live path. OIDs and session metadata remain potentially
  personal; processing, retention, transfer and final CLO clearance are open.
- Review also confirmed a runner timeout does not cancel the real underlying
  transaction. The runner reports `backend_stop: unknown`. The installed
  postgres.js `cancel()` does not return its canceller's promise; the local
  fixture no longer presents `await cancel()` as a completion wait. A separate
  dedicated-client quarantine and independently observed backend-stop path
  still needs implementation and real-substrate verification.
- A separately reviewed disposable PostgreSQL probe now runs the actual bundled
  collector against an injected sleeping arm. It observes the exact synthetic
  backend and query still active after timeout, then closes its dedicated client,
  awaits transaction settlement and observes backend absence. A second probe
  lets a timed-out arm finish without closing, confirms its result arrives only
  after the timeout, and confirms no subsequent arm starts. A cancellation
  control verifies that a canceled query does not count as result delivery.
  The observer uses exact UTC microsecond text because the pinned driver
  serializes timestamp parameters through millisecond-precision JavaScript
  dates. These are local observations only: the collector does not implement
  this lifecycle, and provider identity, observer privileges, pooler/reconnect,
  startup timeout and bounded cleanup remain unverified. No stop or clearance
  claim follows. The fixture force-drops only its uniquely created database on
  teardown so a failed interruption probe cannot hide the original failure.

### Isolated recovery continuation — 2026-11-06

- Preserved all 144 original uncommitted entries byte-for-byte in local
  snapshot `201d3bb00ec2603fcaaa0719acad210032f06584`. The original worktree
  remains at `60465968d0dfe271fcfbf4c3a0c0a8e80e74ebbb` with its 144 entries.
  The attempted default rebase was aborted in the isolated worktree after it
  began replaying 311 non-merge commits while dropping prior merge resolutions.
  Main was instead merged locally through `4e0f90b56cd4731609186e72974c7767691bd7eb`;
  the resulting merge is not yet qualified, pushed, or approved for shipping.
- Independent review confirmed that inspection timeout can settle while the
  database transaction continues. Backend stop, owner identity, independent
  authority, vault and writer fencing are not established by a public Promise
  settling or an injected observer reporting success. The synthetic dedicated
  lifecycle and catalog unit tests passed; they do not prove live stop.
- Ruled by CTO agent, 2026-11-06: a future owned collector must expose separate
  inspection and actual transaction-settlement channels, durably quarantine
  an expired generation, and prevent late vault writes independently of the
  worker. Settlement, cancellation, closing a client or a single absence query
  cannot clear the fence. A single-use owned worker must be unable to reconnect
  before an independent, visible, identity-bound observer verifies backend
  disappearance. Unknown startup, teardown, observer or authority state keeps
  quarantine. The separate authority and vault must fence in-flight mutations;
  this ruling does not establish that any of those mechanisms is implemented.
  Dissent: loss of identity or observation can leave quarantine indefinite.
- Independent integration review found a held Codex draft can lose its recovery
  cache after socket handoff followed by a credential error. A focused
  regression in `test/ws-client-resume-history.test.tsx` fails on the current
  implementation; do not retry, dispatch or clear the held draft based on an
  unverified outcome. Completion needs correlated admission/settlement,
  attachment preservation, and a rechecked no-duplicate recovery path.
- Ruled by CTO agent, 2026-11-06: implement the plan's authenticated
  three-outcome claim/status protocol, with a fail-closed pending/unresolved
  cache state before socket send. A socket write, generic credential error,
  missing row, timeout or failed status is not evidence of non-dispatch.
  Preserve the stable turn and payload through remount without making it
  retryable; clear only on correlated authoritative acceptance, and permit
  explicit same-ID retry only after positive non-dispatch plus atomic fencing.
  The current acceptance callback is in-process and the wire has no correlated
  status result; simply retaining the existing cache would be unsafe because
  restore currently makes cached entries eligible for renewed acknowledgment.
  Dissent: unresolved state may require the user to copy the bounded draft
  until status reconciliation exists; safety takes precedence over retry.
- Preliminary CLO review remains BLOCKED. Both the branch and main contain
  different migrations with prefixes `174` and `175`; earlier claims that
  those numbers were distinct were incorrect. Earlier main also contains
  duplicate `141` and `162` prefixes. A number collision alone does not prove
  the actual ledger rejects a migration: inspect ledger identity and deployed
  hashes and prove schema equivalence. Do not edit frozen migration bytes or
  infer shared-ledger state from filenames. The legal disclosure's parenthesized
  2026-09-27 date is not a verified merge date; final CLO review must correct
  the conditional wording across mirrors before publication. Preliminary CLO
  review proposed deployment-conditioned wording; it has been applied to both
  disclosure surfaces, but neither those underlying claims nor the other legal
  records have final verification.
- Source inspection of `apps/web-platform/scripts/run-migrations.sh` shows
  `public._schema_migrations` is keyed by full filename, forward files apply in
  filename order, same-prefix collisions warn, and a legacy renamed row can
  trigger explicit reconciliation. This is a source property, not an observed
  shared ledger or proof of equivalent applied schemas. Existing main already
  contains multiple same-prefix filenames; the frozen `174` and `175` branch
  migrations still need the exact ledger/hash and ordering investigation.
- Ruled by CTO agent, 2026-11-06: the interim WebSocket Codex path and resend
  controls must stay hard-held until the durable correlated claim/status/fence
  protocol is independently verified; a tab-local marker cannot cover other
  tabs, reload or stale acknowledgment. The local candidate holds dispatch
  before notice, claim and provider work, refuses direct acknowledgments, and
  labels correlated blocked turns unresolved. It gives deferred collision
  replies the pending conversation ID. Independent source review confirms the
  narrow guard paths but not a database-wide fence; direct service-role holders
  remain unbounded. Newly blocked drafts are not retained across remount and
  are explicitly shown a copy-before-leaving warning. The full client suite
  remains red: 24 of 41 tests in one run expected the now-held notice/resend
  behavior. Do not mark this candidate qualified, push or ship it.
- An offline transaction tracker now keeps separate inspection and underlying
  native-Promise settlement observations for the bundled collector. It returns
  only bounded state, unknown backend stop and false writer clearance. Tests
  include public timeout before settlement, late starts, redaction/reentrancy,
  untrusted thenables and a dedicated synthetic lifecycle. A disposable local
  PostgreSQL fixture additionally observed the exact synthetic backend active
  after public timeout and absent after client close and tracked settlement.
  The tracker closes its start gate only when it observes an asynchronous
  inspection finish; it is not an independent fence. No authority, quarantine,
  vault isolation, live endpoint ownership, retention or writer exclusion has
  been established by these tests.
- The GDPR advisory path scanner examined three current implementation paths
  and matched none under its filename regex. The paths still handle potentially
  personal message and identity metadata; this scan is not a GDPR review or
  clearance. Final GDPR and CLO review remain open.
- A later local merge incorporated main through
  `bd89194eed94ec797f776d0cc9786feed1669035`; this does not qualify the
  integrated head. At that head the focused offline tracker/transport tests,
  synthetic guard tests and selected UI tests passed. Those checks do not
  supersede the red client suite or the missing authority and fencing work.
- Main advanced again during this continuation. A local merge incorporated
  `1ee0d6af49ad7039e9af9fb7569f07f53b49064e` without textual conflicts; its
  deployment-infrastructure changes have not been qualified on this recovery
  head. Refresh and reconcile main again at any later final review.

### Isolated recovery continuation — 2026-11-07

- A further local merge incorporated main through
  `93c5bd6ffc3417025026473686365ba04d099aa9` without textual conflicts. This
  is not a qualification of the merged head or permission to collect.
- Main advanced again and was merged locally through
  `a9840740425e42a22d3217e9017f5f87e732d988`, without textual conflicts. The
  changed CI and infrastructure are not qualified on the resulting head.
- The role-only embedded collector formerly evaluated a timeout getter before
  its failure handler, allowing a thrown diagnostic to escape. It now rejects
  accessor options and sanitizes descriptor errors before its own transaction
  call; 49 related offline tests passed. Independent review confirmed this
  narrow behavior and noted that proxy traps can still execute or block before
  the deadline is armed. Those traps are not sandboxed, and this change does
  not establish backend shutdown, isolation or collection authority.
- Independent CTO review found the interim held-draft path can lose text and
  attachment references on remount both before and after the hold reply. The
  shared send path lacks authenticated engine identity before socket send, so
  a pre-send cache would also retain other engines' drafts. Privacy review and
  a safe scoped design are required; no such preservation guarantee exists.
- Preliminary CLO review ruled that retaining every engine's outbound draft
  would expand beyond the accepted held-Codex cache policy; pursue a trustworthy
  engine discriminator or a Codex-only fail-closed path before considering
  broader capture. The existing cache was changed to schedule best-effort Map
  expiry and preserve an unexpired entry's original deadline on replacement.
  Focused cache/UI tests passed (16 plus four selected hook tests), typecheck
  passed, and removing the timer cleanup made the expiry regression fail.
  Independent CLO and technical review found this is not a hard 30-minute
  all-memory bound: rendered state may retain a copy, timers can be throttled,
  wall clocks can move backward, and reinsertion after expiry can start a new
  lifetime. The end-to-end expiry/user-loss tradeoff remains unresolved; no
  disclosure, legal or retention clearance follows from this improvement.
- Ruled by CTO agent, 2026-11-07: on recovery-cache expiry, retain any sole
  visible draft on the current page with an explicit copy-before-leaving
  warning, remove the cached nonce and disable acknowledgment, resend and
  replay; auth-scope invalidation must still remove the relevant display.
  A local candidate emits scoped expiry events and marks a matching visible
  message, including through credential teardown and a conversation switch;
  unavailability, all race paths and final UI review remain incomplete. A
  visible page copy beyond cache TTL differs from
  the accepted plan and needs explicit lifecycle wording and CLO review before
  qualification. A delayed nonce update now prunes overdue cache entries before
  mutation, tested against an unfired timer. A fresh advisory GDPR path scan
  examined the two changed files and matched zero; this is not privacy review.
- Further independent review reproduced a reentrant cache scope-switch leak,
  an expired-snapshot restore after invalidation, and reuse of a generated turn
  ID before React rendered. Local regression tests and guards address those
  specific cases; scope invalidation also removes tracked held-response drafts.
  These are not cross-mount or durable dispatch fences. The ID set is scoped to
  one hook and clears on scope invalidation. A separate stale socket `auth_ok`
  and stale inbound-frame race, pre-reply draft loss, expired-ID reinsertion,
  current-notice validation at acknowledgment, and attachment availability
  remain open. An attempted shared socket/auth guard was removed after review
  found it could break valid workspace-fallback sessions and newer sockets.
  The latest focused run passed 27 cache/UI tests and 12 selected hook tests
  (39 hook tests skipped), plus typecheck. Vitest emitted Node's DEP0205
  deprecation warning. Independent review found no additional concrete issue
  in this narrow candidate, but did not run tests or qualify privacy; the
  per-hook issued-ID set grows until scope invalidation or unmount and is not
  a bounded or durable fence. The interim hard hold stays active; do not claim
  these tests qualify it.
- Independent technical review and a synthetic event-emitter test reproduced
  a same-user socket-confusion path: after token validation but before tenant
  and terms bootstrap completed, a second frame from the new socket could act
  on the old registered session. A local candidate now waits for the current
  socket's bootstrap before routing commands, rejects concurrent first auth
  frames, and checks socket/session identity on native and proxied dispatch.
  It also rechecks identity after workspace/routing awaits and clears only the
  stale socket's timers. Synthetic tests cover early frames, duplicate auth,
  normal admission, close/supersession during workspace lookup, mocked proxy
  handoff, and delayed close during routing. Mutation checks caught removal of
  the proxied dispatch guard and owned-timer cleanup. This is an admission
  improvement only: durable ordering of delayed handshakes, actions already in
  flight, bounded bootstrap and real proxy transport are not fenced or
  qualified. Sixteen focused socket tests and typecheck passed; the tests
  emitted Node DEP0205 and the synthetic environment's missing Sentry pepper
  warning. Independent review found no further concrete issue in this admission
  slice, but did not run tests. No shared system or provider was contacted.
- A further provisional local bootstrap timeout closes the initiating socket
  after 15 seconds after token validation and refuses late local bootstrap
  results. This budget has not been validated against real latency or the
  terminal-error user experience; proxy-owner readiness is outside it, and
  closing a socket does not cancel underlying database work. Bootstrap now
  suppresses user-scoped revocation notices that could reach another socket,
  and a notice already awaiting its status RPC rechecks session identity.
  Unexpected bootstrap rejections are caught with a constant telemetry error
  and close only the initiating socket. Synthetic tests cover late denial,
  late tenant/terms/routing completion, early tenant/terms rejection and a
  late unexpected rejection with a successor. Independent review found this
  suitable only as WIP: close-event cleanup can be delayed, the detached
  message-error handler is outside the wrapper, and non-bootstrap in-flight
  callers, registration ordering and real proxy transport remain unfenced.
  The reviewer did not run tests. These changes confer no gate clearance.
- A disposable PostgreSQL test now combines the bundled roster collector and
  its transaction tracker with a separate-process SQLite test guard. It checks
  that the query remains active after the public deadline, commits synthetic
  quarantine, and observes a rejected late write and zero retained writes.
  A separate sequential positive control writes under an active epoch before
  quarantining and confirms a stale later write is rejected. An independent
  reviewer caught an assertion swallowed by the collector; it now records the
  attempt and checks it after settlement, and a forced guard failure made the
  fixture fail. The reviewer did not run tests. This is not a cross-process
  contention test or a production authority, vault, backend-stop or clearance
  proof; real authentication, anti-rollback and independent write fencing
  remain open. After the original Node fixture passed, the helper was changed
  to Python SQLite for compatibility with the application's declared Node
  range; the complete disposable PostgreSQL fixture passed again. Its first
  rerun failed before setup because the local PostgreSQL image was missing;
  restoring the image allowed the rerun. No live collection or Firestore
  write was performed.
- Main reconciliation on 2026-11-17 targets
  `881485bb543189d53c0217f3c8663ce449ee7fce`. The disclosure conflicts retain
  the proposed attempt disclosure and main's newer approval-queue wording in
  both mirrors; SHA pins were recomputed from the merged canonical files. The
  legal SHA check passed and the mirror ratchet passed with an explicit warning:
  80 existing drift lines remain beyond the target date, tracked by open issue
  #7465. The ratchet is not a legal review or an equivalence proof. The merged
  shell suite passed 658 assertions; its floor was raised to that
  measured count and the complete suite passed again with 658 assertions.
  Merged-head qualification, CLO review and final reconciliation remain open.
  Independent merge review found the filename-keyed runner's fresh lexical
  replay can order the branch's 165–175 migrations differently from adding
  them to an existing main database already at 186. Compare effective schemas,
  grants and ledger in disposable databases before any shared reconciliation;
  the review did not observe a shared ledger or qualify another migration path.
  A further source-only review found migration 165 revokes its private tables
  from anon/authenticated but does not explicitly revoke PUBLIC or inherited
  privileges, and main's conditional migration 174 grants on some existing
  engine tables depend on replay order. This is not a live-grant finding:
  effective table/column privileges, inherited roles and RLS must be measured
  in the disposable equivalence rehearsal and later on an authorized target.
  The normal migration runner also fetches main and invokes a PostgREST reload
  hook, so an offline rehearsal must isolate Git/network and scrub credentials
  as well as own its database clusters. A source review identified a separate
  schema-preflight failure mode; a synthetic failing psql reproduced success
  after empty and partially emitted failed ledger reads. A separate review
  reproduced another false green on an unreadable migration. The local fix
  refuses failed ledger reads and migration inspection errors, bounds each
  local psql wait, and distinguishes failed table probes from missing tables.
  Synthetic tests and independent review cover partial responses, inherited
  `bash -e`, no-match files and timeouts. This remains only a selected-table
  presence check: malformed or absent ledger files are skipped, empty ledgers
  can pass, there is no overall deadline and client termination does not prove
  backend stop. No shared database was contacted.
- Subsequent conflict-free local merges incorporated main through
  `e4c5828c5ac93e305c6e95c849dab146564f16a5` and then
  `08d040db10b13ef01f45e9330c102560774029f4`. Recheck main at final review;
  these merges do not qualify the combined head or authorize capture.
- On that merged tree, the collector's disposable PostgreSQL fixture passed,
  as did 30 focused collector lifecycle tests and 23 focused socket-admission
  tests. The test fixture's outer subprocess timeout was raised to 90 seconds
  after the expanded local run took 43 seconds including setup and teardown.
  Typecheck initially aborted at Node's default heap limit; it passed with
  `NODE_OPTIONS=--max-old-space-size=4096`. The socket tests emitted the
  previously investigated Node DEP0205 deprecation warning. None of these
  results clears the broader client-suite failures or the collection gate.
  A further 34 injected authority/reservation tests and 17 offline Firestore
  transport tests passed; the transport continues to refuse POST before
  credentials or network access. Injected tests do not prove real authority.
- A separate local SQLite experiment held an immediate transaction while a
  second process's probe observed `SQLITE_BUSY`; a later helper operation then
  produced the expected synthetic result for committed write-first,
  committed quarantine-first, and a killed uncommitted writer. Independent
  review caught the initial startup-only handshake, which did not establish
  contention; releasing the lock before the replacement probe makes the test
  fail. Removing the fixture write's epoch predicate also fails the test.
  Re-review found no further concrete issue within that narrow model, but did
  not run tests. The helper operation itself has not been observed waiting at
  its lock, and this proves neither production fencing nor restart recovery.
- Independent review of the merge found same-repository or null URL matching
  did not establish the current workspace on the held Codex dispatch path.
  A provisional helper now checks owner-scoped current workspace identity
  before and after a healthy non-null repository observation and checks the
  active session after each await. Focused synthetic tests include sibling
  workspaces, degraded and empty repositories, failed reads, changes and
  session replacement. It rejects repo-less Codex conversations. Independent
  re-review confirmed the narrow observation, not an atomic fence: a switch
  after the last read (including ABA) remains possible, and real-handler
  wiring needs a controlled test. A degraded-state mutation failed the added
  positive-URL test. The unconditional dispatch hold remains.
- An unwired Ed25519 proof primitive binds a signature to canonical reservation
  bytes, purpose, attempt, challenge, token hash and supplied public-key
  fingerprint. Three offline tests, including an independently computed fixed
  vector, passed and independent review found no blocker to a local checkpoint;
  a changed domain string was detected by that vector.
  A caller-supplied key, challenge and token hash establish no approved identity,
  freshness, durable replay protection or authority; repeated proofs can verify.
  All authorization flags stay false and Firestore POST stays hard-disabled.
- Preliminary CLO review corrected conditional disclosure wording in the
  data-protection, Privacy and GDPR Policy mirrors and their raw SHA pins,
  preserving main's migration-138 baseline and dated history. The authoring
  reviewer ran the SHA guard, 37 legal document consistency tests and the
  mirror ratchet successfully; the ratchet warns of 80 existing drift lines
  past its target date and does not prove equivalence. An independent source
  review caught a further premature erasure claim; it was made conditional in
  both disclosure mirrors and CLO re-review confirmed that narrow correction.
  Full access, rights, erasure, retention, rendering and final independent CLO
  clearance remain open.
- A separate Linux Unix-socket fixture checks `SO_PEERCRED` before reading a
  fixed, non-authorizing health request; it has no live authority or vault
  operation. Independent security review reproduced same-UID pathname
  substitution between bind and pathname inspection. The fixture never unlinks
  the socket and refuses restart on the stale entry; it is explicitly named
  as a fixture and does not establish server identity, distinct-UID access,
  directory provenance, exclusive execution or production fencing. Its
  synthetic socket tests and UID-check mutation pass within those limits.

### Earlier local experiments — 2026-11-06

- Independent local review found the injected Firestore v2 authority adapter
  accepted another command while an earlier POST remained unresolved. A
  process-local latch now refuses concurrent and changed commands and clears
  only after an exact retained receipt; a separately simulated stalled POST,
  late commit, reentrant submit and changed intent are tested. This is not a
  durable, cross-instance or authenticated fence. The adapter now also rejects
  duplicate decoded keys in provider documents using the existing bounded
  parser. The related authority, reservation and HTTP offline suites passed
  44 tests. The independent reviewer found no further concrete issue within
  the latch's narrowly stated single-instance model, but did not run tests.
- A draft Pencil wireframe now depicts expired-notice, notice-review,
  unresolved-draft and unavailable-draft states. The rendered screens were inspected after
  fixing an initial flex-layout placement error. It is a design artifact,
  not proof that these states or their retention promises are implemented;
  actual UI QA, complete copy review and the resend protocol remain open.
- Preliminary independent CLO review caught a draft statement incorrectly
  saying saved history may be sent. The wireframe now follows the existing
  disclosure's distinction: an explicit resend may send the message to OpenAI,
  later messages use the selected binding, saved history is not transferred,
  and charges may apply. It also makes cache availability conditional, includes
  an unavailable state and labels copying as text-only. CLO re-review requires
  replacing the account/mode design placeholder with verified non-secret copy
  and testing that unsupported attachments remain preserved and never dispatch.
  Actual route/mode behavior, final copy, processing basis, rights, retention,
  deletion and restore remain unverified.
- Ruled by CTO agent, 2026-11-06: the next resend increment is an offline-only
  disposable PostgreSQL claim/status prototype with `accepted` or `unknown`
  outcomes and no re-arm. Bind one immutable logical turn to trusted subject,
  workspace, conversation, run, generation and a versioned exact-payload
  commitment; differing bindings refuse, and a missing row is unknown. Test
  concurrent sessions, lost responses and restarts with synthetic inputs.
  The commitment is personal data, and a plain digest permits dictionary
  confirmation. Key custody, rotation, retention, access, erasure and restore
  remain unresolved. A future retry needs a durable admission fence in the
  same serialization point and exclusion of legacy service-role writers and
  old binaries; accepted or terminal attempts are never automatically retryable.
  An unwired synthetic prototype and isolated Docker/PostgreSQL test now
  exercise concurrently submitted same/different claims, a held uncommitted insert, rollback
  and a later connection read. Independent review correctly found that the
  original test did not prove overlapping transactions, lost responses,
  restarts or provider suppression; the held transaction and rollback cases
  were added after that review. A later simulation deliberately discards a
  locally observed insert response, closes that connection, and reads the row
  from a freshly opened connection. It does not model an actual lost database
  reply or a process restart. Follow-up review required observing the
  competitor in PostgreSQL before commit; the test now confirms a lock wait
  through a third connection in both commit and rollback cases; the latter
  allows the waiting insert to win. An insert result inside a transaction is
  not durable acceptance.
  The SQL helper was subsequently confined to
  the test file; only the test fixture validates isolation, and a database name
  is not an ownership boundary. These tests do not prove authentication,
  privacy, lost-response recovery, process restart, a retry fence or provider
  admission. The first two test invocations failed during fixture database
  control without diagnostics; after adding redacted diagnostic output, the
  missing-module RED test and subsequent synthetic runs completed. The earlier
  transient control failures remain unexplained despite three subsequent clean
  fixture runs. No production migration,
  authenticated status API or provider qualification has been established.
- No collection, writer-window, provider, GDPR/CLO, final review, QA, preflight
  or ship gate is cleared. Live Firestore writes remain hard-disabled. Separate
  authorization is still required for independently reviewed exact collection
  commands, and again for the writer window after collection.
- The schema-preflight regression test is registered in the `scripts` battery.
  Its 7 synthetic cases passed with Python `ResourceWarning`s promoted to
  errors; `bash -n scripts/test-all.sh` and `git diff --check` passed. The
  affected-path selector explicitly selected it for a change to
  `preflight-schema-vs-ledger.sh` as `edge:derived`. Shard enumeration assigned
  it to leg 3 and the already registered Codex qualification suite to leg 7;
  the duration rows are floor estimates, not measurements. Both manifests have
  760 unique identical labels, and incremental regeneration reports no missing
  or stale rows. The orphan census passed 857/857 tracked shell suites. An
  independent reviewer found no defect in this registration/manifest change.
  No full battery was run; editing `scripts/test-all.sh` still requires full
  battery QA before shipment. Original dirty worktree remains at 144 entries;
  no files there were edited.
- Refetched `origin/main` at `7e1d286ebe2ee1f8a92d621b692ed91ed7925bd1`
  after discovering it had advanced beyond the isolated branch's previous
  reconciliation point. Merged it with the `ort` strategy into this clean
  recovery worktree; the merge had no conflicts and `origin/main` is an
  ancestor of the recovery HEAD. `git diff --check` reported two pre-existing
  trailing blank lines in unrelated files added on main; the same warnings
  reproduce in the main-only range, so neither file was changed. The shared
  local Docker context has an existing Supabase database container; it was
  inspected only and not used. Any later schema comparison must use separately
  created, disposable database instances with no shared credentials.
- After that merge, the bound collector's local PostgreSQL integration passed
  (`holder-evidence-db-runner-local.test.py`, one test). Its fixture verified a
  uniquely labeled, network-disabled container with tmpfs-only storage and no
  published ports; it did not connect to the existing shared Supabase
  container. The test observed the real bundled inspection deadline returning
  while PostgreSQL still showed the owned query active, the tracked transaction
  promise pending, and no additional arm starting. Explicit cancellation in
  the disposable fixture then settled the transaction and removed its backend
  row. This validates that test scenario only; it does not prove a production
  authority, a cross-process writer fence, or live backend shutdown.
- The PR state was rechecked with `gh pr view 9051`: it remains OPEN and draft,
  `autoMergeRequest` is null, and the pushed head remains
  `4225c68a3eb1e9bdb917f899ae85618848b2c691`. This recovery branch has not been
  pushed; no collection, writer-window, or ship gate was exercised.
- Reconciled migration inventory after the main merge: `origin/main` has 195
  forward migrations through ordinal 186; this branch has 206, including the
  11 Codex notice/lifecycle migrations absent from main. Both sets share the
  same main files. Duplicate integer prefixes remain (including 174 and 175),
  but the canonical runner tracks filenames; exact replay and effective
  privilege comparison are still needed. Updated the plan's stale main ordinal
  from 178 to 186 and recorded 187/188 as the next two correction ordinals if
  main does not advance; remeasure before creating either migration.
- Two isolated full-migration replay attempts were stopped and cleaned up.
  The first used TCP before the image's healthcheck; the second waited for the
  healthcheck and applied 001–018, then failed at 019 because the pinned
  PostgreSQL-only image does not provide the pre-existing `storage.buckets`
  schema. The runner never reached the Codex notice migration. No existing
  Supabase database or external Supabase endpoint was contacted; its `origin/main`
  refresh was read-only. `supabase` CLI and
  standard Storage/Auth service images are not available in this workspace, so
  full Supabase schema equivalence and RLS parity remain unverified; no
  substitute schema fixture was counted as proof.
- Refetched `origin/main` at `5d4851f7afc40d0b2e237546ef5e75789dab249f`
  and merged it into the clean recovery branch as `c4e1a7d60b2333bfd89e07448e805bae5ba13b2e`.
  The merge was conflict-free; the changed mainline infrastructure and tests
  have not been qualified on this head. `supabase-local.sh assert` verified
  one published binding is loopback-only. `supabase-local.sh status` returned
  127 because the Supabase CLI is not on PATH; no stack start or shared
  database action followed. Focused tracker/lifecycle tests passed 23/23, and
  the isolated PostgreSQL timeout probe passed 1/1. These validate only the
  synthetic transaction-settlement lifecycle: no live collector is wired to
  the independent authority, vault fence, writer exclusion or recovery path.
  The original worktree remains unchanged at 144 entries; this recovery branch
  remains unpushed, and collection, writer-window, legal, review, QA, preflight
  and ship gates remain held.
- At pushed head `4b4b568e89`, the lifecycle now accepts only tracker-issued
  handles bound to the exact acquired connection; the foreign-connection
  regression passes. Focused tracker/lifecycle/synthetic-adapter tests pass
  33/33, `git diff --check` and three `node --check` invocations pass, and the
  local PostgreSQL timeout probe passes 1/1. Independent re-review is pending.
  The adapter's synchronous `create()` and `start()` calls still run before
  the async deadline; a blocked callback can stall the process indefinitely.
  This prototype therefore remains unbounded and cannot authorize collection.
  No live collector, independent authority, vault fence, writer exclusion or
  recovery path is established. The original worktree remains unchanged at
  144 entries; collection, writer-window, legal, QA, preflight and ship gates
  remain held.
- Independent re-review at `4b4b568e89` confirmed WeakMap provenance blocks
  unrelated promise-pair and foreign-handle substitutions, but found a P1
  escape because `adapter.start()` still received the raw connection. The
  lifecycle now gives `start()` a one-use tracking capability instead; a new
  regression confirms it exposes no raw `begin` method and the focused suite
  passes 34/34. This closes the reproduced raw-parameter path, pending
  independent re-review. The P2 synchronous-callback limitation still applies
  to create/start/cancel/verify/close, so the prototype remains unbounded and
  cannot clear collection or writer gates. No live caller was found. PR #9051
  remains OPEN draft; `cla-check` fails because two historical branch commits
  have unresolved author/committer identities (`t@t`, `s@example.invalid`).
  No CLA signature or attribution rewrite was performed. The original worktree
  still has 144 dirty entries.
- Recovery inventory confirms original HEAD `60465968d0dfe271fcfbf4c3a0c0a8e80e74ebbb`
  is an ancestor of the isolated branch. All 144 dirty paths already exist in
  the isolated branch; 12 contents differ, including package manifests that
  roll dependencies back and older lifecycle versions. None were overlaid, and
  the original remains untouched at 144 entries.
- At `692124fed3`, independent lifecycle and CTO reviews found the capability
  parameter does not prevent adapter code from using a raw connection retained
  in its own closure; a synthetic probe still reports stop while that operation
  is pending. The lifecycle also loses a tracked handle if `start()` throws
  after issuing it. Added retention/cancel/settlement handling and a regression
  for that throw path; focused tracker/lifecycle/adapter suite passes 35/35.
  Independent re-review of this fix is pending. Both reviewers confirm the
  async timer cannot bound synchronous adapter or tracker callbacks; a worker
  process plus independent backend-stop evidence is needed before collection.
- Independent CLO review of the plan is complete and remains blocked for
  processing clearance, readiness, and shipment. Subject contract/capacity,
  measured bounded cleanup/monitoring, backup/PITR/restore deletion, rights-copy
  lifecycle, final notice/client flow, and exact-head schema/legal/QA gates are
  not established. No legal wording or attestation changed. Exact collection
  command preparation remains blocked on a real bounded collector and reviewed
  authority/fencing/recovery. Writer-window commands and all authorization,
  reconciliation, schema/RLS, rehearsal, rights, retention, qualification,
  QA, preflight, and ship gates remain held. Firestore writes remain disabled.
- Independent re-review at `72720825a3` confirms the tracked-handle-on-throw
  fix and its cancellation/settlement regression. It still finds no production
  collector caller; the raw connection can escape through adapter-owned
  closure state, and synchronous create/start/tracker callbacks can exceed the
  configured deadlines. CTO ruled that the in-process adapter must be replaced
  by an isolated Linux worker under systemd/cgroup control, with an
  operation-specific read-only DB principal, durable generation/credential
  revocation, whole-cgroup kill, and a separate DB observer proving no
  sessions/transactions/locks remain. The supervisor, scoped principal,
  independent observer, authority, STS and real encrypted vault/restore path
  do not exist on this branch. The P1/P2 findings remain unresolved; no
  collector clearance or exact collection commands can be prepared.
- On 2026-11-18, fetched PR #9051 CI at remote head `3d5d91c5d3164a5c0d887a307ae9cb6fb117f25c`.
  The focused code, build, dependency, quality, encryption-posture, and most
  infrastructure checks passed. Remaining failures include historical CLA
  identities (`t@t`, `s@example.invalid`), shared-dev migration-ledger
  divergence, four missing RLS relation classifications plus direct permission
  failures on agent-engine attempt/recovery tables, and the test aggregate's
  draft-mode full-battery hold. CodeQL flagged a world-readable test fixture
  mode, fixed locally in `17679e294009bf7faa992e18859e50f112d167a6` by using
  owner-only permissions. The PR-diff gitleaks scan also flagged the historical
  Pencil document ID; its exception is now bound to introducing commit
  `c97c8e725c1622cb58c4053aea69c8ae29266d58`, and the local git-mode scan passes.
  The plan's explicit Terraform authorization paragraph is wrapped in the
  linter's documented ignore markers; the changed-file infra linter passes.
  These local fixes are not yet pushed. Recovery HEAD is
  `17679e294009bf7faa992e18859e50f112d167a6` with this state update and related
  documentation/linter changes uncommitted. The original PR worktree remains at 144
  uncommitted entries. Collection, writer-window, and ship gates remain held;
  Firestore writes remain hard-disabled.
- On 2026-11-19, PR head `cd9269ebd3b2f6ac9a89ffdcf5429d1f2abef995` exposed a
  CodeQL alert on a test path-mode-check followed by a path-based read. Commit
  `65d2b23dd85f82d5b378ceb090d2188101eabde2` fixes it by opening with
  `O_NOFOLLOW`, checking mode on that descriptor, and reading from that same
  descriptor. Its focused Vitest suite passes 26/26; ESLint, changed-file infra
  lint, `git diff --check`, and redacted PR-history Gitleaks pass. Independent
  review approved the exact four-file commit and confirmed the linter ignore
  covers only the authorization sentence. On this head, CI's main build, Bun
  tests, secret guards, deploy scripts, injector spike, and analysis jobs pass;
  CodeQL is skipped, not passed. Remaining CI failures are the historic CLA
  identities, shared-dev migration-ledger drift, RLS classification/permission
  mismatches, and the draft aggregate's explicit full-battery hold. No shared DB,
  legal identity, or processing authority was changed. The original worktree
  remains at 144 uncommitted entries; collection, writer-window, and ship gates
  remain held; Firestore live writes remain hard-disabled.
- On 2026-11-19, the documentation verification snapshot was pushed as
  `b7a0e16c583a0876f4d63661adaee7f03945f6f0`. Its CI completed with CodeQL,
  main build, Bun tests, secret guards, infrastructure validation, and deploy
  script/injector checks passing. `cla-check` still rejects historical
  identities; tenant integration reports shared-dev migration-ledger drift;
  `rls-fuzz` retains relation/permission findings; and the test aggregate fails
  because the PR remains draft and owes the full battery. No collection,
  writer-window, or ship gate is cleared. The original worktree remains at 144
  uncommitted entries and Firestore live writes remain hard-disabled.
- On 2026-11-19, local uncommitted preparation classified the two notice tables
  in the RLS grant registry according to their migration declarations; the
  effective catalog and the remaining agent-engine grants remain unverified.
  Draft ADR-329 records the collector no-go and the unproven backend stop and
  scheduler bounds. A focused technical review of the draft found no blocking
  error; PostgreSQL documentation confirms that prepared transactions outlive
  their sessions and that rollback has role and transaction-block limits.
  These facts do not qualify the managed-service mechanism. An offline source
  inventory marks all provider surfaces undecided and records missing scope,
  minimization, legal, retention and rights evidence.
- A focused internal privacy review found that the plan had presented
  crypto-erasure as an available substitute for deletion despite the stricter
  existing retention design. The local plan now retains verified all-copy
  deletion and treats any substitution as an unapproved proposal requiring
  the specified legal decisions, proof and correction of the prior record.
  Focused technical and privacy re-reviews found no remaining inconsistency in
  the changed passages. They are not exact-head review, legal processing
  clearance or proof of deletion. ADR ordinal, changed-document infrastructure
  lint, registry import, ESLint and whitespace checks passed. No provider
  account or database was contacted, and collection, writer-window, RLS parity and ship
  gates remain held. The changes in this entry are not committed or pushed.

### Recovery continuation — 2026-11-27, disposable grant replay

- The isolated recovery worktree started at
  `2cb8c6d9832521489c41b5a69726f11f0a26950c`. The local `origin/main`
  snapshot `072879ef30` already assigns ADR-329 and ADR-330. The collector
  no-go draft and its plan link now use ADR-331. Recheck the ordinal against
  current main before merge.
- A cached Supabase PostgreSQL 17.6 image ran a disposable, network-disabled
  database with synthesized dependency tables and API roles. The replay
  applied the isolated tree's 165, 171 and 175 SQL and modeled the
  `accepted_at` column from 167. Both notice registry entries matched
  effective table and column privileges across all three API roles before and
  after the companion correction. Frozen migrations 165 and 175 are unchanged.
- The companion migration and verifier came directly from
  `4f0c8407aba51fdd9c846c252e8d1edceb1cb3d1`. The verifier reported nine
  missing column grants before the migration and zero violations afterward.
  An inherited grant on the notice nonce hash produced one mismatch. A
  `PUBLIC` grant on the checkpoint payload produced three. Rolling back the
  fixtures restored zero violations. The companion correction stays on its
  local branch.
- The catch-all RLS grant query returned zero rows for the synthetic
  inherited nonce-hash grant before the test change. The updated query uses
  effective PostgreSQL column privileges and returned the expected single
  row. It also detected all three roles for the synthetic `PUBLIC` grant.
  Its clean nonce-hash control returned zero rows. The scratch replay is at
  `.soleur/codex9051-offline-grants-20261127/check.py` in the isolated worktree.
- This verifies a four-relation fixture and the catch-all query. Full
  migration-order equivalence, the full RLS fuzz run, effective grants on
  any shared database, and exact-head review remain open. Runtime authority,
  vault and restore, source coverage, rights and retention remain
  unqualified. Collection and writer-window commands remain unprepared,
  customer content stays blocked, and Firestore live writes stay disabled.
- Local RLS census and DSN-guard tests passed 17/17. Targeted ESLint,
  ADR ordinal validation, infrastructure document lint, and whitespace
  checks passed. The full local Supabase CI stack requires the CLI and
  its service images. Only the PostgreSQL image was available for this
  offline run. The changes remain uncommitted in the isolated worktree.
- The app typecheck exhausted the default V8 heap. The rerun passed
  with the repository pre-commit hook's 6144 MiB heap ceiling and
  incremental writes disabled.

### Recovery continuation — 2026-11-27, full disposable migration replay

- Verified PR #9051 is open and draft at
  `2cb8c6d9832521489c41b5a69726f11f0a26950c` with auto-merge off. The live
  main reference matched `072879ef3012ffd823d80ba3c14a03d6eacfc8d4` at the
  ordinal check. ADR-331 was free and the stale ADR-329 plan reference was
  corrected. Recheck before merge.
- Supabase CLI 2.84.2 started a disposable PostgreSQL database under the
  canonical local wrapper. The wrapper verified its sole published binding
  was loopback and normalized default privileges. The filename-tracked
  runner applied all 206 base migrations with none skipped, including the
  frozen 165 and 175. The full RLS suite ran all 249 cases with 246 passing.
  Catalog parity reported only the two unclassified agent-engine relations.
  Two RPC lifecycle cases failed on denied direct reads of those relations.
- A separate scratch composition added the unchanged companion SQL and
  verifier bytes from `4f0c8407aba51fdd9c846c252e8d1edceb1cb3d1` as 189,
  reserving that number only for this replay. Its registry used the
  companion column projections and the base notice classifications. An
  initial Vitest setup failure exposed a missing repository-level test
  helper in the scratch copy. After restoring it, a fresh database replay
  applied all 207 migrations, returned zero on all four SQL verifier checks,
  and passed all 249 RLS cases in 14 files. The retained logs and scratch
  inputs are in `.soleur/codex9051-supabase.hfANOb4e/`. The Vitest runs used
  local Node 26.12.0; the CI Node 22 run and exact integrated head remain
  pending.
- The focused notice and DSAR test run passed 51 of 52 tests. The failure is
  the completeness assertion for `codex_history_transfer_notice_issuances`,
  tracked by open issue #11170. The grant correction covers the two existing
  agent-engine metadata reads; the request-time notice snapshot and bounded
  retention still require their own implementation.
- Runtime authority remains at the ADR-331 no-go. Vault restore and
  deletion, source coverage, rights, retention, shared schema equivalence
  and exact-head gates remain open. Both live command preparations remain
  held. No shared database or customer content was accessed.

### Recovery continuation — 2026-11-27, tracked companion grant replay

- Created the local stacked branch `recovery/pr9051-slice-a-grants-20261127`
  from checkpoint `a73cc5b738`. The two grant suites went RED with seven
  failures before integration. Commit `16c6b0e4ea` added the exact companion
  SQL as migration 189, its paired verifier, and the RLS registry changes.
  The focused tests passed 12/12 with Node 22.23.4.
- At clean tracked head `16c6b0e4ea60740e67ab7fe2563f2a2f5cae689d`, the
  disposable loopback PostgreSQL replay applied all 207 expected migrations
  and ran all 255 RLS cases in 15 files under Node 22.23.4. All passed.
  The SQL verifier returned zero for each of its four checks. The wrapper
  verified fixture teardown. Evidence is under
  `.soleur/codex9051-supabase.hfANOb4e/tracked-companion/` in the isolated
  recovery worktree. This is local catalog parity for the grant prerequisite.
- The CTO admission and concurrency ruling is in the
  [ADR-028 addendum](../../../engineering/architecture/decisions/ADR-028-dsar-export-substrate-and-audit-retention.md#addendum--2026-11-27-pr-9051).
  The separate CLO review confirmed the trusted original receipt-time
  requirement. Automated email remains held pending evidence of equivalent
  preservation, subject binding and delivery. The existing rights intake
  stays available for unresolved cases.
- Advisory GDPR diff check for migration 189 found no new schema columns,
  PII tables, user foreign keys, vendors or special-category fields. The
  correction restores existing DSAR metadata reads with a narrow projection
  and leaves the private issuance table RPC-only. Final independent legal
  and exact-head review, rights and retention implementation, the full
  battery, QA, preflight and ship remain held. No provider or shared database
  was contacted and no collection or writer-window command was prepared.
- The source sweep found the DSAR export worker has no startup caller on
  the companion base or on main `072879ef30`. ADR-028 and the plan now
  require a boot-to-claim and shutdown regression after claim recovery is
  fenced. Standalone filing was refused by the issue hook's measured-fix
  requirement. The finding is recorded here under the held rights work.
- Opening the draft companion would trigger the RLS workflow for the new
  migration path. That workflow can read the production catalog when its
  read-only token is configured. The companion therefore stays local under
  the existing shared-database hold.
- An expanded Node 22 DSAR baseline exposed four error-contract test
  failures at three Codex read sites. Commit `f4f5f014d3` routes each through
  the existing database error helper with the status of its own response.
  The associated source, behavioral, route, reauthentication and per-row
  scope suites passed 39/39. The separate notice issuance completeness
  assertion still requires the request-time snapshot.

### Recovery continuation — 2026-11-28, synthetic admission and claim recovery

- Commit `f3e762fb91` adds migration 190 and the two-backend claim fixture.
  The first implementation locked unrelated candidates during cursor
  prefetch. The fixture caught it and passed after the claim loop began
  locking one candidate at a time. It verifies subject exclusion, parallel
  claims for different subjects, lease recovery, and rejection of expired,
  stale and repeated finalization. This certifies the database transition.
- Commit `01d7863aef` adds migration 191, durable web step-up and atomic
  receipt/snapshot admission. The no-network PostgreSQL fixture covered
  proof rollback and mismatch burn, same-request replay across backends,
  fresh-request rate limiting, rotated download-session independence,
  exclusion of the legacy claim and insert paths, explicit empty snapshots,
  and job, subject, workspace and claim binding. The projection retains
  the subject's own team notices and omits authenticators and other members.
  A subsequent fixture held a source deletion open in a different backend,
  admitted the request, committed the deletion, and read the retained
  projection through the job's claim.
- The PostgreSQL replay at clean head
  `2b4a9349004442cabdf2c2f5ce1511663978dd1d` used Node 22.23.4 and a
  disposable loopback project. It applied 209 of 209 migrations, passed 255
  of 255 RLS tests, returned zero for all four migration 189 verifier
  checks and verified container teardown. The preceding replay found both
  new private tables missing from the workspace-tenancy census. The
  `2b4a934900` classification fixed that result. Evidence is in
  `.soleur/dsar-claim-recovery/` in this worktree.
- The focused Node 22 suite passed 106 tests. TypeScript passed with an
  explicit 6 GiB Node heap after the default heap exhausted. Targeted
  ESLint reported zero errors and three existing warnings in
  `agent-runner.ts`. The separate DSAR allowlist completeness test still
  flags the notice issuance table until the worker consumes the job
  snapshot in the archive path.
- The [November 28 ADR-028 addendum](../../../engineering/architecture/decisions/ADR-028-dsar-export-substrate-and-audit-retention.md#addendum--2026-11-28-pr-9051)
  records the CTO rulings for the account tool and storage. The account
  tool links to authenticated privacy settings. The current owner-prefix
  Storage policy and shared per-job filenames require a distinct synthetic
  publication and deletion proof before startup. That proof still needs
  private attempt storage, bounded upload authority, a durable cleanup
  record and restore verification. The holder vault retention model and
  synthetic attestation suites passed 16 tests. They supply simulation and
  signature evidence for the still-held ADR-331 decision.
- GitHub main was at migration ordinal 188. The local credential-broker
  worktree associated with draft PR #12967 also uses ordinal 189. The
  published draft head still ends at 188. Resolve the local overlap and
  rerun the ordinal check against
  final bases and the authorized ledger before merge. PR #9051 remained
  draft at `2cb8c6d9832521489c41b5a69726f11f0a26950c`. The companion
  remains local because opening it can trigger a shared catalog read.
  Automated email, collection, the writer window, customer content and
  shared database access remain under their existing gates.

### Recovery continuation — 2026-11-28, disposable Storage authority

- The harness at `apps/web-platform/scripts/spike/dsar-storage-authority.sh`
  runs `baseline`, `fenced` and `crash` modes with cached Storage API
  v1.44.11, PostgreSQL 17.6 and a file backend. The containers share an
  isolated loopback namespace with no published ports. The fixtures use
  synthetic archive bytes and locally generated tokens. All three modes
  exited zero and teardown left no fixture containers or volumes.
- In `baseline`, a fresh PUT using an expired signed upload URL returned
  HTTP 400. An upload with its first chunk already on disk before expiry
  completed afterward and returned HTTP 200. A service-role read returned
  those bytes. A signed URL deadline alone does not stop accepted writes.
- In `fenced`, a private bucket denied direct reads by the owner and the
  anonymous role. The legacy owner-prefix policy served the read control.
  The fixture ledger and metadata trigger denied fresh and already
  accepted writes after expiry and after explicit revocation. No metadata
  became readable, and the file backend removed the rejected bytes when
  the request handler completed. A live upload and its duplicate verified
  immutable object bytes.
- In `crash`, the first chunk reached disk and the fixture revoked the
  attempt before killing Storage. After restart, the service-role read
  reported the object missing. Bulk deletion returned HTTP 200 with an
  empty result. The original partial bytes still occupied the preserved
  fixture volume. A metadata check plus the normal Storage deletion API
  cannot verify physical erasure after interruption on this backend.
- Evidence logs are under `.soleur/dsar-storage-proof/`. This is a
  disposable storage-boundary result. It does not clear the ADR-028
  gates for the hosted backend, job publication, archive delivery,
  restore, or startup. The next candidate needs write authority with a
  bounded completion horizon and a way to identify and verify removal
  of physical attempts that never acquired Storage metadata.

### Recovery continuation — 2026-11-28, bounded file-store candidate

- Re-ran the Storage API crash fixture. The process exited zero after
  reproducing metadata absence with partial bytes still present.
- Run `python3 -B apps/web-platform/scripts/spike/test_dsar_attempt_store.py -v`
  for the disposable candidate. Ten tests passed. The candidate records the
  immutable file identifier before opening it. A separate watchdog reaps a
  stalled writer. Each chunk checks the current claim and deadline under the
  same transaction lock used by revocation and deletion. A killed writer can
  leave bytes without a sealed archive. Cleanup preserves the fence, retries
  a failed or contended unlink and records completion after directory sync
  and an absence check.
- The candidate also exercised stale-claim rejection, replay of the
  committed pointer after a lost response, concurrent single-use download,
  subject and session binding, reissue without a later expiry, subject-wide
  erasure during upload and offline reconciliation of stale restored bytes.
  The restore test keeps the authority ledger outside the byte snapshot.
  Restore with an unavailable ledger or unknown file leaves reconciliation
  unresolved.
- This evidence covers one local filesystem, a SQLite authority ledger,
  bounded synthetic bytes and a single-process writer. It does not establish
  a kill deadline during uninterruptible host I/O, encrypted or streamed
  production archives, hosted backend deletion, independent backup
  erasure, Postgres pointer publication, the legacy rollout fence or
  production restore. Worker startup, shutdown and snapshot consumption
  remain held on those archive-path prerequisites. ADR-331 vault and
  trusted email receipt-time proof remain open.
- GitHub main still ends at ordinal 188. The credential-broker worktree
  retains 189. Moved the companion grant script and verifier to 192 with
  unchanged SQL bytes. Migrations 190 and 191 do not require the grant before
  they apply. The Node 22 grant and registry suites passed 8 tests. Recheck
  the final bases and the authorized ledger before merge. PR #9051 remained
  draft at `2cb8c6d9832521489c41b5a69726f11f0a26950c`; the companion
  remains local. No shared database or customer content was accessed.

### Recovery continuation — 2026-11-28, PostgreSQL publication fixture

- The exact `fc2a67b8f21bffb60949e1c883c45d9cf39ea8ce` loopback replay
  applied 209 of 209 migrations. Migration 192 returned zero on all four
  effective-grant checks. All 255 RLS tests passed in 15 files and teardown
  was verified. Evidence is under `.soleur/dsar-file-candidate/full/`.
  The focused completeness suite still reports the notice-issuance gap
  until the archive worker consumes the snapshot.
- Ruled by CTO agent. Keep boot wiring held until one disposable run binds
  the actual PostgreSQL job and claim to the supervised archive writer,
  application download, reissue, expiry and erasure, legacy rollout
  fencing and restore with retirement state outside the archive restore.
  The hosted selector still requires evidence that accepted writes stop
  within a bound and that an orphan can be found and removed without an
  object metadata row. Dissent: none.
- The no-network PostgreSQL fixture ran
  `bash apps/web-platform/scripts/spike/dsar-postgres-pointer.sh candidate`.
  It calls the existing web proof, request admission, leased claim,
  claim recovery, snapshot read and claim-finalization SQL. It commits
  each immutable attempt identifier before creating its fixture file.
  A separate bounded process writes the winning synthetic projection.
  Publication rejects an absent file, a stale claim with existing bytes,
  and size or digest mismatches. The fixture verifies that rollback
  preserves the running job and snapshot without a pointer. A later
  transaction commits the pointer with the completed job and clears the
  snapshot. A retry resolves the same winner from committed state.
- The baseline stopped at the missing prototype reservation function.
  The cached PostgreSQL image uses BusyBox timeout. Its short-form
  flags passed the candidate run after GNU-only flags returned an error.
  The prototype uses local files inside the disposable database container.
  The real archive worker and HTTP routes still require a single
  end-to-end lifecycle proof with the selected adapter.

### Recovery continuation — 2026-11-28, coupled PostgreSQL and loopback HTTP

- The disposable lifecycle test at
  `apps/web-platform/scripts/spike/test_dsar_postgres_http.py` passed.
  It uses a network-isolated PostgreSQL container, an ephemeral loopback
  HTTP listener, synthetic sessions and the previous supervised file
  writer. The test first failed for a missing harness. The initial
  bootstrap selected migration 041 by ordinal and collided with another
  historical 041 file. It now uses exact filenames. Adding the existing
  migration 160 fixed the fixture's audit cascade refusal on erasure.
- HTTP admission calls the real proof and admission functions. After
  removing the source notices, the fixture claims the job and passes its
  snapshot ZIP through the supervised writer. The ZIP contains the
  subject's retained team notice and omits the other subject and all
  authenticators. A later request after the rate-limit window has a
  distinct job and an explicit empty projection. PostgreSQL publication
  rejects a stale claim and commits the winning pointer, archive digest
  and snapshot removal together. Reopening the file authority and
  retrying resolves the same winner.
- The old claim admits the seeded legacy row and skips the snapshot job.
  The existing INSERT revoke stops legacy admission. A fixture trigger
  rejects the old startup reset, download claim and reissue UPDATE as
  service role. HTTP checks the PostgreSQL pointer against the file
  authority, rebinds the session without extending expiry, and serves
  one of two concurrent downloads. Download, expiry and account erasure
  each leave verified file absence. Restoring the old bytes with a stale
  completed job still refuses delivery. A restored account row also
  cannot admit a fresh job after erasure. Reconciliation removes the
  restored files using the authority ledger outside the restored volume.
- The prior PostgreSQL pointer regression and all ten file-store tests
  passed after the coupled run reused the PostgreSQL publication check.
  This is local candidate evidence. The HTTP adapter, legacy trigger
  and restore simulation are fixture code. The shipped Next.js routes,
  production archive manifest, legacy object Storage access, distributed
  lifecycle, real backup/PITR restore and server startup/shutdown remain
  unverified. Hosted backend qualification still requires the accepted
  write bound and independent physical orphan discovery and removal.
  Automated email receipt-time and holder-vault verification remain held.
- GitHub main at `e4a8a98d19ee11e82fd14fd2d78b83fc33924de6` listed ordinal
  188 as its highest three-digit migration. The separate credential-broker
  worktree uses 189 and this companion uses 190 through 192. Recheck the
  final bases and authorized ledger before any merge or shared apply.

### Recovery continuation — 2026-11-28, application archive in the disposable run

- The coupled loopback test now uses the application's Supabase client to
  read migration 191's job, subject, workspace and claim-bound RPC. It writes
  that projection through the application's ZIP and manifest builder and
  sends those bytes through the supervised attempt writer. The loopback
  download returns the same ZIP. The harness supplies synthetic sessions,
  an empty attachment fixture and a private disposable assembly directory.
- The application checks each returned row's subject, preserves team
  workspace references and copies only the eight allowed fields. The
  manifest verifies the Article 15 entry, row count and exact entry digest.
  The test covers a notice deleted after admission, a distinct empty
  snapshot, and PostgreSQL's largest positive bigint generation. The
  original large-generation run refused the archive. Migration 191 now
  represents values beyond JavaScript's safe range as exact decimal strings.
- The scoped GDPR advisory review found raw subject IDs in the existing
  cross-tenant error message. The message now contains the table only and
  the mirrored event retains the established hashed identifiers. The read
  function keeps its existing claim bounds and grants. The disposable
  archive includes no notice authenticator. Final CLO review stays open.
- All 52 focused Vitest tests, targeted ESLint, Node 22 typecheck and the
  disposable admission replay passed. The existing direct-table scope
  lint remains in effect. The additional test distinguishes the
  job-snapshot allowlist from a direct source read.
- This closes the application archive construction item for the disposable
  run. The production worker, application HTTP lifecycle, hosted storage
  qualification and authorization gates remain open. GitHub main still
  listed ordinal 188 at `e4a8a98d19ee11e82fd14fd2d78b83fc33924de6`.

### Recovery correction — 2026-11-28, forward-only precision migration

- Issue #11170 requires preserving existing migration SQL bytes. The
  application archive checkpoint initially changed migration 191. Its
  original bytes match `37a2fee80c` again, and forward migration 193 owns
  the precision change. The coupled PostgreSQL and HTTP test passed with
  191 and 193 applied in order. GitHub main still topped out at 188 and
  the local worktree scan found no other ordinal 193. The authorized
  shared ledger and final bases must be checked before merge.
- The isolated mutation control passed 24 tests. Three mutations each
  failed the intended case. The suite caught removal of subject scope,
  swapped workspace and claim parameters, and a literal direct read
  of the issuance table. Logs are under `.soleur/dsar-app-archive-replay/`.

### Recovery continuation — 2026-11-28, legacy rollout fence

- Forward migration 194 separates the lease-based snapshot claim from the
  existing legacy claim. It rejects direct service-role updates and deletes
  of snapshot jobs, revokes service-role TRUNCATE, and limits the existing
  database-owned expiry cron to legacy jobs. Earlier migrations match
  `6c1b94cce1` byte for byte.
- The legacy Next.js download and reissue handlers, the legacy startup reset,
  and the legacy account-delete abort step explicitly scope their operations
  to legacy jobs. The new lifecycle's application download, cleanup and
  worker startup remain held. The scoped GDPR advisory check found no new
  data categories or access grants. The migrated cron leaves snapshot expiry
  to the lifecycle that can verify archive cleanup.
- Two disposable database tests failed before the forward fence, and both
  route guards reproduced HTTP 200 on a completed snapshot fixture before
  the application checks. Three coupled disposable tests and 108 focused
  Vitest tests passed with the new fence, including legacy success controls
  and expiry under a mixed workload. Targeted ESLint passed. The opt-in
  shared Supabase test was not run. Its cleanup now relies on the existing
  synthetic-user teardown and asserts direct legacy mutation is refused.
- Logs are under `.soleur/dsar-rollout-fence/`. No local worktree or GitHub
  main had allocated ordinal 194 at the check. Recheck the final bases and
  the authorized shared ledger before migration or merge.

### Recovery continuation — 2026-11-28, hosted storage and mailbox evidence

- At `c940c02efafe2e48cc5763431bff97fe526090ea` the full disposable
  loopback replay applied all 211 migrations, including 193 and 194.
  All four migration 192 grant checks returned zero and all 255 RLS tests
  in 15 files passed. The harness verified teardown. Evidence remains in
  `.soleur/dsar-file-candidate/full/`. The replay deliberately allowed
  branch-only migrations on loopback and skipped the optional hosted
  PostgREST reload. No shared migration ledger was read.
- The coupled synthetic case now records a mailbox receipt while a member's
  team notice still exists, deletes it, then adds a newer notice before
  verified web admission. The real PostgreSQL admission/read functions
  capture only the newer notice and set a later request time. All 75
  inbound route and triage tests passed. They cover the signature-timestamp
  fallback as a triage behavior; they do not prove rights-request receipt
  time, preservation or subject binding for the automated email channel.
- The same coupled run exposed an eight-second fixture lease covering both
  archive assembly and storage. Assembly now finishes in bounded private
  fixture scratch before the storage lease starts. SQLite and PostgreSQL
  attempt reservations still precede any byte written to the supervised
  store. Write-path failure fences and cleans the attempt. The explicit
  Node 22 Docker run passed all four coupled tests, and the separate local
  store passed all ten tests. Sandbox-only Docker access was denied, so
  the coupled rerun used approved host access with unpublished,
  network-isolated fixture containers.
- The plan records the hosted R2 multipart candidate and its remaining
  proof obligations. A durable upload ID must precede writer access, and
  abort and completion races must reach a provider-backed terminal state
  before absence can close deletion. The public Supabase and R2 interfaces
  reviewed here establish no completion bound for the proposed exact path.
  No hosted storage candidate was selected or exercised.
- The holder-vault plan now includes GCS soft-deleted generations in the
  restore and deletion check. The 11 synthetic retention-model and five
  signature-attestation tests passed. Provider configuration, real restore,
  verified all-copy deletion and final CLO review remain open.
- GitHub main `71cbf50efa636376e5b38a8c71b78b9fd7d0299c` still ends at
  ordinal 188. This checkpoint adds no migration and leaves 190–194 byte
  identical. Recheck the final bases and the authorized ledger before
  any shared apply or merge. PR #9051 remains draft and the companion
  remains local.

### Recovery continuation — 2026-11-28, R2 terminal-state probe

- The R2 conditional-operations documentation explicitly states that
  pending completion for an upload ID cannot commit after that ID has
  returned `404 NoSuchUpload`. This closes the question of how to order the
  object absence check for that ID. It provides no numeric terminal-state
  deadline. The accepted-part and provider-copy questions also remain open.
- Added a synthetic probe for lost-create discovery, a race between part
  upload, completion, and abort, replay of the previously signed part URL,
  and independent reconciliation from a durable external journal. The
  observer requires `NoSuchUpload` before treating the completed-object
  checks as meaningful. Recovery requires the retirement and observer
  credentials only. Probe results are observations.
- Nine offline controls passed. Three targeted mutations failed when the
  terminal, second-list, or object-list guards were removed. A separate
  boto3 1.44.13 SDK-model check confirmed the endpoint guard, part URL's
  binding and clock, and the two absence error mappings. The SDK lived in
  a temporary virtual environment. Its installer copied files after an
  optional cache hardlink failed. No application package changed.
- Repository configuration and development Doppler credential names did
  not identify an approved dedicated DSAR R2 fixture. No hosted object,
  credential value, customer content, or shared ledger was accessed.
  Hosted abort timing, provider-side orphan absence, shipped HTTP and
  worker lifecycle, and the existing email, vault, retention, and shipping
  holds remain open. GitHub main still tops out at migration ordinal 188.

### Recovery continuation — 2026-11-28, disposable notice retention

- The network-isolated fixture applies exact migrations 171, 172 and 175.
  Baseline reproduced five failures. A same-nonce retry erased the marker,
  a replacement kept the old issuance clock, and expired repair and
  acknowledgment operations could still succeed. Two arms confirmed via
  `pg_stat_activity` that the operation was waiting on a row lock before
  expiry, then released the lock after expiry.
- The SQL under `apps/web-platform/scripts/spike/` passed those five cases
  and the live issue, delivery and consumption controls. Two mutations
  replacing the post-lock wall clock with transaction-start time failed the
  targeted checks. The delivery mutation also failed the expired delivery
  case in the same transaction. The PostgreSQL fixture uses the exact
  interval syntax for a wall-clock calculation and the short GUC unit
  syntax for statement timeouts.
- A disposable PostgreSQL instance ran a real one-minute `pg_cron` job.
  Four bounded sweeps removed 4,000 of 4,096 expired rows, skipped the
  locked oldest row, and preserved four live rows. The scheduled run
  removed the 96 remaining expired rows after lock release and preserved
  all four live rows. The first 1,000-row batch took 6.76 and 9.47 ms
  across two runs. Removing the batch limit or row-lock skip failed the
  expected fixture check. Aggregate health refused missing, failed and stale runs,
  old expired rows, and a backlog exceeding the fixture batch capacity.
  This is disposable data and does not establish a production capacity
  limit or check the hosted scheduler role.
- The scoped advisory GDPR check found fixture-only data and maintenance
  functions, existing definer signatures, and no new API grants, external
  processors, or production data categories. Production expiry changes
  still depend on a trusted contracting-subject rule, explicit renewal,
  cleanup-health admission, rollback, monitoring and final CLO review.
  This checkpoint started no application worker, assigned no ordinal and
  changed no production migration SQL. Main's highest ordinal is 188.

### Recovery continuation — 2026-11-28, WebSocket qualification coverage

- The existing WebSocket boundary suite had 24 failures with the draft's
  unconditional dispatch hold. Tests for the downstream lifecycle were
  returning at the hold before reaching their assertions. After isolating
  that predicate, the fixtures also needed the active workspace row and the
  degradation-aware repository result used by the real admission check.
- Both production handlers still call the unconditional qualification
  predicate. It now lives in a module with no flag, environment input, or
  caller override. The three hold cases invoke the real predicate and pin
  the hold error codes. The remaining cases mock it only inside Vitest and
  exercise downstream authorization, notice delivery and cancellation.
  All 30 WebSocket tests and five existing migration checks passed.
  Targeted ESLint reported zero errors and the same three fallthrough
  warnings as the parent source.
- The full web-platform TypeScript check at `8c8bffc969` exhausted Node's
  default 2 GiB heap. Re-running with the pinned Node 22 CLI,
  `--max-old-space-size=4096`, and the incremental cache outside the
  worktree exited zero. Use the explicit heap size for the next full check.

### Recovery continuation — 2026-11-28, disposable holder vault restore

- The earlier POSIX fixture wrote and tombstoned a fixed file. The new
  restore fixture uses real AES-GCM ciphertext in live, backup and quarantine
  slots. It binds the file and directory identities in a SQLite journal
  outside the restore set. Custody verified an authorized restore before
  tombstoning. Reintroducing those exact bytes after erasure left the read
  fenced and made absence unresolved. Enrollment in the owned quarantine
  allowed scoped re-deletion and fresh absence readback.
- Eleven cases passed, including a reader in another process, a deletion
  worker that exited before replying, partial unlink and retry, unavailable
  authority, hard links, wrong directory identity, and directory sync
  failure. The original four POSIX/interruption/IPC/vault suites also
  passed (25 tests). Mutation controls caught removing the tombstone and
  reader gates, skipping final directory sync, and a blocking open on a
  FIFO. The existing checked-open helper now uses a nonblocking descriptor
  and rejects the FIFO after file-type inspection.
- A direct same-UID reader retained bytes after the registered path was
  deleted. The fixture reports only local registered-copy absence. The
  hosted vault, independent identity and scheduler, deadline, uncontrolled
  handles, physical replicas, backup copies and final CLO review still
  require exact-substrate evidence. The rehearsal changed no migrations or
  provider data. PR #9051 remains draft at `2cb8c6d98325`; GitHub main tops
  out at ordinal 188.

### Recovery continuation — 2026-11-28, shipped route and source qualification

- Added a synthetic rehearsal of the checked-in Next.js export handlers
  and snapshot reader through the Supabase client, PostgREST 14.7 and
  disposable PostgreSQL. Only the browser session is stubbed. The two
  Docker containers have no network and share Unix sockets in private
  scratch. A loopback gateway carries only PostgREST requests. The Node
  test process gets synthetic credentials and a fresh environment.
- The two replay cases passed. Admission returned a distinct job and
  replayed the same receipt. The snapshot projection carried the exact
  maximum positive PostgreSQL bigint and no nonce or hash, and rejected
  a wrong claim. The owner could see the job. A different authenticated
  subject received 404 under RLS. The legacy handlers refused snapshot
  download and reissue while allowing legacy reissue. Database readback
  confirmed the held completed job was unchanged, its projection had
  already been removed by completion, and no legacy action was audited
  for it. The initial fixture asserted that a safe integer was a string
  and expected a completed job to retain its snapshot. Both assertions
  were corrected to match the forward migrations.
- The focused route, archive, reauthentication, allowlist and worker
  scope suites passed 52 tests. All four coupled archive cases passed
  after Docker became responsive again. The earlier runs hit the private
  archive assembly timeout and then Docker launch and cleanup timeouts.
  The serial rerun kept the existing fixture and storage deadlines.
  Targeted ESLint passed. A cold full TypeScript process was killed with
  exit 137. The pinned Node 22 full check passed with the 4 GiB heap and
  a copy of the previously verified incremental cache, run after the
  disposable regression suite.
  The advisory regulated-data check for
  this checkpoint covers synthetic data and route verification. It found
  no new data categories, runtime grants, processors or migrations. Runtime
  worker startup, snapshot download/reissue/deletion and shared-host
  behavior remain open.
- The plan records the public-source findings on terms acceptance,
  Proton mailbox provenance and hosted storage. Public MX resolves to
  Proton. The provider-added header is a candidate for original receipt
  time and remains to be qualified with synthetic direct and forwarded
  controls at the actual intake boundary. Terms acceptance needs a
  separate verified binding to the contract and controller capacity.
  The ordinary GCS deletion timeline does not satisfy the existing vault
  rule, and R2's upload-ID terminal condition supplies no numeric bound.
  No hosted target was qualified.
- GitHub main at `71cbf50efa63` ends at ordinal 188. The local branch
  retains 190–194 byte-identically. PR #9051 is open and draft at
  `2cb8c6d98325`. The companion is local, and the shared migration ledger
  was outside this rehearsal. Recheck ordinals and the authorized ledger
  before any shared apply or merge.

### Recovery continuation — 2026-11-29, ambiguous archive publication

- The coupled rehearsal injected response loss after a real disposable
  PostgreSQL commit, and separately before the publication SQL reached
  PostgreSQL. The first case reopened the file authority and recovered the
  winning pointer, snapshot cleanup and download. In the second case a
  database outage left the archive bytes in place. The confirmed live claim
  stayed retryable with the source snapshot intact and download refused.
  Once that claim expired, the replacement worker fenced and deleted the
  stale attempt, verified local absence and published a fresh attempt for
  the same job.
- The coordinator takes the finalizer's row lock before reading the pointer
  in a fresh statement snapshot. A failed lock or read leaves recovery
  unresolved. The disposable file authority reuses the matching admission
  without extending its deadline. Retirement of an unpublished attempt
  releases that attempt's reservation and keeps the job eligible for the
  replacement claim.
- Five coupled cases passed under pinned Node 22.23.4, and 19 local attempt
  store and R2 probe controls passed. The advisory regulated-data check
  covered fixture-only storage, recovery and deletion. It found no new
  runtime grants, processors, production data fields or retention rules.
  The worker entry point and hosted archive lifecycle still need exact
  storage, startup/shutdown, erasure and restore evidence.
- The plan records Proton's header-export path for the synthetic direct
  and forwarded controls and Cloudflare's published lifecycle timing. The
  approved hosted targets, provider-backed bounds, contract-to-workspace
  binding and original mailbox receipt with projection preservation
  remain open. GitHub main at `852b0865027a` ends at ordinal 188. No local
  migration changed and the shared ledger was outside this checkpoint.

### Recovery continuation — 2026-11-29, disposable worker stop and restart

- The fixture worker claims one snapshot job at a time through the
  PostgreSQL RPC and uses the application archive builder with disposable
  file authority. The test pauses the first claim before archive assembly,
  requests stop, then releases it. The active job publishes and clears its
  snapshot. The other job remains pending with no claim and an intact
  snapshot. Restart claims the queued job, and both archives download.
- The missing-snapshot control removes the synthetic snapshot before worker
  start. The application reader refuses the job and the error reaches the
  fixture caller. PostgreSQL retains the bounded running claim. The
  reservation table and private archive volume have no attempt and there
  is no downloadable archive. The initial coupled run reached the
  12-second archive subprocess timeout in this case. The focused rerun
  passed with the existing timeout. A complete serial rerun passed all
  seven coupled cases under pinned Node 22.23.4.
- Stop is cooperative at the poll boundary. A claim already in progress
  can finish before the loop exits. This rehearsal exercises the fixture
  worker entry point, archive assembly and publication. The custom server
  startup and signal handling, hosted write and deletion bounds, and
  production failure reporting remain open.
- PR #9051 is still draft at `2cb8c6d98325` and GitHub main still ends at
  ordinal 188. The shared ledger and hosted services were outside the run.

### Recovery continuation — 2026-11-29, SIGTERM and erasure before publication

- The worker rehearsal now raises SIGTERM in the fixture process while
  the first job is running. The signal handler sets a stop flag, so the
  active archive can finish and the next claim stays pending until restart.
  Both archives download. The fixture restores its original signal handler
  after normal shutdown and after the missing-snapshot error.
- A second control calls the disposable account erasure endpoint after
  sealing the archive and before publication. Before the fix, the late
  publisher tried to read the file already removed by erasure and raised
  `FileNotFoundError`. The publisher now checks that the claimed job still
  has an owner before reading the file. The old claim cannot publish.
  Readback verifies snapshot and file absence, no publication pointer,
  refusal of download, and an unaffected unrelated account.
- These are fixture entry-point and local storage checks. The production
  custom server lifecycle, hosted archive bounds and restore behavior,
  original mailbox receipt with projection preservation, and verified
  contracting-subject source remain open. All eight coupled tests passed
  under pinned Node 22.23.4. PR #9051 remains draft and main still ends at
  ordinal 188. No local migration changed and the shared ledger was outside
  the rehearsal.

### Recovery continuation — 2026-11-29, restricted retention scheduler and observer

- The existing sweep and health functions ran as the fixture bootstrap
  owner. The disposable test now schedules the real one-minute
  `pg_cron` job under a dedicated login role and opens a separate
  database session as the observer. The scheduler can execute the bounded
  sweep, the observer can execute the aggregate health function, and
  neither can directly read or write the notice table. The observer sees
  no raw scheduler rows under the installed extension's effective ACL
  and row-level policy. The function signatures and grants are confined
  to the disposable schema.
- The first regression run refused the missing narrow grants. A subsequent
  check found that pg_cron exposes a table-level history grant, so the
  fixture now checks effective row visibility as the observer instead.
  The final sweep returned `NOTICE_SWEEP_FIXTURE_VERIFIED`. It removed the
  remaining expired rows, preserved four live rows, reported healthy via
  the observer connection, and refused an otherwise unchanged schedule
  assigned to a different role. Failure, stale-history and backlog controls
  passed. The first synthetic 1,000-row sweep took 5.96 ms.
- The plan records the workspace and Terms sources for the outstanding
  contracting-subject decision. Hosted scheduler identity and capacity,
  off-host monitoring, admission and rollback still require qualification
  before forward integration. GitHub main at `852b0865027a` ends at ordinal
  188. PR #9051 is draft at `2cb8c6d98325`. This run changed no migration
  and did not access the shared ledger.

### Recovery continuation — 2026-11-29, cleanup-health admission

- The disposable issuance candidate now locks existing notice rows after
  locking the conversation and membership. It checks cleanup health there,
  before deleting or replacing any notice. The first regression reproduced
  issuance with no schedule. The candidate refuses a missing schedule, no
  first result, failed or stale runs, and a result for a different command.
  The refused replacement controls preserve the whole original receipt.
  Fresh matching success allows a replacement with a new issuance time.
- The status function checks the latest run's role, database and command
  against the approved schedule. A fresh result for a different command
  under the same job ID previously passed. The fixture now refuses it
  without falling back to an older result.
- A separate backend waited on the notice lock while cleanup health was
  good. The lock holder committed a failed cleanup result before releasing
  that lock. The waiting issuance refused and left the existing notice
  unchanged. The admission fixture disables cron launching for these
  controlled transitions. The clock-only suite uses a fixed healthy
  control, and the sweep fixture runs the actual scheduler.
- The rollback control committed the scheduled job and the loss of the
  service role's issuance grant together. With issuance unavailable, the
  real cron run drained the expired backlog and preserved four live rows.
  The health-admission fixture, all five clock cases, and the actual sweep
  passed, including a separate sweep rerun with the rollback control.
- The scope remains disposable. Hosted runtime and cleanup thresholds,
  production monitoring, hosted rollback, explicit renewal and the verified
  contracting-subject source still need qualification. GitHub main ends at
  188, and PR #9051 remains draft at `2cb8c6d98325`. No migration or shared
  ledger changed.

### Recovery continuation — 2026-11-29, superseded WebSocket acknowledgment

- The WebSocket regression reproduced an old acknowledgment completing
  after a newer notice was presented on the same socket and generation.
  The old reply used only the conversation and generation, so the browser
  could interpret it as approval of the replacement. The handler now
  verifies that its captured notice state is current after asynchronous
  work. It keeps the state object's identity after clearing the delivery
  data, so a delayed reply also stays suppressed after the newer notice
  has been acknowledged. Both controls recorded zero provider launches
  and zero turn-claim requests.
- The browser suite initially had 24 failures behind the unconditional
  resend hold. It now uses the real hold in refusal and held-cache cases
  and injects qualified behavior inside Vitest for downstream cases. The
  legacy notice test asserts the current copy and billing guidance.
  All 91 focused server, browser WebSocket and chat tests passed. ESLint
  reported zero errors and six warnings on unchanged lines. The full
  web-platform TypeScript check passed on pinned Node 22.23.4 with the
  4 GiB heap and a copy of the verified incremental cache.
- The scoped privacy check found no new persisted fields, grants, wire
  fields, or recipients. The production holds remain unconditional.
  The new renewal action, provider qualification and durable cross-socket
  resend reconciliation remain open. GitHub main now ends at ordinal 189
  (`189_approval_request_credential_vend.sql`). The companion's 190–194 SQL
  is unchanged and PR #9051 remains draft at `2cb8c6d98325`.

### Recovery continuation — 2026-11-29, local archive staging and poller drain

- Concurrent builds of the same job reproduced a shared local ZIP path.
  A separate failed-assembly control confirmed a partially created file
  remained after rejection. The application builder now opens a unique
  archive per attempt with exclusive creation and owner-only permissions.
  It closes the output before removing it on failure. Deleting one
  successful attempt preserves the other. Cleanup failure emits a
  bounded event without the local path or archive content.
- The application's legacy reaper now permits one active claim at a time.
  Stop prevents new claims and awaits the active call. A repeated stop
  on a retired reaper cannot clear the replacement's startup guard.
  Failed ticks report a bounded event and polling can resume. The wider
  suite caught a regression in the legacy claim diagnostic, so the
  existing bounded PostgREST log is preserved.
- On Node 22.23.4, 147 DSAR Vitest cases passed, 25 fixture-dependent
  cases were skipped by that invocation, and all eight disposable
  PostgreSQL and loopback HTTP lifecycle cases passed separately. Full
  web-platform TypeScript and ESLint on the changed TypeScript files
  passed. The advisory privacy check found no new
  persisted fields, permissions, processor, or provider calls. The
  snapshot worker still needs binding to qualified archive authority
  and the custom server's startup and shutdown path.
- The plan records the coverage limits of invite acceptance, Proton Mail
  Bridge, and R2's application-visible terminal state. The provider
  bounds, approved hosted targets, verified contracting-subject source,
  and original mailbox receipt with preserved projection remain open.
  GitHub main at `8f894f3e1013` ends at ordinal 189. The companion
  migrations 190–194 and shared ledger were outside this change.

### Recovery continuation — 2026-11-29, application snapshot claim and handoff

- The application worker now polls the snapshot-only claim RPC using a
  fresh claim ID per tick. It checks the returned job, subject and
  session, then reads the admission snapshot through the existing
  job/subject/workspace/claim boundary. It hands the verified projection
  to a supplied archive handler within the worker deadline. The legacy
  route and worker remain fenced from this path.
- A missing snapshot, malformed claim, multiple returned claims or
  deadline reached during the read prevents handoff. An explicit empty
  projection can proceed. Failures emit an aggregate worker event and
  leave the database lease responsible for claim recovery.
- The disposable PostgreSQL and PostgREST replay now starts the
  application worker instead of manually calling the claim RPC. It
  verified the authenticated request replay, exact bigint projection,
  refusal under the wrong claim, and stop waiting for a paused handoff.
  Both replay cases passed and their containers were removed. The
  supplied handler was synthetic and performed no storage writes. The
  broader DSAR suite passed 153 tests, with 25 fixture-dependent skips.
  Full web-platform TypeScript and ESLint on the changed code passed.
- The scoped privacy check found no new schema, grant, recipient or
  retention rule. Hosted archive authority, custom-server wiring and
  activation remain pending. GitHub main at `8f894f3e1013` still ends at
  189. No shared ledger or hosted target was used.

### Recovery continuation — 2026-11-30, worker archive publication and restore rehearsal

- The disposable PostgREST replay now uses the application poller and ZIP
  builder together. Stop waits for the paused claim to finish assembly and
  clean up its private local staging file. The replay verifies the manifest
  digest, Article 15 scope and exact bigint generation, and checks that the
  archive projection contains no nonce or hash.
- After worker drain, the same ZIP enters the existing supervised file
  authority and PostgreSQL publication fixture under the current claim.
  Publication removes the job snapshot. A different subject is refused,
  and the first owner download returns the ZIP and removes its stored
  bytes. Replaying the pre-download database status and file bytes leaves
  download refused. The independent retirement ledger removes the
  restored copy. The application download route remains fenced from
  snapshot jobs. This rehearsal uses the fixture's publication and
  download paths.
- The local handoff assertion first failed without an application ZIP.
  The cleanup assertion then exposed the test runner's temporary-directory
  selection. The replay now pins and asserts the private assembly location
  inside the worker test. The combined replay passed, along with eight
  coupled lifecycle cases, 19 local attempt and R2 probe cases, 47 focused
  DSAR Vitest cases, and targeted ESLint. All data was synthetic.
- Source qualification remains open. The founder legal acceptance ledger
  establishes text acceptance but carries no workspace contract or
  capacity binding. R2 permission propagation and best-effort request logs
  provide no accepted-write or all-copy deletion bound. The original
  mailbox delivery and receipt-time projection still lack verified evidence.
- GitHub main at `e93b86b1aecf` ends at ordinal 189. No shared ledger,
  approved hosted target, or mailbox was accessed. Companion migrations
  190–194 retain their bytes. PR #9051 remains draft at `2cb8c6d98325`
  with auto-merge off. Hosted worker wiring, forward retention, renewal,
  and durable resend reconciliation remain open.

### Recovery continuation — 2026-11-30, definite non-dispatch retry rehearsal

- The disposable PostgreSQL claim prototype now records a definitive
  pre-admission refusal under the same logical turn and payload
  commitment. An explicit retry must match the stored scope and revision
  before atomically changing the disposition to accepted. Two connections
  competing for the same revision produced one acceptance. Requests with
  no row, the wrong revision, a changed payload, or altered scope could
  not claim the retry. A fresh connection read the accepted result,
  and a late refusal could not overwrite it.
- The new test first failed without the transition. The initial
  implementation run reused an intentionally closed fixture connection;
  using the restarted connection corrected the test. Removing the SQL
  revision predicate reproduced an acceptance for the wrong revision.
  The restored predicate passed the disposable suite. This checks the
  database transition using synthetic caller assertions. Runtime status
  authentication, provider admission, and the client resend hold remain
  outside this fixture.
- Full web-platform TypeScript again exited 137 with the previous
  incremental cache and a 3 GiB Node heap. A scoped check extended the
  app's strict TypeScript configuration with the changed archive replay
  test as its root and checked its full import graph. That check passed
  with pinned Node 22.23.4 and used about 740 MiB of compiler memory.
  The full-project check remains pending.
- GitHub main still ended at ordinal 189 at `e93b86b1aecf`. PR #9051
  remains open and draft at `2cb8c6d98325` with auto-merge off. Searches of
  public project Slack messages returned no matching approval evidence.
  The approved hosted targets and provider bounds, contracting-subject
  eligibility, and original mailbox receipt with its projection remain
  open. No shared ledger or hosted system was used.

### Recovery continuation — 2026-11-30, retained expired notice renewal

- The disposable regression reproduced ordinary issuance replacing an
  expired notice with a fresh nonce. The candidate now keeps ordinary
  issuance and explicit renewal as separate entry points. Under the
  existing run, membership and issuance locks, only explicit renewal
  can replace the currently retained expired receipt. It requires
  healthy cleanup and a different nonce. A successful renewal writes a
  new issuance time and clears the delivery marker.
- The combined health and renewal rehearsal verified refusal for a
  stale generation, the old nonce, a repeat renewal after the new
  issuance, unhealthy cleanup, and old-nonce delivery after renewal.
  It also checked service-only renewal authority and no direct execute
  access to the shared fixture helper. All five existing clock
  regressions passed with the updated candidate.
- Renewal after the sweep physically removes the expired receipt,
  eligibility from a verified contracting-subject source, and
  authenticated application wiring remain open. The prototype stays
  outside the migration directory and has no provider path.
- The full web-platform compiler still exited 137 on a 2.5 GiB heap.
  The scoped archive replay TypeScript result from the preceding
  checkpoint still applies because this change is SQL fixture code
  and documentation only. GitHub main at `e93b86b1aecf` still ends at
  ordinal 189. No shared ledger or hosted system was used.

### Recovery continuation — 2026-11-30, renewal after the retention sweep

- The regression first failed when the restricted sweeper physically removed
  the expired receipt. The disposable renewal candidate now accepts
  service-supplied proof scoped to the previous nonce hash, database issuance
  time and membership epoch. It checks current ownership, generation,
  membership, prior acknowledgment and cleanup health under the existing
  locks. The fixture uses a ten-minute proof window measured from expiry.
  This window is a rehearsal parameter and needs review before runtime use.
- The rehearsal verified a fresh issue, delivery and acknowledgment after
  the sweep, with refusal for a prior membership epoch, expired proof, nonce
  reuse and repeated renewal before and after acknowledgment. Removing the
  membership-epoch predicate made the stale-epoch control fail. The combined
  health/admission suite and all five independent clock cases passed.
- The real issuance RPC currently returns a boolean. Runtime integration
  still needs a reviewed way to source and bind exact issuance facts, a
  verified contracting-subject rule and the authenticated renewal protocol.
  The rehearsal adds no stored renewal record, runtime RPC, migration or
  provider path. The scoped privacy audit found no new fields, recipients
  or shared processing. The full-project privacy review remains pending.
- GitHub main still ends at ordinal 189 at `e93b86b1aecf`, and PR #9051
  was verified open and draft at `2cb8c6d98325`. The GitHub issue and the
  available Slack searches provided no qualifying hosted approvals, source
  of contracting eligibility, or original mailbox receipt and projection.
  No shared ledger, hosted target or mailbox was accessed.
- The full web-platform compiler was killed with exit 137 on pinned Node
  22.23.4, a 4 GiB heap and a fresh copy of the archive-handoff cache.
  This checkpoint changes SQL fixtures and documentation only.

### Recovery continuation — 2026-11-30, authoritative issuance facts

- The disposable issue and renewal entry points return the issuance timestamp
  and membership epoch from the same insert or update. The existing boolean
  entry point remains compatible in the rehearsal. Responses carry neither
  the nonce nor its hash, and refusal returns no facts. The service role
  still cannot read the table directly.
- The new regression first failed because there was no result-bearing entry
  point. PostgreSQL confirmed that same-nonce retries preserve the exact
  values and that the returned renewal values match the fresh receipt after
  the sweep. A temporary one-microsecond offset failed the precision
  assertion. The concurrency test initially failed to parse its conditional
  expected hash. Moving that expression before the assertion allowed the
  test to run. Two service connections queued on the conversation lock and
  exactly one received facts for the resulting receipt.
- The combined admission suite, all five clock checks and the actual
  one-minute scheduled sweep passed in disposable PostgreSQL. The SQL fixture
  adds no persisted fields, production permissions or runtime call sites.
  The authenticated server still needs to bind the exact values to a
  verified subject and recovery session and preserve their precision.
- GitHub main still ends at ordinal 189 at `e93b86b1aecf`. PR #9051 remains
  draft with auto-merge off at `2cb8c6d98325`. Its first page of discussion
  and reviews yielded no matching hosted, mailbox or contracting-subject
  qualification records. No shared ledger, hosted target or mailbox was used.

### Recovery continuation — 2026-11-30, browser acknowledgment correlation

- With test-only qualification, an already acknowledged draft could send
  after a replacement notice arrived on the same conversation and generation.
  The browser now revokes that permission when the notice changes and
  requires a reply tied to the current socket and acknowledgment request.
  The randomly generated request ID travels on the existing acknowledgment
  frames and has no persistence or provider use. The server confirmation
  does not carry the nonce. The schema still accepts legacy frames, while
  the current browser requires correlation to unlock resend.
- A separate test reproduced expiry on the original mount without
  invalidating a pending acknowledgment. The client now tracks the draft
  when it is first held as well as after restoration. Pruning clears the
  pending acknowledgment and the obsolete nonce from the notice. The
  visible draft remains marked expired and no chat frame goes out.
- Four neighboring tests initially stopped at the unconditional production
  hold. Only their downstream cases now use test-local qualification and
  supply the actual workspace and repository evidence read by the handler.
  The held case continues to exercise the real predicate. All 120 tests in
  the five focused suites passed. Targeted ESLint found zero errors and
  nine warnings on unchanged lines. Strict TypeScript checked the changed
  WebSocket paths and their import graph successfully. The full-project
  compiler was killed again with exit 137 on pinned Node 22.23.4, a 4 GiB
  heap and a fresh copy of the earlier incremental cache.
- The scoped privacy check found no persisted fields, role changes, new
  recipients, or logging of the correlation ID. Both production qualification
  predicates remain unconditional. The renewal action, provider qualification
  and durable resend acceptance/status protocol remain held.
- GitHub main moved to `6a976033d274` and still ends at ordinal 189.
  PR #9051 remains draft at `2cb8c6d98325` with auto-merge off. No
  migration, hosted service or shared ledger was accessed for this change.

### Recovery continuation — 2026-11-30, scoped resend status after process exit

- The disposable claim fixture now reads status through a restricted
  database role in a read-only transaction. The fixture injects the subject
  as authenticated request context. The query uses the current ownership
  and binding row to match workspace, run, generation and membership epoch.
  It returns only disposition and revision for a matching turn and payload
  commitment. Direct table read is refused under the restricted role.
- A distinct Node process reads the original database after the writer exits.
  It observes the accepted claim whose response the writer intentionally
  discarded and the separately recorded definitive non-dispatch. Empty or
  different subject, wrong conversation, changed workspace or run, changed
  generation, recreated membership, removed scope, absent turn and altered
  commitment or version all return unknown. A temporary mutation removing
  the epoch join exposed stale acceptance and failed the regression.
- The first live rerun briefly reached the image's socket-only initialization
  server and failed its subsequent loopback TCP connection. The fixture now
  waits on its actual loopback transport in the owned network-isolated
  container. A unit regression first failed on the old probe and passes
  with the corrected probe. The independent-process claim run, all five
  fixture unit cases and the holder-evidence local database runner passed.
- The fixture supplies trusted synthetic identity, scope and commitments.
  Production still needs authenticated WebSocket status, approved commitment
  custody and lifecycle, and claim integration with the provider admission
  fence. The checkpoint changes no production schema, grant or call site.
- GitHub main moved to `e8599556bd6d` and still ends at ordinal 189.
  PR #9051 remains draft at `2cb8c6d98325` with auto-merge off. No shared
  ledger, hosted target or provider was accessed.

### Recovery continuation — 2026-11-30, source review and local verification

- The current public provider addenda sharpen the hosted qualification
  result. Cloudflare's copy-deletion clause applies at agreement expiry,
  termination or service completion. Google's public terms allow up to
  180 days for qualifying in-service deletion instructions. The
  [plan's source qualification record](../../plans/2026-10-26-fix-codex-notice-rights-and-retention-plan.md#source-qualification-follow-up--2026-11-30-11170)
  records the clauses and the remaining exact-target evidence.
- The checked-in terms, acceptance ledgers and workspace records do not
  establish verified contracting capacity for the specific workspace.
  [ADR-028](../../../engineering/architecture/decisions/ADR-028-dsar-export-substrate-and-audit-retention.md)
  keeps automated email admission held and identifies the controlled rights
  process for unresolved cases. The repository, GitHub, Linear, Notion and
  accessible public Slack searches yielded no qualifying original mailbox
  receipt with its preserved projection or approval for an exact hosted
  target. No mailbox contents or hosted targets were accessed.
- The local code at `fadb65557d` passed 547 focused Codex, DSAR and WebSocket
  tests with 25 skipped. The sandbox initially
  prevented the synthetic catalog suite from starting `tar`. The same
  credential-free suite passed after that process was allowed. A separate
  network-isolated PostgreSQL/PostgREST replay passed both account route
  cases and verified the application archive through retirement and restore.
  The resend status after writer exit, cleanup-gated renewal, actual
  scheduled sweep, all five clock cases, and 19 local storage/probe
  tests passed.
- The full TypeScript process on pinned Node 22.23.4 with a 4 GiB heap
  and a copy of the verified incremental cache exited 137 both inside
  and outside the sandbox. Eight separate compiler processes passed over
  all 2,832 configured project roots. Their configs extended the app's
  configuration and used matching implicit type packages. Keep generated
  shard configs within the app's dependency tree so implicit resolution
  can find the local `pino-http` types. The single-project TypeScript gate
  remains open.
- GitHub main at `e8599556bd6d` still ends at ordinal 189. Issue #11170
  remains open, and PR #9051 remains draft at `2cb8c6d98325` with
  auto-merge off. Companion migrations 190–194 retain their bytes. Check
  main ordinals and the authorized shared ledger immediately before any
  shared apply or merge. No shared database was accessed.

### Recovery continuation — 2026-11-30, full disposable migration and grant replay

- The isolated Supabase replay at `fe0ea4c9f3a4` applied all 211 migrations
  through companion ordinal 194. All four migration 192 catalog checks
  reported zero discrepancies. The first RLS run reached its time limit
  while the compiler was also running. A standalone replay passed all 255
  RLS tests in 15 files and verified fixture teardown.
- The single-project compiler also exited 137 with a clean cache, pinned
  Node 22.23.4 and a smaller heap. The eight passing shards remain the
  compiler workaround. A separate credential-free run of the complete
  web-platform Vitest suite reached the local 16-minute limit before
  emitting a final summary. Keep the full battery open and collect explicit
  exit results by CI shard when running it again.
- Main's source records and the GitHub issue and draft PR discussion had
  no new qualifying evidence for the hosted targets, verified contracting
  capacity or the original mailbox receipt and projection. Main still ends
  at ordinal 189 at `e8599556bd6d`. Issue #11170 is open and PR #9051 is
  draft at `2cb8c6d98325` with auto-merge off. The companion stays local.

### Recovery continuation — 2026-11-30, current binding at claim admission

- The disposable claim fixture reproduced two stale-scope outcomes.
  A matching definitive refusal could authorize a retry after membership
  recreation, and a superseded binding could start a new claim. The
  fixture now validates and locks the current conversation, workspace,
  run, owner, generation and membership binding before writing acceptance
  or a definitive refusal, replaying acceptance, or retrying.
- PostgreSQL confirmed that a retry waits for an in-flight membership
  change. When that change commits, the retry returns unknown and
  preserves the prior refusal and its revision. Removing the binding lock
  broke the observed wait. Removing the epoch check allowed stale fresh
  admission and failed its assertion. The full disposable claim harness,
  including status read by a separate process after writer exit, passed.
- The fixture exercises synthesized bindings and commitments in its own
  database. Runtime authentication, verified contracting eligibility,
  commitment custody and the provider admission fence still need
  integration.
- The two local web-platform Vitest shards both returned exit 1. Across
  the two final summaries, 29,697 tests passed, 73 failed, 593 were
  skipped and one was marked todo. The failures span 24 files, including
  timeout cases and assertion failures in WebSocket and support tests.
  An isolated rerun of five WebSocket, auto-sync and support files
  reproduced 34 failures with 75 passing. Baseline comparison and failure
  triage remain open. This was the Vitest portion of the battery, run
  with the same application code as the scope regression, which runs
  separately in disposable PostgreSQL.
- GitHub main advanced to `4d9d20efb55d` and still ends at migration 189.
  PR #9051 remains draft at `2cb8c6d98325` with auto-merge off. Issue
  #11170 remains open. The companion and its verification are local.

### Recovery continuation — 2026-11-30, pushed-head comparison and resume fixture

- Compared the five reproducibly failing suites between pushed head
  `2cb8c6d98325` and local companion `e5a8f8f634ae`. Both used exports
  of their tracked application and shared test helpers, the same
  installed dependencies, and pinned Node 22.23.4 with a clean test
  environment. The initial app-only export omitted the shared setup and
  could not start any tests. Including the helper directory resolved
  setup for both arms. All 109 test verdicts matched by suite and test
  name, with 75 passes and the same 34 failures in each arm. The other
  19 files from the full Vitest failure list still need triage.
- The Codex resume suite now supplies qualification solely for its
  synthetic dispatch case, along with the current workspace and the
  repository lookup result expected by the handler. The corrected
  resume case exercised the synthetic stream and lifecycle write. All
  55 tests across the resume, context-path and production-boundary
  suites passed. Targeted ESLint and strict TypeScript for the modified
  test and its import graph passed.
- GitHub main at `d5897d4bb1de` still ends at migration 189. Issue #11170
  is open and PR #9051 remains draft at `2cb8c6d98325` with auto-merge
  off. Source qualification and all shared apply and merge gates
  remain pending.

### Recovery continuation — 2026-11-30, catalog containment and lint comparison

- The repo-wide containment guard named the Codex catalog capture suite
  as missing. Its source-binding fixture injects a repository root.
  Registered the suite in the repo-wide project and reran the guard and
  catalog suite there. All 36 tests passed with the synthetic fixture
  subprocesses enabled.
- The combined 19-file baseline run reached its local time limit before
  producing a JSON report. Separated the full lint census from the other
  files and compared ESLint on the changed JavaScript and TypeScript paths
  at the pushed PR and the companion. The two reports both recorded 12
  findings with identical counts by rule. This check covers the changed
  paths. The complete lint census still needs a final verdict.
- The 18-file follow-up exited 124 on both revisions before writing a
  final report. Smaller runs produced paired reports for 11 files.
  Each revision recorded 367 passes, 21 failures and 16 skips across
  those files. Four approval-boundary test verdicts differed by name.
  Each difference was a timeout in one revision and a pass in the
  other. The focused confirmation run ended with exit 137 on the pushed
  head and exit 124 on the companion. No new assertion failure was
  identified in the paired reports. Seven files still lack paired
  verdicts, and the full lint census remains pending. Repeated tool-host
  disconnects affected follow-up inspection.
- Main at `d5897d4bb1de` still ends at migration 189. Issue #11170 remains
  open, and PR #9051 remains draft at `2cb8c6d98325` with auto-merge
  off. Keep the companion local and the shared apply and merge gates held.

### Recovery continuation — 2026-12-09, verification and main compatibility

- The seven remaining paired suites reported the same verdict for every
  test name, with 337 passes and one skip on each revision. Four of those
  suites needed their Git or Node fixture subprocesses enabled. The
  separate approval-boundary comparison passed all 55 tests on each
  revision at the default timeout. The slowest test took 6.5 seconds on
  the pushed head and 8.4 seconds on the companion.
- The December 1 full lint census measured 213 warnings and zero errors
  on both revisions. Main at `ac626b2cdeb8` had 180 warnings. Local
  commit `a7ac47a76a` corrected 33 branch warnings. The companion's
  repeated census scanned 2,955 files and recorded 180 warnings with
  zero errors. All 15 ESLint guard tests passed against the existing
  limits. All 84 holder fixture tests and the 29 Codex adapter and
  migration sentinel cases passed. The single-project TypeScript check
  passed at the lint-only checkpoint on Node 22.23.4 with a fresh cache.
- The full repository battery refused to start because two sibling
  full-gate runs were active. The five known failing Vitest suites were
  replayed with local fixture access. The pushed head reproduced the
  same 34 failures. The engine persistence layer returns normalized runs
  with a nested binding, which the legacy dispatch guard treated as
  an unknown engine. The shared guard now reads the normalized shape and
  preserves support for flat rows. New assertions prove refusal of a
  nested Codex or invalid binding even when the outer object claims a
  Claude binding. The WebSocket fixtures now represent a legacy approval
  conversation and return the persisted engine row after a lease-test
  bind. All 189 tests across the ten guard, persistence, support,
  auto-sync, routine and WebSocket suites passed. The scoped GDPR gate
  found no schema, retention, erasure, recipient or special-category
  changes in the dispatch correction.
- The full TypeScript rerun after the dispatch correction was killed
  during host contention. The earlier full pass covers the lint-only
  checkpoint. An argument-index error in the first targeted compiler
  wrapper wrote its configuration to the first source argument. The
  guard edit was restored from the tracked base and its patch. The
  replacement wrapper creates its configuration in a fresh directory
  using an exclusive open. Strict TypeScript passed for the five changed
  paths and their import graph. Targeted ESLint and all eight guard
  assertions passed after the restore.
- Main at `fc914e24c8a8` ends at migration 199. The recovery tree retains
  ordinal 190–194 proposals. A disposable Git merge calculation reported
  17 conflicting paths, including the archive exporter, account erasure,
  migration evidence and legal mirrors. Main's separate DSAR working-copy
  correction changes the archive assembly and erasure integration baseline.
  Reconcile against current main and requalify those lifecycle paths
  before running an integrated replay. The authorized shared ledger
  remains a separate check before any shared apply or merge.
- The refreshed main records, issue and connected-source search provided
  no new exact-target provider approval, verified contracting capacity
  for the workspace, or original mailbox receipt linked to a preserved
  receipt-time projection. The plan's November 30 source qualification
  record still applies. Hosted archive, authenticated renewal and
  integrated retention and resend admission remain held. PR #9051 is
  draft at `2cb8c6d98325` with auto-merge off. Issue #11170 is open.

### Parked — 2026-12-27, by the owner's decision

- PR #9051 stays a draft and is parked. The 47 commits of 2026-11-27 to
  2026-12-09 were local only until this push.
- **Do not push a head that merges cleanly with main.** GitHub then runs
  `tenant-integration.yml` on the pull request, drafts included, and its
  "Apply migrations to dev" step writes this branch's unmerged migrations
  to the shared dev database. This head conflicts with main on purpose.
- The merge with main at `06f0974c78` is resolved but not committed. It is
  staged in the worktree `recovery-pr9051-slice-a-grants-20261127`, and the
  same tree is saved in the local branch
  `backup/pr9051-merge-in-progress-20261227`. The colour gate refuses the merge
  commit over `base.njk`, whose content is main's own. `tsc` is clean and nine
  affected suites pass (222 tests); no full battery and no database suite ran.
- **Do not run `dev-ledger-reconcile.yml` with `execute=true` for this PR
  yet.** The down file of migration 143 drops
  `agent_engine_events.attempt_id`, which main's migration 210 now uses.
  Migration 144 has no down file. Corrected down files come first (#14440).
- Before resuming: renumber the migrations. Main now holds other files at 174
  and 175 and ends at 213, so 190 to 194 are behind it as well.
- Hosted OpenAI login is still blocked by the legal audit of 2026-10-21.

### Recovery resumed on 2026-12-30

- The owner requested conflict resolution and a push to the existing PR
  branch. Keep #9051 draft with auto-merge off. Use `[skip ci]` on the
  pushed head while the shared database write restriction remains in
  force. A normal PR synchronization can apply unmerged migrations to
  shared dev. No companion PR or shared database change was authorized.
- Merged main at `3a229af71b` through migration 213. Resolved five Git
  conflicts. The chat and WebSocket suites passed 257 tests and the
  preflight discovery suite passed 179 tests.
- Reproduced both historical schema conflicts with synthetic data.
  Migration 214 moves the text projection key to `opencode_attempt_id`.
  The UUID lifecycle foreign key keeps `attempt_id`. The branch's
  165–175 files move to 215–225 without changing their SQL. Proposals
  190–194 move to 226–230. Proposal 227 adds prerequisite checks for
  workspaces and export jobs. Source references in the DPA template
  changed with the file names. No terms changed in this correction.
- Both orders passed `bash apps/web-platform/scripts/spike/agent-engine-attempt-scope.sh`
  in disposable network-isolated PostgreSQL with synthetic prerequisites
  and a stub scheduler. This checks selected SQL through 230, historical
  rows, replay, grants, cascade scope and loss of the projection index.
  It does not establish parity with any hosted database.
- The ledger suite passed 312 synthetic cases, the runner passed eight
  Python cases and 107 focused Vitest checks passed. The access-control
  checker passed 28 assertions and 46 mutation cases. Retaining historical
  trigger targets lets the checker detect an unsupported quoted table drop
  even after that table disappears from the final inventory.
- Keep the legacy ledger refusal in place (#14440). Never infer a mapping
  solely from a matching slug. Recheck main and obtain authorized ledger
  evidence before shared apply or merge. Preserve both migration 214 and
  the auth-mode records during rollback. The source qualification gaps
  for provider bounds, contracting capacity and mailbox preservation
  still prevent hosted qualification. Full CI, review, QA, preflight,
  ship and postmerge remain outstanding.

### Standalone CI and main refresh on 2026-12-30

- The owner authorized the separate `ci.yml` workflow on the PR branch.
  Run 52724353586 at `c19d086c7d` passed the web typecheck, build and E2E.
  It exposed an ADR collision, three unowned fixture directories, stale
  settings and erasure mocks, and a stale import census. The corrected
  tests pin the separate Codex auth mode, legacy-only abort filter and
  both importers. Production dispatch and resend remain disabled.
- Main at `6d59dcbd7e` took 214 and 215. The attempt-key correction is
  now 216 and the branch migrations follow at 217–232. Retain the former
  names in the ledger refusal set. The holder-evidence decision is now
  ADR-360. Its no-go remains in force.
- Both isolated migration orders passed with the new file names. The
  328 ledger cases, 46 TOM mutation cases, eight runner tests, 94 infra
  detection checks, 181 ADR and preflight tests, 107 migration and
  legal checks, and 74 application regression tests passed locally.
  The existing issuance migration failed all five expiry controls as
  expected. The prototype passed them, but it does not qualify hosted
  renewal, retention or issuance. No shared database writes were made.

### Offline runner review and CI repairs on 2026-12-30

- Independent security and data reviews covered the complete migration
  runner at `6afcd1491e`. Replacing 165, 169 and 170 with 219, 223 and
  224 in the previously reviewed runner reproduces its exact bytes. The
  auth guard changed only in a comment. The offline source pin is now
  `cd6501337810c74d92b3853582624522a2d1ab464cf76ee2c3ef5bfe26a78871`.
  All eight rehearsal cases passed. This review covers only those bytes.
  Execution, shared ledger reconciliation and runtime qualification remain
  blocked. Any future execution must isolate credentials and processes,
  including the database URL in process arguments, Git fetch and reload.
- Standalone run 52728403209 passed both web test shards, typecheck,
  Bun, build and E2E. Script repairs cover the catalog fixture, the
  preflight recovery document dependency, the removed psql pipe, explicit
  test certificate identifiers and expected Python cleanup errors.
  Local checks passed 109 checkout assertions, 121 tempfile assertions,
  36 catalog and containment tests, 49 offline Python tests and the
  producer sweep with 516 triples. Rerun standalone CI on the pushed head.
  Keep the database-writing PR workflow skipped.

### Ledger recovery and receipt replay on 2026-12-31

- Standalone CI 52793151603 passed 36 jobs on `77b046f254`. The main
  tenant teardown timeout at run 52803206727 matches #15031. Three newer
  main runs including 52930678788 passed. They do not measure #9051.
- [Forward recovery](forward-ledger-recovery.md) records the ten Git
  bindings and ordering for #14440. The base guard is unchanged. Its
  fixture suite passed 330 cases including ten violations before recovery
  and ten matches afterward. Both installation orders passed in disposable
  PostgreSQL 17.6 with networking disabled. No shared access occurred.
- Migration and data integrity reviewers identified extra indexes, missing
  ledger RLS, and same-name trigger or index replacements on `73429e66d3`.
  Seven negative controls admitted drift before hardening and refused it
  afterward. Five PostgreSQL test groups passed including full postimage
  readback, duplicate refusal, concurrent locks and post-update rollback.
  The ledger fixture models the inventory. It installs a dependency subset.
  Exact shared schema, effective permissions, writer exclusion, immutable
  evidence custody, command review and tenant validation remain open.
- #11170's disposable admission fixture reproduced ordinary retry creating
  a receipt after acknowledgment. Both service entry points now reject
  that replay in the candidate. Admission and all five clock checks passed.
  After sweep without acknowledgment, the application still needs trusted
  prior-issuance evidence to distinguish retry from a new request. No
  production SQL, hosted eligibility, dispatch or resend setting changed.
  Provider copy bounds, contracting capacity and preservation of the
  receipt-time projection remain unverified.

### Main 216 and independent review on 2026-12-31

- Merged main `10b1bc8797` at `2119b34025`. Main owns 216. Moving one
  place would reuse a protected auth-mode filename for different SQL.
  The new scope migration is 218, the recovery map is 143–152 to 219–228,
  and issuance and DSAR use 229–234. Retain all former refusal identities.
  Migration review verified 27 unchanged PR bodies and all 370 base entries.
- Security and data integrity reviewers independently checked the full
  runner at `2119b34025`. Three ordinal substitutions reproduce exactly
  `09812663cde71963b0a4957b9eb8b40bcf6110d6462c542aae949d0a9f4d6c0f`.
  This pin admits offline source only. Eight rehearsal tests and 36 focused
  application tests passed. Both synthetic install orders, all five recovery
  groups and the notice admission and clock fixtures passed after the move.
- The security review reproduced a source-binding risk. Reading a mutable
  template after the status check could change the rendered SQL. A new
  substitution test failed before switching to the regular blob in the
  resolved Git tree and passed afterward. Require fresh exact-head review
  before any shared command. ADR-360 and all qualification holds still apply.

### Standalone verification on 2026-12-31

- At `c275333229` the parity suite passed 347 cases and the isolated recovery
  suite passed six groups. Standalone CI run `52946900493` failed the
  web-platform verification contract and its aggregate. The read-only DSAR
  verifier returned the expected columns in PostgreSQL but opened with
  `WITH`. Include the repository-wide SQL contract test after merging main.
- Reproduced the failure locally, then projected the four named checks in
  an outer SELECT. All 136 focused tests passed and both synthetic database
  installation orders returned the four expected names and zero violations.
  Removing one result in the fixture raised `DSAR grant drift`. No migration,
  runner, guard or shared ledger was changed by this correction.
- Standalone CI [52959043588](https://github.com/jikig-ai/soleur/actions/runs/52959043588)
  passed all 36 executed jobs at `2beaf307cf`, including type checks,
  both web-platform test shards, build and E2E. Six isolated recovery
  groups passed on that head. Security, migration and data integrity
  reviewers independently approved the offline correction. No shared
  evidence, hosted use or shipping decision follows from that review.
- Main `9218f891b0` still ends at 216. Its new inventory format needs the
  plan key in the credentialed probe list and no obsolete schema-probe
  producer exemption. After resolving the two conflicts, 179 preflight
  tests passed and the guard verified 521 producer triples. Recheck both
  commit IDs before rendering any recovery evidence.

### Backend stop and writer exclusion on 2026-12-31

- Standalone CI [52985095963](https://github.com/jikig-ai/soleur/actions/runs/52985095963)
  passed 36 jobs with five skipped at `dcfc4b8be0`. Merged main
  `b20d704578` locally at `4d03e8a80f`. Main tenant run
  [52988588386](https://github.com/jikig-ai/soleur/actions/runs/52988588386)
  passed on that base. Neither run verifies the new PR head or a recovered
  shared ledger. All 370 base migration files and 27 branch additions are
  unchanged. The parity guard matches main and its 347 cases passed.
- At `d29e22c14e`, all nine recovery tests passed on network-isolated
  PostgreSQL. Before the fix a detached writer retained a lock while
  inspection succeeded. Restart, five changes to role attributes and a
  database CONNECT change each escaped the previous receipt checks.
  Stale-evidence tests now use rollback so one missed refusal cannot
  change the input of the next case. The tests also show that denying
  login leaves a connected writer able to start another transaction.
  See [the updated recovery limits](forward-ledger-recovery.md#writer-exclusion-and-receipt-validity).
- Both synthetic install orders passed, along with 154 runner, verifier,
  issuance and grant tests, the admission fixture and five candidate clock
  checks. The ordinary runner still hashes to
  `09812663cde71963b0a4957b9eb8b40bcf6110d6462c542aae949d0a9f4d6c0f`.
  The fixtures do not qualify the hosted runner or forward retention.
- GitHub reported all five identified workflows active. No workflow was
  paused. ADR-360 still lacks a qualified deadline, worst-case scheduler
  lag, backend termination bound and independent evidence of stop across
  outages. No shared access or holder collection was attempted. The three
  #11170 source qualifications remain open. No activation or merge authority
  follows from these checks.

### Session identity and refreshed legal mirrors on 2026-12-31

- Standalone CI [52992633731](https://github.com/jikig-ai/soleur/actions/runs/52992633731)
  passed 36 jobs with five skipped at `fe9fa9da19`. Independent offline
  migration, security and integrity reviews covered that delta only. Two
  reviewers identified the same limitation with effective role identity.
  Two distinct synthetic logins using the same role produced identical
  receipt digests. Bind the session role inside the catalog digest and test
  cross-session refusal. Authentication and pooler qualification remain open.
- Main through `e4268f4027` merged at `4e9b6bc9a3`. Both disclosure copies
  retain main's personnel clarification and the conditional Codex proposal.
  Compared with the prior base, the PR adds and removes identical lines
  across all six legal files. The legal hash and mirror check and 161 focused
  tests passed. No new migration, workflow or shared access was involved.
- At `41d0ae6ddf`, the ten isolated recovery tests passed including
  rejection of a receipt from another session role. Standalone CI
  [53012739822](https://github.com/jikig-ai/soleur/actions/runs/53012739822)
  passed 36 jobs with five skipped. Main advanced to `49d3a6eca7` during
  verification. Its legal notices require regenerated checksums. Migration
  and writer workflow inventories are unchanged. Shared access remains held.

### Writer contention and mailbox replay on 2027-01-01

- Standalone CI [53032753621](https://github.com/jikig-ai/soleur/actions/runs/53032753621)
  completed on `d86ecdb5a4` with 36 successful jobs and five skipped. Main
  through `a5827b337b` merged at `5111b653d1`. All nine new contention cases
  reproduced a successful rehearsal despite a concurrent locking read.
  At `e108eba75a` all 11 isolated recovery tests passed, including refusal
  in both write modes and detection of a queued write after commit.
  Both install orders, 347 parity cases and 198 focused tests passed.
- Main through `7d7b8858e0` merged at `90ff6ad3ff`. The combined policy
  checksum passed the legal document guard. With Git diff prefixes
  normalized, the six legal files retain exactly the same PR additions
  and removals. All 370 base migration files and 27 additions match
  `d86ecdb5a4`. Main ends at 216. Keep 217 free. The runner and parity
  guard are unchanged. All five inventoried workflows were active.
- [Writer exclusion](forward-ledger-recovery.md#writer-exclusion-and-receipt-validity)
  still requires independent enforcement through verification. ADR-360
  remains a no-go. The tested locks expire at transaction end. They supply
  no operation deadline, worst-case scheduling or backend stop bound,
  revocation evidence or independent observation during outages.
- The isolated mailbox projection test passed at `90ff6ad3ff`. Later web
  admission exported the replacement notice and missed the deleted one.
  The original receipt and its preserved projection remain unverified.
  The [source checks](../../plans/2026-10-26-fix-codex-notice-rights-and-retention-plan.md#source-qualification--2026-11-28-11170)
  still lack approved all-copy bounds for the exact archive and vault
  targets and verified contracting capacity for the specific workspace.
  Terms acceptance, invitation and founder decisions alone cannot supply
  that binding. No shared access, provider dispatch or resend occurred.

### Independent locking review and main refresh on 2027-01-01

- Standalone CI [53155458761](https://github.com/jikig-ai/soleur/actions/runs/53155458761)
  passed 36 jobs with five skipped at `731b9a106e`. Independent security,
  migration and data integrity reviewers found no blocking defect in
  `e108eba75a` at that head. This was static review of the locking change.
  The [recovery notes](forward-ledger-recovery.md#writer-exclusion-and-receipt-validity)
  now distinguish existing lock holders from later arrivals.
- Merged main `daba836ec7` at `25782630b2`. All 370 base migration files
  and 27 additions match the previous head. The ten historical blobs
  still map to 219–228 and 217 stays unused. The parity guard matches main.
  The PR runner is unchanged from `731b9a106e`. GitHub reported all five
  workflows in the dev credential inventory active. Main's
  [tenant](https://github.com/jikig-ai/soleur/actions/runs/53165485352)
  and [drift](https://github.com/jikig-ai/soleur/actions/runs/53178969911)
  runs succeeded on that base before recovery. Neither verifies the PR.
- An in-memory change to `ACCESS EXCLUSIVE` passed the original queued
  writer test. The new third-connection check caught it on the ledger.
  With the committed SQL, 11 isolated recovery tests, both installation
  orders, 347 synthetic parity cases and 200 focused Vitest tests passed.
  ADR-360 and external exclusion remain unqualified. No shared inspection,
  rehearsal, execution, verification or runner operation took place.
- The five candidate clock checks and health admission fixture passed.
  The synthetic mailbox test again lost the original notice on later web
  admission. The [customer DPA register](../../../legal/customer-dpa-register.md)
  records zero executed rows. The available records still supply neither
  the workspace contracting capacity nor a preserved receipt-time projection.
  No approved all-copy bound was identified for the R2 archive or GCS vault.
  Hosted archive, authenticated renewal, forward retention, resend status
  and admission remain held. No dispatch or resend occurred.

### Ledger access and qualification evidence on 2027-01-01

- Standalone CI [53200220881](https://github.com/jikig-ai/soleur/actions/runs/53200220881)
  passed 36 jobs with five skipped at `c328a42092`. Merged main
  `a9ba46d849` at `a995fdcd39`. The migration directory matches the prior
  PR head byte for byte, including 370 base files and 27 additions.
  The renderer verified the ten 143–152 blobs at 219–228. Slot 217 is free.
  The parity guard matches main and the ordinary runner is unchanged.
- GitHub reported all five inventoried workflows active. Main
  [tenant integration](https://github.com/jikig-ai/soleur/actions/runs/53203058291)
  passed at `a9ba46d849`. The latest observed
  [drift run](https://github.com/jikig-ai/soleur/actions/runs/53178969911)
  passed at `daba836ec7`. Both precede any shared recovery.
- The offline inspection accepted five simulated ledger grants despite
  the 178 row. At `31aea2a687` it refused all five, including a column
  grant through role inheritance and one through PUBLIC. The
  [writer inventory](forward-ledger-recovery.md#writer-exclusion-and-receipt-validity)
  now covers replay of 174. The earlier locking reviews predate this change.
  All 12 isolated recovery tests, both installation orders, 347 synthetic
  parity cases and 42 focused Vitest tests passed. The sandbox blocked
  the register test's Bash subprocess on the first attempt. The same
  suites passed with subprocess access.
- The customer register guard reported zero records and zero admissible
  bindings. The [qualification checks](../../plans/2026-10-26-fix-codex-notice-rights-and-retention-plan.md#source-qualification--2026-11-28-11170)
  still lack a verified workspace contract and processing role, approved
  all-copy bounds for the archive and vault, and an original mailbox
  receipt linked to a preserved projection. The synthetic replay again
  returned only the replacement notice. All five candidate clock checks
  and health admission passed on isolated PostgreSQL.
- ADR-360 and external writer exclusion remain open. No shared inspection,
  rehearsal, execution, verification or runner operation occurred. Keep
  #14440 and #11170 open, provider dispatch and resend disabled, the
  companion local and #9051 in draft with auto-merge off.

### Source admission after #15127 on 2027-01-02

- Standalone CI [53208828008](https://github.com/jikig-ai/soleur/actions/runs/53208828008)
  passed 36 jobs with five skipped at `b7af5262b3`. With explicit scope
  approval, merged main `af00a58d76` at `c2a280f57e`. Only 217 up and down
  and 198 down changed in the migration directory. All three match #15127.
  Verified all 372 base files, all 27 unchanged PR additions and all ten
  historical blobs at 219–228. Both suite inventories retain both branches'
  entries. The parity guard matches main and the PR runner is unchanged.
- The previous renderer refused the new base in all four modes. The
  [new source checks](forward-ledger-recovery.md#provenance-and-dependency-order)
  require 217 and reject changes to either migration directory even when
  forward files match. The synthetic ledger refused a missing or hashless
  217. All 14 recovery tests, both installation orders, 347 synthetic
  parity cases and 54 focused Vitest tests passed. The parity fixtures
  required writable temporary storage and the register test needed Bash
  subprocess access. The earlier independent reviews predate these changes.
- All five scheduled dev credential workflows were active. The latest
  observed [tenant integration](https://github.com/jikig-ai/soleur/actions/runs/53262437127)
  at `af00a58d76` and [drift check](https://github.com/jikig-ai/soleur/actions/runs/53258847904)
  at `fa5e79e053` passed on main before recovery. ADR-360 and external
  writer exclusion remain unqualified. No shared access, rehearsal,
  execution, verification or runner operation occurred.
- All five candidate clock checks and health admission passed in isolation.
  Later web admission still returned only the replacement notice. The
  register guard found zero records and zero admissible bindings. The
  [source requirements](../../plans/2026-10-26-fix-codex-notice-rights-and-retention-plan.md#source-qualification--2026-11-28-11170)
  for workspace contracting capacity, all-copy deletion bounds and a
  preserved projection linked to the original receipt remain unmet. Keep
  dispatch and resend held, the companion local and #9051 in draft.
