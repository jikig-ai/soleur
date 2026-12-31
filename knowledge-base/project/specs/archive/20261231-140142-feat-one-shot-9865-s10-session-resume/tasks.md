# Tasks — `feat-one-shot-9865-s10-session-resume` (Stage-0 Spike S10, `#9865`)

Derived from finalized, deepened plan [2026-12-31-feat-s10-session-resume-spike-plan.md](../../../plans/2026-12-31-feat-s10-session-resume-spike-plan.md) (`Ref #9865` per CTO Ruling `T6` — `#9865` stays OPEN pending uncontended Phase-B `S10-3`/`S10-7` run; `ADR-355` stays `status: proposed`; `#9842`, `#9854`, `#9773`, and `#14404` stay OPEN; `$0.00` incremental spend).

## Phase 0: Lock Pre-Run Numeric Criteria in `ADR-355` (Before Live Execution)

- [x] **0.1** Edit `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` to add `#### Spike S10 (#9865) — Locked Pre-Run Criteria (Ruled by CTO Agent, 2026-12-31, Items T1–T5)` locking `S10-1`–`S10-7` verbatim while keeping `status: proposed` and `#9842`/`#9854`/`#9773`/`#14404`/`#14941` OPEN.
- [x] **0.2** Commit the `ADR-355` pre-run criteria lock commit **before** running `run-s10-live.ts` (`AP-021`).

## Phase 1: Quarantined `runsc` Pin, Resume Contract Engine, & Evaluator (TDD RED -> GREEN)

- [x] **1.1** Write failing offline Vitest suites first (`cq-write-failing-tests-before`):
  - `apps/web-platform/test/s10-session-resume-spike/boundary-guard.test.ts` (Guard 1: Scan 1 `>= 50`, Scan 2 `>= 9`, `edge.runtime === false` clause-level `import type` for SDK across S10, `edge.runtime === true` restricted strictly to `session-resume-bench.ts`, `source-scan.ts` restricted strictly to `boundary-guard.test.ts`, 5-row mutation matrix with no column-0 `import` in SDK fixtures)
  - `apps/web-platform/test/s10-session-resume-spike/resume-contract.test.ts` (Guard 2: 4 scenarios, `'batched'` + `'eager'` flush, `mirror_error`-before-`SIGKILL`, trailing-newline vs truncated JSONL, missing vs empty Node-2 dir, `applyPrefillGuard({ dir, sessionStore })`, durable `_toolOrphanResetPending` + dual clear points, `persona: "support"`, `ADR-068` AC8, `<= 500 ms` ephemeral gate cancel + `ADR-309` durable preservation, `>= 10` cross-tenant mutations w/ distinct codes + `CLAUDE_CODE_PROJECT_DIR_NAME` collision + `listSubkeys` timeout, `deleteSession` subkey cascade, 3-state `DeployDrainCoordinator` active-window quiesce-before-replication assertion)
  - `apps/web-platform/test/s10-session-resume-spike/s10-evaluator.test.ts` (Guard 3: `S10-1`–`S10-7` thresholds, CTO T2 two-stage selection, `S10_DEFAULT_HOST_PARITY_CAVEATS` `<= 240` schema pin, `S10_REPORT_SCHEMA.superRefine`, `tightMarginChecks` -> `requires_cpx32_verification`, CLO C2 recursive redaction incl. `/data/tmp/...`, `/home/...`, IPv4, compressed/full IPv6, tokens, emails, control chars, `try/finally` `WeakSet` DAG unwind in both redactor & canonicalizer, `disclosed_as: "not-publicly-claimed"`)
  - `apps/web-platform/test/s10-session-resume-spike/runsc-pin-and-bench.test.ts` (`runsc` + `PINNED_GVISOR_HELPER_SHA256` `O_NOFOLLOW` pin, device-free OCI, `/claude-config` mount validation, `extraReadOnlyMappedBinds`, rootless `create` ban, `bigint` `statfsSync` guard, `parseS10CliArgs`, mock UDS Anthropic SSE server prefill-400 + wire continuity + `stop_reason: "tool_use"` parked hold, phase-shifted multi-encoding canary scanner)
- [x] **1.2** Implement `apps/web-platform/test/s10-session-resume-spike/runsc-pin.ts` (zero `SENTRY` in SHA-256 constants, zero `REPO_ROOT`/`--show-toplevel`, zero literal `"/tmp"` in `mkdtemp*`, owning `rmSync`, `charCodeAt()` checks, commented `catch` blocks).
- [x] **1.3** Implement `apps/web-platform/test/s10-session-resume-spike/resume-contract.ts` (clause-level `import type` for SDK types; `TenantScopedSessionStore`, per-socket server-side tenant-bound `RemoteSessionStoreRpcBridge`, `validateTenantClaudeConfigDir`, `probeTranscriptTail`, `ControlPlaneResumeCoordinator`, `ApprovalGateLifecycleManager`, 3-state `DeployDrainCoordinator`, phase-shifted multi-encoding canary scanner).
- [x] **1.4** Implement `apps/web-platform/test/s10-session-resume-spike/s10-evaluator.ts` (`S10_THRESHOLDS`, `S10_EXPECTED_CHECK_FLOOR = 7`, `S10_REPORT_SCHEMA.superRefine`, `S10_DEFAULT_HOST_PARITY_CAVEATS`, `checkUpperTight` fail-closed on breaches per CTO `T6`, CTO T1–T6 selection & deploy/drain/OpenCode metadata, CLO C2 redactor + canonical sorted-key `{ canonicalJson, sha256 }`).
- [x] **1.5** Run offline unit tests (`cd apps/web-platform && ./node_modules/.bin/vitest run test/s10-session-resume-spike/`) and verify GREEN (`4/4` suites, `22/22` tests).

## Phase 2: Live `$0.00` Four-Scenario Harness & Census Registration

- [x] **2.1** Implement `apps/web-platform/test/s10-session-resume-spike/session-resume-bench.ts`
- [x] **2.2** Implement `apps/web-platform/test/s10-session-resume-spike/run-s10-live.ts`
- [x] **2.3** Edit `apps/web-platform/test/helpers/real-sdk-files.ts` to add narrow data-only S10 census rows: `"test/s10-session-resume-spike/session-resume-bench.ts"` (`class: "unshimmed"`) and `"test/s10-session-resume-spike/boundary-guard.test.ts"` (`class: "no session"`).

## Phase 3: Live `$0.00` Execution on Real dm-crypt `ext4` & Verbatim Results Recording

- [x] **3.1** Executed `run-s10-live.ts` (`s10-local-ext4-v3`) on verified dm-crypt `ext4` (`0xef53`) with pinned rootless `runsc` (`loadavg 44.61->26.85`); obtained CTO Ruling `T6` (Option B: keep `#9865` OPEN pending uncontended Phase-B run at `1-min loadavg < 8.0`).
- [x] **3.2** Captured verbatim `S10_CONFORMANCE_VERDICT=FAIL S10_CONFORMANCE_SHA256=17e32b4704d87b5c13e40b57892f0038363c2735573c90653ae2a6b8b6b4a68d PASSED=5/7` and `0/0/0/0` teardown without altering `S10_THRESHOLDS` post-run.
- [x] **3.3** Created `knowledge-base/project/s10-session-resume-results.md` with verbatim Phase-A scoreboard, 4-mechanism comparative matrix, `#13173` actual physical write-path disclosure, CPO `UX-1`–`UX-6` & COGS scorecard, CLO Stage-1/Stage-2/3 compliance matrix (symbol anchors only), Two-Tier Deploy/Drain Contract, OpenCode `opencode.db` out-of-scope note, and local-vs-`cpx32` hardware-parity caveats.
- [x] **3.4** Updated `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`Spike S10 (#9865)` Phase-A append-only post-run summary + Stage-0 Spike Status Summary + Cost/NFR/Threat T13 summaries), preserving `status: proposed` and keeping `#9865`/`#9842`/`#9854`/`#9773`/`#14404` OPEN (`Ref #9865`).

## Phase 4: Verification & Repo-Wide Gate Battery

- [x] **4.1** Run offline S10 + all 10 sibling boundary guards + repo-wide containment + census + ESLint ratchet tests (`8/8` suites, `58/58` tests + all `10/10` sibling boundary guards green).
- [x] **4.2** Run typecheck & ESLint (`tsc --noEmit --incremental false` exit `0`, both ESLint configs exit `0`).
- [x] **4.3** Run governance & repo lints (`fixture-env-adoption.test.sh`, `lint-trap-tempfile-ownership.py`, `lint-infra-no-human-steps.py`, `lint-guard-contract.py`, `technical-ruling-gate.sh --branch`, `c4-count-parity.test.sh`, `markdownlint-cli2` all exit `0`).
- [x] **4.4** Verify `git diff --name-only origin/main...HEAD` stays 100% within quarantine scope and rely on CI's required `test` check on the pushed head for full repo regression coverage.
