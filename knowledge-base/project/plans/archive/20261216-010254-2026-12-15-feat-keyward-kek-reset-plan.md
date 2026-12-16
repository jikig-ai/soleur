---
title: "feat: keyward admin operation to reset a label's KEK (KEK-lost break-glass)"
type: feat
date: 2026-12-15
slug: feat-keyward-kek-reset
branch: feat-one-shot-13895-keyward-kek-reset
issue: 13895
closes: 13895
priority: p2-medium
domain: engineering
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
lane: cross-domain
---

# feat: keyward admin operation to reset a label's KEK (KEK-lost break-glass)

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-15
**Sections enhanced:** Proposed Solution, Files to Edit, Implementation Phases, Observability, Guard Contract, Scope Check, Acceptance Criteria, Test Scenarios, Sharp Edges
**Research & review agents used:** `soleur:engineering:cto` (T1–T5 rulings), `soleur:product:cpo` (sign-off C1–C2), `soleur:legal:clo` (`gdpr-gate` + compliance), `soleur:operations:coo`, `soleur:product:spec-flow-analyzer`, `soleur:engineering:review:typescript-reviewer`, `soleur:engineering:review:code-simplicity-reviewer`, `soleur:engineering:review:architecture-strategist`, `soleur:engineering:review:security-sentinel`, `soleur:engineering:review:data-integrity-guardian`, `soleur:engineering:review:observability-coverage-reviewer`

### Key Improvements

1. **Class-level atomic nonce recording across all label-DO admin writers (`label-do.js`):** Extracted a private unexported `prepareNonce`/`recordNonce` helper used inside `s.transaction` by `handleResetLabel`, `handleWindow`, and `handleAckRecovery`, closing the bidirectional concurrent nonce-clobber race (`window`/`ack-recovery` committing after `reset-label` could otherwise erase `reset-label`'s recorded nonce).
2. **Single-transaction `handleResetLabel` (eliminates unreachable `NonceReplay` ordering bug & release-race abort):** Because `handleResetLabel` makes zero `_control` subrequests before commit (CTO T3), running `prepareNonce` (first) + `decideResetLabel` directly inside ONE `s.transaction` (throwing a private `TxRefusal` before any write so `MemStorage.writes` stays `0`) guarantees same-nonce concurrent requests hit `409 nonce_replay`, different-nonce races hit `409 no_kek`/`409 kek_version_mismatch`, and a racing `/v1/release` updating `last_counter` never aborts KEK revocation.
3. **Phase-split `withSignalCleanup` in `keyward-admin.ts`:** Bounded the `"nothing sent"` signal handler strictly to `attend` + `defer(POST)`, then wrapped post-reset `status` read-back in a second signal handler stating that `reset-label` already returned 200 (KEK deleted; do NOT re-run `reset-label`; run `keyward-admin status`), closing an AP-021 honesty defect where Ctrl-C during `status()` would have printed `"nothing sent"` after KEK deletion.
4. **Hardened CLI boundary (`keyward-admin.ts`):** Added `refuseInterceptionEnv(env, execArgv)` inside `resetLabelCore`, rejected control/format/line-separator characters (`/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\p{Cs}]/u`) on `--reason` in `policy.js` `validateResetLabel` (imported by `keyward-admin.ts` to prevent CLI/Worker drift and Sentry log/terminal injection), printed the planned request summary via `remoteJson(body)`, enforced zero new `any` types (`isRecord` + strict `unknown` narrowing), and pinned closed CTO H8 field predicates for all 6 read-back fields.
5. **Deterministic bidirectional race harness (`helpers.js`):** Extended `MemStorage.holdTransactions(n)` backward-compatibly to return `{ at(k) }` so `label-do.test.js` deterministically exercises BOTH commit orders (`window`-first and `reset-label`-first; `release`/`enroll`-first and `reset-label`-first) plus `s.failTx = true` atomic rollback.
6. **Canonical 7-layer Observability & live `uptime-alerts.tf` alignment:** Replaced non-canonical layer names with Soleur's canonical layer citations (`sentry-correlation`, `pino` WARN `verdictLog` -> `vector`, `Sentry monitor`), corrected `keyward_health` cadence to `180s` (`180s` confirmation), split Failure Mode 3 (`register_failed` vs CLI-only read-back mismatch), and set `discoverability_test.command` to `curl -fsS --max-time 10 https://keyward.soleur-keyward.workers.dev/health` (`expected_output: '"status":"ok"'`) for reliable bwrap Check 10 execution.

### New Considerations Discovered

- `apps/keyward/worker/test/admin-cli.test.js` pins multiple exact `HELP` and `README.md` anchors beyond line 1198 (`:4561-4562` `deploy_mismatch` single line, `:4472` `window` entry ordering, `:4451` no `/zone/i`, `:1185-1188` & `:4485-4492` `Agent-safe:` first sentence, `:1217-1221` no extra `--promote` literal, `:4495, 4520-4565` README anchors).
- `telemetry.js:101` fingerprints per `(event, reason, label)` without `op`, so running `reset-label` and `window` on the same label within 6 minutes shares the `keyward-release` notification cooldown (both events still land in Sentry; documented in `README.md`).
- Cut YAGNI `kek_version_overflow` branch and deduplicated `next_kek_version` to two lines; pinned the exact closed authenticated refusal token set (`label`, `expect_kek_version`, `reason`, `no_kek`, `kek_version_mismatch`, `nonce_replay`).

## Overview

Add an authenticated, operator-typed, label-scoped admin operation (`reset-label`) to the keyward Cloudflare Worker (`apps/keyward/worker/src/`) and `keyward-admin` CLI (`apps/keyward/bin/keyward-admin.ts`) so a label whose KEK is lost (`500 kek_missing`) or compromised can be reset and re-enrolled with fresh key material through an `expect_kek: false` enrollment window.

This fulfills CTO ruling R3 from the keyward slice B-1a plan review (ADR-341 Amendment 2026-12-10, `#13762`) and closes the **slice C gate** (`#13620`): slice C's `never-downgrade` posture must not be switched on until a lost or compromised KEK has a verified path back to automated keyward unlock.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform — this plan edits no Next.js/React code; only runs the existing cross-artifact Vitest contract `apps/web-platform/test/sentry-keyward-alerts-op-contract.test.ts` to verify keyward Sentry alert routing remains intact)

## Research Insights

### Premise Validation (Phase 0.6)

- **Cited issues verified via `gh issue view`:** `#13895` is `OPEN` (target issue); `#13762` is `CLOSED` (slice B-1a/B-1b/B-2/B-3 landed; cited for CTO ruling R3); `#13620` is `OPEN` (parent keyward / git-data NBDE unlock epic; `#13895` is its slice C gate). Related B-2 operator tracker `#14171` (`O3-O7`) is `OPEN`, meaning `prd` is not yet enrolled on live keyward; pre-existing keyward legal tracker `#14146` is `OPEN` (unchanged by `#13895`).
- **Cited files and symbols verified on `origin/main`:**
  - `apps/keyward/worker/src/policy.js`: `LABEL_SCOPED_ADMIN_OPS = ["window", "ack-recovery"]`, `decideRelease`, `decideEnroll`, `decideAdmin`, `decideWindow`, `validateWindow`.
  - `apps/keyward/worker/src/label-do.js`: `handleLabel`, `handleRelease` (returns `500 kek_missing` when `kek` absent/malformed), `handleEnroll` (`hasKek ? meta.kek_version : 1`, refuses `expect_kek: false` when `has_kek` is true with `409 kek_exists`), `handleWindow`, `handleAckRecovery`, `handleStatus`.
  - `apps/keyward/worker/src/index.js`: derives `/v1/admin/${op}` routes directly from `LABEL_SCOPED_ADMIN_OPS`.
  - `apps/keyward/worker/src/telemetry.js`: `TAGS = ["event", "reason", "label"]`, `EXTRA = ["boot_id", "source_ip", "counter", "kek_version", "op", "key_role", "host_key_fp", "count", "discard_unacked_recovery"]`, `PAGING` includes `"admin"`.
  - `apps/keyward/bin/keyward-admin.ts`: imports `LABEL_SCOPED_ADMIN_OPS` so `adminRequest()` binds `label` into `canonical()`; `COMMAND_FLAGS`, `parseArgs`, `windowCore`, `ackRecoveryCore`, `promoteCore`, `refuseInterceptionEnv`, `withRotationHint`, `withSignalCleanup`, `remoteJson`, `cappedRemoteJson`, `sanitizeRemote`, `HELP`.
  - `apps/keyward/bin/keyward-window-line.ts`: `decideFlags()` reads `entry.has_kek` and `entry.recovery.acked`; already omits `--expect-kek` when `has_kek === false` and includes `--discard-unacked-recovery` before `--pin-ipv4` when `recovery.acked === false`.
  - `apps/keyward/infra/main.test.sh` (Guard 3): scans every `worker/src/*.js` other than `label-do.js` with `re.search(r"(?<![A-Za-z0-9_$])kek(?![A-Za-z0-9_$])", t, re.I)`. Because `-` is not in `[A-Za-z0-9_$]`, placing `"reset-kek"` in `policy.js` would fail Guard 3 (`policy.js: touches kek outside label-do.js`); `"reset-label"` passes with zero changes to Guard 3 (CTO T1).
  - `apps/keyward/host/internal/wire/reasons_test.go`: scans `label-do.js` (`handleLabel`, `handleRelease`, `handleEnroll`), `policy.js` (`decideRelease`, `decideEnroll`, `controlRefusal`), and `index.js`. Adding `case "reset-label": return handleResetLabel(...)` in `handleLabel` introduces no new host-path refusal reason.
  - `apps/web-platform/test/sentry-keyward-alerts-op-contract.test.ts`: asserts exact Worker event set `["admin", "clone_evidence", "control_unreachable", "enroll", "refusal", "release"]`. Emitting only `event: "admin"` and `event: "refusal"` reuses existing Sentry alert rules with zero Terraform changes.
  - `apps/keyward/worker/test/admin-cli.test.js`: pins exact `HELP` and `README.md` anchors (`:1185-1188`, `:1198`, `:1217-1221`, `:4451`, `:4472`, `:4485-4495`, `:4520-4565`); must be preserved/updated in lockstep.
- **ADR corpus check:** `ADR-341` (with Amendments 2026-12-08, 2026-12-09, 2026-12-10, 2026-12-14) explicitly requires `#13895` under `Break-glass split (R3)`. No ADR rejects a label-reset admin operation.
- **Collision pre-check:** `collision-precheck.sh 13895` reported only PR `#14245`, which is this branch's own draft PR (`headRefName: feat-one-shot-13895-keyward-kek-reset`, `isDraft: true`). Zero foreign collisions.
- **Functional overlap check:** Internal keyward Cloudflare Durable Object admin endpoint and operator CLI verb; no community skill or plugin overlaps.

### Property List & Cut List (Phase 0.6b — Mechanism Minimality Gate)

**Property List:**
1. **P1 (KEK-lost and KEK-compromised recovery):** An operator holding `admin-full.key` can clear a served label's KEK, host authorization, and open enrollment window without destroying `KeywardDO` or disturbing other labels, enabling a fresh `expect_kek: false` enrollment that mints a new 32-byte KEK and distinct passphrase `P`.
2. **P2 (Monotonic `kek_version`):** After reset and re-enrollment, the new `kek_version` is strictly greater than the prior generation (`v1 -> v2 -> ...`, and `>= 2` even after corrupt/orphan-KEK reset), separating generations across HMAC derivation, Sentry pages, `keyward_enroll` logs, and `keyward-host info`.
3. **P3 (Fail-closed auth, replay protection, and TOCTOU safety):** Only the `full` admin key is accepted inside the label DO (`ORIGIN`-bound `canonical()`, `not_after <= 10 min`, single-use nonce atomically re-checked inside `s.transaction` across all label-DO admin writers); body requires explicit `expect_kek_version` (`>= 1` integer or `null` for corrupt/orphan-KEK) and CLI requires attended typed `"reset <label>"` confirmation, `refuseInterceptionEnv`, and post-reset signed `status` read-back.
4. **P4 (Compromise-safe lock interaction and escrow/forensic preservation):** `reset-label` succeeds while keyward is globally locked (closing the `arm`-to-`reset` compromise release window), preserves `"recovery"` (upholding ADR-341 C3 so unacked `R` is never silently destroyed and `/health`'s 24h alarm stays active), and preserves `"release_log"` (forensic audit trail).
5. **P5 (Unthrottled audit trail & closed-set guards):** Success emits unthrottled `event: "admin", op: "reset-label"` with previous `kek_version`, `host_key_fp`, and optional `admin_reason` in Sentry `extra` (never `tags.reason`, never on refusals); Guard 1 (`policy.js` purity + `static.test.js`), Guard 2 (`cron-keyward-deploy-watch`), Guard 3 (`apps/keyward/infra/main.test.sh`), `reasons_test.go`, and `sentry-keyward-alerts-op-contract.test.ts` all remain closed-set and green.
6. **P6 (Operator-accurate runbook & architecture records):** `apps/keyward/README.md` distinguishes Phase 1 vs post-slice-C recovery, notes the R1 add-only LUKS2 keyslot compromise residual, updates §Triage `deploy_mismatch` for planned Worker merges, warns against PII/secrets in `--reason`, and links B-3's unavailable-state/tester communication template; `ADR-341`, `model.c4`, and `scripts/encryption-posture-ledger.json` stay truthful.

**Cut List (mechanisms cut before design / at plan-review):**
- **In-place KEK rotation without host re-enroll** -> P1 -> cut: changing `P` without re-enrolling the host leaves the LUKS2 header holding only the old `P`, bricking boot; issue `#13895` explicitly specifies re-enrollment via an `expect_kek: false` window.
- **New Sentry alert Terraform rule** -> P5 -> cut: `apps/web-platform/infra/sentry/issue-alerts.tf` (`keyward_release`) already routes `component=keyward` + `event in (release,enroll,admin)` with empty trigger conditions.
- **New `keyward-host` Go binary release** -> P1/P2 -> cut: `apps/keyward/host/internal/wire/transport.go` already accepts any `KekVersion >= 1` and `enroll.go` already works with `expect_kek: false` windows.
- **Custom Worker routing table or custom CLI signing path** -> P3 -> cut: `LABEL_SCOPED_ADMIN_OPS` in `policy.js` already wires both `index.js` (`LABEL_ROUTES`) and `keyward-admin.ts` (`adminRequest`).
- **Pre-flight `status` call in `keyward-admin reset-label`** -> P3/P4 -> cut: `status` routes to `_control`, so gating POST on pre-flight `status` would break `_control`-independent KEK revocation during an outage or compromise (CTO T4).
- **Pre-transaction optimistic `same()`/`Conflict` wrapper in `handleResetLabel`** -> P3/P4 -> cut at plan-review: because `handleResetLabel` makes zero `_control` subrequests before commit (CTO T3), running `prepareNonce` + `decideResetLabel` directly inside one `s.transaction` is strictly atomic, makes `409 nonce_replay` reachable on same-nonce races, and prevents a racing `/v1/release` from aborting KEK revocation.
- **`kek_version_overflow` branch (`Number.MAX_SAFE_INTEGER`)** -> P2 -> cut at plan-review: pure YAGNI (~9 quadrillion attended operator KEK resets).

### Institutional Learnings Applied

- `2026-12-07-keyward-review-every-fix-round-found-the-class-one-layer-out.md`: Fix properties at the class level, not single sites (in-transaction `prepareNonce`/`recordNonce` applied to ALL three label-DO admin writers `handleResetLabel`, `handleWindow`, `handleAckRecovery`; run `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` before push; never edit Guard 3 exemptions when a cleaner naming choice keeps it untouched).
- `2026-12-10-keyward-host-review-converged-when-the-bad-state-became-unrepresentable.md`: Make bad states unrepresentable (validate `--expect-kek-version` with strict `/^[1-9][0-9]*$/` decimal regex + safe-integer check or literal `"none"` in `parseArgs`; import `validateResetLabel` from `policy.js` into `keyward-admin.ts`; run `technical-ruling-gate.sh --branch` after every `decision-challenges.md` edit).

### GDPR Gate Assessment (Phase 2.7)

Ran `soleur:gdpr-gate` criteria (triggered by `brand_survival_threshold: single-user incident` and auth/key-release surface) alongside CLO review:
- **Canonical regulated-data path regex:** 0 matches (no Supabase migrations, auth routes, API handlers, or `.sql` files touched).
- **5 mandatory v1 checks (`GDPR-Art-6`, `GDPR-Art-5e`, `GDPR-Art-17`, `GDPR-Art-17-caller`, `GDPR-Chapter-V`, `GDPR-Art-9`):** **CLEAN** (0 `Critical`, 0 `Important`). EU-jurisdiction `KeywardDO` (`doStub`) and DE Frankfurt Sentry (`eu.sentry.io`) unchanged; no new vendor, table, or PII column.
- **Guardrail carried into FRs:** Document in `README.md` and `HELP` that `--reason` is sent verbatim and unscrubbed to Sentry (`extra.admin_reason`, 90-day retention) and must carry no customer PII or secrets; never emit `body.reason` on any refusal telemetry event; reject control/format/line-separator chars on `--reason`.

## CTO Rulings (binding, 2026-12-15)

Full table persisted in `knowledge-base/project/specs/feat-one-shot-13895-keyward-kek-reset/decision-challenges.md` (validated green by `technical-ruling-gate.sh --branch`).

- **T1 (`reset-label` verb & Guard 3):** Ruled by CTO agent, 2026-12-15: use `"reset-label"` in `LABEL_SCOPED_ADMIN_OPS` (`POST /v1/admin/reset-label`, `keyward-admin reset-label`) with zero changes to Guard 3 (`apps/keyward/infra/main.test.sh:797`). Mitigate operator help-scanning by naming KEK deletion explicitly in `HELP` and `README.md`.
- **T2 (DO storage state, monotonic `kek_version`, `recovery`, `no_kek`):** Ruled by CTO agent, 2026-12-15: atomically delete `"kek"` and `"window"`, preserve `"recovery"` and `"release_log"`, store internal `meta.next_kek_version` (keeping `handleStatus` schema unchanged; POST returns `{ reset: true, previous_kek_version, next_kek_version }`), advance `handleEnroll` to mint `meta.next_kek_version ?? 1` when `!hasKek`, and refuse `409 no_kek` (nonce unconsumed) when neither `meta?.has_kek` nor `"kek"` exists.
- **T3 (Global lock & `_control` independence):** Ruled by CTO agent, 2026-12-15: allow `reset-label` while globally locked without consulting `_control` for lock gating (matching `handleAckRecovery`), calling `registerLabel(state, env, label)` best-effort after commit. Closes the `arm`-to-`reset-label` compromise window.
- **T4 (Request body & CLI confirmation/read-back):** Ruled by CTO agent, 2026-12-15: Worker requires `{ label, expect_kek_version }` (`>= 1` safe int or `null` when `meta.kek_version` is absent/corrupt) plus optional `reason` (`1..200` non-blank chars), refusing `409 kek_version_mismatch` on mismatch. CLI requires `--label <L>` and `--expect-kek-version <N|none>` (plus optional `--reason`), validates before key/network (exit 64), skips pre-flight `status`, requires attended typed `"reset <label>"` confirmation, wraps the POST in `withRotationHint`, and runs post-reset signed `status` read-back verifying `has_kek === false`, `kek_version === null`, `host_key_fp === null`, `window === null` (plus `last_counter === null`, `pinned_ipv4 === null`) outside `withRotationHint` so a post-commit read-back refusal stays exit `1` `AdminError`.
- **T5 (Telemetry & `admin_reason`):** Ruled by CTO agent, 2026-12-15: emit unthrottled `event: "admin", op: "reset-label"` with `label`, `key_role`, previous `kek_version` (when integer), previous `host_key_fp` (when present), and optional `admin_reason` (added to `EXTRA` in `telemetry.js`, never in `tags.reason`). Post-auth refusals emit unthrottled `event: "refusal"` with closed reason tokens (`label`, `expect_kek_version`, `reason`, `no_kek`, `kek_version_mismatch`, `nonce_replay`) and never emit `body.reason`.

## Problem Statement / Motivation

On `origin/main`, keyward has no admin operation to clear or rotate a label's KEK:
- `decideEnroll` (`apps/keyward/worker/src/policy.js:72`) refuses an `expect_kek: false` window whenever `meta.has_kek` is true (`409 kek_exists`).
- `handleEnroll` (`apps/keyward/worker/src/label-do.js:141-147`) keeps the existing KEK and `kek_version` whenever `expect_kek: true` (never writes `"kek"`).
- A lost KEK causes every `/v1/release` to fail with `500 kek_missing`, and a compromised KEK cannot be revoked so that a re-enrolled host gets a newly derived passphrase `P`.

Until this operation exists, slice C (`#13620`) cannot safely enable `never-downgrade`, because a lost or compromised KEK would strand the git-data host on break-glass `R` with no path back to automated keyward unlock.

## Proposed Solution

### 1. Worker Policy (`apps/keyward/worker/src/policy.js`)

1. Extend `LABEL_SCOPED_ADMIN_OPS` to `["window", "ack-recovery", "reset-label"]`.
   - `index.js` automatically registers `POST /v1/admin/reset-label` in `LABEL_ROUTES` with `maxBodyBytes` cap, `LABEL_RE` + `LABELS` validation, and `ORIGIN` enforcement.
   - `keyward-admin.ts` automatically binds `label` in `canonical()` for `"reset-label"`.
   - `decideAdmin()` automatically enforces `role === "full"` (refusing `"lock"` with `403 key_role` and invalid/missing signatures with `401 signature`), `not_after <= now + 600`, and nonce replay.
2. Add pure helpers (no I/O, Guard 1 compliant, no bare or hyphen-delimited `kek` tokens so Guard 3 stays untouched):
   - `const REASON_UNSAFE_RE = /[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\p{Cs}]/u;` (matching `REMOTE_UNSAFE_RE` in `keyward-admin.ts:316`, blocking control chars, bidi overrides, Unicode line/paragraph separators, and lone surrogates from Sentry envelopes and CLI stderr).
   - `export function validateResetLabel({ expect_kek_version, reason })`: returns `null` when valid, else `"expect_kek_version"` or `"reason"`.
     - `expect_kek_version` must be `null` OR `(Number.isSafeInteger(v) && v >= 1)`.
     - `reason`, if `!== undefined`, must be a `string` with `v.length <= 200`, `v.trim().length > 0`, and `!REASON_UNSAFE_RE.test(v)`.
   - `export function decideResetLabel({ meta, hasKekKey, expectKekVersion })`: pure decision function returning:
     - `refuse(409, "no_kek")` when `!Boolean(meta?.has_kek) && !hasKekKey` (checked **first** so double-reset always returns `no_kek`, never `kek_version_mismatch`).
     - `refuse(409, "kek_version_mismatch")` when `expectKekVersion !== currentVersion`, where `currentVersion = Number.isSafeInteger(meta?.kek_version) && meta.kek_version >= 1 ? meta.kek_version : null`.
     - Otherwise `{ decision: "allow", previous_kek_version: currentVersion, next_kek_version }`, where:
       ```js
       const priorNext = Number.isSafeInteger(meta?.next_kek_version) && meta.next_kek_version >= 2 ? meta.next_kek_version : 2;
       const next_kek_version = Math.max(priorNext, currentVersion !== null ? currentVersion + 1 : 2);
       ```

### 2. Label Durable Object (`apps/keyward/worker/src/label-do.js`)

1. Add private error classes (unexported; `LABEL_DO_EXPORTS` in Guard 3 remains strictly `{"handleLabel"}`):
   - `class NonceReplay extends Error {}`
   - `class TxRefusal extends Error { constructor(d) { super(d.reason); this.decision = d; } }`
2. Add private in-transaction nonce helpers (placed after `handleAckRecovery`, never inside `handleRelease`, keeping `static.test.js:30-36` and Guard 3 green):
   - `async function prepareNonce(txn, a)`: reads `const cur = (await txn.get("nonces")) ?? {};`, prunes entries with `exp < a.now` (never `nowS()`, so a 1s clock tick between `authorizeAdmin` and `s.transaction` cannot drop `a.body.nonce`), throws `new NonceReplay()` if `Object.hasOwn(cur, a.body.nonce)`, sets `cur[a.body.nonce] = a.body.not_after`, and returns `cur` (without calling `txn.put` yet so callers only persist after all checks pass).
   - `async function recordNonce(txn, a)`: `await txn.put("nonces", await prepareNonce(txn, a));`.
   - Use `await recordNonce(txn, a)` inside `s.transaction` in BOTH `handleWindow` (`label-do.js:206-214`) and `handleAckRecovery` (`label-do.js:237-240`), catching `NonceReplay` -> `emit(state, env, { event: "refusal", reason: "nonce_replay", label, op, key_role: a.role })` + `return refused(409, "nonce_replay")`. This closes the class-level concurrent nonce-clobber race across all three label-DO admin write handlers in both commit orders.
3. Add `case "reset-label": return handleResetLabel(state, env, label, sig, bodyText);` inside `handleLabel()`. (No inline `refused(...)` added to `handleLabel()`, keeping `apps/keyward/host/internal/wire/reasons_test.go` green.)
4. Implement private `handleResetLabel(state, env, label, sig, bodyText)`:
   - Step 1: `const a = await authorizeAdmin(s, { op: "reset-label", label, sig, bodyText });` If `a.refusal`, return `adminRefusal(state, env, label, "reset-label", a)` (never leaks label state to unauthenticated callers; never emits `body.reason`).
   - Step 2: Check `a.body.label !== label` -> emit `{ event: "refusal", reason: "label", label, op: "reset-label", key_role: a.role }` and return `refused(400, "label")`.
   - Step 3: `const bad = validateResetLabel({ expect_kek_version: a.body.expect_kek_version, reason: a.body.reason });` If `bad`, emit `{ event: "refusal", reason: bad, label, op: "reset-label", key_role: a.role }` and return `refused(400, bad)`.
   - Step 4: Single atomic `s.transaction(async (txn) => { ... })` (zero pre-tx subrequests per CTO T3, zero TOCTOU window, zero `Conflict` abort on racing `/v1/release`):
     1. `const curNonces = await prepareNonce(txn, a);` (checked **first** so concurrent duplicate same-nonce `reset-label` always hits `409 nonce_replay`).
     2. `const meta = await txn.get("meta");`
     3. `const hasKekKey = (await txn.get("kek")) !== undefined;`
     4. `const d = decideResetLabel({ meta, hasKekKey, expectKekVersion: a.body.expect_kek_version });`
     5. If `d.decision !== "allow"`, `throw new TxRefusal(d);` (aborts transaction before any `put`/`delete`, keeping `MemStorage.writes === 0` and leaving nonce unconsumed).
     6. Capture `prevHostPub = meta?.host_pub ?? null;` and `result = d;`.
     7. Perform all writes together:
        - `await txn.delete("kek");`
        - `await txn.delete("window");`
        - `await txn.put("meta", { host_pub: null, has_kek: false, kek_version: null, next_kek_version: d.next_kek_version, pinned_ipv4: null, last_counter: null, last_body_sha: null });`
        - `await txn.put("nonces", curNonces);`
     8. Leave `"recovery"` and `"release_log"` untouched.
   - Catch `NonceReplay`: emit `{ event: "refusal", reason: "nonce_replay", label, op: "reset-label", key_role: a.role }` and return `refused(409, "nonce_replay")`.
   - Catch `TxRefusal`: emit `{ event: "refusal", reason: e.decision.reason, label, op: "reset-label", key_role: a.role }` and return `refused(e.decision.status, e.decision.reason)`.
   - Any unexpected storage error bubbles to `KeywardDO.fetch` (`500 { error: "internal" }` + `refusal/internal`, matching `handleWindow` and `handleAckRecovery`).
   - Step 5: Compute `prevHostFp = prevHostPub ? await fingerprint(prevHostPub) : null;` (post-commit, matching `handleEnroll:171`), call `await registerLabel(state, env, label);` (best-effort), emit unthrottled audit event:
     ```js
     emit(state, env, {
       event: "admin",
       op: "reset-label",
       label,
       key_role: a.role,
       ...(result.previous_kek_version !== null ? { kek_version: result.previous_kek_version } : {}),
       ...(prevHostFp ? { host_key_fp: prevHostFp } : {}),
       ...(a.body.reason !== undefined ? { admin_reason: a.body.reason } : {}),
     });
     ```
   - Step 6: Return `json(200, { reset: true, previous_kek_version: result.previous_kek_version, next_kek_version: result.next_kek_version })`.
5. Update `handleEnroll()` (`apps/keyward/worker/src/label-do.js:141-155`):
   - Replace `const kekVersion = hasKek ? meta.kek_version : 1;` with:
     ```js
     const nextVersion = Number.isSafeInteger(meta?.next_kek_version) && meta.next_kek_version >= 1 ? meta.next_kek_version : 1;
     const kekVersion = hasKek ? meta.kek_version : nextVersion;
     ```
   - The written `meta` object (`{ host_pub, has_kek: true, kek_version: kekVersion, pinned_ipv4, last_counter: 0, last_body_sha: null }`) intentionally drops `next_kek_version` once enrolled; `handleStatus()` returns the exact unchanged schema.

### 3. Telemetry (`apps/keyward/worker/src/telemetry.js`)

- Add `"admin_reason"` to `EXTRA` (`apps/keyward/worker/src/telemetry.js:9`).
- `scalar()` caps strings at 200 chars; `TAGS` and `fingerprint` are untouched; `"admin"` is already in `PAGING` (unthrottled, level `"warning"`), and none of the authenticated reset refusal reasons (`label`, `expect_kek_version`, `reason`, `no_kek`, `kek_version_mismatch`, `nonce_replay`) are in `UNAUTHENTICATED`, so every reset and every authenticated refusal is emitted to Sentry without Worker throttling.
- **Shared cooldown note:** `telemetry.js:101` fingerprints as `["keyward", event, reason, label]` without `op`, so `reset-label` and `window` on the same label within 6 minutes both land in Sentry while sharing `keyward-release`'s 6-minute email cooldown (documented in `README.md`).
- `source_ip` is NOT emitted on `reset-label` (matching `window` and `ack-recovery`, keeping PA-8 scope unchanged).

### 4. Operator CLI (`apps/keyward/bin/keyward-admin.ts`)

1. Import `LABELS` from `../worker/src/config.js` and `LABEL_RE`, `validateResetLabel` from `../worker/src/policy.js` so CLI and Worker validation cannot drift.
2. Add `"reset-label": { label: "value", "expect-kek-version": "value", reason: "value" }` to `COMMAND_FLAGS`.
3. Add strict, zero-`any` types & helper (`isRecord(v: unknown): v is Record<string, unknown>`, matching `keyward-window-line.ts:96`) with concise TSDoc comments:
   - `export type ResetLabelBody = { label: string; expect_kek_version: number | null; reason?: string };`
   - `export type ResetLabelResponse = Record<string, unknown> & { reset: true };`
   - `export type ResetLabelDeps = { body: ResetLabelBody; env?: Env; execArgv?: string[]; signals?: SignalSource; exit?: (code: number) => void; attend: (prompt: string, expected: string) => Promise<unknown>; send: (body: ResetLabelBody) => Promise<unknown>; status: () => Promise<unknown>; out: (s: string) => void; err: (s: string) => void };`
4. Export `resetLabelBody(f: Readonly<Record<string, string | true>>): ResetLabelBody` and call it inside `parseArgs(argv)` when `cmd === "reset-label"` (validating without mutating `flags`) so invalid arguments always exit `64` (`UsageError`) BEFORE `baseUrl()`, key loading, TTY prompts, or network calls:
   - `--label` required, must match `LABEL_RE` and be in `LABELS` (`prd`, `rehearsal`).
   - `--expect-kek-version` required: either exact literal `"none"` (-> `null`) or strict decimal `/^[1-9][0-9]*$/` with `Number.isSafeInteger(Number(raw))` (-> integer).
   - `--reason`: if `Object.hasOwn(f, "reason") && f.reason !== undefined`, require `typeof f.reason === "string"` and run `validateResetLabel({ expect_kek_version, reason: f.reason })` (UTF-16 `.length <= 200`, non-blank, zero control/format/line-separator/surrogate chars); throw `UsageError` on any violation. Omit `reason` when absent via `...(reason !== undefined ? { reason } : {})`.
5. Export `resetLabelCore(deps: ResetLabelDeps): Promise<ResetLabelResponse>` (testable without TTY or network):
   - Call `refuseInterceptionEnv(deps.env, deps.execArgv)` first (matching `promoteCore:893`), refusing proxy/extra-CA/debugger/preload/Doppler-override interception before any destructive prompt or request.
   - Print planned request summary via `remoteJson(body)` (never raw `JSON.stringify(body)`) and destructive-impact warning to stderr (deletes KEK, revokes `host_pub`/IP pin, closes any open window, preserves `recovery` and `release_log`; reminds operator not to put PII or secrets in `--reason` and that an enrolled host fails boot release until re-enrolled).
   - **Phase-split `withSignalCleanup` (closes AP-021 honesty defect):**
     - **Phase A (`attend` + `defer(POST)`):** Wrap `attend('Type "reset <label>" to delete the KEK for <label>: ', 'reset <label>')` and `defer(() => send(body), "<post-sent status warning>")` in `withSignalCleanup(() => {}, "nothing sent", async (defer) => ..., { signals, exit })`. Exit this `withSignalCleanup` immediately once `defer(POST)` resolves so `"nothing sent"` is NEVER active after KEK deletion!
       - In `resetLabelCmd`, `send` wraps `withRotationHint(send(await adminRequest("reset-label", b, key)))` so a `401 signature` refusal on POST exits `3` with `PROMOTE_CMD` hint and reads no `status`.
     - Verify `isRecord(res) && res.reset === true`; if not, throw `AdminError` quoting `cappedRemoteJson(res)` and directing operator to run `keyward-admin status` (NOT re-run `reset-label`).
     - **Phase B (`status` read-back, outside `withRotationHint`):** Run inside a second `withSignalCleanup(() => {}, "reset-label already returned 200 (KEK deleted; do NOT re-run reset-label); status read-back interrupted — run keyward-admin status to verify has_kek: false", async () => ..., { signals, exit })`:
       - If `status()` throws, returns non-record / non-array `labels`, omits `label`, returns duplicate entries (`entries.length > 1`), or has `entry.error !== undefined`: exit `1` with **empty stdout** and actionable stderr message stating that `reset-label` returned 200 (do NOT re-run `reset-label`), quoting sanitized error (`AdminRefusal ? e.json() : sanitizeRemote(...)`), and directing operator to run `keyward-admin status` once `_control` is reachable to confirm `has_kek: false`.
       - Verify all 6 reset fields on `entry` with closed CTO H8 formatters (`type ResetField = "has_kek" | "kek_version" | "host_key_fp" | "window" | "last_counter" | "pinned_ipv4"`):
         - `has_kek` (expected `false`): boolean -> `String(v)`, else `"<invalid>"`
         - `kek_version` (expected `null`): `null` or safe int `>= 1` -> `String(v)`, else `"<invalid>"`
         - `host_key_fp` (expected `null`): `null` or `/^[0-9a-f]{16}$/` -> `String(v)`, else `"<invalid>"`
         - `last_counter` (expected `null`): `null` or safe int `>= 0` -> `String(v)`, else `"<invalid>"`
         - `pinned_ipv4` (expected `null`): `null` or `IPV4_RE` -> `String(v)`, else `"<invalid>"`
         - `window` (expected `null`): `null` -> `"null"`; `isRecord(v) && typeof v.open === "boolean"` -> `(v.open ? "<open>" : "<closed>")`; else `"<invalid>"` (never dumps nested remote keys/values).
         - On any mismatch: exit `1`, empty stdout, advise `keyward-admin status` and `keyward-admin lock --lock-key` if unexpected.
       - If `isRecord(entry.recovery) && entry.recovery.acked === false`: emit stderr note that an unacknowledged recovery `R` remains (`/health` degrades after 24h; acknowledge with `ack-recovery` or let `keyward-window-line.ts` add `--discard-unacked-recovery` on the next window).
   - On verified match: print `remoteJson(res)` to stdout and return `res` (exit `0`).
6. Wire `resetLabelCmd(flags, tty)` in `main(argv, { tty })` (threading `tty` seam, matching `windowCmd`/`armCmd`/`ackRecovery`) and update `HELP`:
   - Place the `reset-label` command entry **after `ack-recovery`** (preserving `admin-cli.test.js:4472` `window` window-of-600-chars regex).
   - Name KEK deletion explicitly, warn no PII/secrets in `--reason`, avoid the word `zone` (`admin-cli.test.js:4451`), keep `reset-label` OUT of the `Agent-safe:` first sentence (`admin-cli.test.js:1185-1188, 4485-4492`), and add `reset-label` to the attended typed-answer commands parenthetical (updating `admin-cli.test.js:1198` in lockstep).

### 5. Precedent-Diff Matrix (deepen-plan §4.4)

| Pattern | Existing Precedent | `reset-label` Design | Intentional Delta & Rationale |
|---|---|---|---|
| Label-DO admin tx + nonce | `handleWindow` (`label-do.js:182-224`), `handleAckRecovery` (`label-do.js:226-246`) | Single `s.transaction` with `prepareNonce` (first) + `decideResetLabel` + writes; `recordNonce` backported to `handleWindow` & `handleAckRecovery` | Fixes class-level concurrent nonce-clobber across all 3 label-DO admin writers; skips `readControl` (like `handleAckRecovery`, CTO T3) so revocation works while locked |
| CLI attended confirmation + read-back | `windowCore` (`keyward-admin.ts:1005-1044`) | `resetLabelCore` with `"reset <label>"` confirmation, `refuseInterceptionEnv`, strict `unknown` types, H8 closed formatters, `status` read-back | Distinct `"reset <label>"` phrase prevents muscle-memory confusion with `window`; never advises `"re-run reset-label"` on read-back failure because reset is irreversible |
| CLI signal deferral | `deployCore` (`keyward-admin.ts:1963-2071`), `ackRecovery` (`:1179-1202`) | Phase-split `withSignalCleanup`: Phase A (`attend` + `defer(POST)`, `"nothing sent"`) exits before Phase B (`status` read-back, `"already returned 200"`) | Prevents printing `"nothing sent"` on Ctrl-C during post-reset `status` read-back (AP-021) |
| CLI interception guard | `promoteCore` (`keyward-admin.ts:893`) | `refuseInterceptionEnv(env, execArgv)` at start of `resetLabelCore` | Blocks proxy/extra-CA/debugger MITM on irreversible KEK revocation |

### 6. Attack Surface & Verify-the-Negative Matrix (deepen-plan §4.45)

| Surface / Negative Claim | Control | Verified Against Codebase |
|---|---|---|
| `POST /v1/admin/reset-label` routing (`index.js`) | `ORIGIN`, `POST`-only `405`, `maxBodyBytes` `413`, `LABEL_RE` `400`, `LABELS` `404` before DO touch | **confirms** (`index.js:15-19, 68, 97-118`) |
| Direct in-account DO call (`label-do.js`) | `authorizeAdmin` inside DO + `a.body.label !== label` -> `400 label` | **confirms** (`label-do.js:282-283`, `control-do.js:48-67`) |
| `admin-lock.key` cannot call `reset-label` | `decideAdmin` requires `role === "full"` for every op except `"lock"` -> `403 key_role` | **confirms** (`policy.js:81-88`) |
| Nonce never consumed on refusal; no concurrent nonce clobber | `prepareNonce`/`recordNonce` inside `s.transaction` across `handleResetLabel`, `handleWindow`, `handleAckRecovery`; `TxRefusal` aborts before any write | **confirms** (after P1-A fix in this plan; `helpers.js:52-74`) |
| Compromise release race (`arm` -> `reset-label`) | `reset-label` allowed while globally locked (no `readControl` gate, CTO T3) | **confirms** (`ADR-341:32`, `label-do.js:226-246`) |
| Unacked `R` never silently destroyed; `release_log` preserved | `"recovery"` and `"release_log"` untouched; `/health` 24h alarm and `decideEnroll` `recovery_unacked` stay active | **confirms** (`policy.js:75`, `control-do.js:158-182`, `label-do.js:226-246`) |
| Zero changes to Guard 3; `handleResetLabel` unexported | `"reset-label"` + no bare/hyphenated `kek` tokens outside `label-do.js`; `LABEL_DO_EXPORTS = {"handleLabel"}` | **confirms** (`apps/keyward/infra/main.test.sh:701-702, 735, 797-798`) |
| Zero host-path reason drift (`reasons_test.go`) & zero Go binary changes | `handleLabel` delegates to `handleResetLabel` with no inline `refused(...)`; Go client accepts any `KekVersion >= 1` | **confirms** (`reasons_test.go:14-18`, `transport.go:432-447`) |
| Zero Sentry Terraform changes; zero DO secrets in telemetry; no `body.reason` on refusals; no `source_ip` on `reset-label` | Only `event: "admin"` and `event: "refusal"` emitted; `"admin_reason"` in `EXTRA` only; `REASON_UNSAFE_RE` blocks control/format/line-separator chars | **confirms** (`telemetry.js:8-9, 87-103`, `sentry-keyward-alerts-op-contract.test.ts:78-93`) |
| Terminal injection / MITM / signal honesty in CLI | `refuseInterceptionEnv`, `remoteJson(body)`, `remoteJson(res)`, closed H8 formatters, phase-split `withSignalCleanup` | **confirms** (after P1-B/P2-B fixes in this plan; `keyward-admin.ts:316, 379-386, 553-590, 893`) |
| Stale host re-enrolling into post-reset window & old `P` LUKS2 keyslot residual | `isEnrollRetry` returns `false` after reset; `README.md` instructs destroying old host before opening window and documents R1 add-only keyslot residual until slice C `retire` / `#13633` | **confirms** (`policy.js:49-62`, `ADR-341:142`) |

### 7. NFR Register Assessment

Checked `knowledge-base/engineering/architecture/nfr-register.md` (git-data LUKS volume row, line 527):
- **Security (Confidentiality & Revocation):** Enables authenticated KEK revocation while globally locked (`T3`), monotonic `kek_version` separation (`T2`), and bidirectional nonce-clobber immunity across all label-DO admin writers.
- **Availability / Recoverability:** Unblocks recovery from `500 kek_missing` and compromised-KEK states without destroying `KeywardDO`; preserves `recovery` (`age_r`) for break-glass disk unlock.
- **Auditability:** Preserves `release_log` and emits unthrottled `admin` warning pages to EU Sentry.
- **Performance / Cost:** Zero hot-path impact (rare operator-only break-glass verb); zero new storage keys, zero new vendor spend.

## Files to Edit

1. `apps/keyward/worker/src/policy.js` (~+30 lines) — add `"reset-label"` to `LABEL_SCOPED_ADMIN_OPS`; add `REASON_UNSAFE_RE` and pure `validateResetLabel()` + `decideResetLabel()`.
2. `apps/keyward/worker/src/label-do.js` (~+70 lines) — add private `NonceReplay`, `TxRefusal`, `prepareNonce()`, `recordNonce()` (wired into `handleWindow`, `handleAckRecovery`, and `handleResetLabel`), `handleResetLabel()`, `"reset-label"` case in `handleLabel()`, and monotonic `meta?.next_kek_version` pickup in `handleEnroll()`.
3. `apps/keyward/worker/src/telemetry.js` (~+1 line) — add `"admin_reason"` to `EXTRA`.
4. `apps/keyward/bin/keyward-admin.ts` (~+160 lines) — import `LABELS`, `LABEL_RE`, `validateResetLabel`; add `"reset-label"` to `COMMAND_FLAGS`; add `isRecord`, `ResetLabelBody`, `ResetLabelResponse`, `ResetLabelDeps`, `resetLabelBody()`, `resetLabelCore()` (with `refuseInterceptionEnv`, phase-split `withSignalCleanup`, strict `unknown` narrowing, closed H8 field formatters, TSDoc); wire `parseArgs`, `resetLabelCmd(flags, tty)`, `main()`, and `HELP`.
5. `apps/keyward/worker/test/helpers.js` (~+10 lines) — extend `MemStorage.holdTransactions(n)` backward-compatibly to return `{ at(k) }` so tests deterministically control FIFO commit order in asymmetric races.
6. `apps/keyward/worker/test/policy.test.js` (~+55 lines) — unit tests for `decideAdmin` with `"reset-label"`, `validateResetLabel` (including control/format/line-separator chars), and `decideResetLabel` (with anti-vacuity table-length floor).
7. `apps/keyward/worker/test/label-do.test.js` (~+210 lines) — full DO integration tests for `reset-label`: happy path, `kek_missing`, orphan-KEK, monotonic `v1 -> v2 -> v3`, `recovery` preserved (acked & unacked + post-reset `ack-recovery`), `release_log` preserved, active `window` deleted, allowed while globally locked & `_control` down, auth/replay/mismatch/`no_kek` refusals with zero writes (`s.writes`), deterministic bidirectional races (`window`-first & `reset-label`-first; `release`-first & `reset-label`-first; `enroll`-first & `reset-label`-first; duplicate same-nonce `reset-label` -> `409 nonce_replay`), and `s.failTx = true` atomic rollback.
8. `apps/keyward/worker/test/telemetry.test.js` (~+35 lines) — `admin_reason` allowlist/cap, unthrottled `reset-label` paging, refusal path never emits `body.reason`, `source_ip` absent, zero secret leakage end-to-end.
9. `apps/keyward/worker/test/admin-cli.test.js` (~+220 lines) — `parseArgs`/`resetLabelBody` (exit 64 including control chars & `MAX_SAFE_INTEGER + 1`), `resetLabelCore` (`refuseInterceptionEnv`, `"reset <label>"` confirmation, `withRotationHint` on POST only, malformed 200, post-reset `status` read-back pass/fail/mismatch + H8 sanitization of `window` object & bad strings, unacked-recovery warning, injected `SignalSource` tests for signals before POST, during POST, and during `status` read-back), and lockstep update to `HELP`/`README.md` doc-anchor assertions (including `:1198` regex).
10. `apps/keyward/worker/test/keyward-window-line.test.js` (~+30 lines) — post-`reset-label` `windowLineCore` tests (acked and unacked recovery).
11. `apps/keyward/README.md` (~+60 lines) — command table, `## Operating`, split break-glass runbook (Phase 1 vs Post-slice C, compromise residual, destroy old host before window, B-3 unavailable/tester-notice cross-ref, `--reason` no-PII/no-secrets warning, shared 6-min `admin` cooldown note), and §Triage `deploy_mismatch` update for planned Worker merges (preserving existing `/config\.js\` rotation PR[^]*expected/` anchor on that bullet).
12. `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md` (~+25 lines) — frontmatter `amended_by` entry + `## Amendment 2026-12-15: label KEK reset (reset-label, #13895)`.
13. `knowledge-base/engineering/architecture/diagrams/model.c4` (~+1 line) + `knowledge-base/engineering/architecture/diagrams/model.likec4.json` (regenerated via `scripts/regenerate-c4-model.sh`) — add `reset-label` to `founder -> cloudflare` edge verb list (`model.c4:982`).
14. `scripts/encryption-posture-ledger.json` (~+1 line) — update `keyward.durable_objects` `does_not_defend` to note a stolen `full` admin key can also reset a label's KEK (denying boot release until break-glass with `R`, paged).

## Files to Create

None.

## Implementation Phases

### Phase 1: Worker Policy, Label DO, and Telemetry

1. In `apps/keyward/worker/src/policy.js`, add `"reset-label"` to `LABEL_SCOPED_ADMIN_OPS`, add `REASON_UNSAFE_RE = /[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\p{Cs}]/u`, and export pure `validateResetLabel` and `decideResetLabel` (no bare or hyphen-delimited `kek` tokens, preserving Guard 1 and Guard 3).
2. In `apps/keyward/worker/src/telemetry.js`, add `"admin_reason"` to `EXTRA`.
3. In `apps/keyward/worker/src/label-do.js`:
   - Add private `class NonceReplay extends Error {}`, `class TxRefusal extends Error { constructor(d) { super(d.reason); this.decision = d; } }`, `prepareNonce(txn, a)`, and `recordNonce(txn, a)` (placed after `handleAckRecovery`, never inside `handleRelease`, unexported).
   - Wire `recordNonce(txn, a)` + `NonceReplay` catch (`409 nonce_replay`) into `handleWindow` and `handleAckRecovery`.
   - Implement private `handleResetLabel(state, env, label, sig, bodyText)` with single-transaction `prepareNonce` (first) + `decideResetLabel` + atomic deletes/puts, post-commit `fingerprint(prevHostPub)`, `registerLabel`, unthrottled `admin` emit, and `200 { reset: true, previous_kek_version, next_kek_version }`.
   - Add `case "reset-label": return handleResetLabel(state, env, label, sig, bodyText);` to `handleLabel()`.
   - Update `handleEnroll()` to read `meta?.next_kek_version` when `!hasKek`.

### Phase 2: Operator CLI (`apps/keyward/bin/keyward-admin.ts`)

1. Import `LABELS` from `../worker/src/config.js` and `LABEL_RE`, `validateResetLabel` from `../worker/src/policy.js`.
2. Add `"reset-label"` to `COMMAND_FLAGS` and validate via `resetLabelBody()` inside `parseArgs()` without mutating `flags` (exit 64 before `baseUrl()`, key reads, TTY, or network).
3. Implement strict zero-`any` `isRecord`, `ResetLabelBody`, `ResetLabelResponse`, `ResetLabelDeps`, `resetLabelBody()`, and `resetLabelCore()` (with `refuseInterceptionEnv`, `remoteJson(body)` stderr summary, attended `"reset <label>"` confirmation, phase-split `withSignalCleanup`, `withRotationHint` on POST only, `res.reset === true` assertion, post-reset signed `status` read-back verifying all 6 fields with closed CTO H8 formatters, unacked-recovery stderr warning, `remoteJson(res)` on stdout only on verified match, and TSDoc on exports).
4. Wire `resetLabelCmd(flags, tty)` into `main(argv, { tty })` and update `HELP` (placed after `ack-recovery`, naming KEK deletion explicitly, warning no PII/secrets in `--reason`, avoiding `/zone/i`, excluding from `Agent-safe:` first sentence, adding to attended typed-answer list).

### Phase 3: Tests & Parity Gates (TDD — RED before GREEN)

1. Extend `MemStorage.holdTransactions(n)` in `apps/keyward/worker/test/helpers.js` to return `{ at(k) }` (backward-compatible).
2. Write failing unit/integration tests in `policy.test.js`, `label-do.test.js`, `telemetry.test.js`, `admin-cli.test.js` (updating `:1198` `HELP` regex in lockstep while preserving `:1185-1188`, `:1217-1221`, `:4451`, `:4472`, `:4485-4495`, `:4520-4565`), and `keyward-window-line.test.js` covering all Acceptance Criteria and Test Scenarios below.
3. Run affected suites and cross-artifact guards:
   - `bun test apps/keyward/worker/`
   - `bash apps/keyward/infra/main.test.sh --guard3-only`
   - `cd apps/keyward/host && go test ./internal/wire -run TestWorkerReasons`
   - `pnpm --dir apps/web-platform exec vitest run test/sentry-keyward-alerts-op-contract.test.ts`
   - `python3 scripts/lint-encryption-posture.py`

### Phase 4: Documentation, ADR-341 Amendment, C4 Update, and Ledger Honesty

1. Update `apps/keyward/README.md`:
   - Command table (preserving line 10 anchor) and `## Operating` with `reset-label --label <L> --expect-kek-version <N|none> [--reason "..."]`.
   - Split break-glass runbook into **Phase 1 (Doppler opens volume; standard paired `git-data-host-replace`)** vs **Post-slice C (`R` in `user_data` + `retire`)**, explicitly noting: (a) compromise sequence (`lock --lock-key` -> `status` -> `reset-label` while locked -> destroy/stop old host -> `arm` -> `keyward-window-line` -> replace -> `ack-recovery`), (b) R1 add-only LUKS2 old-`P` keyslot residual until slice C `retire` / `#13633`, (c) cross-reference to B-3 (`#13891`) git-data unavailable state & tester message template, (d) explicit warning that `--reason` is sent verbatim/unscrubbed to Sentry (90d retention) and must carry no PII or secrets, and (e) shared 6-minute `keyward-release` notification cooldown when `reset-label` and `window` run back-to-back on the same label.
   - Update §Triage `- **\`deploy_mismatch\`**` single line to cover planned `worker/src/*.js` merges (preserving the `/config\.js\` rotation PR[^]*expected/` substring pinned by `admin-cli.test.js:4561-4562`) with resolve-never-archive guidance for `deploy_mismatch` and `deploy_seen`.
2. Amend `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md` (`amended_by` + `## Amendment 2026-12-15: label KEK reset (reset-label, #13895)`).
3. Update `knowledge-base/engineering/architecture/diagrams/model.c4` (`founder -> cloudflare` verb list), regenerate `model.likec4.json` via `scripts/regenerate-c4-model.sh`, and run `apps/web-platform/test/c4-code-syntax.test.ts`, `apps/web-platform/test/c4-render.test.ts`, and `plugins/soleur/test/c4-count-parity.test.sh`.
4. Update `scripts/encryption-posture-ledger.json` (`keyward.durable_objects` `does_not_defend` clause) and run `python3 scripts/lint-encryption-posture.py`.

## Alternative Approaches Considered

| Approach | Why Rejected | Tracking Issue |
|---|---|---|
| Name route/verb `reset-kek` and add Guard 3 exemption in `apps/keyward/infra/main.test.sh` | Weakens Guard 3's closed-set `kek` lexical scanner outside `label-do.js` (CTO T1) | None (superseded by `reset-label`) |
| Delete `meta` completely and restart `kek_version` at `1` | Erases generation distinction across HMAC domain separation, Sentry alerts, `keyward_enroll`, and `keyward-host info` (CTO T2) | None |
| Delete `recovery` on reset via a second `--discard-unacked-recovery` flag | Duplicates discard semantics across two verbs and clears `/health`'s 24h unacked-recovery alarm before any new `R` is escrowed (CTO T2) | None |
| Refuse `reset-label` while globally locked (`423 locked` via `readControl`) | Forces operator to `arm` before deleting a compromised KEK, opening a live release window for the compromised host key (CTO T3) | None |
| Auto-fill `expect_kek_version` from a pre-flight `status` call in CLI | Defeats operator's optimistic version assertion on concurrent re-enroll and adds a `_control` dependency before revocation (CTO T4) | None |
| Optimistic pre-tx `meta`/`kek` reads + `Conflict` in `handleResetLabel` | Unnecessary without a `readControl` subrequest, made `NonceReplay` unreachable on duplicate same-nonce races, and let a racing `/v1/release` abort KEK revocation | None |
| In-place KEK rotation without host re-enroll | Changes `P` while LUKS2 header only holds old `P`, bricking next boot | None |
| Remove old `P` / old `R` keyslots during break-glass (`retire` verb) & online LUKS re-encryption | Explicitly out of scope for `#13895`; belongs to slice C (`#13620`) and online re-encryption (`#13633`) | `#13620`, `#13633` |
| PA-8 refused-caller IPv4 and `Soleur Keyward` Cloudflare DPA verification | Pre-existing compliance items unrelated to `reset-label` | `#14146` |

## Open Code-Review Overlap

None — verified via two-stage `gh issue list --label code-review --state open --json number,title,body --limit 200` + standalone `jq --arg` across all planned file paths.

## User-Brand Impact

- **If this lands broken, the user experiences:** During a KEK-loss (`500 kek_missing`) or KEK-compromise incident once slice C removes the Doppler fallback, customer git push/pull and workspace provisioning remain offline on the git-data unavailable state with no automated path back to keyward boot unlock — or a faulty reset-label check accidentally deletes a live KEK and interrupts automated boot unlock until break-glass with `R`.
- **If this leaks, the user's git-data availability / repository security is exposed via:** (1) An auth/role bypass or stolen `full` admin key issuing unauthorized `reset-label` (denying automated boot unlock until break-glass with `R`, though neither the old KEK nor `R` is disclosed); (2) a lock-gating or nonce-clobber defect allowing a compromised host key to release the old passphrase `P` before revocation completes or replaying a signed admin envelope; or (3) operator-entered customer PII or secrets leaking into unscrubbed Sentry `extra.admin_reason`.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** A broken break-glass revocation or auth bypass on the git-data LUKS key-release control plane directly compromises confidentiality or availability of customer git repositories, where even one affected customer is a brand-survival event.
- **Plan-time CPO sign-off:** Granted with conditions C1 and C2 by `soleur:product:cpo` (2026-12-15; see `## Domain Review` below). At review time, `soleur:engineering:review:user-impact-reviewer` (with `soleur:engineering:review:security-sentinel`) will be invoked per `review/SKILL.md`.

## Observability

Canonical layer mapping (`hr-observability-layer-citation`):
- **Web-platform Inngest deploy watcher (`cron-keyward-deploy-watch.ts`):** Covered by canonical **Layer 1 (`sentry-correlation`)** (Sentry events tagged `component=keyward`, `event=deploy_mismatch|watch_blind|deploy_seen`), **Layer 2/3 (`pino` WARN `verdictLog` -> `vector` journald shipper -> Better Stack)** (`keyward_watch_verdict` rows), and **Layer 5 (`Sentry monitor` `cron-keyward-deploy-watch`)**.
- **Cloudflare Worker (`apps/keyward/worker/src/`):** Runs outside the Hetzner web-host stack (no `pino`, `vector`, or web `release` layer); emits direct EU Sentry envelopes via plain `fetch` (`telemetry.js`, Cloudflare analogue of Layers 1–3) routed by `sentry_alert.keyward_release` and `sentry_alert.keyward_refusal_or_watch`, backed by Better Stack `/health` monitoring (`betteruptime_monitor.keyward_health`).
- **Operator CLI (`apps/keyward/bin/keyward-admin.ts`):** Synchronous local terminal (`stderr` error/warning lines, machine-readable `stdout` JSON on verified success, deterministic exit codes `0`/`1`/`3`/`64`/`128+n`).

```yaml
liveness_signal:
  what: "keyward /health endpoint (Better Stack monitor) plus unthrottled per-invocation Sentry admin event (event=admin, op=reset-label) routed by keyward-release alert"
  cadence: "180s Better Stack /health poll (180s confirmation, 180s recovery); immediate per-invocation Sentry envelope on every reset-label call"
  alert_target: "Better Stack incident email (plus escalation policy if paid tier) for /health degradation; Sentry issue_owners email via keyward-release and keyward-refusal-or-watch rules (EU Sentry, component=keyward)"
  configured_in: "apps/web-platform/infra/uptime-alerts.tf (betteruptime_monitor.keyward_health); apps/web-platform/infra/sentry/issue-alerts.tf (sentry_alert.keyward_release, sentry_alert.keyward_refusal_or_watch); apps/keyward/worker/src/label-do.js (handleResetLabel emit)"
error_reporting:
  destination: "EU Sentry web-platform project via SENTRY_DSN in apps/keyward/worker/src/config.js (plain fetch envelopes in telemetry.js) and local CLI stderr exit codes (1 local/read-back error, 3 keyward refusal JSON, 64 usage, 128+n signal)"
  fail_loud: "Worker returns non-2xx JSON {error:'refused',reason} and emits unthrottled event=refusal on authenticated failures; failed Sentry send increments _control telemetry_failures and degrades /health for 1h; CLI exits 1 with empty stdout on read-back failure or field mismatch"
failure_modes:
  - mode: "Unauthorized or wrong-role reset-label attempt (rogue key or admin-lock.key)"
    detection: "Worker direct Sentry envelope emits event=refusal with reason=signature (throttled per-minute) or reason=key_role (unthrottled) in label-do.js adminRefusal()"
    alert_route: "Sentry alert keyward-refusal-or-watch (component=keyward, event=refusal)"
  - mode: "Stale generation TOCTOU, already-reset label, or nonce replay (kek_version_mismatch, no_kek, nonce_replay)"
    detection: "Worker direct Sentry envelope emits unthrottled event=refusal without consuming nonce in handleResetLabel(); CLI exits 3 with JSON reason on stderr"
    alert_route: "Operator terminal (stderr JSON) and Sentry alert keyward-refusal-or-watch"
  - mode: "Reset committed (200) while _control is unreachable"
    detection: "registerLabel() emits Worker direct Sentry envelope event=refusal reason=register_failed; CLI resetLabelCore() exits 1 with empty stdout and stderr warning directing operator to verify with status (not re-run reset-label)"
    alert_route: "Operator terminal (stderr) and Sentry alert keyward-refusal-or-watch"
  - mode: "Post-reset status read-back field mismatch or malformed 200 POST body"
    detection: "Synchronous CLI resetLabelCore() check fails closed (exit 1, empty stdout, CTO H8 sanitized stderr naming mismatch and advising status + lock --lock-key); no Worker Sentry refusal fires because the Worker answered 200"
    alert_route: "Operator terminal (stderr, exit 1)"
  - mode: "Unacknowledged recovery R left pending >24h after reset-label"
    detection: "label-do.js preserves recovery untouched; _control recoveryPending() degrades /health after 86400s (180s Better Stack poll); CLI also warns on stderr during read-back"
    alert_route: "Better Stack monitor keyward_health (/health degraded) and operator terminal"
  - mode: "Post-merge Worker code drift before attended keyward-admin deploy"
    detection: "cron-keyward-deploy-watch (sentry-correlation event=deploy_mismatch cause=module_hash; pino WARN verdictLog -> vector journald shipper -> Better Stack keyward_watch_verdict; Sentry monitor cron-keyward-deploy-watch) detects apps/keyward/worker/src/*.js hash mismatch hourly at :23"
    alert_route: "Sentry alert keyward-refusal-or-watch and Better Stack keyward_watch_verdict log"
logs:
  where: "EU Sentry envelopes (component=keyward); KeywardDO release_log (preserved in label DO SQLite storage); Better Stack keyward_watch_verdict via pino -> vector; operator terminal stderr"
  retention: "EU Sentry 90 days; Better Stack per plan retention; release_log 64-entry ring buffer per label"
discoverability_test:
  command: curl -fsS --max-time 10 https://keyward.soleur-keyward.workers.dev/health
  expected_output: '"status":"ok"'
```

Verified live on 2026-12-15: `curl -fsS --max-time 10 https://keyward.soleur-keyward.workers.dev/health` uses `/usr/bin/curl` (in Check 10's `PATH=/usr/local/bin:/usr/bin:/bin` and on `PROBE_VERB_ALLOWLIST`), requires no credentials, finishes in <1s, and prints `{"status":"ok"}`.

## Encryption Posture

No new persistent data store and no new cross-component network connection are introduced: `reset-label` operates on the existing EU-jurisdiction `KeywardDO` storage (`keyward.durable_objects`) over the existing `operator machine -> keyward.soleur-keyward.workers.dev` HTTPS path (`adminRequest` + `send`), and deletes key material (`"kek"`) rather than adding any new secret store. The existing `keyward.durable_objects` row in `scripts/encryption-posture-ledger.json` receives a one-clause `does_not_defend` honesty update noting that a stolen `full` admin key can also reset a label's KEK (denying boot release until break-glass with `R`, paged).

## Guard Contract

### Guard 1 — Label-reset policy purity, atomic nonce/state chokepoint, and Guard 3 preservation

**Property.** No KEK deletion or `next_kek_version` transition can occur without a `full`-key verified envelope, a matching `expect_kek_version`, an in-transaction `prepareNonce`/`recordNonce` check across all label-DO admin writers, and zero bare or hyphen-delimited `kek` references outside `label-do.js`.

**Assembly.** Four structural chokepoints enforce this property: (1) `LABEL_SCOPED_ADMIN_OPS` in `apps/keyward/worker/src/policy.js` (single source for both `index.js` `LABEL_ROUTES` and `keyward-admin.ts` label-bound signing); (2) `decideAdmin`, `validateResetLabel`, and `decideResetLabel` in `apps/keyward/worker/src/policy.js` (pure decision functions imported by both `label-do.js` and `keyward-admin.ts`, verified by `apps/keyward/worker/test/policy.test.js`); (3) `prepareNonce`/`recordNonce` and `handleResetLabel` in `apps/keyward/worker/src/label-do.js` (sole KEK deletion site and uniform in-transaction nonce chokepoint across `handleResetLabel`, `handleWindow`, and `handleAckRecovery`, verified by `apps/keyward/worker/test/label-do.test.js` and `apps/keyward/worker/test/static.test.js`); (4) Guard 3 lexical closed-set scanner in `apps/keyward/infra/main.test.sh` (verifies `worker/src/*.js` other than `label-do.js` never touch bare/hyphenated `kek` and `label-do.js` exports remain strictly `{"handleLabel"}`).

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Allow `role === "lock"` in `decideAdmin` for `"reset-label"` | RED (`policy.test.js` and `label-do.test.js` fail `403 key_role`) |
| 2 | Skip `expect_kek_version` equality check in `decideResetLabel` | RED (`policy.test.js` and `label-do.test.js` fail `409 kek_version_mismatch`) |
| 3 | Move `prepareNonce` outside `s.transaction` or revert `handleWindow` to `txn.put("nonces", a.nonces)` (reorder mutation inside concurrency window) | RED (`label-do.test.js` bidirectional `holdTransactions(2)` race tests with `{ at(k) }` fail nonce-preservation / `409 nonce_replay`) |
| 4 | Rename `"reset-label"` to `"reset-kek"` in `policy.js` or export `handleResetLabel` / `recordNonce` from `label-do.js` | RED (`apps/keyward/infra/main.test.sh --guard3-only` fails Guard 3 lexical/export check) |
| 5 | Emit a new `event: "reset"` literal instead of `event: "admin"` in `label-do.js` | RED (`apps/web-platform/test/sentry-keyward-alerts-op-contract.test.ts` fails closed event vocabulary check) |
| 6 | Suite harness mutation: empty the `decideResetLabel` / `decideAdmin` refusal table in `policy.test.js` | RED (anti-vacuity table-length floor assertion fails) |
| 7 | Must-PASS non-canonical input: orphan-`"kek"` DO (`"kek"` present, `meta` absent) reset with `expect_kek_version: null` and optional `--reason "orphan recovery"` | PASS (returns `200 { reset: true, previous_kek_version: null, next_kek_version: 2 }`, deletes `"kek"`, re-enroll mints `kek_version: 2`) |

## Architecture Decision (ADR/C4)

### ADR

Amend `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md` (add frontmatter `amended_by` entry `#13895 (2026-12-15)` and `## Amendment 2026-12-15: label KEK reset (reset-label, #13895)`) capturing CTO rulings T1–T5, the Phase 1 vs post-slice-C break-glass procedure, the R1 add-only LUKS2 keyslot compromise residual, and the `admin_reason` Sentry telemetry guardrail.

### C4 views

Read all three canonical model files (`knowledge-base/engineering/architecture/diagrams/model.c4`, `views.c4`, `spec.c4`) and ran `plugins/soleur/test/c4-count-parity.test.sh` (13/13 PASS).
- **External human actors checked:** `founder` (existing, operates `keyward-admin`).
- **External systems checked:** `cloudflare` (existing, dedicated Soleur Keyward account `ef4cdddb9aae42cb52055c99a4e8b912`), `sentry` (existing, EU ingest), `betterstack` (existing, `/health` monitor and `keyward_watch_verdict` log).
- **Containers / data stores checked:** `platform.infra.gitDataStore` (unchanged), `platform.webapp.api` (unchanged, `cron-keyward-deploy-watch`).
- **Access relationships checked:** `founder -> cloudflare` (`model.c4:982`) enumerates the Ed25519-signed admin calls `(window, lock, arm, status, ack-recovery)` — **this description becomes incomplete** when `reset-label` lands.
- **In-scope C4 task:** Edit `knowledge-base/engineering/architecture/diagrams/model.c4` line 982 to update the parenthetical list to `(window, lock, arm, status, ack-recovery, reset-label)`, regenerate `knowledge-base/engineering/architecture/diagrams/model.likec4.json` via `scripts/regenerate-c4-model.sh`, and run `c4-code-syntax.test.ts`, `c4-render.test.ts`, and `plugins/soleur/test/c4-count-parity.test.sh`. No new element or `views.c4` include is required.

### Sequencing

The Worker code merges on `main` immediately; the live Cloudflare Worker serves `reset-label` once the operator completes the post-merge attended deploy (Operator Hold O1 below). The ADR amendment records this honestly (live once O1 deploys).

## Operator Holds

<!-- lint-infra-ignore start: ADR-341 D2 mandates operator-attended keyward Worker deploy from local machine; no CI workflow holds the deploy token -->
- Hold: Operator-reserved: after PR merge to `main`, run the attended keyward Worker deploy on the dedicated Cloudflare account (`keyward-mint.js` -> `keyward-admin preflight` -> `KEYWARD_DEPLOY_TOKEN_FILE="$XDG_RUNTIME_DIR/keyward/deploy-token" bun --no-env-file apps/keyward/bin/keyward-admin.ts deploy` -> `keyward-revoke.js` -> `soleur:trigger-cron --event cron/keyward-deploy-watch.manual-trigger` -> verify `keyward_watch_verdict verdict=green`; ideally timed right after `:23` and before `#14171` O3/O5, followed by a live `rehearsal`-label drill of `lock -> reset-label -> arm -> keyward-window-line -> re-enroll -> ack-recovery` before `#14171` O5 / slice C).
<!-- lint-infra-ignore end -->

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #13895] A keyward Worker admin operation that resets or rotates a label's KEK, so a host whose KEK is lost or compromised can re-enroll with new key material." | Phase 1 (`policy.js`, `label-do.js`) + Phase 3 (`label-do.test.js`) | mapped |
| 2 | "[issue #13895] The operation is admin-signed with the `full` role, carries a nonce, and is audited like `window`." | Phase 1 (`LABEL_SCOPED_ADMIN_OPS`, `authorizeAdmin`, `prepareNonce`/`recordNonce`, `handleResetLabel`, `telemetry.js`) | mapped |
| 3 | "[issue #13895] The host then re-enrolls through a new `expect_kek:false` window. The old R is retired after the new R is acked (`retire` verb, slice C)." | Phase 1 (`handleResetLabel` sets `has_kek: false`, `handleEnroll` mints monotonic `kek_version`) + Phase 3 (`keyward-window-line.test.js`, full re-enroll test); `retire` verb remains in slice C (`#13620`) | mapped |
| 4 | "[issue #13895] The operator types it, like every other keyward-admin verb (ADR-341 D2/D3)." | Phase 2 (`keyward-admin.ts` `reset-label` attended confirmation + read-back) + Phase 4 (`README.md`) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `apps/keyward/worker/src/policy.js` (`LABEL_SCOPED_ADMIN_OPS`, `validateResetLabel`, `decideResetLabel`) | asks 1–2 | asked |
| `apps/keyward/worker/src/label-do.js` (`handleResetLabel`, `prepareNonce`/`recordNonce` across label-DO admin writers, monotonic `next_kek_version` in `handleEnroll`) | asks 1–3 | asked |
| `apps/keyward/worker/src/telemetry.js` (`EXTRA` `admin_reason`) | ask 2 ("audited like `window`") | asked |
| `apps/keyward/bin/keyward-admin.ts` (`reset-label` CLI, `resetLabelBody`, `resetLabelCore`, `HELP`) | ask 4 ("The operator types it, like every other keyward-admin verb") | asked |
| `apps/keyward/worker/test/helpers.js` (`holdTransactions(n)` `{ at(k) }` seam) | ask 2 ("carries a nonce") | inferred — justification: deterministic bidirectional FIFO test control needed so `label-do.test.js` actually exercises both commit orders of concurrent nonce-merge and release/enroll races |
| `apps/keyward/worker/test/{policy,label-do,telemetry,admin-cli,keyward-window-line}.test.js` | asks 1–4 | inferred — justification: TDD and Guard 1/3 parity tests required by `cq-write-failing-tests-before` and `apps/keyward/worker/test/` contracts (including lockstep update of `admin-cli.test.js:1198` `HELP` regex) |
| `apps/keyward/README.md` (runbook, Phase 1 vs Post-slice C split, §Triage `deploy_mismatch`, B-3 ref, `--reason` PII warning) | ask 4 + CPO condition C1 + COO P1 findings | inferred — justification: operating manual must document the new operator-typed verb, prevent incident-time misuse during Phase 1, and satisfy CPO C1 / CLO `--reason` guardrails |
| `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md` | asks 1–4 | inferred — justification: `wg-architecture-decision-is-a-plan-deliverable` (plan Phase 2.10) requires amending ADR-341 in the same PR when adding a new keyward admin op and lock-interaction contract |
| `knowledge-base/engineering/architecture/diagrams/model.c4` + `model.likec4.json` | asks 2, 4 | inferred — justification: `model.c4:982` enumerates keyward's signed admin verbs `(window, lock, arm, status, ack-recovery)` and would drift without adding `reset-label` (plan Phase 2.10 C4 completeness) |
| `scripts/encryption-posture-ledger.json` (`keyward.durable_objects` `does_not_defend`) | ask 1 | inferred — justification: keeps the committed encryption posture ledger honest about what a stolen `full` admin key can now do (ADR-140) |

### Split Assessment

- Subsystems touched: 3 — `apps/keyward`, `knowledge-base`, `scripts`
- Planned files: 14 (14 edits, 0 creates) | Estimated changed lines: ~900 (of which ~550 are unit/integration test lines and ~90 are docs/ADR/C4)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR — slightly over the 800-line advisory threshold solely because comprehensive Worker + CLI tests (~550 lines) sit alongside the ~260 lines of tightly coupled production code (`policy.js`, `label-do.js`, `telemetry.js`, `keyward-admin.ts`), which share `LABEL_SCOPED_ADMIN_OPS` and `validateResetLabel` and cannot be cleanly split without shipping an untested or CLI-less Worker route.

## Acceptance Criteria

### Functional Requirements

- [ ] **FR-1 (Route & Verb):** `LABEL_SCOPED_ADMIN_OPS` in `apps/keyward/worker/src/policy.js` contains `"reset-label"`, exposing `POST /v1/admin/reset-label` via `apps/keyward/worker/src/index.js` and label-bound signing in `apps/keyward/bin/keyward-admin.ts` (`adminRequest`), with zero modifications to `apps/keyward/infra/main.test.sh` (Guard 3).
- [ ] **FR-2 (Auth & Validation):** `handleResetLabel` in `apps/keyward/worker/src/label-do.js` authorizes via `authorizeAdmin` (`full` role only; `lock` -> `403 key_role`; rogue/missing/wrong-origin sig -> `401 signature`; expired -> `401 expired`; replay -> `409 nonce_replay`), checks `body.label === label` (`400 label`), validates via `validateResetLabel` (`expect_kek_version` is `>= 1` safe integer or `null`, else `400 expect_kek_version`; optional `reason` is `1..200` non-blank string with zero `/[\p{Cc}\p{Cf}\p{Zl}\p{Zp}\p{Cs}]/u` chars, else `400 reason`), checks presence (`!meta?.has_kek && !hasKekKey` -> `409 no_kek`) before version match (`409 kek_version_mismatch`), and never consumes the nonce on any refusal (`MemStorage.writes === 0`).
- [ ] **FR-3 (Single-Transaction State Transition & Class-Level Nonce Merge):** Inside ONE `s.transaction` in `handleResetLabel`, calls `prepareNonce(txn, a)` FIRST (`409 nonce_replay` on duplicate concurrent nonce), then reads `meta` and `"kek"` presence, runs `decideResetLabel` (throwing `TxRefusal` before any write on refusal), deletes `"kek"` and `"window"`, preserves `"recovery"` and `"release_log"` untouched, writes reset `meta` with `has_kek: false, host_pub: null, kek_version: null, pinned_ipv4: null, last_counter: null, last_body_sha: null, next_kek_version` (`>= 2`, monotonically advancing past any prior `kek_version` or `next_kek_version`), and writes merged `nonces`. `handleWindow` and `handleAckRecovery` also use `recordNonce(txn, a)` inside `s.transaction` so concurrent label-DO admin ops never clobber each other's nonces in either commit order. Returns `200 { reset: true, previous_kek_version, next_kek_version }` and leaves `handleStatus` JSON schema unchanged.
- [ ] **FR-4 (Post-Reset Re-Enrollment):** `handleEnroll` in `apps/keyward/worker/src/label-do.js` mints `kekVersion = meta?.next_kek_version ?? 1` when `!hasKek` and creates a fresh 32-byte `"kek"`, producing a distinct derived passphrase `P` from the prior generation; `decideRelease` returns `401 not_enrolled` and `isEnrollRetry` returns `false` between reset and re-enrollment; `/v1/window-open?label=prd` returns `{ open: false }` immediately after reset; `keyward-window-line.ts` prints `bun apps/keyward/bin/keyward-admin.ts window --label <L> --minutes 30 [--discard-unacked-recovery] --pin-ipv4 <ip>` (no `--expect-kek`).
- [ ] **FR-5 (Global Lock Independence):** `handleResetLabel` does not gate on `_control` lock state or `_control` reachability (succeeds while globally locked or `_control` down), calling `registerLabel(state, env, label)` best-effort after commit.
- [ ] **FR-6 (Audit Telemetry & Zero Secret Leakage):** `telemetry.js` allowlists `"admin_reason"` in `EXTRA` (not `TAGS`). Committed `reset-label` emits unthrottled `event: "admin", op: "reset-label"` with `label`, `key_role`, previous `kek_version` (when integer), previous `host_key_fp` (when present), and optional `admin_reason`. Post-auth refusals emit unthrottled `event: "refusal"` with closed reason tokens (`label`, `expect_kek_version`, `reason`, `no_kek`, `kek_version_mismatch`, `nonce_replay`) and NEVER emit `body.reason` or `source_ip`. No KEK, passphrase, `R`, `age_r`, or `host_pub` leaves via telemetry.
- [ ] **FR-7 (Operator CLI):** `apps/keyward/bin/keyward-admin.ts` implements `reset-label --label <L> --expect-kek-version <N|none> [--reason <text>]` with strict zero-`any` TypeScript types (`isRecord`, `ResetLabelBody`, `ResetLabelResponse`, `ResetLabelDeps`, TSDoc), exit-64 validation in `parseArgs` reusing `LABELS`/`LABEL_RE`/`validateResetLabel`, `refuseInterceptionEnv`, `remoteJson(body)` stderr warning, attended `"reset <label>"` confirmation, phase-split `withSignalCleanup` (Phase A `"nothing sent"` around `attend`+`defer(POST)`, Phase B `"already returned 200"` around post-reset `status` read-back), `withRotationHint` on POST only, `isRecord(res) && res.reset === true` assertion, post-reset signed `status` read-back verifying all 6 reset fields with closed CTO H8 formatters (exiting 1 with empty stdout on failure/mismatch without advising re-run of `reset-label`), unacked-recovery stderr warning, `remoteJson(res)` on stdout only on verified match, and updated `HELP` (after `ack-recovery`, naming KEK deletion, warning no PII/secrets in `--reason`, avoiding `/zone/i`, outside `Agent-safe:` first sentence).

### Non-Functional & Compliance Requirements

- [ ] **NFR-1 (Guards & Parity):** `bun test apps/keyward/worker/`, `bash apps/keyward/infra/main.test.sh --guard3-only`, `cd apps/keyward/host && go test ./internal/wire -run TestWorkerReasons`, `pnpm --dir apps/web-platform exec vitest run test/sentry-keyward-alerts-op-contract.test.ts`, and `python3 scripts/lint-encryption-posture.py` all pass.
- [ ] **NFR-2 (Docs, ADR-341, C4, Ledger):** `apps/keyward/README.md` (Phase 1 vs Post-slice C break-glass split, compromise residual, destroy-old-host-before-window note, B-3 unavailable/tester-notice cross-ref, `--reason` no-PII/no-secrets warning, shared 6-min `admin` cooldown note, §Triage `deploy_mismatch` single line preserving `/config\.js\` rotation PR[^]*expected/`), `ADR-341` Amendment `2026-12-15`, `model.c4` + regenerated `model.likec4.json` (passing `c4-code-syntax.test.ts`, `c4-render.test.ts`, `c4-count-parity.test.sh`), and `scripts/encryption-posture-ledger.json` are all updated and consistent.
- [ ] **NFR-3 (Scope Boundary):** Slice C (`never-downgrade`) is NOT activated in this PR (CPO condition C2).

## Domain Review

**Domains relevant:** Engineering (CTO), Product (CPO), Legal (CLO), Operations (COO)

### Engineering (CTO)

**Status:** reviewed
**Assessment:** Issued binding technical rulings T1–T5 (`decision-challenges.md`): `"reset-label"` verb preserving Guard 3 untouched; atomic DO reset deleting `"kek"` and `"window"`, preserving `"recovery"` and `"release_log"`, advancing internal monotonic `meta.next_kek_version` with `409 no_kek` on empty/already-reset labels; allowed while globally locked to close the `arm`-to-`reset` compromise window; required `expect_kek_version` (`>= 1` or `null`) plus attended `"reset <label>"` confirmation and post-reset `status` read-back; unthrottled `event: "admin"` with `extra.admin_reason` (never `tags.reason`).

### Product (CPO)

**Status:** reviewed (Plan-time CPO sign-off: **Approved with conditions C1, C2**)
**Assessment:** Prerequisite safety gate for slice C (`#13620`) within soft-freeze governance for in-flight work. Conditions folded into plan: (C1) cross-reference B-3 (`#13891`) unavailable state / tester communication template and warn no PII/secrets in `--reason` in `apps/keyward/README.md`; (C2) keep PR bounded to `reset-label` without pulling slice C activation ahead of Segment B validation gates. (Note on CPO stderr/stdout advisory: `keyward-admin` is operator-attended on a terminal and its tested contract in `admin-cli.test.js` keeps `stdout` strictly machine-readable JSON on verified success and empty on exit 1, with warnings/prompts on `stderr` — preserved per CTO T4.) Product/UX Gate tier: `NONE` (no UI surfaces touched; mechanical UI-surface override checked against `Files to Edit`/`Files to Create` -> zero matches).

### Legal (CLO)

**Status:** reviewed (**PASS WITH MINOR OPERATIONAL GUARDRAILS**)
**Assessment:** Net positive under GDPR Art. 32 (key revocation while locked, `recovery` preservation, monotonic `kek_version`) and Art. 33 (forensic `release_log` preservation, EU Sentry containment timestamp). No updates required to `docs/legal/*`, `article-30-register.md`, or `compliance-posture.md` (`#14146` remains unchanged). `soleur:gdpr-gate` confirmed CLEAN (0 Critical, 0 Important). Guardrails folded into plan: explicit no-PII/no-secrets warning on `--reason` in `README.md` and `HELP`, control/format-char rejection on `--reason`, and unit test asserting `admin_reason` is never emitted on refusal paths and `source_ip` is never emitted on `reset-label`.

### Operations (COO)

**Status:** reviewed
**Assessment:** Zero vendor, Terraform, Sentry monitor, or cost delta. Findings folded into plan: (1) split `apps/keyward/README.md` break-glass runbook into Phase 1 (standard paired `git-data-host-replace` while Doppler opens volume) vs Post-slice C (`R` in `user_data` + `retire`) and note the R1 add-only LUKS2 old-`P` keyslot compromise residual; (2) update §Triage `deploy_mismatch` to cover planned `worker/src/*.js` merges with resolve-never-archive guidance; (3) record O1 attended deploy timing (ideally just after `:23`, before `#14171` O3/O5) and pre-O5 `rehearsal`-label live drill (`lock -> reset-label -> arm -> re-enroll -> ack-recovery`) in Operator Holds.

## Test Scenarios

### Acceptance Tests (RED phase targets)

1. **`unit` (`policy.test.js`):** Given `decideAdmin`, when `op` is `"reset-label"` with `role: "full"`, then decision is `"allow"`; when `role: "lock"`, then decision is `refuse(403, "key_role")`.
2. **`unit` (`policy.test.js`):** Given `validateResetLabel`, when `expect_kek_version` is `1`, `42`, or `null` and `reason` is omitted or `"kek_missing recovery"`, then returns `null`; when `expect_kek_version` is `0`, `-1`, `1.5`, `"1"`, `undefined`, or `NaN`, then returns `"expect_kek_version"`; when `reason` is `""`, `"   "`, `201` chars, a number, or contains `\n`, `\x1b`, `\x7f`, `\u2028`, or `\u202e`, then returns `"reason"`.
3. **`unit` (`policy.test.js`):** Given `decideResetLabel` (with anti-vacuity refusal-table length assertion), when neither `meta.has_kek` nor `hasKekKey` holds, then returns `refuse(409, "no_kek")` (even if `expectKekVersion` differs from `null`); when `meta.has_kek` is true and `kek_version: 2`, then `expectKekVersion: 1` returns `refuse(409, "kek_version_mismatch")` and `expectKekVersion: 2` returns `{ decision: "allow", previous_kek_version: 2, next_kek_version: 3 }`; when `hasKekKey` is true and `meta` is null (orphan KEK), then `expectKekVersion: null` returns `{ decision: "allow", previous_kek_version: null, next_kek_version: 2 }`; when `meta.next_kek_version` is `5` and `kek_version` is corrupt/null, `next_kek_version` stays `5` (never regresses).
4. **`integration` (`label-do.test.js`):** Given an enrolled `prd` label (`kek_version: 1`, passphrase `P1`, active window, unacked recovery, non-empty `release_log`), when signed `POST /v1/admin/reset-label` with `expect_kek_version: 1` and `reason: "suspected compromise"` succeeds, then returns `200 { reset: true, previous_kek_version: 1, next_kek_version: 2 }`, `"kek"` and `"window"` are deleted, `/v1/window-open?label=prd` returns `{ open: false }`, `"recovery"` and `"release_log"` are intact, old host `/v1/release` returns `401 not_enrolled`, old host `isEnrollRetry` returns `409 no_window`, `status` returns `has_kek: false, kek_version: null, host_key_fp: null, window: null, last_counter: null, pinned_ipv4: null` (with no `next_kek_version` field exposed), and Sentry receives an unthrottled `admin` warning with `op: "reset-label"`, `kek_version: 1`, `host_key_fp`, and `extra.admin_reason: "suspected compromise"` (and no `tags.reason`).
5. **`integration` (`label-do.test.js`):** Given a label after `reset-label` (v1 -> reset), when operator opens an `expect_kek: false` window (with `discard_unacked_recovery: true` when unacked recovery exists) and a new host enrolls and releases, then enroll returns `200 { enrolled: true, kek_version: 2 }`, a new 32-byte `"kek"` exists, derived passphrase `P2 !== P1`, and a second reset+enroll advances to `kek_version: 3`.
6. **`integration` (`label-do.test.js`):** Given a `kek_missing` corrupted label (`meta.has_kek: true, kek_version: 1`, `"kek"` deleted from storage), when `reset-label` runs with `expect_kek_version: 1`, then succeeds `200` and enables re-enrollment at `kek_version: 2`.
7. **`integration` (`label-do.test.js`):** Given an orphan-`"kek"` corrupted label (`"kek"` present, `meta` absent), when `reset-label` runs with `expect_kek_version: null`, then succeeds `200 { reset: true, previous_kek_version: null, next_kek_version: 2 }`, deletes `"kek"`, and subsequent enroll mints `kek_version: 2`.
8. **`integration` (`label-do.test.js`):** Given keyward is globally locked (`lock --lock-key`) OR `_control` is unreachable (`env.__controlDown = true`), when `reset-label` runs, then `reset-label` STILL succeeds `200` (and emits `register_failed` when `_control` is down).
9. **`integration` (`label-do.test.js`):** Given a reset label with an unacknowledged recovery `R`, when `ack-recovery` runs post-reset, then `ack-recovery` still succeeds `200` and clears `/health` degradation.
10. **`integration` (`label-do.test.js`):** Given `reset-label` signed with `admin.lock`, rogue key, wrong `ORIGIN`, v1 canonical form, expired `not_after`, mismatched `body.label`, control-char `reason`, or replayed nonce, then refused (`403`/`401`/`400`/`409`) with zero storage mutation (`s.writes` unchanged) and nonce unconsumed on refusal; on double-reset, second call returns `409 no_kek` with `s.writes` unchanged and nonce unconsumed.
11. **`integration` (`label-do.test.js`):** Given deterministic bidirectional races via `holdTransactions(2)` returning `{ at(k) }`:
    - Duplicate concurrent `reset-label` with the SAME nonce -> winner `200`, loser `409 nonce_replay`.
    - Concurrent `reset-label` with DIFFERENT nonces -> winner `200`, loser `409 no_kek` (loser's nonce unconsumed).
    - Concurrent `window` + `reset-label` in BOTH commit orders (`window`-first AND `reset-label`-first) -> BOTH nonces preserved in `"nonces"`, and replaying either returns `409 nonce_replay`.
    - Concurrent `release` (committing first) + `reset-label` -> `reset-label` still revokes KEK (`200`); `reset-label` (committing first) + `release` -> `release` aborts `503 conflict`.
    - Concurrent `enroll` (committing first, changing `kek_version`) + `reset-label` -> `reset-label` refuses `409 kek_version_mismatch` (nonce unconsumed).
    - Injected `s.failTx = true` during `handleResetLabel` -> returns `500 { error: "internal" }`, `s.snapshot()` completely unchanged (`"kek"`, `"window"`, `"meta"`, `"nonces"` intact), emits `refusal/internal`, emits NO `event: "admin"`.
12. **`unit` (`telemetry.test.js`):** Given `buildEvent` with `admin_reason` (including >200 chars), then `extra.admin_reason` is kept and capped at 200 chars and `tags.reason` is absent; given full `enroll -> release -> reset-label -> enroll` cycle, no KEK, passphrase, `R`, `age_r`, or `host_pub` appears in any Sentry payload; given refused `reset-label` with `reason: "secret-text"`, `secret-text` never appears in any Sentry payload and `source_ip` is absent.
13. **`unit` (`admin-cli.test.js`):** Given `parseArgs(["reset-label", ...])`, when `--label` is missing/invalid, `--expect-kek-version` is missing/`"0"`/`"1e2"`/`"01"`/`"-1"`/`"abc"`/`"9007199254740992"`, or `--reason` is `""`/`"   "`/201 chars/`"bad\nline"`/`"bad\x1b[31m"`, then throws `UsageError` (exit 64) before `KEYWARD_URL`, key reads, TTY, or network; `"1"` maps to `1` and `"none"` maps to `null`.
14. **`integration` (`admin-cli.test.js`):** Given `resetLabelCore` wired to in-memory Worker:
    - Refuses interception env vars (`HTTPS_PROXY`, `NODE_TLS_REJECT_UNAUTHORIZED`, `BUN_INSPECT`) and `--preload`/`--inspect` execArgv before prompting or sending.
    - When operator types `"reset prd"` -> sends POST -> `status` read-back matches all 6 reset fields -> prints `remoteJson(res)` to stdout and exits 0 (and prints unacked-recovery stderr warning when `recovery.acked === false`).
    - When operator types `"prd"` instead of `"reset prd"` -> throws `"not confirmed; nothing sent"` without sending.
    - When POST returns `401 signature` with pending rotation -> attaches `PROMOTE_CMD` hint and exits 3 without calling `status`.
    - When POST returns malformed 200 (`{}` or `null`) OR `status` read-back fails (`_control` down, error entry, missing/duplicate label, or tampered field including non-null `window` object or ANSI/control-char `host_key_fp`) -> exits 1 with empty stdout, CTO H8 sanitized stderr (no raw remote object/control chars), and does NOT advise re-running `reset-label`.
    - Using injected `SignalSource`: `SIGINT` at prompt exits `130` with `"nothing sent"`; `SIGINT` during POST is held until POST settles and exits `130` with empty stdout + status-check warning; `SIGINT` during post-reset `status` read-back exits `130` with empty stdout and `"already returned 200"` (NEVER `"nothing sent"`).
15. **`integration` (`keyward-window-line.test.js`):** Given an enrolled label that has been reset via `reset-label` (with acked recovery, and separately with unacked recovery), when `windowLineCore` runs against the in-memory Worker, then prints `bun apps/keyward/bin/keyward-admin.ts window --label prd --minutes 30 --pin-ipv4 <ip>` (no `--expect-kek`) when acked, and `bun apps/keyward/bin/keyward-admin.ts window --label prd --minutes 30 --discard-unacked-recovery --pin-ipv4 <ip>` when `recovery.acked === false`.

### Guard & Cross-Artifact Verification Commands

- `bun test apps/keyward/worker/`
- `bash apps/keyward/infra/main.test.sh --guard3-only`
- `cd apps/keyward/host && go test ./internal/wire -run TestWorkerReasons`
- `pnpm --dir apps/web-platform exec vitest run test/sentry-keyward-alerts-op-contract.test.ts`
- `pnpm --dir apps/web-platform exec vitest run test/c4-code-syntax.test.ts test/c4-render.test.ts`
- `bash plugins/soleur/test/c4-count-parity.test.sh`
- `python3 scripts/lint-encryption-posture.py`
- `curl -fsS --max-time 10 https://keyward.soleur-keyward.workers.dev/health`

## Dependencies & Risks

- **Post-merge Worker drift window (`cron-keyward-deploy-watch`):** Merging `apps/keyward/worker/src/*.js` changes before running O1 attended deploy will fire `deploy_mismatch` at the next `:23` hourly tick. Mitigated by merging in the same sitting as O1 (ideally right after `:23` and before `#14171` O3/O5) and updating `README.md` §Triage.
- **Unrehearsed live Cloudflare DO path:** In-memory DO tests do not exercise real Cloudflare SQLite DO storage. Mitigated by running a live `rehearsal`-label drill (`lock -> reset-label -> arm -> keyward-window-line -> re-enroll -> ack-recovery`) after O1 and before `#14171` O5 / slice C.
- **Add-only LUKS2 keyslot residual on compromise:** `reset-label` revokes keyward's KEK and `host_pub`, but the old `P` keyslot stays in the LUKS2 header until slice C's `retire` verb (`#13620`) and the volume master key until `#13633`. Documented clearly in `README.md` and `ADR-341`.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.
- **Guard 3 lexical trap (`apps/keyward/infra/main.test.sh:797`):** NEVER write bare `kek` or hyphen-delimited `reset-kek` in `policy.js`, `telemetry.js`, `index.js`, or `control-do.js` — only identifiers where `kek` is joined to `[A-Za-z0-9_$]` (e.g. `expect_kek_version`, `hasKekKey`, `no_kek`, `kek_version_mismatch`, `next_kek_version`) pass Guard 3 outside `label-do.js`.
- **Guard 3 export trap (`apps/keyward/infra/main.test.sh:735`):** NEVER export `handleResetLabel`, `prepareNonce`, or `recordNonce` from `label-do.js` (`LABEL_DO_EXPORTS` is pinned to `{"handleLabel"}`), and never place new helper functions inside `handleRelease` (`static.test.js:30-36`).
- **Host reason-census trap (`apps/keyward/host/internal/wire/reasons_test.go:15`):** NEVER add inline `refused(...)` calls inside `handleLabel` in `label-do.js` — delegate straight to `handleResetLabel(...)`.
- **`admin-cli.test.js` lockstep anchors:**
  - `:1198`: update the attended-commands parenthetical regex when adding `reset-label` to `HELP`.
  - `:4561-4562`: keep the single `- **\`deploy_mismatch\`**` bullet in `README.md` matching `/config\.js\` rotation PR[^]*expected/`.
  - `:4472`: place `reset-label` AFTER `ack-recovery` in `HELP` (never before/inside `window`'s entry).
  - `:4451`: never introduce `/zone/i` anywhere in `HELP`.
  - `:1185-1188` & `:4485-4492`: keep `reset-label` out of the `Agent-safe:` first sentence.
  - `:1217-1221`: never add another `--promote` literal outside `PROMOTE_CMD` and `HELP`.
  - `:4495, 4520-4565`: preserve `README.md`'s `bin/keyward-admin.ts` table row and `## Operating` verbatim anchors.
- **`withSignalCleanup` post-POST trap (`keyward-admin.ts:553-590`):** Always end the `"nothing sent"` `withSignalCleanup` scope right after `defer(POST)` resolves, before running post-reset `status` read-back.
- **Bidirectional nonce clobber:** Apply `recordNonce(txn, a)` in ALL THREE label-DO admin writers (`handleResetLabel`, `handleWindow`, `handleAckRecovery`), pruning with `exp < a.now` (not `nowS()`), and verify BOTH commit orders via `holdTransactions(2)` `{ at(k) }`.

## References & Research

- Target issue: `#13895` (`keyward: admin op to reset/rotate a label's KEK (KEK-lost break-glass; slice C gate)`)
- Parent / related issues: `#13620` (slice C / NBDE unlock), `#13762` (slice B requirements & CTO ruling R3), `#13891` (slice B-3 unavailable state & tester template), `#14171` (B-2 operator steps O3–O7), `#14146` (keyward legal PA-8 / Cloudflare DPA), `#13633` (online LUKS re-encryption)
- Governing ADR: `knowledge-base/engineering/architecture/decisions/ADR-341-off-provider-authenticated-key-release-for-git-data-luks.md`
- Decision ledger: `knowledge-base/project/specs/feat-one-shot-13895-keyward-kek-reset/decision-challenges.md`
- Key source files: `apps/keyward/worker/src/{policy,label-do,index,control-do,telemetry,crypto,config}.js`, `apps/keyward/bin/{keyward-admin,keyward-window-line}.ts`, `apps/keyward/infra/main.test.sh`, `apps/keyward/host/internal/wire/reasons_test.go`, `apps/web-platform/test/sentry-keyward-alerts-op-contract.test.ts`
