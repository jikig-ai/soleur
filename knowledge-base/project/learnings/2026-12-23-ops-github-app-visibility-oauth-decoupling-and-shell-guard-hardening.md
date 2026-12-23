---
title: "Ops GitHub App visibility restriction, user OAuth decoupling, and shell/Python guard pitfalls"
date: 2026-12-23
category: security-issues
module: github-app
tags:
  - github-app
  - oauth
  - security
  - shell-guards
  - drift-guard
  - adr-350
related_issues: [14428, 13980]
related_prs: [14576]
---

# Learning: Ops GitHub App visibility restriction, user OAuth decoupling, and shell/Python guard pitfalls

## Problem

When restricting the privileged internal ops GitHub App (`soleur-ai`, App ID `3261325`) to Private ("Only on this account") under `#14428` (`ADR-350`), three non-obvious platform constraints and several shell/Python guard pitfalls surfaced:

1. **GitHub `GET /app` omits `public` and private org Apps block external OAuth:** Live probing showed `GET /app` (App JWT) returns no `public` boolean — unauthenticated `GET /apps/<slug>` (`404` private vs `200` public) is the only REST visibility oracle. Meanwhile, live `api.soleur.ai/auth/v1/authorize?provider=github` still pointed at `soleur-ai`'s `client_id`. Flipping an org-owned App to Private blocks external users from authorizing it, so decoupling user OAuth onto `soleur-customer` (`public: true`, `Iv23lifGzTlhd7BKUF8c`) is a mandatory prerequisite before clicking **Make private**.
2. **Stale container env after Supabase OAuth cutover creates a false-green gate:** Updating Doppler `soleur/prd` and patching Supabase Auth (`configure-auth.sh --github-oauth-only`) without restarting/redeploying `web-platform` leaves Flow B (`/api/auth/github-resolve`) and `cron-oauth-probe` holding the old `client_id`. Unless `cron-oauth-probe` explicitly compares Supabase's `302 Location` `client_id` against `process.env.OAUTH_PROBE_GITHUB_CLIENT_ID`, both `cron-oauth-probe` and external scripts report green while Flow B breaks upon `Make private`.
3. **Pre-cutover `client_id_mismatch` short-circuit can blind CLO C3 permission monitoring:** Moving `OAUTH_PROBE_GITHUB_CLIENT_ID` validation into `probeCustomerDriftGuard()` before the live OAuth cutover runs would short-circuit before `diffGithubAppManifest()` on every hourly tick unless `customer_slug_mismatch` and manifest/installation diffs execute first (while keeping `client_id_mismatch` unsuppressible).
4. **Python `re.match(r"^...$", val)` accepts percent-decoded trailing `\n` (`%0A`) across Python→Bash:** `urllib.parse.parse_qs` decodes `%0A` to `\n`; Python's `$` matches before a trailing newline, and Bash command substitution `$(...)` strips trailing newlines — allowing `client_id=<OPS_CLIENT_ID>%0A` to bypass `cid == ops_client_id` in Python and then compare equal to `OPS_CLIENT_ID` (or non-empty) in Bash.
5. **Bash `SHELLOPTS` `*x*` false-positive:** Matching `case "$-:${SHELLOPTS:-}" in *x*|*xtrace*)` triggers on the letter `x` inside `SHELLOPTS=braceexpand:...`, causing `exit 78` on every normal run.
6. **HTTP 200 body-read errors outside the retry loop poison negative caches:** Calling `await response.json().catch(() => null)` outside the transient-retry loop turns a mid-body `TimeoutError`/`ECONNRESET` into a cached `"disallowed"` entry for 60s.

## Solution

- **OAuth decoupling + stale-container detection (`#14428`, CTO T1):** Moved the 3 canonical `callback_urls` to `apps/web-platform/infra/github-app-customer-manifest.json`, added `--github-oauth-only` to `apps/web-platform/supabase/scripts/configure-auth.sh`, added `github_oauth_supabase_client_id_mismatch` in `cron-oauth-probe.ts › probeGithubSupabaseShapeE2E()`, and pinned O1 Step 2 in `github-app-callback-audit.md` to redeploy `web-platform` and trigger both crons over HTTP before `pre-private-check` / **Make private**.
- **Runtime ops allowlist & shared validation (`#14428`, CTO T2):** Created `apps/web-platform/server/github/ops-bindings.ts` (`OPS_ALLOWED_ACCOUNT_IDS = [145963795] as const`, shared `validateOpsInstallationPayload`, retry inside HTTP 200 body read, uncached parse anomalies, bounded `cache`/`reportedRefusals`) enforced across every ops mint chokepoint and installation helper (`github-app.ts` including `getInstallationAccount`, `reachable-installations.ts`, `app-client.ts`, `probe-octokit.ts`).
- **Unsuppressible ops posture checks & CLO C3 ordering (`#14428`, CTO T3):** Added `ops_slug_mismatch`, strictly neutral `ops_external_installation`, and unauthenticated `GET /apps/soleur-ai` (`ops_app_public` / `ops_visibility_probe_failed`) ahead of `MANIFEST_DRIFT_SUPPRESS_UNTIL` in `probeDriftGuard()`; evaluated customer `customer_slug_mismatch` and CLO C3 manifest diffs ahead of unsuppressible `client_id_mismatch` in `probeCustomerDriftGuard()`.
- **Hardened Tier-B restriction script (`#14428`, CTO T4):** Shipped `scripts/restrict-ops-github-app.sh` (`audit`, `prune-external [--apply]`, `pre-private-check`, `verify-private`) using `scripts/lib/bearer-curl.sh`, `re.fullmatch(r"Iv23[A-Za-z0-9]{16}", cid)`, quote-aware RFC 8288 `Link` splitting, gated `RESTRICT_OPS_TMPFS_DIR`, pre-`mktemp` cleanup trap, and 26 hermetic integration tests (`scripts/restrict-ops-github-app.test.sh`) plus cross-file constant parity assertions in `github-app-manifest-parity.test.ts`.

## Key Insight

- Never assume `GET /app` exposes visibility or that flipping an App private is independent of user OAuth; probe live authorize redirects read-only before designing the cutover.
- In Python→Bash validation seams, always use `re.fullmatch(...)` (or `\A...\Z`) — never `re.match(r"^...$")`, because `$` permits a trailing `\n` that Bash `$(...)` silently strips.
- When checking shell xtrace via `$-` and `SHELLOPTS`, test `case "$-" in *x*)` and `case ":${SHELLOPTS:-}:" in *:xtrace:*)` separately so `braceexpand` never false-positives.

## Session Errors

1. **Wrong `decision-challenges.md` operator category (`production-mutation` vs `production-mutating`):** `technical-ruling-gate.sh --branch` exited `1` (`bad-category`). **Recovery:** Updated to `operator (production-mutating)` and re-verified `TRG_RC=0`. **Prevention:** Copy closed operator category tokens verbatim from `technical-ruling-delegation.md` and run `technical-ruling-gate.sh --branch` immediately after writing `decision-challenges.md`.
2. **`configure-auth.sh` xtrace check matched `x` in `SHELLOPTS=braceexpand`:** Combining `$-` and `SHELLOPTS` in one `*x*` pattern caused `exit 78` on every normal invocation. **Recovery:** Split into `case "$-" in *x*)` and `case ":${SHELLOPTS:-}:" in *:xtrace:*)`. **Prevention:** Always test `$-` and `:${SHELLOPTS:-}:` in separate `case` blocks and execute a clean-env must-PASS test immediately.
3. **`lint-shell-trace-credential-refusal.py` rejected indirect `_xtrace_on` helper variable:** Linter matches the canonical `case "$-" in *x*) ... exit 78 ;; esac` block directly. **Recovery:** Inlined the canonical guard in both scripts (`0 violations`). **Prevention:** Copy the canonical xtrace refusal block verbatim from an existing passing script and run `lint-shell-trace-credential-refusal.py` before committing.
4. **`fixture-relative-assert.test.sh` flagged unguarded redirect operands in new shell scripts:** 8 sites in `restrict-ops-github-app.sh` and 1 in `restrict-ops-github-app.test.sh` lacked canonical `assert_fixture_dir`. **Recovery:** Added canonical `assert_fixture_dir` guards before writing windows (`SITES=0`, `63/63` passed). **Prevention:** Add canonical `assert_fixture_dir` from the start on every new shell script/test writing into temp paths and run `fixture-scan.py --rule relative` before first commit.
5. **`configure-auth-argv.test.ts` `TS2769` on `Record<string, string>` env type:** `SpawnSyncOptions.env` expects `NodeJS.ProcessEnv`. **Recovery:** Typed `env` as `NodeJS.ProcessEnv` (`tsc --noEmit` exit `0`). **Prevention:** Type test `spawnSync` env objects as `NodeJS.ProcessEnv` directly.
6. **`lint-orphan-test-suites.sh` flagged untracked new test suite paths:** `git ls-files` omits untracked files until added. **Recovery:** Ran `git add -N` on new files (`989 covered, 0 orphaned`). **Prevention:** Run `git add -N` on newly created scripts/tests before invoking `git ls-files`-based repo linters.
7. **Legacy Vitest fixture gaps (`account.id` missing in `github-app-repo-owner-installation.test.ts`, unhandled rejection in `github-app-repo-authz.test.ts`):** `installationEligible` requires numeric `account.id`, and fake-timer tests must attach `.catch()` before advancing timers. **Recovery:** Added synthetic `account.id` and attached rejection handlers before `vi.runAllTimersAsync()`. **Prevention:** Check required schema fields on mock fixtures and attach `.catch()` prior to advancing fake timers.
8. **`local` keyword used in top-level `case "$STAGE"` block of `scripts/restrict-ops-github-app.sh` (`SC2168`):** Failed `T12.7`/`T12.9d` during review fix verification. **Recovery:** Replaced `local dedup_ext_file` with top-level `DEDUP_EXT_FILE` (`26/26` passed, `shellcheck` exit `0`). **Prevention:** Run `shellcheck` immediately after every bash edit and never use `local` outside a function body.
9. **Subshell `(...)` in ADR-193 `check()` self-test triggered `SC2030`/`SC2031`:** Shellcheck flagged subshell-local `PASS`/`FAIL`/`TOTAL` modifications. **Recovery:** Invoked `check()` directly and reset `PASS=0; FAIL=0; TOTAL=0` afterward (`shellcheck -x` exit `0`). **Prevention:** Run ADR-193 `check()` self-tests in the main shell and explicitly reset counters before the test body.
10. **`reachable-installations.test.ts` `mockReset()` returned `undefined` to `awaitWithSignal`:** Calling `.catch()` on `undefined` threw `TypeError`. **Recovery:** Wrapped `promise` in `Promise.resolve(promise)` inside `awaitWithSignal` and its test mock. **Prevention:** Coerce externally supplied/mocked thenables via `Promise.resolve(...)` before calling `.catch()`.
11. **`cron-github-app-drift-guard.test.ts` `T9` mock placement lagged customer probe reorder:** Reordering `GET /app` before `missing_expected_client_id` exposed `T9` having placed `createAppJwtOctokitSpy` setup after the first assertion. **Recovery:** Moved `createAppJwtOctokitSpy` setup to the top of `T9` (`57/57` passed). **Prevention:** When reordering checks in a multi-step handler, inspect all test setups for that handler to confirm mocks are installed before the first invocation.
12. **ESLint `no-control-regex` warning on `CONTROL_CHARS_RE`:** Regex control-char range triggered an ESLint warning. **Recovery:** Replaced regex with character-code loop `stripControlChars()` (`0 errors`, zero new warnings). **Prevention:** Prefer a small character-code helper over control-character regex literals when sanitizing untrusted strings in TypeScript.
13. **Local `bash scripts/test-all.sh --affected --print-selection` timed out at 30s (`SEL_RC=124`):** Scanning 690+ suites exceeded the 30s probe window locally while CI shards completed in parallel. **Recovery:** Verified all 24 changed Vitest suites, `restrict-ops-github-app.test.sh` (26/26), all shell/fixture/C4 ratchets locally, and confirmed GitHub CI shards green. **Prevention:** Use targeted suites + ratchets locally and rely on CI's sharded `test` aggregation at ready time rather than blocking on an unbounded local `--print-selection`.

## Tags
category: security-issues
module: github-app
