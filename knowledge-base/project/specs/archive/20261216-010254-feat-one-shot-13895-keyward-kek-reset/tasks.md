# Tasks: keyward label KEK reset (`reset-label`, #13895)

Plan: [2026-12-15-feat-keyward-kek-reset-plan.md](../../../plans/2026-12-15-feat-keyward-kek-reset-plan.md)
Decision ledger: [decision-challenges.md](./decision-challenges.md)

## Phase 1: TDD Test Scaffolding (RED)

- [x] 1.1 Extend `MemStorage.holdTransactions(n)` in `apps/keyward/worker/test/helpers.js` backward-compatibly to return `{ at(k) }` so bidirectional concurrent transaction commit orders can be released deterministically.
- [x] 1.2 Add failing unit tests in `apps/keyward/worker/test/policy.test.js` for:
  - [x] 1.2.1 `decideAdmin` allowing `"reset-label"` for `role: "full"` and refusing `role: "lock"` with `403 key_role`.
  - [x] 1.2.2 `validateResetLabel` accepting `expect_kek_version` `>= 1` safe integers and `null`, rejecting `0`, `-1`, floats, strings, `undefined`, `NaN`, `MAX_SAFE_INTEGER + 1`; accepting omitted or `1..200`-char non-blank `reason` and rejecting `""`, whitespace-only, `201`-char, non-string, and control/format/line-separator/surrogate chars (`\n`, `\x1b`, `\x7f`, `\u2028`, `\u202e`).
  - [x] 1.2.3 `decideResetLabel` covering `409 no_kek` (before version check), `409 kek_version_mismatch`, normal `v1 -> next 2`, orphan-`"kek"` (`hasKekKey && !meta`, `expectKekVersion: null -> next 2`), `kek_missing` (`meta.has_kek && !hasKekKey`), and non-regressing `meta.next_kek_version`, including an anti-vacuity refusal-table length assertion.
- [x] 1.3 Add failing Durable Object integration tests in `apps/keyward/worker/test/label-do.test.js` for:
  - [x] 1.3.1 Happy path `POST /v1/admin/reset-label` returning `200 { reset: true, previous_kek_version, next_kek_version }`, deleting `"kek"` and `"window"`, preserving `"recovery"` and `"release_log"`, keeping `handleStatus` JSON schema unchanged (no `next_kek_version` field exposed), `/v1/window-open?label=prd` returning `{ open: false }`, old host `/v1/release` returning `401 not_enrolled`, and `isEnrollRetry` returning `409 no_window`.
  - [x] 1.3.2 Full re-enrollment cycle (`v1 -> reset-label -> window(expect_kek:false) -> enroll(v2) -> release` with distinct passphrase `P2 !== P1`, plus second cycle `v2 -> v3`), `kek_missing` recovery, orphan-`"kek"` recovery, and post-reset `ack-recovery` clearing `/health` degradation.
  - [x] 1.3.3 Global lock independence (`reset-label` succeeds `200` while globally locked via `lock --lock-key` and while `_control` is unreachable with `register_failed` emitted).
  - [x] 1.3.4 Auth, role, origin, v1-canonical, expiry, label-mismatch, control-char `reason`, double-reset `409 no_kek`, and replay refusals all verifying zero storage mutation (`s.writes` unchanged) and unconsumed nonces on refusal.
  - [x] 1.3.5 Deterministic bidirectional races via `holdTransactions(2)` `{ at(k) }`: duplicate same-nonce `reset-label` (`200` + `409 nonce_replay`), distinct-nonce concurrent `reset-label` (`200` + `409 no_kek` with loser nonce unconsumed), `window` + `reset-label` in BOTH commit orders (`window`-first AND `reset-label`-first, both nonces preserved), `release`-first + `reset-label` (`reset-label` still commits `200`), `reset-label`-first + `release` (`release` aborts `503 conflict`), `enroll`-first + `reset-label` (`409 kek_version_mismatch`), and `s.failTx = true` rollback (`500 internal`, `s.snapshot()` unchanged, no `event: "admin"` emitted).
- [x] 1.4 Add failing telemetry tests in `apps/keyward/worker/test/telemetry.test.js` verifying `"admin_reason"` in `extra` (capped at 200 chars, never in `tags`), unthrottled `event: "admin"` emission for `op: "reset-label"`, refusal paths never emitting `body.reason`, `source_ip` absent on `reset-label`, and zero leakage of KEK, passphrase, `R`, `age_r`, or `host_pub` across `enroll -> release -> reset-label -> enroll`.
- [x] 1.5 Add failing CLI tests in `apps/keyward/worker/test/admin-cli.test.js` (and lockstep `HELP` regex update at `:1198`) and post-reset `windowLineCore` tests in `apps/keyward/worker/test/keyward-window-line.test.js`:
  - [x] 1.5.1 `parseArgs`/`resetLabelBody` exit-64 validation (missing/invalid `--label`, missing/invalid `--expect-kek-version` including `"0"`, `"01"`, `"1e2"`, `"-1"`, `"abc"`, `"9007199254740992"`, invalid `--reason` including empty/blank/201-char/control-char; `"1"` -> `1` and `"none"` -> `null`) before `KEYWARD_URL`, key reads, TTY, or network.
  - [x] 1.5.2 `resetLabelCore` tests: `refuseInterceptionEnv` blocking proxy/extra-CA/debugger/preload env & execArgv, attended `"reset <label>"` confirmation (rejecting bare `"<label>"`), `withRotationHint` on POST only (exit 3 with `PROMOTE_CMD` hint on `401 signature` without calling `status`), malformed 200 POST body, post-reset `status` read-back pass/fail/missing/duplicate/error/field-mismatch with CTO H8 closed formatters (non-null `window` object, control-char `host_key_fp`, empty stdout on exit 1, never advising re-run of `reset-label`), unacked-recovery stderr warning, and injected `SignalSource` tests for `SIGINT` at prompt (`"nothing sent"`), during POST (held until POST settles, exit 130, empty stdout), and during `status` read-back (exit 130, empty stdout, `"already returned 200"` — never `"nothing sent"`).
  - [x] 1.5.3 `keyward-window-line.test.js` verifying `windowLineCore` output after `reset-label` both with acked recovery (no `--expect-kek`, no `--discard-unacked-recovery`) and unacked recovery (adds `--discard-unacked-recovery`).

## Phase 2: Worker Policy, Label DO, and Telemetry (GREEN)

- [x] 2.1 Update `apps/keyward/worker/src/policy.js`:
  - [x] 2.1.1 Add `"reset-label"` to `LABEL_SCOPED_ADMIN_OPS` (preserving Guard 3 lexical closed set — zero bare or hyphen-delimited `kek` tokens).
  - [x] 2.1.2 Add `REASON_UNSAFE_RE = /[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\p{Cs}]/u` and export pure `validateResetLabel` and `decideResetLabel`.
- [x] 2.2 Update `apps/keyward/worker/src/telemetry.js`:
  - [x] 2.2.1 Add `"admin_reason"` to `EXTRA` (never `TAGS`).
- [x] 2.3 Update `apps/keyward/worker/src/label-do.js`:
  - [x] 2.3.1 Add private (unexported) `NonceReplay`, `TxRefusal`, `prepareNonce(txn, a)`, and `recordNonce(txn, a)` after `handleAckRecovery` (never inside `handleRelease`, keeping `LABEL_DO_EXPORTS = {"handleLabel"}` and `static.test.js:30-36` intact); prune with `exp < a.now`.
  - [x] 2.3.2 Wire `recordNonce(txn, a)` and `NonceReplay` catch (`409 nonce_replay`) into `handleWindow` and `handleAckRecovery` inside `s.transaction`.
  - [x] 2.3.3 Implement private `handleResetLabel(state, env, label, sig, bodyText)` with `authorizeAdmin`, `a.body.label !== label` check, `validateResetLabel`, single atomic `s.transaction` (`prepareNonce` first -> `decideResetLabel` -> throw `TxRefusal` on refusal -> delete `"kek"` & `"window"`, put reset `meta` with monotonic `next_kek_version`, put merged `nonces`, leave `"recovery"` & `"release_log"` untouched), post-commit `fingerprint(prevHostPub)`, best-effort `registerLabel(state, env, label)`, unthrottled `event: "admin", op: "reset-label"` emit (no `source_ip`), and `200 { reset: true, previous_kek_version, next_kek_version }`.
  - [x] 2.3.4 Delegate `case "reset-label": return handleResetLabel(state, env, label, sig, bodyText);` inside `handleLabel()` with zero inline `refused(...)` calls (preserving `apps/keyward/host/internal/wire/reasons_test.go`).
  - [x] 2.3.5 Update `handleEnroll()` to read `meta?.next_kek_version` when `!hasKek` so post-reset re-enrollment mints the monotonic next `kek_version`.

## Phase 3: Operator CLI (`apps/keyward/bin/keyward-admin.ts`) (GREEN)

- [x] 3.1 Import `LABELS` from `../worker/src/config.js` and `LABEL_RE`, `validateResetLabel` from `../worker/src/policy.js`; add `"reset-label": { label: "value", "expect-kek-version": "value", reason: "value" }` to `COMMAND_FLAGS`.
- [x] 3.2 Add strict zero-`any` types & helpers (`isRecord`, `ResetLabelBody`, `ResetLabelResponse`, `ResetLabelDeps` with TSDoc) and export `resetLabelBody()` wired into `parseArgs()` without mutating `flags`.
- [x] 3.3 Export `resetLabelCore(deps)` with `refuseInterceptionEnv`, `remoteJson(body)` stderr summary and destructive/no-PII warning, phase-split `withSignalCleanup` (Phase A: `attend("reset <label>")` + `defer(POST)` with `"nothing sent"`; Phase B: post-reset signed `status` read-back with `"already returned 200"`), `isRecord(res) && res.reset === true` assertion, 6-field read-back verification using closed CTO H8 formatters, unacked-recovery stderr warning, and `remoteJson(res)` on stdout only on verified match.
- [x] 3.4 Wire `resetLabelCmd(flags, tty)` (wrapping POST only in `withRotationHint`) into `main(argv, { tty })` and update `HELP` (after `ack-recovery`, naming KEK deletion, warning no PII/secrets in `--reason`, no `/zone/i`, outside `Agent-safe:` first sentence, included in attended typed-answer parenthetical).

## Phase 4: Documentation, ADR-341 Amendment, C4 Model, and Ledger

- [x] 4.1 Update `apps/keyward/README.md`:
  - [x] 4.1.1 Update command table and `## Operating` (preserving `admin-cli.test.js` anchors at `:4495, 4520-4565`).
  - [x] 4.1.2 Add Phase 1 vs Post-slice C break-glass runbook (compromise sequence `lock -> status -> reset-label -> destroy old host -> arm -> keyward-window-line -> replace -> ack-recovery`, R1 add-only LUKS2 old-`P` keyslot residual, B-3 `#13891` unavailable state & tester template cross-ref, `--reason` no-PII/no-secrets Sentry 90d retention warning, and shared 6-minute `keyward-release` cooldown note).
  - [x] 4.1.3 Update §Triage `- **\`deploy_mismatch\`**` single line for planned `worker/src/*.js` merges (preserving `/config\.js\` rotation PR[^]*expected/` for `admin-cli.test.js:4561-4562`) with resolve-never-archive guidance.
- [x] 4.2 Amend `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md` (`amended_by` frontmatter + `## Amendment 2026-12-15: label KEK reset (reset-label, #13895)`).
- [x] 4.3 Update `knowledge-base/engineering/architecture/diagrams/model.c4` (`founder -> cloudflare` edge verb list at line 982) and regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `scripts/regenerate-c4-model.sh`.
- [x] 4.4 Update `scripts/encryption-posture-ledger.json` (`keyward.durable_objects` `does_not_defend` clause).

## Phase 5: Verification & Guard Checks

- [x] 5.1 Run Worker unit/integration suite: `bun test apps/keyward/worker/`
- [x] 5.2 Run Guard 3 check: `bash apps/keyward/infra/main.test.sh --guard3-only`
- [x] 5.3 Run Go host reason-census parity check: `cd apps/keyward/host && go test ./internal/wire -run TestWorkerReasons`
- [x] 5.4 Run Sentry alert op-contract check: `pnpm --dir apps/web-platform exec vitest run test/sentry-keyward-alerts-op-contract.test.ts`
- [x] 5.5 Run C4 syntax, render, and parity checks: `pnpm --dir apps/web-platform exec vitest run test/c4-code-syntax.test.ts test/c4-render.test.ts && bash plugins/soleur/test/c4-count-parity.test.sh`
- [x] 5.6 Run encryption posture ledger lint: `python3 scripts/lint-encryption-posture.py`
- [x] 5.7 Verify `git diff` confirms slice C (`never-downgrade`) is NOT activated (CPO condition C2) and `apps/keyward/infra/main.test.sh` is unmodified (CTO T1).
