---
title: "fix: raise per-test timeout for spawnSync tests in model-launch-review.test.ts"
type: fix
date: 2026-12-12
slug: fix-mlr-fable-test-timeout
branch: feat-one-shot-12651-mlr-fable-timeout
issue: 12651
closes: 12651
priority: p2-medium
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# fix: raise per-test timeout for spawnSync tests in model-launch-review.test.ts

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-12
**Sections enhanced:** 5 (`Proposed Solution`, `Hypotheses`, `Technical Considerations`, `Research Insights`, `Acceptance Criteria` / `Test Scenarios`)
**Research agents used:** Verify-the-Negative & Attribution Auditor (Phase 4.45), Network-Outage Deep-Dive (Phase 4.5), Precedent-Diff / Performance Oracle / Pattern Recognition / Test Design Reviewer (Phases 4.4 & 5)

### Key Improvements

1. Added a side-by-side Precedent-Diff (Phase 4.4) distinguishing `plugins/soleur/test/*.ts`'s 34 inline numeric timeout sites (`28` `test*()` 3rd-arg + `6` `beforeAll`/`afterAll` 2nd-arg; `0` `{ timeout }`) from the wider-repo named-constant precedent (`apps/web-platform/test/scripts/run-migrations-unmerged-gate.test.ts:77,262`) and pinning constant placement directly after `run()`.
2. Quantified `audit-models.sh` `--fix` O(P²) fork scaling (`F(P + 6) + 5` forks = `192` today at `P = 11`, reaching `~1.05s` uncontended / `~63s` @ 60× at `P = 17`), proving the `~1s` upgrade trigger in `ALL_PAIRS_FIX_TIMEOUT_MS` fires right before 60× contention breaches 60s.
3. Identified an editing hazard (`L54` in `run()`, `L64` and `L78` in `makeFixtureRoot()` also match `^  \}\);$`, 36 matches vs 33 tests) and embedded a zero-dependency, comment-safe Python verification one-liner covering AC1 + AC2 + AC3 (including all 8 `describe()` closings).

### New Considerations Discovered

- Corrected line-range and count citations against `origin/main` (`main-health-monitor.yml:442-529` and `:526-529`, `lint-ratchet.py:86,190-200,889`, `skill-security-scan.test.ts:195-278,384-431,455`, `29` inline `rmSync` calls, and `28 test*()` + `6` hook timeout sites).
- Completed Phase 4.5 Network-Outage Deep-Dive confirming all 4 layers (L3 firewall, L3 DNS/routing, L7 TLS/proxy, L7 application) are verified with concrete offline artifacts and exact early-exit paths (`audit-models.sh:32,250,253,277,282`).

## Overview

Post-merge `main-health-monitor` run `42969580089` (2026-11-11T06:01Z, on `#12554`'s merge commit `f94e57a8`) failed `test-bun` when the Fable 5.2 convergence test in `plugins/soleur/test/model-launch-review.test.ts` hit Bun's default 5000ms per-test timeout (`5007.34ms`) under runner CPU contention. This plan closes `#12651` (Epic `#11556`, Lever D) by adding explicit per-test timeouts to all 25 `spawnSync`-invoking tests in `plugins/soleur/test/model-launch-review.test.ts` using Bun's numeric 3rd-argument convention (`30_000` for 24 tests and `60_000` for the O(P²) `EVERY declared pair` test), while leaving the 8 pure in-process tests at Bun's 5000ms default and leaving `audit-models.sh` untouched.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; does not apply to edits under `plugins/soleur/test/`)

## Problem Statement / Motivation

`scripts/test-all.sh` runs `bun test plugins/soleur/` with no `--timeout` flag and no `bunfig.toml` timeout override, so every test in `plugins/soleur/test/model-launch-review.test.ts` inherits Bun's 5000ms per-test default.

Under CPU contention on `ubuntu-24.04` runners (both `main-health-monitor.yml` and `ci.yml` `test-bun`), fork-heavy bash subprocess tests inflate by 40×–60×:

- The failing Fable 5.2 convergence test (`plugins/soleur/test/model-launch-review.test.ts:795`) runs 3 `spawnSync("bash", [AUDIT_SH, ...])` calls (`--detect`, `--fix` with 11 `sed -i -E` passes, `--detect`), taking `123.45ms` uncontended locally and overshooting to `5007.34ms` (40.6×) in CI.
- Auditing all 33 tests in `model-launch-review.test.ts` revealed 24 sibling `spawnSync` tests in the same flake class — notably `EVERY declared pair maps its stale id to its own target` (`model-launch-review.test.ts:240`), which writes one file per `AUTOFIX_PAIRS` entry (11 files × 11 pairs = 121 `sed -i -E` forks + 71 helper/startup forks = 192 total forks), taking `509.72ms` uncontended locally (4.1× slower than the test that timed out, projecting to `20.7s–30.6s` under 40.6×–60× contention and growing quadratically with each model launch).
- Several multi-spawn and full-audit sibling tests (`[2b] distinguishes...` at `175.49ms`, `PREFIX` 9-spawn loop at `175.25ms`, `SYNTHESIZED pair` at `121.15ms`, `BINARY` at `119.00ms`, `EOL` at `115.08ms`, `Sonnet` at `114.86ms`, `Opus and Sonnet` at `103.00ms`, `Haiku 4.5` tests at `82.56–87.57ms`, and single-spawn full-audit/`--fix` tests at `56.43–77.28ms`) all share the same 5000ms cliff.

Fixing only line 795 would leave the slower sibling tests exposed to the exact same `ci/main-broken` monitor flake.

## Proposed Solution

Apply surgical per-test timeout overrides in `plugins/soleur/test/model-launch-review.test.ts` per CTO technical rulings T1 and T2:

1. Declare two module-level timeout constants immediately **after `run()`** (between `run()` and `makeFixtureRoot`, keeping `AUDIT_SH` / `CURRENT_IDS` line anchors stable and colocalizing the timeouts with the helper that spawns `audit-models.sh`), with concise rationale comments referencing symbol anchors only (no line numbers per constitution; no `knowledge-base/...` path literals so `scripts/test-affected-kb-consumers.test.sh` stays clean):

   ```typescript
   // #12651: `audit-models.sh` forks bash/grep/sed pipelines and can inflate
   // 40x-60x under CI contention (123ms -> 5007ms on `main-health-monitor`).
   // Pass on every `test(...)` that spawns `audit-models.sh` (`run()` /
   // `spawnSync()`; `#4096` shape in `skill-security-scan.test.ts`); pure
   // in-process tests keep Bun's 5s default.
   const SPAWN_TEST_TIMEOUT_MS = 30_000;

   // `EVERY declared pair` writes one fixture per `AUTOFIX_PAIRS` entry and
   // runs `--fix` (O(P^2) `sed -i -E` forks: ~510ms at P=11 -> ~21s-31s at
   // 40x-60x contention). If uncontended runtime passes ~1s, batch `sed -e`
   // in `audit-models.sh` rather than raising this further.
   const ALL_PAIRS_FIX_TIMEOUT_MS = 60_000;
   ```

2. Use the compact single-line closing form (`}, SPAWN_TEST_TIMEOUT_MS);` and `}, ALL_PAIRS_FIX_TIMEOUT_MS);`, matching 20/34 inline timeout sites in `plugins/soleur/test/*.ts` including `grok-agent-discoverability.test.ts`, `grok-inspect-contract.test.ts`, and `terraform-target-parity.test.ts`) so existing test bodies are NOT re-indented and the diff stays minimal (~45 changed lines):

   ```typescript
   test("fable 5 / 5.1 / 5.2 converge in one --fix run; a dated variant is untouched", () => {
     // ... unchanged body ...
   }, SPAWN_TEST_TIMEOUT_MS);
   ```

   **Editing hazard (do not blind-replace `^  \}\);$`):** Three non-test lines in `plugins/soleur/test/model-launch-review.test.ts` — `L54` (inside `run()`), `L64`, and `L78` (inside `makeFixtureRoot()`) — also match `^  \}\);$` (36 matches vs 33 tests). Only edit closing lines paired with the 25 `spawnSync`-invoking `test("...", () => {` blocks (lines >= 117), and leave all 8 `describe(...)` closings at column 0 (`});`) untouched.

3. Pass `SPAWN_TEST_TIMEOUT_MS` as the numeric 3rd argument to 24 of the 25 `spawnSync`-invoking `test(...)` calls in `plugins/soleur/test/model-launch-review.test.ts`:
   - `reports a stale config model ID as auto-fixable` (L117)
   - `excludes test fixtures and archive paths from auto-fix targets` (L127)
   - `all-clear run still enumerates every check` (L140)
   - `exits non-zero with drift, zero when clean` (L163)
   - `--fix swaps stale config IDs but never touches test/archive` (L182)
   - `pin/pricing/tier-map are flag-only — --fix never edits them` (L212)
   - `--fix maps a stale Sonnet id to claude-sonnet-5-5` (L227)
   - `the script itself refuses to run on a non-convergent pair table` (L306)
   - `a stale id that is a PREFIX of its successor does not self-flag forever` (L330)
   - `the prefix invariant holds for a SYNTHESIZED pair, independent of today's table` (L378)
   - `an id at end-of-line with no trailing newline is still detected` (L426)
   - `--fix rewrites the stale id ONLY, leaving longer variants byte-identical` (L448)
   - `the [1] report names EVERY hit and renders ids without the boundary char` (L484)
   - `[2b] distinguishes pin-matches-install, skew, and no-install` (L507)
   - `[2b] presence probe is anchored — a longer id does not vouch for its prefix` (L577)
   - `[2b] presence probe is left-anchored — a Bedrock-form token does not vouch for the id` (L627)
   - `a BINARY file carrying a stale id is never selected or rewritten` (L659)
   - `Opus and Sonnet stale ids each map to their OWN tier target in one run` (L693)
   - `the DATED Haiku 4.5 id is detected and rewritten to claude-haiku-5-5` (L732)
   - `the UNDATED Haiku 4.5 id is detected and rewritten too (the id boundary keeps it a separate pair)` (L748)
   - `must-PASS: a config file on claude-haiku-5-5, or carrying only a longer lookalike token, is clean` (L760)
   - `a root containing a NEWLINE is refused (exit 64): it would split the file lists the scan builds` (L772)
   - `anti-vacuity: an unreadable --root fails the scan, it never reports a clean 'none'` (L783)
   - `fable 5 / 5.1 / 5.2 converge in one --fix run; a dated variant is untouched` (L795 — the `#12651` failure)

4. Pass `ALL_PAIRS_FIX_TIMEOUT_MS` as the numeric 3rd argument (`}, ALL_PAIRS_FIX_TIMEOUT_MS);`) to `EVERY declared pair maps its stale id to its own target` (L240).

5. Leave the 8 pure in-process tests (L87, L94, L101, L105, L203, L264, L290, L724 — zero `spawnSync` calls, `< 1.2ms` each) unchanged at Bun's 5000ms default.

6. Leave `plugins/soleur/skills/model-launch-review/scripts/audit-models.sh` and all test assertions/fixtures completely untouched.

## Files to Edit

- `plugins/soleur/test/model-launch-review.test.ts` — declare `SPAWN_TEST_TIMEOUT_MS = 30_000` and `ALL_PAIRS_FIX_TIMEOUT_MS = 60_000` immediately after `run()`; pass them via compact single-line closing args (`}, SPAWN_TEST_TIMEOUT_MS);` / `}, ALL_PAIRS_FIX_TIMEOUT_MS);`) to the 25 `spawnSync`-invoking `test(...)` blocks (24 with `SPAWN_TEST_TIMEOUT_MS`, 1 with `ALL_PAIRS_FIX_TIMEOUT_MS`).

## Files to Create

None.

## Hypotheses

Triggered by the `timeout` substring in `#12651` (`hr-ssh-diagnosis-verify-firewall` / `plan-network-outage-checklist.md`). This is a local CPU-contention subprocess timeout, not a network outage; every network layer is explicitly opted out with concrete verification artifacts:

1. **L3 firewall allow-list:** Opted out — zero outbound or SSH connections occur in `plugins/soleur/test/model-launch-review.test.ts` or in the `--detect`/`--fix`/fixture-`audit` paths of `audit-models.sh`. Verification artifact: `git grep -n -E 'fetch\(|http://|https://|curl|ssh|gh ' plugins/soleur/test/model-launch-review.test.ts` returns only a comment URL (`:27`) and a SKILL.md prose assertion (`:111-112`); `git grep -n '\.github' plugins/soleur/test/model-launch-review.test.ts` returns 0 matches; `git grep -n -E 'curl|wget|gh api|http' plugins/soleur/skills/model-launch-review/scripts/audit-models.sh` shows `gh api` (`:343,350-351`) is reachable only when `$ROOT/.github` contains a workflow pinning `anthropics/claude-code-action@` (`:332-333`), which no fixture in `model-launch-review.test.ts` creates (`--detect` exits at `:250`/`:253`, `--fix` exits at `:277`/`:282`, and `git rev-parse` at `:32` is skipped because every test passes `--root`).
2. **L3 DNS / routing:** Opted out — same offline verification artifact above; all test roots are local `mkdtempSync(join(tmpdir(), ...))` directories.
3. **L7 TLS / proxy layer:** Opted out — same offline verification artifact above; no HTTPS requests are issued during `bun test plugins/soleur/test/model-launch-review.test.ts`.
4. **L7 application / runner layer (causal):** Verified — `main-health-monitor` run `42969580089` timed out at `5007.34ms` against Bun's default 5000ms per-test timeout (`.github/workflows/main-health-monitor.yml:442-529` → `scripts/test-all.sh:7750` `bun test plugins/soleur/`, no `--timeout` flag). Local uncontended 3-run max for L795 is `123.45ms` (40.6× contention inflation on the shared `ubuntu-24.04` runner), and L240 is `509.72ms` uncontended.

### Network-Outage Deep-Dive (Phase 4.5 Verification)

- **L3 firewall allow-list:** Verified opt-out (`git grep` confirms zero outbound/SSH calls and zero `$ROOT/.github` fixtures in `model-launch-review.test.ts`; `audit-models.sh:343,350-351` unreachable).
- **L3 DNS / routing:** Verified opt-out (all 20 `mkdtempSync` roots in `model-launch-review.test.ts` are local tempdirs).
- **L7 TLS / proxy:** Verified opt-out (zero HTTPS traffic during test execution).
- **L7 application / runner:** Verified causal (`5007.34ms` vs Bun's 5000ms default in `main-health-monitor` run `42969580089` against `123.45ms` local max). Zero network-layer gaps remain before implementation.

## Technical Considerations

- **Architecture impacts:** None — test-only timeout configuration in one existing Bun test file.
- **Performance & defense-relaxation bounds:** Zero impact on uncontended runtime (~1.50s for all 33 tests; even under uniform 60× contention across the file, ~90s stays inside the 10-min monitor step). Relaxing the per-test timeout from 5s to 30s/60s affects three bounded surfaces:
  1. *Single-test hang ceiling:* moves from 5s to 30s (24 tests) or 60s (`EVERY declared pair`), well inside `main-health-monitor.yml`'s 10-min `Run test suite` step cap (`.github/workflows/main-health-monitor.yml:485`) and `ci.yml` `test-bun`'s 20-min job cap (`.github/workflows/ci.yml:1902`). Bun 1.4.5's native watchdog thread interrupts `spawnSync` at the per-test deadline (proven by run `42969580089` timing out at `5007.34ms`).
  2. *Systemic 25-test hang sum:* because `scripts/test-all.sh:7750` runs `bun test plugins/soleur/` without `--bail`, if a broken `audit-models.sh` hung every `spawnSync` test simultaneously, `24 × 30s + 60s = 13 min` exceeds `main-health-monitor.yml`'s 10-min step cap; this is bounded externally by the 10-min step timeout (with `Stage leg report` running `if: always()` to emit `SOLEUR_MAIN_HEALTH bun=failure` and preserve captured logs) and caught pre-merge inside `ci.yml` `test-bun`'s 20-min ceiling.
  3. *Mid-band performance regression (5s–30s):* a genuine slowdown pushing a ~120ms test into 6s–29s will no longer trip Bun's 5s default; accepted because 5s already false-fires on healthy runs under routine CI contention.
- **Security considerations:** None — no credentials, auth, network, or production code touched.
- **Ratchet compatibility:**
  - `scripts/test-affected-kb-consumers.test.sh` reads `scripts/test-affected-kb-consumers.baseline.txt:90`, which pins `knowledge-base/project/plans/archive` from `model-launch-review.test.ts` (lines 76, 80, 133). New comments MUST NOT contain `knowledge-base/...` strings, and existing archive fixture paths MUST remain intact.
  - `plugins/soleur/scripts/lint-ratchet.py:86,190-200,889` (`eslint-test-dirs`) runs ESLint (`apps/web-platform/eslint.test-dirs.config.mjs`, `--no-inline-config`) across `plugins/soleur/test/**` with a zero-findings baseline (`scripts/lint-ratchet-eslint-test-dirs.baseline.txt`). Both constants (`SPAWN_TEST_TIMEOUT_MS`, `ALL_PAIRS_FIX_TIMEOUT_MS`) are actively referenced so `@typescript-eslint/no-unused-vars` stays clean. Fresh worktrees missing `apps/web-platform/node_modules/.bin/eslint` fail closed with exit 2 (`npm ci --ignore-scripts --prefix apps/web-platform` recovers).
- **TypeScript / Bun compatibility:** Empirically verified on Bun `1.4.5` (`bun test` accepts numeric 3rd argument on `test(label, fn, timeoutMs)`). Across `plugins/soleur/test/*.ts`, **34/34** inline numeric timeout sites (`28` `test*()` 3rd-arg + `6` `beforeAll`/`afterAll` 2nd-arg; `31/34` underscored per `knowledge-base/project/constitution.md:73`, `3/34` plain ints; `0` `{ timeout: ... }`) use numeric timeouts; 3 files also use file-level `setDefaultTimeout(...)`.
- **Formatting:** Preserve 2-space indentation and existing trailing-comma style; use compact single-line closing `}, SPAWN_TEST_TIMEOUT_MS);` / `}, ALL_PAIRS_FIX_TIMEOUT_MS);` so unchanged test bodies are not re-indented.
- **NFR impacts:** Improves CI reliability (Epic `#11556`, Lever D) without weakening test assertions or production behavior.

### Precedent-Diff (Phase 4.4)

| Dimension | Canonical Repo Precedents | Planned (`model-launch-review.test.ts`) | Verdict |
|---|---|---|---|
| **Timeout arg syntax** | 34/34 inline sites in `plugins/soleur/test/*.ts` use numeric args (28 `test*()` 3rd-arg + 6 `beforeAll`/`afterAll` 2nd-arg; 31/34 underscored; 0 `{ timeout }`). | Numeric 3rd arg with underscores (`30_000`, `60_000`). | Exact match. |
| **Closing-line format** | 20/34 sites use compact `}, <timeout>);` (`grok-agent-discoverability.test.ts:131`, `grok-inspect-contract.test.ts:190,203`, `terraform-target-parity.test.ts` ×9); 14/34 use multiline (`skill-security-scan.test.ts` ×8, `cloud-init-user-data-size.test.ts` ×6). | Compact `}, SPAWN_TEST_TIMEOUT_MS);` / `}, ALL_PAIRS_FIX_TIMEOUT_MS);`. | Matches compact majority; avoids ~650 lines of re-indent churn. |
| **Named constants vs inline literals** | `plugins/soleur/test/*.ts` uses inline literals (max 9/file); wider-repo precedent `apps/web-platform/test/scripts/run-migrations-unmerged-gate.test.ts:77,262,278,298,316` declares `const SLOW_SUBPROCESS_TIMEOUT_MS = 45_000;` and passes `}, SLOW_SUBPROCESS_TIMEOUT_MS);` across sibling tests. | `SPAWN_TEST_TIMEOUT_MS = 30_000` (24 sites) + `ALL_PAIRS_FIX_TIMEOUT_MS = 60_000` (1 site) placed right after `run()`. | Matches wider-repo precedent + CTO T2; prevents 24 bare magic numbers. |
| **Sibling-class coverage** | `skill-security-scan.test.ts:195-278` left 7 fast `spawnSync` tests at 5s default. | All 25/25 `spawnSync` tests covered uniformly; 8/8 pure tests stay at 5s (CTO T1). | Strictly cleaner file-level invariant. |

## Alternative Approaches Considered

- **Option A for T1 (override only the 12 multi-spawn / multi-file `--fix` tests):** Ruled by CTO agent, 2026-12-12: Apply explicit per-test timeouts to all 25 `spawnSync`-invoking tests in `plugins/soleur/test/model-launch-review.test.ts`, leaving the 8 pure in-process tests at Bun's 5000ms default - single-spawn audit/`--fix` tests (`L117`, `L127`, `L448`, `L577`, `L627`) fork 11–25+ child processes and project to 3.1–4.6s under 40.6×–60× contention, so a narrow 12-test cut leaves sibling flake exposure and an arbitrary latency cutoff.
- **`20_000` uniform timeout or `{ timeout: 20_000 }` object syntax:** Ruled by CTO agent, 2026-12-12: Use Bun's numeric 3rd-argument syntax with `SPAWN_TEST_TIMEOUT_MS = 30_000` (24 tests) and `ALL_PAIRS_FIX_TIMEOUT_MS = 60_000` (`EVERY declared pair`, `L240`) - `20_000` is already breached by `L240`'s 509.72ms × 40.6× = 20.7s projection, `{ timeout }` breaks the numeric-argument convention across all 34 inline timeout sites in `plugins/soleur/test/*.ts`, and `60_000` on `L240` alone preserves tight 30s bounds on the other 24 tests.
- **Refactor `audit-models.sh`'s `AUTOFIX_PAIRS` `sed -i -E` loop into batched `-e` flags:** Ruled by CTO agent, 2026-12-12: Leave `audit-models.sh` completely untouched in this PR - it is production operational tooling with quoting/backreference risk and would not eliminate timeout exposure on multi-spawn audit tests. (Can be evaluated as an independent performance PR if a future launch pushes `L240` past ~1s uncontended.)
- **Global `bunfig.toml` or `bun test --timeout` override:** Rejected — silently relaxes the 5s default for all 50+ plugin `.test.ts` files and weakens hang detection on pure unit tests.
- **Refactor all 29 inline `rmSync` calls to `afterEach`:** Out of scope — touches every test body in the 818-line file for an unrequested cleanup refactor, bloating a surgical timeout fix PR.

## User-Brand Impact

- **If this lands broken, the user experiences:** No direct end-user surface changes; if the per-test timeouts are omitted or mis-specified, `main-health-monitor` and PR CI `test-bun` continue to intermittently fail on `plugins/soleur/test/model-launch-review.test.ts`, delaying PR merges and injecting false-red noise into the `ci/main-broken` signal.
- **If this leaks, the user's workflow is exposed via:** No user data, credentials, or production workflow is exposed; the diff edits only Bun test timeout arguments in a local fixture test file (`plugins/soleur/test/model-launch-review.test.ts`).
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Test-only timeout adjustment in a plugin unit test suite (`meta/machinery`) touches no path in preflight Check 6's `SENSITIVE_PATH_RE`, no user data, and no production runtime behavior.

## Observability

```yaml
liveness_signal:
  what: "GitHub Actions main-health-monitor test-bun leg green runs (TEST_GROUP: bun executing bun test plugins/soleur/)"
  cadence: "scheduled per main-health-monitor.yml cron + every PR via ci.yml test-bun"
  alert_target: "ci/main-broken GitHub issue opened/updated by main-health-monitor.yml"
  configured_in: ".github/workflows/main-health-monitor.yml:442-529"

error_reporting:
  destination: "GitHub Actions job summary, leg-report capture artifact, and ci/main-broken issue comment"
  fail_loud: "bun test emits `(fail) ... this test timed out after <N>ms.` and exits non-zero, failing the test-bun job"

failure_modes:
  - mode: "A spawnSync test in model-launch-review.test.ts exceeds its per-test timeout under runner contention or a real audit-models.sh hang"
    detection: "bun test terminates the test at 30_000ms (or 60_000ms for EVERY declared pair) and fails the test-bun check"
    alert_route: "PR required check (`test` aggregator) blocks merge; on main, main-health-monitor.yml flags ci/main-broken"
  - mode: "ESLint or kb-consumers ratchet drift introduced in model-launch-review.test.ts"
    detection: "eslint-test-dirs (`plugins/soleur/scripts/lint-ratchet.py`) or `scripts/test-affected-kb-consumers.test.sh` exits non-zero in CI"
    alert_route: "PR CI fails before merge"

logs:
  where: "GitHub Actions test-bun job log and `$RUNNER_TEMP/leg-report/capture.txt` uploaded as artifact `monitor-leg-bun` by main-health-monitor.yml"
  retention: "14 days for monitor-leg-bun leg-report artifact (.github/workflows/main-health-monitor.yml:526-529); 90 days default for GitHub Actions workflow logs"

discoverability_test:
  command: grep -n "TEST_GROUP: bun" .github/workflows/main-health-monitor.yml
  expected_output: TEST_GROUP
```

## Open Code-Review Overlap

None. (Verified via `gh issue list --label code-review --state open --json number,title,body --limit 200` + `jq` against `plugins/soleur/test/model-launch-review.test.ts` and `audit-models.sh`: 0 matches.)

## Research Insights

### Premise Validation (Phase 0.6)

- **Issue #12651:** OPEN (`priority/p2-medium`, `type/bug`, `domain/engineering`, `ci/main-broken`, `meta/machinery`). Confirmed active and claimed on this branch (`feat-one-shot-12651-mlr-fable-timeout`, draft PR `#14026`).
- **Cited issues/PRs:** `#11556` OPEN (epic); `#12554` MERGED (merge commit `f94e57a8` where monitor run `42969580089` flaked); `#12583` CLOSED (prior sibling contention flake in `plugins/soleur/test/skill-security-scan.test.ts`, fixed via numeric per-test timeout overrides `600_000` citing `#4096` shape); `#12626` CLOSED (monitor shard contention).
- **Cited file & symbol:** `plugins/soleur/test/model-launch-review.test.ts:795` (`fable 5 / 5.1 / 5.2 converge in one --fix run; a dated variant is untouched`) exists on `origin/main` and runs three `spawnSync("bash", [AUDIT_SH, ...])` calls (`--detect`, `--fix`, `--detect`) with no explicit per-test timeout.
- **ADR corpus:** No ADR rejects per-test Bun timeout overrides.
- **Collision pre-check (`collision-precheck.sh 12651`):** Open PR `#14026` is this branch's own draft PR (`headRefName: feat-one-shot-12651-mlr-fable-timeout`). Foreign `test-all.sh` PIDs (`2500906`, `2855170`) belong to unrelated worktree `feat-one-shot-13832-g1e-secrets-star` (`#13832`). No conflicting work on `#12651`.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**

1. The Fable 5.2 convergence test (`plugins/soleur/test/model-launch-review.test.ts:795`) does not flake on Bun's default 5s per-test timeout under CI/monitor runner CPU contention.
2. All sibling `spawnSync("bash", [AUDIT_SH, ...])` tests in `plugins/soleur/test/model-launch-review.test.ts` (including the 510ms O(P²) `EVERY declared pair` test and multi-spawn audit/`--fix`/`--detect` tests) are protected against the same contention flake class in one small, test-only PR.
3. Pure in-process tests (8 tests, `< 1.2ms` each) retain Bun's 5s default timeout, and genuine hangs in `audit-models.sh` still fail fast at bounded per-test ceilings (`30_000` / `60_000`).
4. The change follows the repository's 100%-consistent numeric Bun timeout convention and passes all unit tests and repo-global ratchets (`eslint-test-dirs`, `test-affected-kb-consumers`) without altering production script `audit-models.sh`.

**Cut List:**

- `bunfig.toml` global timeout or `--timeout` flag in `scripts/test-all.sh` → property 1/2 → cut because it relaxes the 5s default across all 50+ plugin `.test.ts` suites; surgical per-test overrides already cover the property (precedent: `skill-security-scan.test.ts:238-240`).
- Refactoring `audit-models.sh`'s `AUTOFIX_PAIRS` `sed -i -E` loop into batched `-e` flags → property 2 → cut per CTO T2 ruling; touches production operational script with quoting/backreference risk and does not remove timeout exposure on multi-spawn audit tests (`[2b]`, `PREFIX`, `Fable 5.2`).
- Refactoring all 29 inline `rmSync(...)` calls into `afterEach` → unrequested cleanup refactor → cut to avoid bloating a surgical timeout PR across every test body.
- `{ timeout: 20_000 }` object syntax suggested in issue `#12651` prose → property 4 → replaced per CTO T2 ruling with numeric 3rd-argument constants (`30_000` / `60_000`) matching all 34/34 inline numeric timeout sites in `plugins/soleur/test/*.ts`.

### Measured Baseline Timings (Bun 1.4.5, 3 uncontended local runs)

Command: `bun test plugins/soleur/test/model-launch-review.test.ts` (33 tests, 173 assertions, ~1.50s total uncontended).

| Test (`plugins/soleur/test/model-launch-review.test.ts`) | Line | `spawnSync` calls | Mode / forks | Local max (3 runs) | Projected at 40.6×–60× CI contention |
|---|---:|---:|---|---:|---:|
| `EVERY declared pair maps its stale id to its own target` | L240 | 1 | `--fix` on 11 files (`P^2 + 6P + 5` = 192 forks: 121 `sed -i` + 71) | **509.72ms** | **20.7s–30.6s** |
| `[2b] distinguishes pin-matches-install, skew, and no-install` | L507 | 3 | 3× full `audit` | **175.49ms** | 7.1s–10.5s |
| `a stale id that is a PREFIX of its successor does not self-flag forever` | L330 | 9 (3×3 loop) | 3× (`--detect`, `--fix`, `--detect`) | **175.25ms** | 7.1s–10.5s |
| `fable 5 / 5.1 / 5.2 converge in one --fix run; a dated variant is untouched` (`#12651`) | L795 | 3 | `--detect`, `--fix`, `--detect` | **123.45ms** | **5007.34ms observed** (40.6×) |
| `the prefix invariant holds for a SYNTHESIZED pair, independent of today's table` | L378 | 3 | `--detect`, `--fix`, `--detect` | **121.15ms** | 4.9s–7.3s |
| `a BINARY file carrying a stale id is never selected or rewritten` | L659 | 2 | `audit`, `--fix` | **119.00ms** | 4.8s–7.1s |
| `an id at end-of-line with no trailing newline is still detected` | L426 | 3 | `--detect`, `--fix`, `--detect` | **115.08ms** | 4.7s–6.9s |
| `--fix maps a stale Sonnet id to claude-sonnet-5-5` | L227 | 2 | `audit`, `--fix` | **114.86ms** | 4.7s–6.9s |
| `Opus and Sonnet stale ids each map to their OWN tier target in one run` | L693 | 1 | `--fix` on 2 files (22 `sed -i` + 17 forks) | **103.00ms** | 4.2s–6.2s |
| `the UNDATED Haiku 4.5 id is detected and rewritten too ...` | L748 | 2 | `--detect`, `--fix` | **87.57ms** | 3.6s–5.3s |
| `the DATED Haiku 4.5 id is detected and rewritten to claude-haiku-5-5` | L732 | 3 | `--detect`, `--fix`, `--detect` | **82.56ms** | 3.4s–5.0s |
| `[2b] presence probe is anchored ...` / `left-anchored ...` | L577, L627 | 1 each | 1× full `audit` | **77.28ms / 74.35ms** | 3.1s–4.6s |
| `reports a stale config model ID ...` / `excludes test fixtures ...` / `--fix rewrites the stale id ONLY ...` | L117, L127, L448 | 1 each | 1× `audit` or `--fix` | **62.33ms / 60.19ms / 56.43ms** | 2.3s–3.7s |
| Remaining 9 `spawnSync` tests | L140, L163, L182, L212, L306, L484, L760, L772, L783 | 1–2 each | `audit`, `--detect`, `--fix`, or fast-exit | **4.76ms–40.93ms** | 0.2s–2.5s |
| 8 pure in-process tests | L87, L94, L101, L105, L203, L264, L290, L724 | 0 | FS/regex/table checks | **0.03ms–1.14ms** | `< 0.1s` |

### O(P²) Fork Scaling Forecast for `EVERY declared pair` (L240)

In `audit-models.sh:232-282`, `--fix` over `F` hit files executes `F(P + 6) + 5` forks (`P` `sed -i -E` + 6 helpers per file + 5 startup/scan forks). For L240 (`F = P`), forks = `P^2 + 6P + 5`:

| `AUTOFIX_PAIRS` (`P`) | Total forks | Projected local (~2.65ms/fork) | @ 40.6× contention | @ 60× contention | Status vs `60_000` |
|---:|---:|---:|---:|---:|---|
| **11 (today)** | 192 | **509.72ms** (measured) | 20.7s | 30.6s | 2.0× headroom (survives up to ~117×) |
| **15 (+4 launches)** | 320 | ~850ms | ~34.5s | ~51.0s | 1.18× headroom (safe) |
| **17 (+6 launches)** | 396 | **~1.05s** | ~42.6s | ~63.0s | Trips `~1s` comment upgrade trigger right before 60× hits 60s |
| **20 (+9 launches)** | 525 | ~1.39s | ~56.6s | ~83.5s | Breaches `60_000` — batch `sed -e` trigger already fired at `P = 17` |

### Repo Conventions, CI Execution & Ratchet Constraints

- **CI execution:** `.github/workflows/ci.yml:1896-1952` (`test-bun`, `timeout-minutes: 20`) and `.github/workflows/main-health-monitor.yml:442-529` (`test-bun`, `timeout-minutes: 30`, step `timeout-minutes: 10`, `TEST_GROUP: bun`) both invoke `scripts/test-all.sh:7750` (`bun test plugins/soleur/`) with no `--timeout` flag and no `bunfig.toml` override, so every test inherits Bun's 5000ms default.
- **Bun test timeout convention:** Across `plugins/soleur/test/*.ts`, **34/34** inline timeout sites (`28` `test*()` 3rd-arg + `6` `beforeAll`/`afterAll` 2nd-arg; `0` use `{ timeout: ... }`) pass numeric timeouts; 31/34 use underscore thousand separators per `knowledge-base/project/constitution.md:73` (e.g., `test*()` 3rd-arg: `skill-security-scan.test.ts:200,208,223,241,277,404,429,455`, `grok-agent-discoverability.test.ts:131`, `grok-inspect-contract.test.ts:190,203`; `beforeAll` 2nd-arg: `jsonld-escaping.test.ts:37`, `marketing-content-drift.test.ts:88`, `seo-aeo-drift-guard.test.ts:95`) and 3/34 use plain integers (`repo-hook-launchers.test.ts:153` `30000`; `terraform-target-parity.test.ts:11283,11348` `60000`). Three additional files call `setDefaultTimeout(...)`. Wider-repo named-constant precedent: `apps/web-platform/test/scripts/run-migrations-unmerged-gate.test.ts:77,262` (`SLOW_SUBPROCESS_TIMEOUT_MS = 45_000`). Empirically verified on Bun 1.4.5 that numeric 3rd arg works as expected.
- **Institutional learnings:**
  - `knowledge-base/project/learnings/2026-05-19-brainstorm-skip-to-one-shot-when-author-pre-diagnosed.md` (Session Error #2): when a single `spawnSync` test flakes at Bun's 5000ms default, audit all sibling `spawnSync` tests in the same file rather than fixing only the named instance.
  - `knowledge-base/project/learnings/test-failures/2026-05-20-bun-test-cross-file-dangling-process-misattribution.md`: Bun runs `.test.ts` files in one OS process and can misattribute dangling-process kills alphabetically across files when a subprocess test times out; surgical per-test `30_000` numeric timeouts prevent timeouts and cross-file pollution.
  - `knowledge-base/project/learnings/2026-11-09-a-fix-round-closes-the-instance-the-reviewer-named-and-leaves-its-sibling-arms.md`: close the entire sibling class, not just the reported instance.
- **Active ratchets scanning `plugins/soleur/test/model-launch-review.test.ts`:**
  - `scripts/test-affected-kb-consumers.test.sh` + `scripts/test-affected-kb-consumers.baseline.txt:90`: pins `knowledge-base/project/plans/archive` from `model-launch-review.test.ts` (lines 76, 80, 133). Do NOT alter those fixture paths and do NOT add any `knowledge-base/...` literal in comments or code inside `model-launch-review.test.ts`.
  - `plugins/soleur/scripts/lint-ratchet.py:86,190-200,889` (`eslint-test-dirs`, `apps/web-platform/eslint.test-dirs.config.mjs`, `--no-inline-config`): zero-findings baseline enforcing `@typescript-eslint/no-unused-vars` and lint rules across `plugins/soleur/test/**`.
- **Technical Rulings (CTO):**
  - **T1 (sibling test scope):** Ruled by CTO agent, 2026-12-12: Apply explicit per-test timeouts to all 25 `spawnSync`-invoking tests in `plugins/soleur/test/model-launch-review.test.ts`, leaving the 8 pure in-process tests at Bun's 5000ms default - single-spawn audit/`--fix` tests fork 11–25+ child processes and already project to 3.1–4.6s under observed 40.6×–60× CI contention, and a uniform file-level invariant ("spawns `audit-models.sh` → explicit timeout") mirrors `#4096` cleanly.
  - **T2 (timeout values, syntax, and `audit-models.sh` boundary):** Ruled by CTO agent, 2026-12-12: Use Bun's numeric 3rd-argument syntax with `const SPAWN_TEST_TIMEOUT_MS = 30_000;` for 24 of the 25 `spawnSync` tests and `const ALL_PAIRS_FIX_TIMEOUT_MS = 60_000;` for `EVERY declared pair maps its stale id to its own target` (`model-launch-review.test.ts:240-262`), and leave `audit-models.sh` untouched - numeric 3rd arg matches all 34 inline numeric timeout sites and constitution line 73, `30_000` provides ~2.85× headroom over the 10.5s 60×-projected peak of the other 24 tests, `60_000` bounds `EVERY declared pair`'s O(P²) `sed -i` work (509.72ms local → 30.6s at 60×, growing at future model launches), and keeping `audit-models.sh` untouched avoids production-script risk.
- **External Research Decision (Phase 1.6):** Skipped — strong local context, Bun 1.4.5 empirically verified, and 34/34 inline numeric timeout sites establish the exact convention.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #12651] Bump the test's timeout (`test(..., { timeout: 20000 })` or the file's convention) — the three spawnSyncs are legitimately multi-second on a loaded box; the assertion itself is sound." | `plugins/soleur/test/model-launch-review.test.ts` (L795 Fable 5.2 convergence test receives `SPAWN_TEST_TIMEOUT_MS = 30_000` numeric 3rd arg per repo convention & CTO T2 ruling) | mapped |
| 2 | "[brief] Also audit sibling multi-spawnSync tests in plugins/soleur/test/model-launch-review.test.ts that run audit-models.sh multiple times under Bun's default 5s per-test timeout so we eliminate the same flake class cleanly in one small PR without bloating scope." | `plugins/soleur/test/model-launch-review.test.ts` (full 33-test timing audit in Research Insights; all 25 `spawnSync` tests receive explicit per-test timeouts — 24 with `SPAWN_TEST_TIMEOUT_MS = 30_000`, 1 O(P²) test L240 with `ALL_PAIRS_FIX_TIMEOUT_MS = 60_000` — per CTO T1/T2 rulings; 8 pure in-process tests untouched; `audit-models.sh` untouched) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| `plugins/soleur/test/model-launch-review.test.ts` — L795 Fable 5.2 test timeout (`SPAWN_TEST_TIMEOUT_MS = 30_000`) | "Bump the test's timeout (`test(..., { timeout: 20000 })` or the file's convention)" (ask 1) | asked |
| `plugins/soleur/test/model-launch-review.test.ts` — multi-spawn sibling tests (9 tests: L163, L227, L330, L378, L426, L507, L659, L732, L748) + multi-file `--fix` tests (2 tests: L240 `ALL_PAIRS_FIX_TIMEOUT_MS = 60_000`, L693 `SPAWN_TEST_TIMEOUT_MS = 30_000`) | "Also audit sibling multi-spawnSync tests in plugins/soleur/test/model-launch-review.test.ts that run audit-models.sh multiple times under Bun's default 5s per-test timeout so we eliminate the same flake class cleanly in one small PR without bloating scope." (ask 2) | asked |
| `plugins/soleur/test/model-launch-review.test.ts` — remaining 13 single-spawn `audit-models.sh` tests (L117, L127, L140, L182, L212, L306, L448, L484, L577, L627, L760, L772, L783) receiving `SPAWN_TEST_TIMEOUT_MS = 30_000` | — | inferred — justification: CTO ruling T1 (2026-12-12) established that single-spawn full-audit/`--fix` tests fork 11–25+ subshells inside `audit-models.sh` (measured 56–77ms locally → 3.1–4.6s at observed 40.6×–60× contention), belonging to the same flake class; applying one uniform invariant ("spawns `audit-models.sh` → explicit timeout") closes the class cleanly in the same single-file diff |

### Split Assessment

- Subsystems touched: 1 — `plugins/soleur`
- Planned files: 1 | Estimated changed lines: ~45
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [x] **AC1 — Constants declared with rationale:** `plugins/soleur/test/model-launch-review.test.ts` defines `const SPAWN_TEST_TIMEOUT_MS = 30_000;` and `const ALL_PAIRS_FIX_TIMEOUT_MS = 60_000;` immediately after `run()` with brief rationale comments referencing `#12651`, `#4096`, and `AUTOFIX_PAIRS` (symbol anchors only, zero line-number pointers, and zero `knowledge-base/...` literals in the new rationale comments).
- [x] **AC2 — Fable 5.2 convergence test protected (`#12651`):** `fable 5 / 5.1 / 5.2 converge in one --fix run; a dated variant is untouched` (`plugins/soleur/test/model-launch-review.test.ts`) passes `SPAWN_TEST_TIMEOUT_MS` as its numeric 3rd argument (`}, SPAWN_TEST_TIMEOUT_MS);`).
- [x] **AC3 — Exact 25/8 `spawnSync` coverage split & `describe()` integrity:** The comment-safe verification command in `## Test Scenarios` exits 0 and prints `OK: 33 tests (24 SPAWN_TEST_TIMEOUT_MS, 1 ALL_PAIRS_FIX_TIMEOUT_MS, 8 pure)`, proving: (a) both constant declarations exist, (b) all 8 `describe(...)` closings remain bare `});`, (c) exactly 24 `}, SPAWN_TEST_TIMEOUT_MS);` closings on the 24 non-all-pairs `spawnSync`-invoking `test(...)` blocks (including Fable 5.2), (d) exactly 1 `}, ALL_PAIRS_FIX_TIMEOUT_MS);` closing on `EVERY declared pair maps its stale id to its own target`, and (e) the 8 pure in-process `test(...)` blocks have zero `run(`/`sh(`/`spawnSync(` calls and zero 3rd argument.
- [x] **AC4 — Diff scope, assertion parity, and untouched `audit-models.sh`:**
  - `git diff --name-only origin/main...HEAD -- ':!knowledge-base/' ':!specs/'` outputs exclusively `plugins/soleur/test/model-launch-review.test.ts` (all other changed files are pipeline artifacts under `knowledge-base/` or `specs/feat-one-shot-12651-mlr-fable-timeout/`).
  - `git diff --quiet origin/main...HEAD -- plugins/soleur/skills/model-launch-review/scripts/audit-models.sh` exits 0.
  - `git diff origin/main...HEAD -- plugins/soleur/test/model-launch-review.test.ts` adds only the two timeout constants/comments and the 25 compact closing-line timeout arguments (zero edits to `expect(...)` calls, `makeFixtureRoot`, `rootWith`, `run()`, or fixture strings).
  - `bun test plugins/soleur/test/model-launch-review.test.ts` exits 0 with all 33 tests passing (`33 pass`, `0 fail`, `173 expect() calls` on current `origin/main` matching pre-edit baseline).
- [x] **AC5 — Repo-global ratchets green:** Both `bash scripts/test-affected-kb-consumers.test.sh` and `python3 plugins/soleur/scripts/lint-ratchet.py eslint-test-dirs --check` exit 0 (if `apps/web-platform/node_modules/.bin/eslint` is missing in a fresh worktree, install first via `npm ci --ignore-scripts --prefix apps/web-platform`).

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — internal test-infrastructure timeout fix (`meta/machinery`). CTO technical rulings T1 and T2 were obtained via the CTO Rule interface for sibling-test scope and timeout values/syntax.

## Test Scenarios

- **`unit` — Suite execution & assertion parity:** Given the updated `plugins/soleur/test/model-launch-review.test.ts`, when running `bun test plugins/soleur/test/model-launch-review.test.ts`, then all 33 tests and 173 `expect()` calls pass with exit code 0.
- **`unit` (static verification check — do NOT add a 34th `test(...)` block) — Structural coverage audit (25 `spawnSync` vs 8 pure):** Given `plugins/soleur/test/model-launch-review.test.ts`, when running the comment-safe verification command below, then it exits 0 and prints `OK: 33 tests (24 SPAWN_TEST_TIMEOUT_MS, 1 ALL_PAIRS_FIX_TIMEOUT_MS, 8 pure)`:

  ```bash
  python3 -c 'import re,pathlib;s=pathlib.Path("plugins/soleur/test/model-launch-review.test.ts").read_text();nc=re.sub(r"/\*[\s\S]*?\*/|//.*","",s);assert re.search(r"(?m)^const SPAWN_TEST_TIMEOUT_MS = 30_000;$",nc) and re.search(r"(?m)^const ALL_PAIRS_FIX_TIMEOUT_MS = 60_000;$",nc),"missing timeout const declarations";assert len(re.findall(r"(?m)^describe\(",nc))==len(re.findall(r"(?m)^\}\);$",nc))==8,"describe() closing mismatch";bs=re.findall(r"(?m)^  test\(\"([^\"]+)\", \(\) => \{\n([\s\S]*?)^  \}(?:,\s*([^);\n]+))?\);$",s);assert len(bs)==len(re.findall(r"(?m)^\s*test(?:\.\w+)?\s*\(",nc))==33,f"parsed {len(bs)} test blocks";has=lambda b:bool(re.search(r"\b(?:run|sh|spawnSync)\s*\(",re.sub(r"/\*[\s\S]*?\*/|//.*","",b)));sp=[t for t,b,a in bs if a.strip()=="SPAWN_TEST_TIMEOUT_MS" and has(b)];ap=[t for t,b,a in bs if a.strip()=="ALL_PAIRS_FIX_TIMEOUT_MS" and has(b)];pu=[t for t,b,a in bs if a.strip()=="" and not has(b)];assert len(sp)==24 and ap==["EVERY declared pair maps its stale id to its own target"] and len(pu)==8 and any("fable 5 / 5.1 / 5.2 converge" in t for t in sp),f"mismatch: sp={len(sp)} ap={ap} pu={len(pu)}";print(f"OK: {len(bs)} tests ({len(sp)} SPAWN_TEST_TIMEOUT_MS, {len(ap)} ALL_PAIRS_FIX_TIMEOUT_MS, {len(pu)} pure)")'
  ```

- **`unit` — Regression check on `#12651` test:** Given `fable 5 / 5.1 / 5.2 converge in one --fix run; a dated variant is untouched` in `plugins/soleur/test/model-launch-review.test.ts`, when checking its `test(...)` call signature and running `bun test plugins/soleur/test/model-launch-review.test.ts`, then its 3rd argument is `SPAWN_TEST_TIMEOUT_MS` (`30_000`) and all four assertions (`--detect` rc=10, `--fix` rc=0, byte-exact rewrite preserving `claude-fable-5-1-20261101`, `--detect` rc=0) remain unchanged and pass.
- **`integration` — Repo-global ratchet verification:** Given the edited `plugins/soleur/test/model-launch-review.test.ts`, when running `bash scripts/test-affected-kb-consumers.test.sh` and `python3 plugins/soleur/scripts/lint-ratchet.py eslint-test-dirs --check`, then both exit 0 with zero new findings or baseline drift.

## Dependencies & Risks

- **Low risk — ESLint formatting/unused-vars & fresh worktree binary:** `eslint-test-dirs` runs with `--no-inline-config` and a zero-findings baseline, and requires `apps/web-platform/node_modules/.bin/eslint`. Mitigation: verify `python3 plugins/soleur/scripts/lint-ratchet.py eslint-test-dirs --check` directly before committing (recovering missing `eslint` with `npm ci --ignore-scripts --prefix apps/web-platform`).
- **Low risk — `test-affected-kb-consumers` false positive:** Adding a `knowledge-base/...` path in a comment inside `model-launch-review.test.ts` could trip the `dir-operand-tests` baseline (`scripts/test-affected-kb-consumers.baseline.txt:90`). Mitigation: AC1 forbids `knowledge-base/...` literals in the new rationale comments and AC5 runs `bash scripts/test-affected-kb-consumers.test.sh`.
- **Low risk — blind indent-2 replace hazard:** `L54` (`run()`), `L64`, and `L78` (`makeFixtureRoot()`) match `^  \}\);$`. Mitigation: edit only closing lines paired with the 25 `spawnSync`-invoking `test(...)` blocks (verified by AC3's Python check and AC4's diff check).
- **Residual growth risk:** If future model launches grow `AUTOFIX_PAIRS` from 11 to 17+ entries (`~1.05s` uncontended / `~63s` @ 60×), `EVERY declared pair`'s O(P²) `sed -i` loop will approach 60s under extreme contention; CTO T2 and the inline `ALL_PAIRS_FIX_TIMEOUT_MS` comment record the `~1s` uncontended upgrade trigger to batch `sed -e` in `audit-models.sh`.

## References & Research

- Tracking issue: `#12651` (Epic `#11556`, Lever D)
- Sibling precedents: `#4096` / PR `#4097`, `#12583` (`plugins/soleur/test/skill-security-scan.test.ts:195-278,384-431,455`); named-constant precedent (`apps/web-platform/test/scripts/run-migrations-unmerged-gate.test.ts:77,262`)
- Target test file: `plugins/soleur/test/model-launch-review.test.ts`
- Script under test (untouched): `plugins/soleur/skills/model-launch-review/scripts/audit-models.sh`
- CI workflows: `.github/workflows/ci.yml:1896-1952`, `.github/workflows/main-health-monitor.yml:442-529`, `scripts/test-all.sh:7750`
- Learnings:
  - `knowledge-base/project/learnings/2026-05-19-brainstorm-skip-to-one-shot-when-author-pre-diagnosed.md`
  - `knowledge-base/project/learnings/test-failures/2026-05-20-bun-test-cross-file-dangling-process-misattribution.md`
  - `knowledge-base/project/learnings/2026-11-09-a-fix-round-closes-the-instance-the-reviewer-named-and-leaves-its-sibling-arms.md`
