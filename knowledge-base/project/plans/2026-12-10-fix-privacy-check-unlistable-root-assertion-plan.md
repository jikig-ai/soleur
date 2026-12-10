---
title: "fix: anchor privacy-check unlistable-root assertion against ok-containing temp paths"
type: fix
date: 2026-12-10
slug: fix-privacy-check-unlistable-root-assertion
branch: feat-one-shot-13892
issue: 13892
closes: 13892
priority: low
domain: engineering
brand_survival_threshold: none
lane: cross-domain
---

# fix: anchor privacy-check unlistable-root assertion against ok-containing temp paths

## Enhancement Summary

**Deepened on:** 2026-12-10
**Sections enhanced:** 4 (`Proposed Solution`, `Research Insights`, `Acceptance Criteria`, `Test Scenarios`)
**Research agents & gates used:** Verify-the-Negative & Realism Auditor (`§4.45`), Precedent / Security / Test-Design Reviewer (`§3`/`§4.4`/`§5`), Halt Gates (`§4.6`–`§4.12`: `probe-verb-gate.sh`, `lint-guard-contract.py`, PAT sweep, unfenced Scope Check count), Live Baseline Guards (`no-egress.test.sh`, `detect-mastra.test.sh`, `guard-vacuity-floor.test.sh`)

### Key Improvements

1. Added §4.4 Precedent-Diff comparing the proposed `for` loop and exact-equality check against `privacy-check.test.sh` (`clean project`, `unreadable .env`, `telemetry`) and `detect-mastra.test.sh` (`for skipped`, `expect()`).
2. Verified every negative claim (`§4.45`), all 6 error sites in `privacy-check.sh`, and `CDPATH='' cd -- "$p" && pwd` parity empirically under `set -u` (spaces, glob metacharacters, trailing/double slashes, leading `-`, `CDPATH` set/unset).
3. Expanded the QA negative/mutation verification in `## Test Scenarios` and `tasks.md` to cover all 8 concrete mutants (M1–M8, adding stderr-only and wrong-`$ROOT` checks) and aligned verbatim stdout strings (`privacy-check: PASS=25 FAIL=0` and `no-egress: PASS=43 FAIL=0 (expected 43)`) across plan sections and `tasks.md`.

### New Considerations Discovered

- `guard-vacuity-floor.test.sh` deferral ledger is currently at exact cap (`47 <= 47`); keeping bare `[[ "$fail" -eq 0 && "$pass" -eq 25 ]]` (never `if ... -lt`) is confirmed load-bearing so `privacy-check.test.sh` stays outside `FLOOR_ALL` / `DEFERRED_DIRS`.
- Running `privacy-check.sh .` on the full `soleur` repository takes ~87 s (exceeding preflight Check 10's 15 s cap), whereas scoping `discoverability_test.command` to `plugins/soleur/skills/mastra` finishes in `0.135 s` and passes `probe-verb-gate.sh` (`rc=0`).
- Incremental runtime of adding the `ok-unlistable` loop iteration to `privacy-check.test.sh` is ~15–35 ms against the `1539 ms` (`floor`) duration weight in `scripts/suite-durations.tsv`, requiring zero shard-manifest updates.

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

Fix a path-dependent false failure in `plugins/soleur/skills/mastra/test/privacy-check.test.sh` where the `unlistable root` test case rejects any stdout containing the bare substring `ok`. Because `plugins/soleur/skills/mastra/scripts/privacy-check.sh` embeds the canonicalized `$ROOT` path in `mastra-privacy: error could not list files under <ROOT>`, any `TMPDIR` or `mktemp -d` directory whose name happens to contain `ok` (such as `tJDokw12` in CI run `48522972247`, job `test-scripts (10/12)`) fails an otherwise passing scan-error check.

## Stack Skills

- soleur:typescript-node (repo-level `apps/web-platform/tsconfig.json` detected; out of scope — diff touches bash test only)
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; next_bundled_docs=absent; out of scope — diff touches `plugins/soleur/` only)

## Files to Edit

- `plugins/soleur/skills/mastra/test/privacy-check.test.sh` — replace the bare-substring `!= *"ok"*` check in the `unlistable root` section with canonical-path exact equality shared across `unlistable` and a deterministic `ok-unlistable` regression fixture, and update the final pass-count check from `24` to `25`.

## Files to Create

None.

## Open Code-Review Overlap

None — queried all open `code-review` issues (`gh issue list --label code-review --state open --limit 200`) with standalone `jq --arg` for both `plugins/soleur/skills/mastra/test/privacy-check.test.sh` and `privacy-check`; zero matches.

## Proposed Solution

In `plugins/soleur/skills/mastra/test/privacy-check.test.sh` (the `# error and usage` block), replace the single `unlistable` test case with a shared two-case loop over `unlistable` and `ok-unlistable` that mirrors the canonicalization in `plugins/soleur/skills/mastra/scripts/privacy-check.sh` (`ROOT="$(CDPATH= cd -- "$ROOT" && pwd)"`):

```bash
# error and usage
# A failing listing (a find shim on PATH, so the case runs the same as any user, root included).
# ok-unlistable pins paths containing "ok" against bare-substring checks (#13892).
mkdir -p "$WORK/shim"
printf '#!/bin/sh\nexit 1\n' > "$WORK/shim/find"; chmod +x "$WORK/shim/find"
for name in unlistable ok-unlistable; do
  p="$WORK/$name"; mkdir -p "$p"
  canon_p="$(CDPATH='' cd -- "$p" && pwd)"
  out="$(PATH="$WORK/shim:$PATH" HOME="$FAKE_HOME" bash "$CHECK" "$p" 2>/dev/null)"; rc=$?
  [[ -n "$canon_p" && "$rc" -eq 3 && "$out" == "mastra-privacy: error could not list files under $canon_p" ]] \
    && ok || bad "unlistable root ($name): rc=$rc canon='$canon_p' out='$out'"
done
out="$(run_check --bogus 2>/dev/null)"; rc=$?
[[ "$rc" -eq 2 && -z "$out" ]] && ok || bad "unknown option: rc=$rc out='$out'"

echo "privacy-check: PASS=$pass FAIL=$fail"
[[ "$fail" -eq 0 && "$pass" -eq 25 ]]
```

Why this shape is chosen over prefix-plus-negative-substring matching (`"$out" == "mastra-privacy: error could not list files under "* && "$out" != *"mastra-privacy: ok"*`):

1. **Single-line exactness:** Exact `==` rejects any extra stdout line (including a spurious `mastra-privacy: ok`, risk line, notice line, or duplicate error), whereas `*` in Bash `[[ == ]]` matches newlines.
2. **Non-empty, exact `$ROOT` verification:** Rejects empty or wrong `$ROOT` output while mirroring `privacy-check.sh`'s exact logical path normalization (`CDPATH= cd -- "$ROOT" && pwd`, collapsing trailing/double slashes such as `TMPDIR=/tmp/ok/` and matching logical symlink preservation on macOS without diverging via `pwd -P`), with `-n "$canon_p"` guarding against setup failure under `set -u` without `set -e`.
3. **Adversarial-path safety:** Double-quoting `"$canon_p"` on the right-hand side of `[[ == ]]` forces literal comparison (no glob expansion for `*`, `?`, `[`), and makes the assertion immune to any substring in `$TMPDIR` / `$WORK` (including `ok`).
4. **Zero assertion-duplication drift:** Running `unlistable` and `ok-unlistable` through one loop ensures both fixtures exercise the exact same predicate, and `ok-unlistable` deterministically pins the `ok`-in-path trigger on every CI run regardless of random `mktemp -d` characters.
5. **Bash 3.2 / POSIX safety & sibling guard compliance:** Avoids `readlink -f`/`realpath` and `[[ =~ ]]`, keeps `2>/dev/null` to pin stdout-only emission, keeps `[[ "$fail" -eq 0 && "$pass" -eq 25 ]]` (exact `-eq`, not `if ... -lt`, so `scripts/guard-vacuity-floor.test.sh` `DEFERRED_DIRS` / `MAX_DEFERRED` ratchets remain untouched), and adds no non-allowlisted `http(s)://` URLs or `DENY` phrases that `plugins/soleur/skills/mastra/test/no-egress.test.sh` would reject.

### Precedent-Diff & Implementation Details (Deepen §4.4 / §5)

- **Exact-equality precedent in `privacy-check.test.sh`:** Matches `# clean project` (`[[ "$out" == "mastra-privacy: ok" && "$rc" -eq 0 ]]`) and `# (c) telemetry-on scripts` (full-stdout double-quoted literal `==`), while strengthening them with `-n "$canon_p"` and explicit `"$rc" -eq 3`.
- **Contrast with `# An unreadable .env`:** `unreadable .env` prints relative `.env` (no `$ROOT`) and already checks `!= *"mastra-privacy: ok"`. Because `unlistable root` aborts on the initial `find` pipeline before sections `(a)`/`(b)`/`(c)` run, stdout is strictly one line, making exact `==` strictly stronger than prefix + negative substring.
- **Loop & tally precedent in `detect-mastra.test.sh`:** The `for name in unlistable ok-unlistable` loop mirrors `detect-mastra.test.sh`'s `for skipped in ...` loop and double-quoted `==` check. Retaining `privacy-check.test.sh`'s native `ok()`/`bad()` + `[[ "$fail" -eq 0 && "$pass" -eq 25 ]]` avoids file-wide refactoring churn and keeps the file out of `guard-vacuity-floor.test.sh`'s `DEFERRED_DIRS` ratchet (`47 <= 47` at baseline).
- **Shell-safety & ADR-129:** `PATH="$WORK/shim:$PATH"` is scoped strictly per-command inside `$(...)`, never mutating the parent shell `PATH`; all new fixture directories live under `$WORK` and are reclaimed by the existing single `EXIT` trap (`trap 'rm -rf "${WORK:?}"' EXIT`), preserving ADR-129 cleanup ownership; `CDPATH='' cd -- "$p" && pwd` was empirically verified under `set -u` across spaces, glob chars (`*`, `?`, `[`, `\`), trailing/repeated slashes, leading `-`, and `CDPATH` set/unset.
- **Complete `scan_error` audit in `privacy-check.sh`:** All 6 error paths (`xtrace` exit-3 refusal, `cannot enter $1`, `could not list files under $ROOT`, two `could not read $rel` sites, and stderr-only `usage_error`) were enumerated; `unlistable root` is the sole `TMPDIR`-vulnerable test assertion.
- **Verify-the-Negative (§4.45):** All 5 negative claims (`scripts/test-all.sh` evaluates exit code only via `suite_exit_class`, zero other `$WORK`/`$TMPDIR`-dependent negative substring checks across all 276 plugin shell test suites — 68 under `skills/*/test/` + 208 under `plugins/soleur/test/`, zero regressions on `no-egress.test.sh` / `detect-mastra.test.sh` / `guard-vacuity-floor.test.sh`, product diff scope, and zero user data exposure) were verified `confirms` against live repo files.
- **Live Citation Verification (§8):** Commit `7ce06e96fbd5d859450fe7f1999d5d36585f347a` (`git merge-base --is-ancestor` on `origin/main`), PR `#13265` (`MERGED`), active rule `[id: cq-assert-anchor-not-bare-token]` in `AGENTS.md`, and label `semver:patch` were all verified live.

## User-Brand Impact

- **If this lands broken, the user experiences:** No direct end-user artifact (CI-only test suite for Soleur's internal `mastra` skill); contributors and merge-queue runs on `test-scripts (10/12)` would hit intermittent false-red failures or lose regression coverage on `privacy-check.sh`'s fail-closed exit-3 contract.
- **If this leaks, the user's [data / workflow / money] is exposed via:** No user data, workflow, or money is exposed; the test suite runs strictly against synthetic `mktemp -d` fixtures with an isolated `FAKE_HOME` and cleared `MASTRA_PLATFORM_*` environment variables.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** The change modifies a single internal bash test file under `plugins/soleur/skills/mastra/test/` with no runtime, user-facing, credential, or data-handling surface, so neither a single-user incident nor an aggregate user-facing pattern can result.

## Observability

```yaml
liveness_signal:
  what: "CI test-scripts (10/12) shard running plugins/soleur/skills/mastra/test/privacy-check.test.sh and daily main-health-monitor"
  cadence: "per-PR, per-merge-group, and daily via main-health-monitor"
  alert_target: "GitHub Actions check status on PR/merge_group and main-health-monitor issue filing"
  configured_in: ".github/workflows/ci.yml (test-scripts job) and scripts/suite-shard-legs.tsv (leg 10)"
error_reporting:
  destination: "GitHub Actions job logs for test-scripts (10/12) and stdout summary line"
  fail_loud: "FAIL: unlistable root (<name>): rc=<rc> canon='<canon_p>' out='<out>' and non-zero exit from privacy-check.test.sh"
failure_modes:
  - mode: "Path-dependent false failure when TMPDIR or mktemp -d contains substring ok"
    detection: "Deterministic in-suite ok-unlistable fixture in plugins/soleur/skills/mastra/test/privacy-check.test.sh fails immediately on any bare ok check"
    alert_route: "CI test-scripts (10/12) required check blocks merge"
  - mode: "privacy-check.sh fails to exit 3 or emits extra stdout lines on unlistable root"
    detection: "Exact-equality assertion on rc=3 and single-line stdout in privacy-check.test.sh fails loud"
    alert_route: "CI test-scripts (10/12) required check blocks merge"
logs:
  where: "GitHub Actions workflow run logs (test-scripts 10/12) and local stdout"
  retention: "GitHub Actions 90-day default log retention"
discoverability_test:
  command: bash plugins/soleur/skills/mastra/scripts/privacy-check.sh plugins/soleur/skills/mastra
  expected_output: "mastra-privacy:"
```

## Research Insights

### Premise Validation (Phase 0.6)

- **Issue #13892:** Verified `OPEN` with `closedByPullRequestsReferences: []`.
- **Collision Pre-check:** `collision-precheck.sh 13892` reported PR `#13893` (`WIP: feat-one-shot-13892`, this branch's own draft PR — no live duplicate) and three foreign `test-all.sh` PIDs belonging to an unrelated worktree (`feat-one-shot-13849-rebalance-k12-shards`).
- **Target File & Reproduction on `origin/main`:** Confirmed `plugins/soleur/skills/mastra/test/privacy-check.test.sh` contains the bare-substring defect (`"$out" != *"ok"*`) in the `unlistable root` case. Reproduced locally:
  - Default `TMPDIR`: `privacy-check: PASS=24 FAIL=0` (exit 0).
  - `TMPDIR=/tmp/ok-repro.<rand>`: `FAIL: unlistable root: rc=3 out='mastra-privacy: error could not list files under /tmp/ok-repro.<rand>/tmp.<rand>/unlistable'` (`PASS=23 FAIL=1`, exit 1).
- **ADR Corpus Check:** Grep for `privacy-check|mastra-privacy` in `knowledge-base/engineering/architecture/decisions/` returned zero hits; no rejected-alternative collision exists.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**

1. The `unlistable root` test case in `plugins/soleur/skills/mastra/test/privacy-check.test.sh` passes deterministically regardless of what characters (specifically `ok`) appear in `$TMPDIR` or `mktemp -d` output.
2. The `unlistable root` test case still fails if `privacy-check.sh` does not exit 3, does not emit the exact `mastra-privacy: error could not list files under <canon_p>` line, or emits any additional stdout line (such as `mastra-privacy: ok`).
3. No sibling assertion in `plugins/soleur/skills/mastra/test/` or other plugin shell test suites shares the same `$TMPDIR`/`$WORK` bare-substring false-failure defect.
4. A permanent in-suite regression case exercises `unlistable root` on a directory path explicitly containing `ok` (`$WORK/ok-unlistable`) so every normal CI run guards against reintroducing a bare `*"ok"*` check.

**Cut List:** None — the issue proposes a surgical assertion fix in one existing test file with no new scripts, helpers, or wrappers.

### Relevant File Paths & Callers

- `plugins/soleur/skills/mastra/test/privacy-check.test.sh` (`unlistable root` assertion with bare `!= *"ok"*`, `unreadable .env` sibling assertion using `!= *"mastra-privacy: ok"*`, and final `[[ "$fail" -eq 0 && "$pass" -eq 24 ]]` count check).
- `plugins/soleur/skills/mastra/scripts/privacy-check.sh` (`ROOT="$(CDPATH= cd -- "$ROOT" && pwd)"` canonicalization, `scan_error "could not list files under $ROOT"` emitting to stdout with exit 3, and clean verdict `mastra-privacy: ok`).
- `plugins/soleur/skills/mastra/test/no-egress.test.sh` (scans every regular file under `plugins/soleur/skills/mastra/` including `privacy-check.test.sh` against `DENY`, `DENY_REMOTE`, and the strict `ALLOW` URL allowlist).
- `plugins/soleur/skills/mastra/test/detect-mastra.test.sh` (audited — no path-dependent negative assertions).
- `scripts/test-all.sh` (auto-discovers `plugins/soleur/skills/*/test/*.test.sh`, evaluates exit code only via `suite_exit_class`, never parses `PASS=N`).
- `scripts/suite-shard-legs.tsv` & `scripts/suite-durations.tsv` (pin `privacy-check.test.sh` to shard leg `10/12`; editing an existing test file requires no shard manifest regeneration).
- **276-suite sibling audit:** All `plugins/soleur/skills/*/test/*.test.sh` and `plugins/soleur/test/*.test.sh` files were audited; zero other `$WORK`/`$TMPDIR`-dependent negative substring assertions exist.

### Institutional Learnings & Conventions

- `knowledge-base/project/learnings/2026-11-27-my-fixtures-were-all-pretty-printed-so-a-minified-package-json-read-as-ok.md`: Directly covers `privacy-check.sh`; fixtures must explicitly construct the failing input shape (`$WORK/ok-unlistable`) rather than relying on incidental test inputs.
- `knowledge-base/project/learnings/2026-09-11-a-post-write-probe-cannot-be-referenced-to-a-capture-taken-before-the-write.md` (Session Error #10) & `AGENTS.rules.md` (`cq-assert-anchor-not-bare-token`): Anchor assertions on structured output rather than bare tokens like `ok`.
- `knowledge-base/project/learnings/2026-05-07-post-build-token-gates-false-positive-on-worktree-paths.md`: Treat uncontrolled directory paths (`TMPDIR`, `mktemp`, worktree slugs) as adversarial input for substring checks.
- `ADR-193` & `scripts/guard-vacuity-floor.test.sh`: The vacuity-floor classifier matches `if`/`elif` `-lt`/`-le`/`-ge` floors, NOT bare `[[ "$fail" -eq 0 && "$pass" -eq 25 ]]`. Keeping `-eq` avoids enrolling `privacy-check.test.sh` under `DEFERRED_DIRS` and tripping `MAX_DEFERRED`.
- **Edit hazard (`no-egress.test.sh` Rule 2):** Never add a GitHub issue URL or any non-allowlisted `http(s)://` URL in comments inside `privacy-check.test.sh`; cite `#13892` plainly if commenting.
- **SpecFlow Refinement (Phase 3):** Upgraded the assertion from prefix + `!= *"mastra-privacy: ok"*` to canonical-root exact equality (`CDPATH='' cd -- "$p" && pwd` + `==`) inside a shared loop over `unlistable` and `ok-unlistable`, closing multiline stdout, empty/wrong `$ROOT`, trailing-slash normalization, and assertion-duplication holes.
- **PR labeling convention:** PR touches `plugins/soleur/`, so `semver:patch` label applies at ship time.

### Research Decision (Phase 1.6) & Functional Overlap (Phase 1.5b)

- **External Research Decision:** Skipped — strong local context, pure internal bash test assertion bug with local reproduction and zero external API/security/framework unknowns.
- **Functional Overlap Check (Phase 1.5b):** Probed all three community registries (`api.claude-plugins.dev`, `claudepluginhub.com`, Anthropic `marketplace.json`); zero overlapping skills/agents apply.
- **Research Coverage Check:** All 8 coverage questions across `Repo Research Analyst` (4/4) and `Learnings Researcher` (4/4) were answered and spot-checked against the files on disk.

## Scope Check

### Ask Mapping

<!-- markdownlint-disable MD038 -->
| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Make the assertion match the exact expected error prefix/class without rejecting the arbitrary temporary path merely because it contains `ok` — for example, assert `rc=3`, the `mastra-privacy: error could not list files under ` prefix, and absence of the exact completed-scan line `mastra-privacy: ok` rather than the substring `ok` anywhere in output." | `plugins/soleur/skills/mastra/test/privacy-check.test.sh` (`# error and usage` block: canonical-path exact equality assertion verifying `rc=3` and exact stdout `mastra-privacy: error could not list files under $canon_p`) | mapped |
<!-- markdownlint-enable MD038 -->

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `plugins/soleur/skills/mastra/test/privacy-check.test.sh` — replace bare `!= *"ok"*` in `unlistable root` with canonical-root exact equality | ask 1 ("Make the assertion match the exact expected error prefix/class without rejecting the arbitrary temporary path merely because it contains `ok`") | asked |
| `plugins/soleur/skills/mastra/test/privacy-check.test.sh` — add `ok-unlistable` fixture to the shared loop and bump `$pass -eq 24` to `25` | — | inferred — justification: deterministically exercises the `ok`-in-path collision shape on every CI run (independent of random `mktemp -d` output, per `2026-11-27-my-fixtures-were-all-pretty-printed-so-a-minified-package-json-read-as-ok.md`) while keeping the `-eq` pass-count pin that avoids tripping `scripts/guard-vacuity-floor.test.sh` ratchets |

### Split Assessment

- Subsystems touched: 1 — `plugins/soleur`
- Planned files: 1 | Estimated changed lines: 12
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [x] `plugins/soleur/skills/mastra/test/privacy-check.test.sh` (`# error and usage` block) removes the bare `!= *"ok"*` substring check and asserts `rc -eq 3`, non-empty canonical path `canon_p="$(CDPATH='' cd -- "$p" && pwd)"`, and exact stdout `"mastra-privacy: error could not list files under $canon_p"` for both `unlistable` and `ok-unlistable` through a single shared loop.
- [x] `plugins/soleur/skills/mastra/test/privacy-check.test.sh` (final tally check) updates `[[ "$fail" -eq 0 && "$pass" -eq 24 ]]` to `[[ "$fail" -eq 0 && "$pass" -eq 25 ]]`, retaining the bare `-eq` form without introducing an `if ... -lt/-le/-ge` floor.
- [x] `bash plugins/soleur/skills/mastra/test/privacy-check.test.sh` exits `0` with `privacy-check: PASS=25 FAIL=0` under (a) default `TMPDIR`, (b) a temporary `TMPDIR` containing `ok` (e.g., `ok-containing-tmpdir`), and (c) a temporary `TMPDIR` containing `ok` with a trailing slash (e.g., `ok-trailing/`).
- [x] Sibling guards remain green with zero regressions: `bash plugins/soleur/skills/mastra/test/no-egress.test.sh` exits `0` (`no-egress: PASS=43 FAIL=0 (expected 43)`), `bash plugins/soleur/skills/mastra/test/detect-mastra.test.sh` exits `0` (`detect-mastra: PASS=29 FAIL=0 CHECKS=29`), and `bash scripts/guard-vacuity-floor.test.sh` exits `0`.
- [x] Product/code diff scope: no tracked code files outside `plugins/soleur/skills/mastra/test/privacy-check.test.sh` are modified (excluding pipeline-managed artifacts under `knowledge-base/`, such as `knowledge-base/project/plans/`, `knowledge-base/project/specs/feat-one-shot-13892/`, and any learning captured by `soleur:compound`); `git diff --quiet origin/main...HEAD -- plugins/soleur/skills/mastra/scripts/privacy-check.sh` exits `0`.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — internal shell test assertion bug fix (`meta/machinery`).

## Test Scenarios

- **`unit` — Regression (in-suite deterministic `ok` path):** Given the failing `find` shim in `plugins/soleur/skills/mastra/test/privacy-check.test.sh`, when `privacy-check.sh` runs against `$WORK/ok-unlistable`, then the test asserts `rc=3` and exact stdout `mastra-privacy: error could not list files under <canon_p>` and passes (`privacy-check: PASS=25 FAIL=0`).
- **`unit` — Regression (adversarial `TMPDIR` without and with trailing slash):** Given `(t="$(mktemp -d "${TMPDIR:-/tmp}/ok-containing-tmpdir.XXXXXX")" && trap 'rm -rf "${t:?}"' EXIT && TMPDIR="$t" bash plugins/soleur/skills/mastra/test/privacy-check.test.sh && TMPDIR="$t/" bash plugins/soleur/skills/mastra/test/privacy-check.test.sh)`, then both runs exit `0` with `privacy-check: PASS=25 FAIL=0`.
- **`unit` — Negative / mutation verification (QA check during `soleur:work`, M1–M8):** Given a scratch copy of `privacy-check.sh` or `privacy-check.test.sh`, verify each mutant is killed:
  - M1: `privacy-check.sh` exits non-3 (e.g., `0` or `set -o pipefail` dropped) → fails `"$rc" -eq 3`.
  - M2: `privacy-check.sh` appends a second stdout line (`mastra-privacy: ok`, `risk:`, or `notice:`) → fails exact `==`.
  - M3: `privacy-check.sh` omits `$ROOT` (`mastra-privacy: error could not list files under` with trailing space and empty `$ROOT`) → fails `-n "$canon_p"` + exact `==`.
  - M4: `privacy-check.sh` prints wrong `$ROOT` (e.g., `.` or `~/...`) → fails exact `==`.
  - M5: `privacy-check.sh` emits `scan_error` to stderr only (`>&2`) → captured stdout is empty, fails exact `==`.
  - M6: `privacy-check.test.sh` reverts assertion to `"$out" != *"ok"*` → fails deterministically on `ok-unlistable` (`PASS=24 FAIL=1`).
  - M7: `ok-unlistable` or `unlistable` dropped from loop → fails final tally `[[ "$fail" -eq 0 && "$pass" -eq 25 ]]`.
  - M8: `$WORK/shim/find` not executable → real `find` succeeds (`rc=0`, `mastra-privacy: ok`) → fails both `"$rc" -eq 3` and exact `==`.
- **`unit` — Sibling guard verification:**
  - `bash plugins/soleur/skills/mastra/test/no-egress.test.sh` → exits `0`, prints `no-egress: PASS=43 FAIL=0 (expected 43)`.
  - `bash plugins/soleur/skills/mastra/test/detect-mastra.test.sh` → exits `0`, prints `detect-mastra: PASS=29 FAIL=0 CHECKS=29`.
  - `bash scripts/guard-vacuity-floor.test.sh` → exits `0`.

## References

- Issue: `#13892`
- Draft PR: `#13893`
- Originating PR: `#13265` (commit `7ce06e96`)
- Sharp Edge reminder: A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the threshold will fail `deepen-plan` Phase 4.6.
