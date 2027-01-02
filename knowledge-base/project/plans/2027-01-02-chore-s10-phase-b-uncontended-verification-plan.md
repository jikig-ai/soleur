---
title: "chore(9865): Stage-0 Spike S10 Phase-B uncontended live verification and closure"
type: chore
date: 2027-01-02
slug: chore-s10-phase-b-uncontended-verification
branch: feat-one-shot-9865-s10-phase-b
issue: "#9865"
ref: ["#9842", "#9854", "#9865", "#9773", "#14404", "#9853"]
lane: cross-domain
priority: p2-medium
domain: engineering
brand_survival_threshold: none
---

# chore(9865): Stage-0 Spike S10 Phase-B Uncontended Live Verification and Closure

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2027-01-02
**Sections enhanced:** Overview, Proposed Solution (§1–§3), Implementation Phases (1–4), Research Insights, Acceptance Criteria (`AC-1`–`AC-7`), Test Scenarios, Dependencies & Risks, plus synchronized `tasks.md` and `decision-challenges.md`.
**Research & review agents used:** `S10 Harness Repo Analyst`, `Learnings and Lint Gate Analyst`, `Scoped Advisor Consult (Step 4.5)`, `Plan Review Panel (Architecture Strategist + Code Simplicity + CTO DevEx + Standing Check)`, and `Sharp Edges and Realism Auditor (plan-sharp-edges.md §6.5 + Deepen Phase 4.45 Verify-the-Negative + SpecFlow)`.

### Key Improvements

1. **Eliminated 8 mechanical `work`/`ship` gate and determinism defects before execution:**
   - Fixed draft plan lint failures (`lint-infra-no-human-steps.py` co-occurrence on §3.2 and `markdownlint` `MD038` nested backticks on the Phase-B addendum bullet) and documented the hidden `ADR-355` line-350/351 adjacency hazard (`S9` row already matches `IMPERATIVE_RES`, so the adjacent `S10` row must contain zero `ACTOR_RES` tokens).
   - Made Phase 1 isolation concurrency-safe (`cq-ac-must-not-depend-on-concurrent-sessions`): replaced fixed `--bench-dir /var/tmp/s10-bench-ext4` with per-run `BENCH_DIR="$(mktemp -d /var/tmp/s10-bench-ext4.XXXXXXXX)" && chmod 0700 "$BENCH_DIR"` and explicit `OUT_DIR="$(mktemp -d /tmp/s10-uncontended.XXXXXXXX)"` (guaranteed outside the git worktree even when `TMPDIR` is overridden), and added cleanup rules on hard-stop (`EXIT_CODE=2/3`), retry, and Branch C abort.
   - Made the Mid-Run Contention Guard strictly outcome-blind (removed failure-conditioned `"transient S10-7 spike"` retry wording), extended it to catch `hostLoadAvgBefore >= 8.0` (since `run-s10-live.ts` runs offline Vitest before sampling `hostLoadAvgBefore`), required append-only recording of any `>= 8.0`-invalidated attempt, clarified that a `7/7 PASS` (`EXIT_CODE=0`) with a transient `>= 8.0` tick stands honestly (higher load is strictly stricter for wall-clock ceilings), and cleanly separated `AC-1`'s committed-artifact check from CTO `T6`'s ambient `< 8.0` capture-validity precondition.
   - Fixed Phase 4 & `AC-7` commands: `${CLAUDE_PLUGIN_ROOT:-plugins/soleur}` fallback for `technical-ruling-gate.sh --branch`, `bash -o pipefail -c` + `arrays` guard + `~60–120 s` timeout note on `kb-drift-walker.sh`, POSIX `[[:space:]]` in `ADR-355` `head -c 600 | grep -qE`, explicit carve-out of the 5 permitted rewritten anchors in `AC-5`, and accurate pre-archival/post-archival diff scope in `AC-6`.
2. **Verified 11/11 negative security/quarantine claims (`Phase 4.45`) with zero contradictions:** Confirmed `classifyQuarantineChangedPaths` (`knowledge-base/project/learnings/` NOT allowlisted), `assertSafeAncestorDirs` sticky `/var/tmp` handling, `S10_DEFAULT_HOST_PARITY_CAVEATS` lengths (`151/124/191 <= 240`), `S10-6` non-cascade on `S10-3` (`PASSED=6/7`), fail-closed `checkUpperTight` (`> 80%` -> `requires_cpx32_verification = true` even on `7/7 PASS`), and `ADR-355` / `s10-session-resume-results.md` CVE-lint window boundaries.
3. **Closed SpecFlow & governance handoff gaps:** Added explicit Phase 2 entry assertions (`EXIT_CODE`/`JQ_PARSE_FAILED`/SHA-256 parity/`BENCH_DIR_REMAINING=0`), kept-open `#9854`/`#9842` ownership citation when Branch A closes `#9865` with `requires_cpx32_verification = true`, Phase-B supersession callout for Phase-A's preserved `UX-1`/`UX-2`/Caveat #2 notes, Branch C `web-platform-release.yml` path-filter caveat, `realSdkCensusFileEdited=0` Phase-B expectation, and `pre-merge-auto-close-scan.sh` commit-message discipline across all branches.

### New Considerations Discovered

- `run-s10-live.ts › main` invokes `probeQuarantineAndOfflineSuite()` (which runs offline Vitest) **before** `runS10LiveSuite()` samples `hostLoadAvgBefore = round2(os.loadavg()[0])`; on a warm shared host, Vitest can transiently bump `1-min loadavg` right before `hostLoadAvgBefore` is recorded, so Phase 1 pre-flight waits for settle headroom (`< 6.0` where practical, strictly `< 8.0`) after Vitest pre-warm and the contention guard checks `hostLoadAvgBefore`, `hostLoadAvgAfter`, and `END_LOADAVG`.
- `ADR-355` line 350 (`S9` row in `Stage-0 Spike Status Summary`) already matches `lint-infra-no-human-steps.py` `IMPERATIVE_RES`, and the 14-line `Stage-0 Spike Status Summary` table is one `lint-cve-safe-status.py` window containing `S6`'s advisory id; the edited `S10` row on line 351 must therefore avoid both `ACTOR_RES` words and all CVE-lint banned status terms (`cleared`, `fixed`, `resolved`, `patched`, `mitigated`, `remediated`, `unaffected`, `immune`, `all clear`, `resolve clean`, `not affected/vulnerable/exposed/exploitable`).
- On this Phase-B branch forked after PR `#15059`, `S10-7` `realSdkCensusFileEdited` reports `0` (passing `<= 1`), and `knowledge-base/project/learnings/` is NOT allowlisted by `classifyQuarantineChangedPaths` — never write a learning file before `run-s10-live.ts` completes.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; note: this PR edits only `knowledge-base/` documentation and executes the existing quarantined CLI runner under `apps/web-platform/test/s10-session-resume-spike/` — zero Next.js App/Pages Router routes, layouts, or React components touched)

## Overview

Execute the bounded `$0.00` Phase-B uncontended live verification of Stage-0 Spike S10 (`#9865`, Epic `#9842`, `ADR-355` Threat `T13`) on real dm-crypt `ext4` (per-run mode-`0700` directory under `/var/tmp`) using the already-hardened `apps/web-platform/test/s10-session-resume-spike/run-s10-live.ts` harness and pinned rootless gVisor `runsc` `release-20261226.0` (`--platform=systrap --directfs=true --overlay2=root:self --network=none --host-uds=open`) while local `1-min loadavg < 8.0`. Evaluate strictly against locked pre-run `S10_THRESHOLDS` (`ADR-355`, strictly unmodified per `AP-021`), record verbatim Phase-B results (`s10-local-ext4-uncontended`, canonical `s10.resume.v1` SHA-256, `hostLoadAvgBefore`/`hostLoadAvgAfter`, full `S10-1`–`S10-7` measurements including post-Phase-A hardened live checks) append-only in `knowledge-base/project/s10-session-resume-results.md` and `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (preserving `status: proposed`, locked pre-run `S10-1`–`S10-7` rows, and verbatim Phase-A `s10-local-ext4-v3` / `17e32b47...` records), and discharge `#9865` on `7/7` PASS while keeping `#9842`, `#9854`, `#9773`, `#14404`, and `#9853` OPEN. If the uncontended run still breaches `S10-3` on cold-start `runsc` + Node + `326 MB` `claude` ELF launch while `S10-1`/`S10-2`/`S10-4`/`S10-5`/`S10-6`/`S10-7` and `matP95 <= 750 ms` pass, preserve `S10_THRESHOLDS` unmodified and escalate the verbatim uncontended measurements to `soleur:engineering:cto` for a binding append-only CTO Ruling (`T7`).

## Problem Statement / Motivation

In Phase A (`PR #15059`, commit `e4268f4027`, merged on `origin/main` with `Ref #9865`), Stage-0 Spike S10 empirically verified `5/7` gates (`S10-1`, `S10-2`, `S10-4`, `S10-5`, `S10-6`) and established the provisional Two-Stage Resume Contract (`Stage-1 default = Mechanism A + persisted _toolOrphanResetPending`; `Stage-2/3 gated upgrade = Mechanism C SessionStore RPC`; `Mechanism B` rejected as multi-host primary; `Mechanism D` structurally disqualified) and Two-Tier Deploy/Drain Contract (`SHUTDOWN_TIMEOUT_MS = 8_000 ms` container cap vs host supervisor `drain(graceMs)` + quiesce-before-replication barrier + OpenCode `opencode.db` out-of-scope note). However, Phase-A live capture `s10-local-ext4-v3` (`SHA-256 17e32b4704d87b5c13e40b57892f0038363c2735573c90653ae2a6b8b6b4a68d`) executed under heavy shared-host CPU contention (`LOADAVG=44.61->26.85` on 16 cores), causing both wall-clock gates to fail:

- **`S10-3`:** `mechADropResumeFallback` `p95=4,110.32 ms` (`min=2,058.53 ms`), `mechBNativeResume` `p95=4,039.44 ms` (`min=2,509.74 ms`), `mechCNativeResume` `p95=4,387.78 ms` (`min=2,300.21 ms`), and `staleResumeSingleRetry` `p95=7,784.97 ms` (`min=5,157.53 ms`) breached locked `2,500`/`4,500 ms` ceilings, while Mechanism C direct materialization passed at **`p95=57.89 ms <= 750 ms`** (`13x` headroom) and both `load()`/`listSubkeys()` `loadTimeoutMs` passed fail-closed.
- **`S10-7`:** `offlineSuiteDurationMs=18,859.14 ms` breached `< 15,000 ms` under `loadavg 44.61` while `prodRuntimeFilesEdited=0`, `realSdkCensusFileEdited=1`, `legalFilesEdited=0`, `boundaryGuardPassed=true`, and teardown `0/0/0/0` all passed.

Additionally, after capturing `s10-local-ext4-v3`, 12-seat review hardening landed in `apps/web-platform/test/s10-session-resume-spike/` (repaired fail-open `checkUpperTight` across all `S10-3` `p95Ms`/`maxMs` ceilings; `hostLoadAvgBefore`/`hostLoadAvgAfter` in hashed JSON; live wire `duplicatedTurns` counting; raw `SDK_STALE_RESUME_SESSION_ID` assertion; rotated `(A,B,C)` round interleaving; first-token `sessionStoreLoadMs` snapshotting; live post-`SIGKILL` reconnect turn; crash-close ephemeral gate cancellation; `startLoopbackModelBridge` `res.on("close")` + `!res.writableEnded`; fail-closed `git merge-base` / teardown probes; cached `boundary-guard.test.ts` AST closure edges). Per **CTO Ruling `T6` (`2026-12-31`)**, `#9865` stays OPEN until one `$0.00` uncontended Phase-B pass (`1-min loadavg < 8.0` on real dm-crypt `ext4`) exercises that hardened harness live against locked `S10_THRESHOLDS`. Local host load is below `8.0`, pinned `runsc` is present, and `/var/tmp` is dm-crypt `ext4`.

## Proposed Solution

### 1. Phase-1 Execution Preconditions & Uncontended Live Capture (`$0.00`)

Run the existing hardened harness directly from the worktree without modifying any TypeScript, test, or production files:

1. **Execution Preconditions & Pre-Flight (read-only checks + offline Vitest pre-warm):**
   - Verify worktree CWD equals `/data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-9865-s10-phase-b`.
   - Verify pinned `runsc` (`/home/jean/.cache/soleur/runsc-release-20261226.0/runsc`) and sibling `gvisor-bin/gvisor_sentry` exist with non-group/world-writable modes; verify `/var/tmp` is real `ext4` (`0xef53`, sticky `1777`, uid `0`).
   - Verify `apps/web-platform/node_modules/.bin/{tsx,vitest}`, `@anthropic-ai/claude-agent-sdk-linux-x64/claude` (`2.1.354`), `/usr/lib/claude-code/claude` (`2.1.358`), and `node` (`v26.15.1`) exist.
   - Verify `git status --short` has **zero** non-allowlisted modified/untracked files (`run-s10-live.ts › classifyQuarantineChangedPaths` allowlists only `s10-session-resume-spike/`, `s10-session-resume-results.md`, `ADR-355`, `plans/`, `specs/`, and up to 1 `real-sdk-files.ts` edit; `knowledge-base/project/learnings/` is **NOT** allowlisted, so never create a learning file before running `run-s10-live.ts`, and always write `--out` under `/tmp/` outside the git worktree).
   - Run the offline S10 Vitest suite once (`cd apps/web-platform && ./node_modules/.bin/vitest run test/s10-session-resume-spike/`) to both confirm `4/4` files pass pre-run and warm V8/module caches for `probeQuarantineAndOfflineSuite`'s in-runner `< 15_000 ms` `S10-7` check.
   - Sample `cat /proc/loadavg` after Vitest pre-warm settles and confirm `1-min loadavg < 8.0` (prefer `< 6.0` headroom since `run-s10-live.ts` executes offline Vitest before sampling `hostLoadAvgBefore`). If transiently `>= 8.0`, wait via up to 3 bounded `schedule` timers (never a bash `sleep` loop) or pause honestly rather than recording contended data.

2. **Exact Verbatim Live Command & Non-Zero-Safe Capture (`$0.00`, zero `sudo`, zero WAN calls):**

   `run-s10-live.ts` runs `69` `runsc` containers (`68` sequential sandbox slots) plus offline Vitest (~`100–180 s` uncontended; allow `>= 300 s` command / `NotificationTimeoutSeconds`). Allocate isolated per-run directories (`BENCH_DIR` under dm-crypt `ext4` `/var/tmp` mode `0700`, `OUT_DIR` under `/tmp` outside the git worktree) and execute capture, start/end `loadavg`, exit-code capture (without `set -e` aborting on exit `1`), `sha256sum`, guarded `jq` summary, and `BENCH_DIR_REMAINING` check in a single shell invocation. Print literal `BENCH_DIR`, `OUT_DIR`, and `OUT_JSON` paths so downstream Bash calls substitute them explicitly and defer `rm -rf "<printed-OUT_DIR>"` plus `rmdir "<printed-BENCH_DIR>"` (only after verifying `BENCH_DIR_REMAINING=0`) until **after** Phase 3 read-back confirms every recorded metric and SHA-256 matches `"<printed-OUT_JSON>"`:

   ```bash
   BENCH_DIR="$(mktemp -d /var/tmp/s10-bench-ext4.XXXXXXXX)"
   chmod 0700 "$BENCH_DIR"
   OUT_DIR="$(mktemp -d /tmp/s10-uncontended.XXXXXXXX)"
   OUT_JSON="${OUT_DIR}/s10-uncontended-report.json"
   STDERR_LOG="${OUT_DIR}/s10-uncontended.stderr"
   echo "BENCH_DIR=${BENCH_DIR} OUT_DIR=${OUT_DIR} OUT_JSON=${OUT_JSON}"
   echo "START_LOADAVG=$(cat /proc/loadavg)"
   RC=0
   (
     cd /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-9865-s10-phase-b/apps/web-platform && \
       ./node_modules/.bin/tsx test/s10-session-resume-spike/run-s10-live.ts \
         --runsc /home/jean/.cache/soleur/runsc-release-20261226.0/runsc \
         --bench-dir "$BENCH_DIR" \
         --run-id s10-local-ext4-uncontended \
         --out "$OUT_JSON" >/dev/null 2>"$STDERR_LOG"
   ) || RC=$?
   echo "END_LOADAVG=$(cat /proc/loadavg)"
   echo "EXIT_CODE=${RC}"
   cat "$STDERR_LOG"
   if [[ -s "$OUT_JSON" ]]; then
     sha256sum "$OUT_JSON"
     jq '{verdict, passedGates, evaluatedGates, recommendedStage1Mechanism, recommendedStage23UpgradeMechanism, tightMarginChecks, requires_cpx32_verification, hostLoadAvgBefore: .measurements.hostParityDisclosure.hostLoadAvgBefore, hostLoadAvgAfter: .measurements.hostParityDisclosure.hostLoadAvgAfter, offlineSuiteDurationMs: .measurements.s10_7.offlineSuiteDurationMs, gates}' "$OUT_JSON" || echo "JQ_PARSE_FAILED"
   fi
   if [[ -d "$BENCH_DIR" ]]; then
     echo "BENCH_DIR_REMAINING=$(find "$BENCH_DIR" -mindepth 1 -maxdepth 1 -printf '.' | wc -c)"
   else
     echo "BENCH_DIR_MISSING=1"
   fi
   ```

   - **Expected Exit Codes (`apps/web-platform/test/s10-session-resume-spike/s10-evaluator.ts › S10_EXIT_CODES`):**
     - `0` — `PASS` (`7/7` gates pass verbatim).
     - `1` — `CRITERIA_OR_VACUITY_FAIL` (e.g., `S10-3` cold-start ceiling breach with `6/7` passing, or another gate/runtime failure).
     - `2` — `CONFIG_OR_STORAGE_GUARD_FAIL` (bad CLI args, non-block-backed `--bench-dir`, or OCI config failure; hard stop).
     - `3` — `SUBSTRATE_UNAVAILABLE` (`runsc`/`gvisor_sentry` SHA-256 mismatch or missing native `claude` ELF; hard stop).
   - **Expected Machine-Readable `stderr` Marker (`run-s10-live.ts › main`):**
     `S10_CONFORMANCE_VERDICT=<PASS|FAIL> S10_CONFORMANCE_SHA256=<64-hex> PASSED=<n>/7 LOADAVG=<before>-><after> MOCK_HITS=<n>`
   - **Outcome-Blind Mid-Run Contention Guard:** Inspect objective host-load telemetry (`START_LOADAVG` 1-min, `END_LOADAVG` 1-min, JSON `hostLoadAvgBefore`, and JSON `hostLoadAvgAfter`).
     - If the run achieved **`7/7 PASS` (`EXIT_CODE=0`)** even with a transient `>= 8.0` tick on one reading, accept that `7/7 PASS` honestly (higher host load is strictly stricter for wall-clock ceilings) and record all 4 loadavg values verbatim.
     - If the run did **not** pass `7/7` AND objective host-contention telemetry breached **`>= 8.0`** (`END_LOADAVG` 1-min `>= 8.0` OR `hostLoadAvgBefore >= 8.0` OR `hostLoadAvgAfter >= 8.0`), record that invalidated attempt's timestamp, loadavg, SHA-256, and invalidation reason for append-only inclusion in `s10-session-resume-results.md`, clean `"<printed-OUT_DIR>"` and empty `"<printed-BENCH_DIR>"` (`rmdir` only if `BENCH_DIR_REMAINING=0`), and perform at most **1** bounded retry once `1-min loadavg < 8.0` before entering Phase 2 triage. Never retry on a failing metric when all loadavg readings stayed `< 8.0`.
   - **Hard-Stop / Abort Cleanup Rule:** On `EXIT_CODE=2`, `EXIT_CODE=3`, or any Branch C abort without valid `$OUT_JSON`, capture `$STDERR_LOG` diagnostics first, then remove `"<printed-OUT_DIR>"` (`rm -rf "<printed-OUT_DIR>"`) and remove `"<printed-BENCH_DIR>"` via `rmdir` only if `BENCH_DIR_REMAINING=0` (never blindly `rm -rf` a non-empty bench dir before auditing teardown).

### 2. Three-Branch Deterministic Outcome Triage (`AP-021` & CTO Ruling `T6` Contract)

Never edit `S10_THRESHOLDS` in `apps/web-platform/test/s10-session-resume-spike/s10-evaluator.ts`. Because the Phase-1 capture wrapper catches `RC=$?`, begin Phase 2 with an explicit entry check: verify `EXIT_CODE` (`0` vs `1`; hard-stop on `2`/`3`), `[[ -s "<printed-OUT_JSON>" ]]`, `sha256sum "<printed-OUT_JSON>"` === `S10_CONFORMANCE_SHA256`, absence of `JQ_PARSE_FAILED`, and `BENCH_DIR_REMAINING=0`. Then route strictly on the verbatim uncontended `s10.resume.v1` JSON output:

- **Branch A — Verbatim `7/7` PASS (`EXIT_CODE=0`, `S10_CONFORMANCE_VERDICT=PASS`, `PASSED=7/7`):**
  - All 7 locked gates (`S10-1`–`S10-7`) pass verbatim under uncontended dm-crypt `ext4` load.
  - Record `tightMarginChecks` and `requires_cpx32_verification` honestly: `checkUpperTight` flags any `S10-3` `p95Ms` or `maxMs` metric `> 80%` of ceiling (`mechA/B/C p95 > 2,000 ms` or `max > 3,200 ms`, `mat p95 > 600 ms`, `staleRetry p95 > 3,600 ms` or `max > 5,200 ms`), setting `requires_cpx32_verification = true` even on `7/7 PASS`. When `requires_cpx32_verification = true`, explicitly cite kept-open `#9854` and `#9842` in both `s10-session-resume-results.md` and the PR `#15151` body as the tracking owners for target-host `cpx32` verification before `ADR-355` exits `status: proposed` or Stage 1 reaches GA.
  - Record Phase-B verbatim results append-only in `s10-session-resume-results.md` and `ADR-355`.
  - Close `#9865` via standalone `Closes #9865` on its own line in PR `#15151` body (per `wg-use-closes-n-in-pr-body-not-title-to`; never in the PR title or commit messages; keep `#9842`, `#9854`, `#9773`, `#14404`, and `#9853` OPEN with `Ref` only).
- **Branch B — Uncontended Cold-Start `S10-3`-Only Breach (`EXIT_CODE=1`, `PASSED=6/7`):**
  - Applies **only** when ALL of the following hold verbatim in `"<printed-OUT_JSON>"` (note: in `s10-evaluator.ts`, `S10-6` depends only on `S10-2 && S10-4 && S10-5`, so an `S10-3`-only breach produces `PASSED=6/7`):
    - `S10-1`, `S10-2`, `S10-4`, `S10-5`, `S10-6`, and `S10-7` (`prodRuntimeFilesEdited === 0`, `otherSharedHelperFilesEdited === 0`, `legalFilesEdited === 0`, `boundaryGuardPassed === true`, `offlineSuiteDurationMs < 15_000`, `incrementalSpendUsd === 0`, `adr355RemainsProposed === true`, `teardown` `0/0/0/0`) ALL pass;
    - `measurements.s10_3.mechCMaterializationDelta.p95Ms <= 750`;
    - `measurements.s10_3.loadTimeoutFailClosedVerified === true` AND `measurements.s10_3.listSubkeysTimeoutFailClosedVerified === true`;
    - Both `START_LOADAVG` and `END_LOADAVG` (`1-min`) and `hostLoadAvgBefore`/`hostLoadAvgAfter` are `< 8.0`;
    - The **only** failing gate is `S10-3` on cold-start `runsc` + Node + `326 MB` `claude` ELF launch latency (`mechADropResumeFallback`, `mechBNativeResume`, `mechCNativeResume`, and/or `staleResumeSingleRetry` `p95Ms`/`maxMs`).
  - **Action:** Spawn `soleur:engineering:cto` (`Rule on this technical question. Do NOT use AskUserQuestion.`) with the verbatim uncontended `s10.resume.v1` JSON metrics (`min/p50/p95/max/mean` for all 5 `s10_3` latency summaries, `phaseBreakdownP95Ms`, `tightMarginChecks`, `requires_cpx32_verification`, `hostLoadAvgBefore`/`hostLoadAvgAfter`, `S10-7` `offlineSuiteDurationMs`, and all `S10-1`/`S10-2`/`S10-4`/`S10-5`/`S10-6` verdicts) to issue binding **CTO Ruling `T7`** (keeping locked `S10_THRESHOLDS` unmodified per `AP-021`). Append `T7` directly inside `## Decision Classes` of `knowledge-base/project/specs/feat-one-shot-9865-s10-phase-b/decision-challenges.md` (no blank line before it, Class `technical`, Ruling starting `Ruled by CTO agent, 2027-01-02: <decision> - <rationale>`, zero unescaped inner `|`), record the verbatim `6/7` evaluator output PLUS the append-only `CTO Ruling T7` addendum in `s10-session-resume-results.md` and `ADR-355`, and follow `T7` verbatim on `#9865` (`Closes #9865` on its own line in PR `#15151` body ONLY if `T7` explicitly discharges `#9865`; otherwise keep `#9865` OPEN with `Ref #9865` and omit any prose containing close-keywords for `#9865` per `pre-merge-auto-close-scan.sh`).
- **Branch C — Any Other Uncontended Failure (`EXIT_CODE=1/2/3` outside Branch B):**
  - Covers any failure of `S10-1`, `S10-2`, `S10-4`, `S10-5`, `S10-6`, `S10-7`, `matP95 > 750 ms`, `loadTimeout` check, or an unexpected hardened-harness runtime error (such as the Scenario 3b `s10-driver.mjs` `errorText` overwrite edge case if `claude 2.1.358` omits `SDK_STALE_RESUME_SESSION_ID` from stderr and empties `staleRetryMs`).
  - **Action:** Do NOT weaken locked `S10_THRESHOLDS` or retry indefinitely. Spawn `soleur:engineering:cto` (`Rule on this technical question. Do NOT use AskUserQuestion.`) with the verbatim diagnostics/JSON for binding **CTO Ruling `T7`**, persist `T7` inside `## Decision Classes` of `decision-challenges.md`, and follow `T7` verbatim (recording verbatim FAIL honestly append-only and keeping `#9865` OPEN with `Ref #9865` unless `T7` explicitly authorizes a bounded quarantined harness bugfix + fresh uncontended re-run mirroring S9 Phase B; note that any edit under `apps/web-platform/test/s10-session-resume-spike/` triggers `.github/workflows/web-platform-release.yml` on merge, deploying an unchanged runtime image with zero runtime-code changes).

### 3. Append-Only Documentation Update Contract

1. **`knowledge-base/project/s10-session-resume-results.md`:**
   - Update YAML frontmatter `date: 2027-01-02` and `status:` (the two permitted rewritten frontmatter lines: `phase-b-uncontended-pass-7-of-7` on Branch A, `phase-b-uncontended-cto-t7-conditional-pass` on Branch B discharged by `T7`, or `phase-b-uncontended-fail` on Branch C / non-discharged `T7`); keep `epic: 9842`, `issue: 9865`, `adr: ADR-355`, `spend_usd: 0.00`.
   - Preserve the existing Phase-A `> **Status (CTO Ruling T6, 2026-12-31):**` blockquote verbatim and append a second `> **Phase-B Uncontended Live Verification (`2027-01-02`):**` callout line immediately below it naming `s10-local-ext4-uncontended`, its 64-hex SHA-256, `PASSED=<n>/7`, `loadavg`, `requires_cpx32_verification`, and `#9865` status (`ADR-355` remains `status: proposed`).
   - Preserve all 6 existing Phase-A `##` sections (`Executive Summary`, `Verbatim Phase-A Scoreboard (s10-local-ext4-v3)`, `Four-Mechanism Comparative Matrix`, `Two-Tier Deploy/Drain Semantics Contract`, `Product UX & Legal Compliance Matrix`, `Hardware-Parity & Local Contention Caveats`) verbatim with zero deleted lines — and do NOT add banned status words near Mechanism D's advisory id inside `## Four-Mechanism Comparative Matrix`.
   - Append exact heading `## Phase-B Uncontended Live Verification (Run s10-local-ext4-uncontended)` at EOF with three subsections:
     - `### Phase-B Capture Identity & Execution Environment` (verbatim CLI command, run ID `s10-local-ext4-uncontended`, `measuredAtUtc`, exit code, full stderr marker line `S10_CONFORMANCE_VERDICT=... S10_CONFORMANCE_SHA256=<64-hex> PASSED=<n>/7 LOADAVG=... MOCK_HITS=...`, `sha256sum` parity, `START_LOADAVG`/`END_LOADAVG` and JSON `hostLoadAvgBefore`/`hostLoadAvgAfter`, `runsc`/`gvisor_sentry`/SDK/`claude` versions, dm-crypt `ext4` `0xef53` scratch under `/var/tmp`, `$0.00` spend, `0/0/0/0` teardown + `BENCH_DIR_REMAINING=0`, plus any `>= 8.0`-invalidated attempt logged append-only if a contention retry occurred).
     - `### Verbatim Phase-B Scoreboard (S10-1–S10-7)` (complete 7-gate table reporting all verbatim measurements from `s10.resume.v1`, including `S10-3` full `min/p50/p95/max` + `phaseBreakdownP95Ms`, `tightMarginChecks`, `requires_cpx32_verification`, post-review hardened live checks — live wire `duplicatedTurns`, raw `SDK_STALE_RESUME_SESSION_ID`, rotated `(A,B,C)` rounds, first-token `sessionStoreLoadMs`, live post-`SIGKILL` reconnect turn, crash-close ephemeral gate cancellation — and `S10-7` `offlineSuiteDurationMs` + `realSdkCensusFileEdited=0` + `0/0/0/0` teardown).
     - `### Phase-B Discharge Disposition` (or `### Binding CTO Ruling T7 (2027-01-02, Append-Only Addendum)` if Branch B/C triggers `T7`), explicitly stating that Phase B supersedes/discharges Phase-A's preserved `UX-1`/`UX-2` pending notes and Hardware-Parity Caveat #2, and citing kept-open `#9854`/`#9842` as owners of `requires_cpx32_verification` when `true`.
   - Do NOT insert relative Markdown links to unarchived `plans/` or `specs/` files (which `ship` Phase 6.45 archives, causing `kb-drift-walker.sh` `broken_link` errors).

2. **`knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`:**
   - Keep YAML frontmatter `status: proposed` on line 3 (byte ~105, inside `run-s10-live.ts`'s `adrText.slice(0, 600)` check) and add NO `^adr:` line anywhere (`scripts/check-adr-ordinals.sh`).
   - Keep `#### Spike S10 (#9865) — Locked Pre-Run Criteria (Ruled by CTO Agent, 2026-12-31, Items T1–T5)` and its 7-row `S10-1`–`S10-7` table **100% verbatim** (`AP-021`).
   - Preserve the Phase-A `- **Post-Run Append-Only Addendum — Phase-A Contended Run & CTO Ruling T6 ...**` bullet verbatim, and **append** a new sibling bullet immediately after it starting with `- **Post-Run Append-Only Addendum — Phase-B Uncontended Run (2027-01-02, Run s10-local-ext4-uncontended, SHA-256 <8-hex>...):**` recording verbatim Phase-B metrics, `tightMarginChecks`/`requires_cpx32_verification`, `#9865` discharge status, and any binding CTO Ruling `T7`.
   - Update the 5 permitted in-place anchors cleanly:
     1. `#### Stage-0 Spike Status Summary` `| **S10** | #9865 | ...` row (preserve the Phase-A `s10-local-ext4-v3` / `17e32b47...` summary verbatim inside the cell and append `**Phase B** (...)` with verbatim metrics, SHA-256, `requires_cpx32_verification`, and `#9865` discharge status; `#9842`/`#9854`/`#9773`/`#14404`/`#9853` stay OPEN);
     2. `### Threat Model (T1–T13)` `| **T13** |` row (`Target Control` & `Residual` cells updated from Phase-A pending note to Phase-B verification outcome and `requires_cpx32_verification` state);
     3. `## Consequences` (`Neutral` bullet: `S10 Phase A` -> `S10 Phase A/B`);
     4. `## Cost Impacts` (first bullet: both occurrences of `S10 Phase A` -> `S10 Phase A/B`, plus ruling range `S10 T1–T7` if `T7` fires; `$0.00` unchanged);
     5. `## NFR Impacts` (intro line: `S10 Phase A` -> `S10 Phase A/B`).
   - **Mandatory `ADR-355` Lint Safety Rules (empirically verified against repo linters):**
     - **CVE-lint table window (`scripts/lint-cve-safe-status.py`):** The entire 14-line `Stage-0 Spike Status Summary` table is ONE window containing `S6`'s advisory id. In the `S10` row, **NEVER** write `cleared`, `fixed`, `resolved`, `patched`, `mitigated`, `remediated`, `unaffected`, `immune`, `all clear`, `resolve clean`, or `not affected/vulnerable/exposed/exploitable` — use **`passed`**, **`discharged`**, **`verified`**, **`repaired`**, **`met`**.
     - **Human-step co-occurrence lint (`scripts/lint-infra-no-human-steps.py`):** Keep `ACTOR_RES` words and `IMPERATIVE_RES` words from `scripts/lint-infra-no-human-steps.py` off the same and adjacent non-blank lines. **Critical adjacency trap:** `ADR-355` line 350 (the `S9` row immediately preceding the `S10` row on line 351) already matches `IMPERATIVE_RES`, so the edited `S10` row on line 351 MUST contain **zero `ACTOR_RES` words** anywhere in the row.
     - **Markdownlint (`scripts/markdown-lint.sh` + `.markdownlint.json`):** Respect `MD001` (no heading-level skips), `MD012` (no multiple consecutive blank lines), `MD022`/`MD031`/`MD032`/`MD058` (blank lines around headings/fences/lists/tables), `MD034` (no bare URLs), `MD037`/`MD038`/`MD049`/`MD050` (use `OR`, never unescaped `||`, in tables; avoid nested single backticks), `MD047` (single trailing newline), keep `#9865` off column 0, and add no relative links to unarchived `plans/`/`specs/` files.

3. **Read-Back & Temp Cleanup:** After writing both docs, cross-check every recorded Phase-B number and the 64-hex SHA-256 against `"<printed-OUT_JSON>"`, then remove `"<printed-OUT_DIR>"` (`rm -rf "<printed-OUT_DIR>"`) and remove empty `"<printed-BENCH_DIR>"` (`rmdir "<printed-BENCH_DIR>"`, only when `BENCH_DIR_REMAINING=0`) so zero temporary artifacts remain.

## Files to Edit

- `knowledge-base/project/s10-session-resume-results.md` — Update frontmatter `date:`/`status:`, append Phase-B status blockquote, preserve all Phase-A (`s10-local-ext4-v3`) sections verbatim, and append `## Phase-B Uncontended Live Verification (Run s10-local-ext4-uncontended)` with full verbatim `S10-1`–`S10-7` scoreboard, SHA-256, loadavg, and `#9865` discharge record (plus CTO Ruling `T7` if Branch B/C triggers).
- `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` — Keep `status: proposed` on line 3 and locked `S10-1`–`S10-7` rows verbatim; append Phase-B addendum bullet below Phase-A addendum; update the 5 permitted anchors (`Stage-0 Spike Status Summary` `S10` row, Threat `T13`, `Consequences`, `Cost Impacts`, and `NFR Impacts`) with Phase-B results, `requires_cpx32_verification`, and `#9865` discharge status.

## Files to Create

- None (planning/spec artifacts — this plan, `tasks.md`, and `decision-challenges.md` — live under `knowledge-base/project/{plans,specs}/` and are archived at ship time per `wg-kb-artifacts-archived-in-pr`).

## Implementation Phases

### Phase 1: Pre-Flight & Uncontended Live Execution (`$0.00`)

- Verify worktree CWD, pinned `runsc` + `gvisor_sentry`, `/var/tmp` `ext4` (`0xef53`), `apps/web-platform/node_modules/.bin/{tsx,vitest}`, native `claude` ELFs (`2.1.354` & `2.1.358`), and clean allowlisted `git status --short` (zero files under `knowledge-base/project/learnings/` or other non-allowlisted paths).
- Run offline S10 Vitest once (`cd apps/web-platform && ./node_modules/.bin/vitest run test/s10-session-resume-spike/`) to confirm `4/4` files pass and warm V8/module caches; after Vitest settles, confirm `1-min loadavg < 8.0` (prefer `< 6.0` headroom; up to 3 bounded checks spaced via `schedule`, never bash `sleep`).
- Execute the non-zero-safe live capture command (`run-s10-live.ts --runsc /home/jean/.cache/soleur/runsc-release-20261226.0/runsc --bench-dir "$BENCH_DIR" --run-id s10-local-ext4-uncontended --out "$OUT_JSON"`, `>= 300 s` timeout), printing `BENCH_DIR`, `OUT_DIR`, `OUT_JSON`, `START_LOADAVG`, `END_LOADAVG`, `EXIT_CODE`, full stderr verdict line, `sha256sum "$OUT_JSON"`, guarded `jq` summary, and `BENCH_DIR_REMAINING`. Hard-stop on `EXIT_CODE=2` or `EXIT_CODE=3` (cleaning `$OUT_DIR` and empty `$BENCH_DIR` after diagnostics).
- Apply the Outcome-Blind Mid-Run Contention Guard: accept `7/7 PASS` (`EXIT_CODE=0`) honestly; if not `7/7 PASS` AND (`END_LOADAVG` 1-min `>= 8.0` OR `hostLoadAvgBefore >= 8.0` OR `hostLoadAvgAfter >= 8.0`), preserve invalidated-attempt metadata for append-only logging, clean `$OUT_DIR` and empty `$BENCH_DIR`, and perform at most 1 bounded retry once `1-min loadavg < 8.0`.

### Phase 2: Outcome Triage & Conditional CTO Ruling `T7` Gate

- Run the Phase-2 entry assertion: confirm `EXIT_CODE` (`0` vs `1`), `[[ -s "<printed-OUT_JSON>" ]]`, `sha256sum "<printed-OUT_JSON>"` === `S10_CONFORMANCE_SHA256`, absence of `JQ_PARSE_FAILED`, and `BENCH_DIR_REMAINING=0`.
- Extract full `S10-1`–`S10-7` measurements from `"<printed-OUT_JSON>"` via `jq` and classify deterministically into **Branch A** (`7/7` PASS, `EXIT_CODE=0`), **Branch B** (`6/7`, `S10-3` cold-start-only breach while `S10-1`/`S10-2`/`S10-4`/`S10-5`/`S10-6`/`S10-7`, `matP95 <= 750 ms`, and both `loadTimeout` checks pass under `< 8.0` loadavg), or **Branch C** (any other uncontended failure).
- If **Branch B** or **Branch C**, spawn `soleur:engineering:cto` (`Rule on this technical question. Do NOT use AskUserQuestion.`) with the verbatim uncontended `s10.resume.v1` JSON metrics and caveats, and append binding **CTO Ruling `T7`** directly inside `## Decision Classes` of `knowledge-base/project/specs/feat-one-shot-9865-s10-phase-b/decision-challenges.md`.
- Confirm `apps/web-platform/test/s10-session-resume-spike/s10-evaluator.ts` (`S10_THRESHOLDS`) remains 100% unmodified (`git diff -- apps/web-platform/test/s10-session-resume-spike/s10-evaluator.ts` is empty).

### Phase 3: Append-Only Documentation Updates & Temp Read-Back Cleanup

- Update `knowledge-base/project/s10-session-resume-results.md` per §3.1 (preserving all Phase-A `s10-local-ext4-v3` sections/tables verbatim, appending `## Phase-B Uncontended Live Verification (Run s10-local-ext4-uncontended)`, documenting supersession of Phase-A pending notes, and recording any invalidated contention attempt if retried).
- Update `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` per §3.2 (keeping `status: proposed` on line 3 inside bytes `0..600`, locked `S10-1`–`S10-7` table 100% verbatim, respecting CVE-lint, line-350/351 adjacency human-step-lint, and markdownlint rules, appending Phase-B addendum bullet, and updating the 5 permitted anchors).
- Cross-check every recorded Phase-B metric and 64-hex SHA-256 against `"<printed-OUT_JSON>"`, then clean up `"<printed-OUT_DIR>"` (`rm -rf "<printed-OUT_DIR>"`) and remove empty `"<printed-BENCH_DIR>"` (`rmdir "<printed-BENCH_DIR>"`).

### Phase 4: Verification, Quarantine Audit & Repo Lint Gates

- Run offline S10 Vitest suite (`cd apps/web-platform && ./node_modules/.bin/vitest run test/s10-session-resume-spike/`) to confirm all `4/4` test files remain green.
- Run all repo doc/ADR/ship lint and parity gates plus pinned results-doc `markdownlint`, `ADR-355` frontmatter slice check, and the Phase-B discoverability anchor:
  - `bash scripts/markdown-lint.sh --repo-sweep`
  - `./node_modules/.bin/markdownlint --config .markdownlint.json --ignore-path /dev/null knowledge-base/project/s10-session-resume-results.md`
  - `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main`
  - `python3 -I scripts/lint-cve-safe-status.py`
  - `python3 scripts/lint-credential-path-literals.py`
  - `bash scripts/check-adr-ordinals.sh`
  - `bash -o pipefail -c 'bash scripts/kb-drift-walker.sh | jq -e "(.findings | arrays) | [.[] | select(.source_path == \"knowledge-base/project/s10-session-resume-results.md\" or .source_path == \"knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md\")] | length == 0"'` *(wall-clock ~60–120 s; set command timeout `>= 180 s`)*
  - `bash plugins/soleur/test/c4-count-parity.test.sh`
  - `bash "${CLAUDE_PLUGIN_ROOT:-plugins/soleur}/skills/ship/scripts/technical-ruling-gate.sh" --branch`
  - `head -c 600 knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md | grep -qE '^status:[[:space:]]*proposed[[:space:]]*$'`
  - `grep -nF "## Phase-B Uncontended Live Verification (Run s10-local-ext4-uncontended)" knowledge-base/project/s10-session-resume-results.md`
- Confirm `git diff --name-only origin/main...HEAD` touches zero files under `apps/web-platform/{app,components,hooks,lib,server,infra}/`, `apps/web-platform/test/{helpers,approval}/`, sibling spike dirs, `infra/`, `.github/workflows/`, `docs/legal/`, `plugins/soleur/docs/pages/legal/`, `knowledge-base/legal/`, `knowledge-base/operations/expenses.md`, or `knowledge-base/engineering/architecture/diagrams/` (only the two target KB docs, `knowledge-base/project/plans/` & `knowledge-base/project/specs/feat-one-shot-9865-s10-phase-b/` [or their `archive/` destinations after `archive-kb`], optional post-live-run `knowledge-base/project/learnings/` doc, or a CTO `T7`-authorized quarantined S10 harness fix).
- Verify commit messages and PR `#15151` prose obey `.claude/hooks/pre-merge-auto-close-scan.sh` (never embed negation-blind close-keywords in prose or commit messages — including never echoing Phase A's `never Closes #9865`; place standalone `Closes #9865` on its own line in PR `#15151` body iff Branch A `7/7` PASS or Branch B discharged by CTO Ruling `T7`, else `Ref #9865`; always keep `#9842`, `#9854`, `#9773`, `#14404`, and `#9853` OPEN).

## Technical Considerations

- **Architecture impacts:** Completes Stage-0 Spike S10 (`#9865`) under Epic `#9842` by verifying the hardened four-scenario session-resume harness (`S10-1`–`S10-7`) under uncontended dm-crypt `ext4` conditions and confirming the Two-Stage Resume Contract and Two-Tier Deploy/Drain Contract in `ADR-355`. `ADR-355` stays `status: proposed` and `#9854` stays OPEN until `#9854` finalization.
- **Performance / contention implications:** Shared-host contention (`loadavg 44.61->26.85`) caused Phase A's `S10-3` and `S10-7` failures. Even uncontended, cold-start `runsc` + Node + `326 MB` `claude` ELF launch latency could pass cleanly, pass within `< 20%` tight margin (`tightMarginChecks` -> `requires_cpx32_verification = true`), or breach `2,500 ms` while `matP95 <= 750 ms` passes cleanly — all three outcomes are handled deterministically without moving locked pre-run thresholds.
- **Security / quarantine considerations:** Zero production code, shared test helpers, infra, CI workflows, or legal docs are modified. `run-s10-live.ts` verifies `runsc` + `gvisor_sentry` via `O_NOFOLLOW` SHA-256, enforces `bigint` `statfsSync` block-storage guards + `assertSafeAncestorDirs` + mode-`0700` checks, runs concurrent two-tenant isolation (`S10-5`: `0` leaks + `positiveControlFound === true` + `11/11` adversarial rejections + live `deleteSession` subkey cascade), enforces CLO C2 recursive PII/path/IPv4/IPv6/secret redaction before writing `--out` (`O_NOFOLLOW`, `0o600`), and audits `0/0/0/0` lingering resources both before and after `rmSync`.
- **NFR impacts:** Assessed against `knowledge-base/engineering/architecture/nfr-register.md` (`NFR-001`/`NFR-007`/`NFR-008`/`NFR-012`/`NFR-024`/`NFR-026`/`NFR-033`/`NFR-038`). Zero production NFRs change status in Stage 0; `nfr-register.md` is untouched.

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub Issues & PRs Verified Live (`2027-01-02` via `gh issue view` / `gh pr view`):**
  - Target `#9865` (`spike(S10): session resume across pod delete, node move and redeploy`): **OPEN** (Phase-A PR `#15059` / commit `e4268f4027`, verified ancestor of `origin/main`, merged with `Ref #9865` per CTO Ruling `T6`).
  - Epic `#9842`, ADR tracking issue `#9854`, `#9773`, `#14404`, and legal tracking issue `#9853`: all **OPEN**.
  - Spend approval `#14941` (bundled S2/S0 `cpx32` conformance) was already retired in PR `#15062`; S10 Phase B runs strictly at `$0.00`.
- **Collision Precheck (`bash "${CLAUDE_PLUGIN_ROOT}/scripts/collision-precheck.sh" 9865`):**
  - Exited `10` reporting `prs=15151 foreign=none`. Verified live via `gh pr view 15151` that `PR #15151` is **this branch's own draft PR** (`headRefName: "feat-one-shot-9865-s10-phase-b"`, `isDraft: true`). Zero foreign colliding PRs or runs.
- **Host & Harness Preconditions Verified Live (`2027-01-02`):**
  - Pinned rootless `runsc` `release-20261226.0` (`06e29aac4d74d9f23d68b3c1c23a760e62b78446908b8d8ef3620130a026eeb4`, `19,827,945` bytes, mode `0755`, uid `1000`) and sibling `gvisor-bin/gvisor_sentry` (`8e3d3ab807d599577de5798770c0a954024896c68240589414819f4398faf0e7`, `57,195,079` bytes, mode `0755`, uid `1000`) exist and match `runsc-pin.ts › RUNSC_PIN` verbatim.
  - `/var/tmp` is real dm-crypt `ext4` (`/dev/mapper/shared`, `stat -f -c '%T 0x%t'` -> `ext2/ext3 0xef53`, mode `1777` sticky, uid `0`). `runsc-pin.ts › assertSafeAncestorDirs` allows sticky non-leaf `/var/tmp` and accepts per-run mode-`0700` `/var/tmp/s10-bench-ext4.XXXXXXXX`; `HOST_PATH_RE` matches `/var/log/`, not `/var/tmp`, and no host path enters `s10.resume.v1` JSON.
  - Worktree `apps/web-platform/node_modules/.bin/{tsx,vitest}`, native ELF `claude` binaries (`2.1.354` under `@anthropic-ai/claude-agent-sdk-linux-x64/claude` and `2.1.358` at `/usr/lib/claude-code/claude`), and `node v26.15.1` are present; host `1-min loadavg` observed `< 8.0` (`2.80`–`7.42` during planning).
  - `S10_DEFAULT_HOST_PARITY_CAVEATS` lengths verified well below the `<= 240` char Zod cap (`151`, `124`, `191` chars).
  - `ADR-355` `status: proposed` verified on line 3 (byte ~105, inside `run-s10-live.ts`'s `adrText.slice(0, 600)` check).
  - CLI verification (`#2566`): ran `cd apps/web-platform && ./node_modules/.bin/tsx test/s10-session-resume-spike/run-s10-live.ts --help`:

    ```text
    Usage: ./node_modules/.bin/tsx test/s10-session-resume-spike/run-s10-live.ts \
      --runsc <path/to/runsc> --bench-dir <block-backed-ext4-dir> [--run-id <id>] [--out <report.json>]

    Exit codes: 0=PASS, 1=CRITERIA_OR_VACUITY_FAIL, 2=CONFIG_OR_STORAGE_GUARD_FAIL, 3=SUBSTRATE_UNAVAILABLE
    ```

  - C4 parity verified live: `bash plugins/soleur/test/c4-count-parity.test.sh` -> `Passed: 13, Failed: 0`.
  - Active `AGENTS.md` rule IDs verified present in `AGENTS.md` + `AGENTS.rules.md`: `hr-technical-fork-is-not-an-operator-question`, `hr-weigh-every-decision-against-target-user-impact`, `hr-observability-as-plan-quality-gate`, `wg-use-closes-n-in-pr-body-not-title-to`, `wg-kb-artifacts-archived-in-pr`.

### Property List & Cut List (Phase 0.6b — Mechanism Minimality Gate)

**Property List (discrete observable outcomes):**

1. One bounded `$0.00` uncontended (`1-min loadavg < 8.0`) live execution of the post-review hardened `apps/web-platform/test/s10-session-resume-spike/run-s10-live.ts` completes on real dm-crypt `ext4` (isolated per-run `/var/tmp/s10-bench-ext4.XXXXXXXX` mode `0700`) with pinned rootless `runsc` `release-20261226.0`, evaluating against locked pre-run `S10_THRESHOLDS` (strictly unmodified, `AP-021`), emitting canonical CLO-C2-redacted `s10.resume.v1` JSON + 64-hex SHA-256 + stderr verdict line (`S10_CONFORMANCE_VERDICT=... S10_CONFORMANCE_SHA256=... PASSED=<n>/7 LOADAVG=<before>-><after> MOCK_HITS=<n>`), and passing `0/0/0/0` teardown cleanup.
2. Verbatim Phase-B results (`s10-local-ext4-uncontended`, UTC timestamp, SHA-256, start/end `loadavg`, full `S10-1`–`S10-7` measurements including `S10-3` latency quantiles + `phaseBreakdownP95Ms`, `tightMarginChecks`, `requires_cpx32_verification`, and post-review hardened live checks) are recorded append-only in `knowledge-base/project/s10-session-resume-results.md` and `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` while preserving Phase-A (`s10-local-ext4-v3`, `SHA-256 17e32b47...`), locked pre-run `S10-1`–`S10-7` rows, and `ADR-355` `status: proposed` verbatim.
3. `#9865` closes (`Closes #9865` on its own line in PR `#15151` body per `wg-use-closes-n-in-pr-body-not-title-to`) on `7/7` PASS — or if an uncontended run still breaches `S10-3` on cold-start `runsc` + Node + `326 MB` `claude` ELF launch while `S10-1`/`S10-2`/`S10-4`/`S10-5`/`S10-6`/`S10-7` and `matP95 <= 750 ms` pass, routes those verbatim uncontended measurements to `soleur:engineering:cto` (`T7`) for an append-only ruling rather than weakening locked `S10_THRESHOLDS`. `#9842`, `#9854`, `#9773`, `#14404`, and `#9853` remain OPEN.
4. Zero production runtime, shared test-helper, infra, CI workflow, `expenses.md`, or legal-doc mutations; `$0.00` incremental spend; all KB/ADR/ship lint and parity gates pass.

**Cut List (mechanisms cut before implementation):**

- *New or modified spike harness/evaluator code under `apps/web-platform/test/s10-session-resume-spike/`* -> Property 1 -> Already built, 12-seat review-hardened, and merged in Phase-A PR `#15059` (`e4268f4027`); `run-s10-live.ts`, `session-resume-bench.ts`, `s10-evaluator.ts`, `runsc-pin.ts`, and `resume-contract.ts` already implement every Phase-B live check and fail-closed `checkUpperTight` fix. **Cut** (re-evaluated only under Branch C + CTO Ruling `T7` if a concrete runtime defect surfaces).
- *Retroactively weakening locked `S10_THRESHOLDS` in `s10-evaluator.ts`* -> Property 3 -> Forbidden by `AP-021`, CTO Ruling `T6`, and the brief; any uncontended `S10-3` cold-start breach with `6/7` + `matP95 <= 750 ms` passing routes to an append-only `soleur:engineering:cto` ruling (`T7`). **Cut.**
- *Provisioning a Hetzner `cpx32` VM or spending cloud budget* -> Property 1/4 -> `#14941` retired in PR `#15062`; CTO Ruling `T6` and the brief authorize `$0.00` local dm-crypt `ext4` verification at `1-min loadavg < 8.0`. **Cut.**
- *Editing C4 diagrams (`model.c4`/`views.c4`/`spec.c4`) or `nfr-register.md`* -> Property 2/4 -> `ADR-355` stays `status: proposed` with zero live runtime topology changes (`model.c4` explicitly omits `proposed` `ADR-355`; `c4-count-parity.test.sh` passes `13/13`; zero Stage-0 NFR status changes). **Cut.**

### Value-Proposition Measurement (Phase 0.6c)

- Running locally on dm-crypt `ext4` (per-run mode-`0700` dir under `/var/tmp`) at `1-min loadavg < 8.0` costs **`$0.00`** incremental spend vs. provisioning a dedicated Hetzner `cpx32` test VM (`~$0.21`–`$0.28` + new spend-approval cycle after `#14941` retired in PR `#15062`), discharging `#9865` immediately at zero cost.

### Relevant File Paths, Verify-the-Negative Audit & Institutional Learnings

- **Existing S10 Harness (read-only execution, zero edits planned):**
  - `apps/web-platform/test/s10-session-resume-spike/run-s10-live.ts` (`parseS10CliArgs`, `classifyQuarantineChangedPaths`, `probeQuarantineAndOfflineSuite`, `writeReportAtomicNoFollow`, `main`)
  - `apps/web-platform/test/s10-session-resume-spike/session-resume-bench.ts` (`runS10LiveSuite`, `buildInSandboxDriverSource`, `countMaxTokenOccurrencesInRequests`, `runInSandboxDriver`, `runScenario3bRound`)
  - `apps/web-platform/test/s10-session-resume-spike/s10-evaluator.ts` (`S10_THRESHOLDS`, `S10_DEFAULT_HOST_PARITY_CAVEATS`, `checkUpperTight`, `evaluateS10Results`, `serializeS10Report`, `HOST_PATH_RE`, `S10_EXIT_CODES`)
  - `apps/web-platform/test/s10-session-resume-spike/runsc-pin.ts` (`RUNSC_PIN`, `PINNED_GVISOR_HELPER_SHA256`, `assertBlockBackedFilesystem`, `assertSafeAncestorDirs`, `validateBrokerSocketDir`, `validateClaudeConfigDirectory`, `verifyInstalledRunscBinary`)
  - `apps/web-platform/test/s10-session-resume-spike/resume-contract.ts` (`ControlPlaneResumeCoordinator`, `ApprovalGateLifecycleManager`, `DeployDrainCoordinator`, `TenantScopedSessionStore`)
- **Post-Phase-A Hardened Live Paths Executing for the First Time in Phase B:**
  - `session-resume-bench.ts`: live wire `duplicatedTurns` counting (`countMaxTokenOccurrencesInRequests`), raw `SDK_STALE_RESUME_SESSION_ID` assertion in Scenario 3b (watch `s10-driver.mjs` `catch (err)` vs `result.errors` edge case), rotated `(A,B,C)` round interleaving, first-token `sessionStoreLoadMs` snapshotting, live post-`SIGKILL` reconnect turn (`i === 1` `'eager'`), `onCrashClose` ephemeral gate cancellation, and `startLoopbackModelBridge` `res.on("close")` (`!res.writableEnded`) guard.
  - `s10-evaluator.ts`: repaired fail-closed `checkUpperTight` across all `S10-3` `p95Ms` and `maxMs` ceilings (`tightMarginChecks` populates whenever `measured > ceiling * 0.80`, setting `requires_cpx32_verification = true` even on a `7/7` PASS) and `hostLoadAvgBefore`/`hostLoadAvgAfter` inside hashed `s10.resume.v1` JSON.
  - `run-s10-live.ts`: fail-closed `git merge-base origin/main HEAD` quarantine probe (`knowledge-base/project/learnings/` is NOT allowlisted — do not write any learning file before running `run-s10-live.ts`, and write `--out` under `/tmp/` outside the git worktree), `adrText.slice(0, 600)` check for `status: proposed`, and pre/post-delete fail-closed teardown audit.
  - `boundary-guard.test.ts`: cached `memoizedDiskReader` AST closure edges cutting offline Vitest duration well below `< 15,000 ms`.
- **Deepen Phase 4.45 Verify-the-Negative Audit:** `11/11` negative security/quarantine claims confirmed directly against worktree source (`run-s10-live.ts`, `s10-evaluator.ts`, `runsc-pin.ts`, `session-resume-bench.ts`, `ADR-355`, `s10-session-resume-results.md`, `model.c4`); `0` contradictions.
- **Applicable Institutional Learnings:**
  - `knowledge-base/project/learnings/2026-12-31-s10-session-resume-spike-phase-a-and-fix-round-learnings.md`
  - `knowledge-base/project/learnings/2026-12-30-s9-phase-b-uncontended-caveat-schema-and-micro-denominator-io.md`
  - `knowledge-base/project/learnings/2026-12-30-s9-warm-pool-luks-attach-rootless-runsc-and-guard-hardening.md`
  - `knowledge-base/project/learnings/best-practices/2026-04-19-markdownlint-fix-mangles-issue-ref-at-line-start.md`
- **Open questions (research not found):** None — all research, review, and deepen coverage questions answered with direct file/symbol/command verification.

## Open Code-Review Overlap

None — verified live via `gh issue list --label code-review --state open --json number,title,body --limit 200` + standalone `jq --arg` across `knowledge-base/project/s10-session-resume-results.md`, `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`, and `apps/web-platform/test/s10-session-resume-spike/run-s10-live.ts`.

## Architecture Decision (ADR/C4)

### ADR

Amend `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` append-only to record Phase-B uncontended live S10 (`#9865`) verification results (`s10-local-ext4-uncontended`, canonical `s10.resume.v1` SHA-256, `requires_cpx32_verification`, `#9865` discharge status, and any binding append-only CTO Ruling `T7` if Branch B/C triggers), while preserving `status: proposed` on line 3, all locked pre-run `S10-1`–`S10-7` rows (`AP-021`), and the verbatim Phase-A `s10-local-ext4-v3` (`17e32b47...`) record.

### C4 views

**No C4 impact** — verified by reading all three model files (`knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,spec.c4}`) AND running `bash plugins/soleur/test/c4-count-parity.test.sh` (`Passed: 13, Failed: 0`). Checked:

- **External human actors:** `founder`, `emailSender`, `publicReader`, `supportUser`, `betaContact`, `contributor` — unchanged (zero end-user or public-surface changes).
- **External systems / vendors:** `anthropic`, `github`, `hetzner`, `supabase`, `doppler`, `sentry`, `betterstack`, `cloudflare`, `flagsmith`, `stripe`, `resend`, `codex`, `devin`, `cursorCli`, `dsh`, `mistralVibe` — unchanged (`$0.00` local verification, zero new vendors or cloud resources).
- **Containers / data stores:** `platform.webapp.api`, `platform.engine.claude`, `platform.engine.opencodeEngine`, `platform.infra.workspacesVolume`, `platform.infra.gitDataStore`, `platform.infra.approvalStore`, `platform.infra.sessionStore` — unchanged (`model.c4` explicitly states `ADR-355 (tenant sandboxed executor) is proposed with no runtime change, so it is deliberately not modelled`).
- **Actor/surface access relationships & derived cardinalities:** zero workflows, monitors, skills, agents, or SSH provisioners added or modified (`c4-count-parity.test.sh` `13/13` PASS).

### Sequencing

`ADR-355` stays `status: proposed` and tracking issues `#9842`, `#9854`, `#9773`, `#14404`, and `#9853` remain OPEN until remaining Stage-0 items complete and `#9854` finalizes.

## User-Brand Impact

- **If this lands broken, the user experiences:** No immediate live user-facing impact because this PR modifies only two `knowledge-base/` files (`s10-session-resume-results.md` and `status: proposed` `ADR-355`) with zero production code, UI, infra, or legal-doc mutations; an inaccurate Stage-0 record could only misinform downstream Stage-1 engineering (`#9854`), which remains gated behind dedicated Stage-1 PRs, `S6` two-tenant red-team CI, and `cpx32` conformance. *(If Branch C + CTO `T7` ever authorizes a quarantined S10 harness fix under `apps/web-platform/test/s10-session-resume-spike/`, `web-platform-release.yml` runs on merge deploying an unchanged runtime image with zero production-code changes.)*
- **If this leaks, the user's data / workflow / money is exposed via:** Zero real customer data, credentials, or production paths enter the `$0.00` synthetic local benchmark (`0` WAN calls); CLO C2 recursive redaction in `s10-evaluator.ts › serializeS10Report` fails closed on host paths, IPv4/IPv6 literals, emails, control chars, and secret-like tokens before emitting any `s10.resume.v1` JSON.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Chosen as `none` rather than `single-user incident` because this PR executes an already-merged `$0.00` synthetic local Stage-0 benchmark and writes only append-only documentation in `knowledge-base/` (zero sensitive paths touched, zero production runtime or legal mutations); Phase-A's `single-user incident` Threat `T13` / `S10-5` isolation controls in `apps/web-platform/test/s10-session-resume-spike/` remain untouched and are re-verified live.

## Observability

```yaml
liveness_signal:
  what: "Phase-B uncontended Stage-0 Spike S10 verbatim record (s10-local-ext4-uncontended) and canonical s10.resume.v1 SHA-256 committed in knowledge-base/project/s10-session-resume-results.md and ADR-355"
  cadence: "per-run (Stage-0 spike discharge verification)"
  alert_target: "GitHub PR checks and #9865 / #9842 tracking trail"
  configured_in: "knowledge-base/project/s10-session-resume-results.md"

error_reporting:
  destination: "CLI stderr verdict line (S10_CONFORMANCE_VERDICT, S10_CONFORMANCE_SHA256, PASSED, LOADAVG, MOCK_HITS) and exit codes 0/1/2/3 from apps/web-platform/test/s10-session-resume-spike/run-s10-live.ts"
  fail_loud: "Non-zero exit code (1=CRITERIA_OR_VACUITY_FAIL, 2=CONFIG_OR_STORAGE_GUARD_FAIL, 3=SUBSTRATE_UNAVAILABLE) with explicit error prefix on stderr and fail-closed S10_REPORT_SCHEMA validation"

failure_modes:
  - mode: "Shared-host CPU contention inflates S10-3 cold-start resume latency or S10-7 offline Vitest duration (>= 15,000 ms)"
    detection: "Start/end /proc/loadavg >= 8.0 check, JSON hostLoadAvgBefore/hostLoadAvgAfter, and in-runner S10-3/S10-7 gate verdicts in s10.resume.v1 JSON"
    alert_route: "Record invalidated attempt append-only and perform at most 1 bounded retry on >= 8.0 loadavg, or escalate uncontended S10-3 measurements to soleur:engineering:cto for binding Ruling T7"
  - mode: "Non-block-backed --bench-dir (tmpfs/ramfs/overlayfs) or tampered runsc/gvisor_sentry binary"
    detection: "Fail-closed bigint statfsSync (exit 2) and O_NOFOLLOW SHA-256 verification (exit 3) in run-s10-live.ts"
    alert_route: "Immediate runner abort before any container launches"
  - mode: "KB/ADR markdownlint, human-step lint, CVE-safe-status lint, ADR ordinal, or technical-ruling-gate regression"
    detection: "Repo lint suite (markdown-lint.sh --repo-sweep, lint-infra-no-human-steps.py --changed --base origin/main, lint-cve-safe-status.py, check-adr-ordinals.sh, scoped kb-drift-walker.sh, technical-ruling-gate.sh --branch)"
    alert_route: "CI required check failure on PR #15151"

logs:
  where: "Ephemeral run-s10-live.ts stdout/stderr + temp --out JSON (deleted after Phase 3 read-back); durable redacted summary in knowledge-base/project/s10-session-resume-results.md"
  retention: "Durable KB/ADR markdown retained in git history; raw temp JSON and per-run bench dir removed after read-back SHA-256 verification"

discoverability_test:
  command: grep -nF "## Phase-B Uncontended Live Verification (Run s10-local-ext4-uncontended)" knowledge-base/project/s10-session-resume-results.md
  expected_output: "s10-local-ext4-uncontended"
```

## Encryption Posture

```yaml
# No new persistent store, network connection, or crypto/TLS/SSH change is introduced by this PR.
# Documents the existing local Stage-0 dm-crypt ext4 benchmark scratch and synthetic UDS IPC exercised read-only by run-s10-live.ts (ADR-140 / ADR-343).
at_rest:
  - store: "local-dev-dmcrypt-ext4 (/var/tmp/s10-bench-ext4.*)"
    mechanism: luks
    symmetric_key_bits: 256
    pqc_status: symmetric-256-grover-safe
    evidence: "apps/web-platform/test/s10-session-resume-spike/runsc-pin.ts:assertBlockBackedFilesystem"
    defends_against: "Offline physical disk seizure or unmounted block-device read of transient synthetic S10 benchmark scratch"
    does_not_defend: "Live unlocked host root compromise, malicious same-UID host process, or compromised gVisor sentry"
    disclosed_as: "not-publicly-claimed"
    live_verification: available
in_transit:
  - connection: "s10-runsc-sandbox -> host-uds-mock-sse-and-session-store-rpc"
    enforced_at: "apps/web-platform/test/s10-session-resume-spike/session-resume-bench.ts:startLocalMockAnthropicUdsServer"
    tls: "none (host-local AF_UNIX UDS mode 0600 inside runsc --network=none carrying synthetic decoy SSE and synthetic SessionStore RPC only)"
    min_tls_version: "none"
    cert_verification: off
    pqc_kex: n/a-plaintext-exception
    does_not_defend: "Same-UID host process compromise or compromised gVisor sentry inspecting local UDS traffic"
    disclosed_as: "not-publicly-claimed"
exception:
  justification: "Stage-0 synthetic benchmark uses host-local mode-0600 AF_UNIX UDS sockets inside --network=none with zero real credentials or customer data to measure session-resume continuity and latency."
  tracking_issue: "#9865"
  reevaluate_when: "Stage-1 production executor replaces the synthetic UDS mock with ADR-325/S3 hop-side credential injection and TLS 1.3 + X25519MLKEM768 upstream egress."
  expires_on: "2027-04-02"
```

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[brief] Run the bounded $0.00 Phase-B uncontended verification of apps/web-platform/test/s10-session-resume-spike/run-s10-live.ts against locked pre-run S10_THRESHOLDS (strictly unmodified, AP-021)" | Proposed Solution §1 / Phase 1 | mapped |
| 2 | "[brief] update knowledge-base/project/s10-session-resume-results.md and knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md (append-only, preserving status: proposed)" | Proposed Solution §3 / Phase 3 / `Files to Edit` (`s10-session-resume-results.md`, `ADR-355-tenant-sandboxed-executor-topology.md`) | mapped |
| 3 | "[brief] close #9865 on 7/7 PASS (keeping #9842, #9854, #9773, #14404, #9853 OPEN; if uncontended run still breaches S10-3 on cold-start runsc + Node + claude ELF launch while S10-1/S10-2/S10-4/S10-5/S10-6/S10-7 and matP95 <= 750 ms pass, return those uncontended measurements for an append-only CTO ruling rather than weakening locked S10_THRESHOLDS)" | Proposed Solution §2 / Phase 2 (Branches A, B, C) | mapped |
| 4 | "[issue #9865] Run a multi-turn session, then: delete the pod; replace the node; redeploy the executor (version change); crash the VMM/sandbox mid-turn. After each, resume the conversation and check transcript continuity, pending approval-gate cancellation, and that no state from another tenant is reachable. Measure resume latency. Deliverable: Resume contract for the ADR; input to the deploy/drain semantics open question." | Proposed Solution §1 & §3 / Phase 1 (hardened live 4-scenario + `S10-4` + `S10-5` run) & Phase 3 (`ADR-355` resume & deploy/drain contract verification) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Phase 1 uncontended live execution (`run-s10-live.ts` on per-run `/var/tmp/s10-bench-ext4.XXXXXXXX` with pinned `runsc` under `< 8.0` loadavg) | asks 1, 4 | asked |
| Phase 2 three-branch outcome triage & conditional CTO Ruling `T7` delegation (`decision-challenges.md`) | ask 3 | asked |
| `knowledge-base/project/s10-session-resume-results.md` (`Files to Edit`) | ask 2 | asked |
| `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` (`Files to Edit`) | asks 2, 4 | asked |
| Phase 4 offline S10 Vitest + repo doc/ADR/ship lint & parity gates (`markdown-lint.sh --repo-sweep`, pinned `markdownlint`, `lint-infra-no-human-steps.py --changed --base origin/main`, `lint-cve-safe-status.py`, `lint-credential-path-literals.py`, `check-adr-ordinals.sh`, scoped `kb-drift-walker.sh`, `c4-count-parity.test.sh`, `technical-ruling-gate.sh --branch`, `ADR-355` frontmatter slice check) | — | inferred — justification: mandatory repo CI and ship gates validating `ADR-355`, `s10-session-resume-results.md`, `decision-challenges.md`, and `S10-7` quarantine invariants |

### Split Assessment

- Subsystems touched: 1 — `knowledge-base`
- Planned files: 2 | Estimated changed lines: 160
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] **AC-1 (Verbatim Phase-B Capture Record & Clean Teardown):** The committed Phase-B section records the exact `$0.00` `s10-local-ext4-uncontended` invocation (`--runsc /home/jean/.cache/soleur/runsc-release-20261226.0/runsc --bench-dir <per-run-ext4-dir> --run-id s10-local-ext4-uncontended`), start and end `loadavg` plus JSON `hostLoadAvgBefore`/`hostLoadAvgAfter` (from a capture satisfying CTO `T6`'s `< 8.0` validity precondition, or a `7/7 PASS` run recorded honestly with all 4 values verbatim, plus any `>= 8.0`-invalidated attempt logged append-only if retried), exit code, full stderr marker (`S10_CONFORMANCE_VERDICT=... S10_CONFORMANCE_SHA256=<64-hex> PASSED=<n>/7 LOADAVG=... MOCK_HITS=...`) matching `sha256sum "<printed-OUT_JSON>"`, and verified clean teardown (`0/0/0/0` lingering containers/sockets/scratch dirs/PIDs, `BENCH_DIR_REMAINING=0`, `"<printed-OUT_DIR>"` and empty `"<printed-BENCH_DIR>"` removed after Phase 3 read-back); deterministic schema/redaction/threshold semantics remain proven offline by `s10-evaluator.test.ts`.
- [ ] **AC-2 (Full Hardened `S10-1`–`S10-7` Measurements Recorded Verbatim):** The committed Phase-B scoreboard records every verbatim `S10-1`–`S10-7` measurement from `s10.resume.v1` JSON — explicitly covering `S10-1` (`ext4` `0xef53`, pinned `runsc` + `gvisor_sentry`, SDK `0.3.354`, ELFs `2.1.354 -> 2.1.358`, `0` WAN / `0` host bleed), `S10-2` (all 4 scenarios + post-review live wire `duplicatedTurns`, raw `SDK_STALE_RESUME_SESSION_ID`, rotated `(A,B,C)` rounds, live post-`SIGKILL` reconnect turn), `S10-3` (`min/p50/p95/max` for `mechA`/`mechB`/`mechC`/`mat`/`staleRetry` + `phaseBreakdownP95Ms` + both `loadTimeout` checks), `S10-4` (crash-close ephemeral gate cancellation + `6/6` `ADR-309`), `S10-5` (`0` leaks + `posCtrl=true` + `11/11` rejections + `0` orphaned subkeys), `S10-6` (`tightMarginChecks`, `requires_cpx32_verification`, stage selection), and `S10-7` (`0` prod/shared/legal edits, `realSdkCensusFileEdited`, `offlineSuiteDurationMs`, `adr355RemainsProposed`, `0/0/0/0` teardown).
- [ ] **AC-3 (Locked Threshold Immutability & Honest Three-Branch Routing):** `apps/web-platform/test/s10-session-resume-spike/s10-evaluator.ts` (`S10_THRESHOLDS`) is strictly unmodified (`AP-021`). On Branch A (`7/7` PASS, `EXIT_CODE=0`), PR `#15151` body carries standalone `Closes #9865` on its own line (`wg-use-closes-n-in-pr-body-not-title-to`) and cites `#9854`/`#9842` as owners of `requires_cpx32_verification` when `true`. On Branch B (`6/7`, uncontended `S10-3` cold-start breach only while `S10-1`/`S10-2`/`S10-4`/`S10-5`/`S10-6`/`S10-7`, `matP95 <= 750 ms`, and both `loadTimeout` checks pass under `< 8.0` loadavg) or Branch C (any other failure), `soleur:engineering:cto` issues binding Ruling `T7` persisted inside `## Decision Classes` of `knowledge-base/project/specs/feat-one-shot-9865-s10-phase-b/decision-challenges.md` and appended verbatim to both KB docs, and `#9865` closure strictly follows `T7`. `#9842`, `#9854`, `#9773`, `#14404`, and `#9853` always remain OPEN.
- [ ] **AC-4 (Append-Only `s10-session-resume-results.md` Update):** `knowledge-base/project/s10-session-resume-results.md` updates frontmatter `date:`/`status:` (keeping `spend_usd: 0.00`), preserves the Phase-A status blockquote and all 6 existing Phase-A sections (`s10-local-ext4-v3`, `SHA-256 17e32b47...`) verbatim with zero deleted lines inside those sections, appends a Phase-B status blockquote, and appends `## Phase-B Uncontended Live Verification (Run s10-local-ext4-uncontended)` with full verbatim `S10-1`–`S10-7` scoreboard and discharge disposition (explicitly noting supersession of Phase-A pending notes, or binding CTO Ruling `T7`).
- [ ] **AC-5 (Append-Only `ADR-355` Update & Status Discipline):** `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md` retains `status: proposed` on line 3 (inside bytes `0..600`, with no `^adr:` line anywhere), preserves all locked pre-run `S10-1`–`S10-7` rows and the Phase-A addendum bullet with zero deleted lines, appends a Phase-B addendum bullet immediately below it, and updates ONLY the 5 permitted in-place anchors (`Stage-0 Spike Status Summary` `S10` row, Threat `T13` row, `Consequences` `Neutral` bullet, `Cost Impacts` first bullet, and `NFR Impacts` intro line) while honoring CVE-lint and line-350/351 human-step-lint rules.
- [ ] **AC-6 (Quarantine & Zero-Prod-Mutation Discipline):** `git diff --name-only origin/main...HEAD` touches zero files under `apps/web-platform/{app,components,hooks,lib,server,infra}/`, `apps/web-platform/test/{helpers,approval}/`, sibling spike dirs, `infra/`, `.github/workflows/`, `docs/legal/`, `plugins/soleur/docs/pages/legal/`, `knowledge-base/legal/`, `knowledge-base/operations/expenses.md`, or `knowledge-base/engineering/architecture/diagrams/` — containing strictly `knowledge-base/project/s10-session-resume-results.md`, `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`, `knowledge-base/project/plans/...` & `knowledge-base/project/specs/feat-one-shot-9865-s10-phase-b/{tasks.md,decision-challenges.md,session-state.md}` (or their `archive/` destinations after `archive-kb`), optional post-live-run learning under `knowledge-base/project/learnings/` (strictly created AFTER `run-s10-live.ts` completes), and (only if CTO Ruling `T7` under Branch C explicitly authorizes it) a quarantined fix under `apps/web-platform/test/s10-session-resume-spike/`; incremental cloud spend is `$0.00`.
- [ ] **AC-7 (Offline Suite, Discoverability Anchor, Technical-Ruling Gate, & Repo Lint/Parity Gates Green):**
  - `cd apps/web-platform && ./node_modules/.bin/vitest run test/s10-session-resume-spike/` exits `0` (`4/4` test files PASS).
  - `bash scripts/markdown-lint.sh --repo-sweep` exits `0`.
  - `./node_modules/.bin/markdownlint --config .markdownlint.json --ignore-path /dev/null knowledge-base/project/s10-session-resume-results.md` exits `0`.
  - `python3 scripts/lint-infra-no-human-steps.py --changed --base origin/main` exits `0`.
  - `python3 -I scripts/lint-cve-safe-status.py` exits `0`.
  - `python3 scripts/lint-credential-path-literals.py` exits `0`.
  - `bash scripts/check-adr-ordinals.sh` exits `0`.
  - `bash -o pipefail -c 'bash scripts/kb-drift-walker.sh | jq -e "(.findings | arrays) | [.[] | select(.source_path == \"knowledge-base/project/s10-session-resume-results.md\" or .source_path == \"knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md\")] | length == 0"'` exits `0`.
  - `bash plugins/soleur/test/c4-count-parity.test.sh` exits `0` (`13/13` PASS).
  - `bash "${CLAUDE_PLUGIN_ROOT:-plugins/soleur}/skills/ship/scripts/technical-ruling-gate.sh" --branch` exits `0`.
  - `head -c 600 knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md | grep -qE '^status:[[:space:]]*proposed[[:space:]]*$'` exits `0`.
  - `grep -nF "## Phase-B Uncontended Live Verification (Run s10-local-ext4-uncontended)" knowledge-base/project/s10-session-resume-results.md` exits `0` and prints the heading containing `s10-local-ext4-uncontended`.

## Domain Review

**Domains relevant:** Engineering (carry-forward from Phase-A CTO Rulings `T1`–`T6`; live conditional CTO `T7` delegation if Branch B/C triggers)

### Engineering

**Status:** reviewed (Phase-A CTO Rulings `T1`–`T6`, `2026-12-31`, verified intact on HEAD; live `soleur:engineering:cto` consultation wired as a deterministic gate in Phase 2 if Branch B cold-start `S10-3` breach or Branch C failure occurs)
**Assessment:** Locked pre-run thresholds (`S10-1`–`S10-7`), Two-Stage Resume Contract (`T2`), Mechanism D structural matrix (`T3`), `$0.00` live SDK/CLI execution & fail-closed `requires_cpx32_verification` (`T4`), Two-Tier Deploy/Drain Contract + OpenCode out-of-scope note (`T5`), and Phase-B uncontended discharge rules (`T6`, `1-min loadavg < 8.0`) are already settled. No new architectural fork exists at plan time; any runtime `S10-3` cold-start breach or harness edge case routes directly to `soleur:engineering:cto` (`T7`), never to the operator (`hr-technical-fork-is-not-an-operator-question`).

### Non-Relevant Domains Assessed (All 8 Swept)

- **Product:** None — zero UI surface touched (mechanical UI-surface override does not fire); Phase-A CPO conditions `CPO-S10-1`–`CPO-S10-4` (`UX-1`–`UX-6`) remain verified unchanged.
- **Legal:** None — zero legal docs or regulated-data surfaces modified (`S10-7` `legalFilesEdited === 0`; Phase-A CLO `QUARANTINED / ZERO-TRIGGER` `S10-CLO-C1`–`S10-CLO-C6` conditions preserved unchanged; `#9853` stays OPEN).
- **Operations & Finance:** None — `$0.00` incremental spend, zero cloud provisioning, zero `expenses.md` edits, CFO Kill-Switch `K3` honored.
- **Marketing, Sales, Support:** None — internal Stage-0 engineering spike verification and ADR evidence update only.

## Test Scenarios

1. **`integration` — Uncontended Live S10 Conformance Execution (`AC-1`, `AC-2`):**
   - **Given** pinned `runsc` `release-20261226.0` + `gvisor_sentry` exist under `/home/jean/.cache/soleur/runsc-release-20261226.0/`, `/var/tmp` is `ext4` (`0xef53`), a fresh mode-`0700` per-run `$BENCH_DIR` is created under `/var/tmp`, native `claude` ELFs (`2.1.354` & `2.1.358`) and `tsx`/`vitest` exist, `git status --short` has no non-allowlisted files, offline Vitest passed and settled, and `1-min loadavg < 8.0`,
   - **When** executing the non-zero-safe Phase-1 live capture invocation (`run-s10-live.ts --runsc /home/jean/.cache/soleur/runsc-release-20261226.0/runsc --bench-dir "$BENCH_DIR" --run-id s10-local-ext4-uncontended --out "$OUT_JSON"`),
   - **Then** stderr emits `S10_CONFORMANCE_VERDICT=<PASS|FAIL> S10_CONFORMANCE_SHA256=<64-hex> PASSED=<n>/7 LOADAVG=<before>-><after> MOCK_HITS=<n>`, `sha256sum "$OUT_JSON"` matches `S10_CONFORMANCE_SHA256`, `jq` extracts full `S10-1`–`S10-7` metrics without aborting on `EXIT_CODE=1`, and `BENCH_DIR_REMAINING=0`.
2. **`unit` — Offline Quarantined S10 Test Suite & `ADR-355` Frontmatter Check (`AC-1`, `AC-5`, `AC-7`):**
   - **Given** `knowledge-base/project/s10-session-resume-results.md` and `ADR-355` have been updated append-only with Phase-B results,
   - **When** running `cd apps/web-platform && ./node_modules/.bin/vitest run test/s10-session-resume-spike/` and `head -c 600 knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md | grep -qE '^status:[[:space:]]*proposed[[:space:]]*$'`,
   - **Then** all `4/4` test files pass cleanly (deterministically proving `S10_REPORT_SCHEMA`, CLO C2 redaction, `checkUpperTight`, and quarantine boundary) and `ADR-355` satisfies `run-s10-live.ts`'s `status: proposed` frontmatter check.
3. **`integration` — Branch B (`S10-3` Cold-Start Breach Only) CTO Delegation Verification (`AC-3`):**
   - **Given** `"<printed-OUT_JSON>"` reports `EXIT_CODE=1`, `PASSED=6/7` (`S10-1`, `S10-2`, `S10-4`, `S10-5`, `S10-6`, `S10-7` PASS), `measurements.s10_3.mechCMaterializationDelta.p95Ms <= 750`, both `loadTimeoutFailClosedVerified` and `listSubkeysTimeoutFailClosedVerified` `true`, and `START_LOADAVG`/`END_LOADAVG`/`hostLoadAvgBefore`/`hostLoadAvgAfter < 8.0`,
   - **When** `work` invokes `soleur:engineering:cto` (`Rule on this technical question. Do NOT use AskUserQuestion.`) with the verbatim uncontended JSON metrics and caveats,
   - **Then** `decision-challenges.md` carries a valid `T7` row inside `## Decision Classes` passing `technical-ruling-gate.sh --branch`, `s10-evaluator.ts` `S10_THRESHOLDS` remains unmodified, both KB docs carry the verbatim `6/7` report + append-only `T7` addendum, and PR `#15151` body follows `T7` verbatim (`Closes #9865` iff `T7` discharges `#9865`, else `Ref #9865`).
4. **`unit` — KB/ADR Repo Lint, Discoverability Anchor, Technical-Ruling Gate, & Quarantine Audit (`AC-4`, `AC-6`, `AC-7`):**
   - **Given** Phase-B edits are written to `s10-session-resume-results.md` and `ADR-355`,
   - **When** running all repo lint/parity checks plus pinned results-doc `markdownlint`, `technical-ruling-gate.sh --branch`, the Phase-B heading `grep -nF` anchor, and `git diff --name-only origin/main...HEAD`,
   - **Then** every validator exits `0`, `s10-local-ext4-v3` (`17e32b47...`) and `## Phase-B Uncontended Live Verification (Run s10-local-ext4-uncontended)` are both present in `s10-session-resume-results.md`, and zero prod/shared/infra/legal/C4 files appear in the diff.

## Success Metrics

- `$0.00` incremental cloud/vendor spend.
- Verbatim `s10-local-ext4-uncontended` capture under CTO `T6`'s `< 8.0` uncontended validity precondition (with all 4 loadavg readings recorded verbatim, and any `>= 8.0`-invalidated attempt logged append-only).
- `7/7` `S10-1`–`S10-7` PASS verbatim (`EXIT_CODE=0`) closing `#9865` cleanly — OR binding append-only CTO Ruling `T7` on an uncontended `S10-3` cold-start breach with `6/7` + `matP95 <= 750 ms` passing, with locked `S10_THRESHOLDS` strictly unmodified (`AP-021`).
- `0/0/0/0` teardown (`BENCH_DIR_REMAINING=0`) and `0` regressions across all repo lint/parity gates, pinned results-doc `markdownlint`, `technical-ruling-gate.sh --branch`, and `4/4` offline S10 Vitest files.

## Dependencies & Risks

- **Risk 1 — Cold-start `runsc` + Node + `326 MB` `claude` ELF latency vs. `S10-3` `2,500 ms` ceiling:** Even uncontended (`loadavg < 8.0`), launching a fresh gVisor container + Node ESM driver + `326 MB` native `claude` ELF may land close to (`> 2,000 ms`, triggering `tightMarginChecks` -> `requires_cpx32_verification = true` on `7/7 PASS`) or above `2,500 ms` (`6/7 FAIL`). *Mitigation:* Record raw measurements and `tightMarginChecks` verbatim (citing `#9854`/`#9842` for `cpx32` ownership); on `6/7` with `matP95 <= 750 ms` passing, route directly to `soleur:engineering:cto` (`T7`) per Branch B without mutating `S10_THRESHOLDS`.
- **Risk 2 — First live execution of post-Phase-A hardened paths (Scenario 3b `errorText` edge case):** In `session-resume-bench.ts › buildInSandboxDriverSource`, if `claude 2.1.358` emits `No conversation found with session ID` in stdout `result.errors` with empty stderr, `catch (err)` could overwrite `errorText`, wedging Scenario 3b and throwing in `computeLatencySummary([])` (`EXIT_CODE=1` with no `--out` JSON). *Mitigation:* Capture full stderr to `$STDERR_LOG` and print it unconditionally on non-zero exit; if any pre-existing hardened-harness defect triggers, route diagnostics to `soleur:engineering:cto` (`T7`) under Branch C rather than guessing or weakening thresholds.
- **Risk 3 — Transient host load spike (`>= 8.0`) or non-allowlisted untracked files (`S10-7`):** In-runner Vitest runs before `hostLoadAvgBefore` is sampled, a sibling worktree build can spike load mid-run, or an untracked file under `knowledge-base/project/learnings/` or `--out` inside the repo will trip `classifyQuarantineChangedPaths` (`prodRuntimeFilesEdited > 0`). *Mitigation:* Check `git status --short` pre-run, allocate `OUT_DIR` under `/tmp/` outside the repo and per-run `BENCH_DIR` under `/var/tmp/`, run offline Vitest pre-warm and wait for settle headroom (`< 6.0` where practical, strictly `< 8.0`), and apply the outcome-blind Mid-Run Contention Guard (at most 1 retry on `>= 8.0` loadavg, logging any invalidated attempt append-only).
- **Risk 4 — Repo doc-lint & auto-close traps:** `ADR-355`'s `Stage-0 Spike Status Summary` table shares a single `lint-cve-safe-status.py` window with `S6`'s advisory id (banning status-claim words), `ADR-355` line 350 (`S9` row) already matches `IMPERATIVE_RES` so line 351 (`S10` row) must carry zero `ACTOR_RES` words, `pre-merge-auto-close-scan.sh` flags negation-blind prose close-keywords in commits/PR bodies, `kb-drift-walker.sh` takes `~60–120 s`, and relative links to unarchived `plans/`/`specs/` break `kb-drift-walker.sh` after `ship` Phase 6.45 archival. *Mitigation:* Follow §3.2 lint rules and run all Phase 4 validators before commit.

## References & Research

- Target issue: `#9865` (Epic `#9842`, Tracking ADR `#9854`, `#9773`, `#14404`, `#9853`)
- Phase-A PR: `#15059` (commit `e4268f4027`, merged on `origin/main`)
- Active draft PR: `#15151` (`feat-one-shot-9865-s10-phase-b`)
- Precedent Phase-B PR: S9 `#9864` (`PR #15041`, archived plan `knowledge-base/project/plans/archive/20261231-002224-2026-12-30-chore-s9-uncontended-live-verification-plan.md`)
- Target docs: `knowledge-base/project/s10-session-resume-results.md`, `knowledge-base/engineering/architecture/decisions/ADR-355-tenant-sandboxed-executor-topology.md`
- Quarantined harness (read-only): `apps/web-platform/test/s10-session-resume-spike/{run-s10-live.ts,session-resume-bench.ts,s10-evaluator.ts,runsc-pin.ts,resume-contract.ts,boundary-guard.test.ts}`
- Phase-A archived rulings: `knowledge-base/project/specs/archive/20261231-140142-feat-one-shot-9865-s10-session-resume/decision-challenges.md`
- Institutional learnings: `knowledge-base/project/learnings/2026-12-31-s10-session-resume-spike-phase-a-and-fix-round-learnings.md`, `knowledge-base/project/learnings/2026-12-30-s9-phase-b-uncontended-caveat-schema-and-micro-denominator-io.md`
