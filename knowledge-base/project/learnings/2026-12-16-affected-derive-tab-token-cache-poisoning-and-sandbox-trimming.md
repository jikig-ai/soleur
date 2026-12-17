---
module: CI test runner & affected-derive cache (scripts/test-all.sh)
date: 2026-12-16
problem_type: performance_issue
component: tooling
symptoms:
  - "Four CI suites exceeded the 600s corpus weight cap (scripts/test-all-affected-c 1049s, scripts/test-all-affected-d 866s, scripts/test-all-group-affected 634s, scripts/battery-tag-authorship-mutations 702s), blocking #14252 parallel CI rollout on light Leg 8/12"
  - "Warm sandbox calls to scripts/test-all.sh --affected still spent ~21s/call despite an isolated derive cache because scripts/lint-orphan-test-suites always set _ADC_REC_BAD=1 and refused to write its cache record"
  - "Stubbed test-all.sh sandboxes in test-all-affected.test.sh spent ~13.3s/call running _repo_state git-worktree snapshots and /proc orphan scans even though stubbed run_suite executed zero payloads"
root_cause: logic_error
resolution_type: code_fix
severity: high
tags: [ci-performance, affected-derive-cache, ifs-tab-splitting, sandbox-isolation, follow-through, shell-performance]
synced_to: [review]
---

# Learning: Tab-bearing tokens in `_affected_file_edges_uncached` silently poisoned the derive cache (`_ADC_REC_BAD=1`), and stubbed runner sandboxes paid full repo-snapshot cost

## Problem

After the #14042 CI shard rebalance, four suites still exceeded `CORPUS_SUITE_CAP_MS=600000` (tracked in #14159, epic #11556), with `scripts/test-all-affected-c` (`1,049s` median on light Leg 8/12) single-handedly blocking #14252's 1-line `SOLEUR_TEST_JOBS: "2"` CI rollout. Profiling the four suites uncovered three distinct root causes rather than intrinsic test volume:

1. **Latent production derive-cache poisoning (`scripts/test-all.sh`, `_affected_file_edges_uncached` Pass 2):**
   Pass 2 split invocation lines with `IFS=' ' read -ra _toks <<< "$_l"` (space only, omitting `\t`). When walking `scripts/lint-orphan-test-suites`, Pass 2 reached `apps/web-platform/infra/git-data-wipe-assert.test.sh`, whose regex assertions contain literal tab characters on lines that also match `_inv_words`. Because `IFS=' '` did not split on `\t`, a single tab-contaminated token was passed to `_affected_probe e`, which tripped `_ADC_REC_BAD=1` in `scripts/lib/test-affected-derive-cache.sh` (disallowing control characters in serialized `.rec` records). That single poisoned probe prevented `scripts/lint-orphan-test-suites` from *ever* caching on warm runs, wasting ~19–28s on every invocation.
2. **Stubbed sandbox overhead (`scripts/test-all-affected.test.sh`, `build_sandbox`):**
   `build_sandbox` stubbed `run_suite` payloads to `printf 'RAN\t%s\n'`, but left `_repo_state` (snapshotting the 25k-file git worktree twice, ~12.5s/call) and `orphan-process-reaper.sh` (~0.8s/call) active on every `run_arm` call, and rebuilt the sandbox without a shared isolated derive cache. Across Block 37's 60+ per-root `th1..th4c` probes, each arm also warmed ~16 keep-list suites when `th1..th4c` only asserted on 3 corpus suites plus always-on `scripts/lint-dual-lockfile`.
3. **Subprocess-per-file / per-line loops (`scripts/battery-tag-authorship.test.sh`):**
   Stage B re-scanned the entire accumulated closure on every BFS wave with per-file `grep` forks, and Stage C spawned `< <(_split_commands "$code")` process-substitution subshells on every grep hit.

## Solution

1. **Fix Pass 2 whitespace splitting (`scripts/test-all.sh`):**
   Changed `IFS=' ' read -ra _toks <<< "$_l"` to `IFS=$' \t' read -ra _toks <<< "$_l"` (matching the adjacent Pass 2 comment and sibling parser). Warm sandbox `--affected` calls dropped from `~21s` to `~1s` (`hits=16 misses=0`) with byte-identical edge derivation. Added regression row `T19` in `scripts/test-affected-derive-cache.test.sh` covering both `bash<TAB>lib/dep.sh` and a Pass-2-matching `bash -c 'grep -q "^find\t..."'` line.
2. **Hardened opt-in isolated sandbox cache & scoped Block 37 keep-list (`scripts/test-all-affected.test.sh`, `scripts/test-all-group-affected.test.sh`):**
   - No-oped `_repo_state` and `orphan-process-reaper.sh` inside stubbed `build_sandbox` (production `scripts/test-all.sh` untouched).
   - Added opt-in isolated derive cache (`$TESTROOT/adc-cache/$_ADC_SCHEMA`) patching both `_ADC_DIR` (with `shlex.quote`) and `chmod 700` inside `build_sandbox`'s Python heredoc, gated by 8 canonical source-equality preconditions in `run_arm` and explicit `use_cache` 3rd arg, plus 4 self-check rows (`t17c`, `adc1`–`adc3`) pinning `.soleur` directory/file immutability and zero non-comment `.soleur` refs.
   - Added opt-in `SANDBOX_KEEP_ONLY` (validated against `^[A-Za-z0-9._/-]+$`) + keyed cached sandboxes so Block 37 (`th1..th4c`, `th5`) warms only 4 suites instead of 16 while `th7` still verifies the default keep-list.
   - Rebalanced `-c`/`-d` `--rows` boundary to `33-35` / `36-38` and raised `tg6` timeout `300 -> 600`.
   - Trimmed `test-all-group-affected.test.sh` Part B to 8 representative suites spanning all 4 classification classes (`always_on`, `edge:declared`, `edge:derived`, `edge:consumed`), dropping local runtime from `633s` CI median to `19.9s`.
3. **Frontier-only batched BFS + in-process `_split_commands` (`scripts/battery-tag-authorship.test.sh`):**
   Scanned only the newly discovered frontier per BFS wave with `LC_ALL=C xargs -0 grep -aoEh` / `sed -E` and populated `_SPLIT_SEGS` in-process instead of spawning `< <(_split_commands ...)`. Single run dropped from `~86s` to `4.98s` locally with byte-identical closure (`2,179` members) and `104` census lines (`battery-tag-authorship-mutations` `20/20` in `3m35s` under concurrent load).
4. **Two-stage post-merge verification (`scripts/followthroughs/overcap-suites-14159.sh` + `.test.sh`):**
   Kept incumbent `scripts/suite-weight-exemptions.tsv` and `scripts/suite-durations*.tsv` rows untouched in PR 1 (`Ref #14159`) and enrolled a 5-run `merge_group` soak probe (`32/32` tests, `5/5` mutants, 0 `shellcheck` warnings) to trigger PR 2 re-pricing and exemption removal only after empirical post-merge CI confirmation.

## Session Errors

1. **`gh` stub hung on Case 6 (`overcap-suites-14159.test.sh`):** `cat >/dev/null` on missing-fixture exit blocked waiting on stdin.
   **Prevention:** Never read stdin in a CLI test stub's error/missing-fixture path; exit immediately after printing the diagnostic to stderr.
2. **`fixture-scan.py` flagged `SITES=1` on `mk_runs`:** Called `assert_fixture_dir "$(dirname "$out")"` instead of `assert_fixture_dir "$out"`.
   **Prevention:** Assert `assert_fixture_dir` directly on the path operand passed to file writes, and run `fixture-relative-assert.test.sh` + `fixture-dir-operand-assert.test.sh` immediately after adding any test file.
3. **`SANDBOX_EXTRA_KEEP` `rc=97` in Arm `c`:** `s.replace("    *) return 0 ;;\n", ...)` asserted `count == 1` against full `test-all.sh` (which has multiple `*) return 0 ;;` lines).
   **Prevention:** Splice sandbox keep-list extensions directly into the injected `trim_block` string before inserting it into the target script.
4. **Inline `assert_fixture_dir` drift (`fixture-dir-operand-assert.test.sh` 70/71 & `shellcheck SC2182`):** Copied helper included an extra `"$1"` on the `/|//|/.)` `printf` line (and recurred once during a full file rewrite).
   **Prevention:** Copy `assert_fixture_dir()` verbatim from `plugins/soleur/test/test-helpers.sh` and always run `shellcheck` + `fixture-dir-operand-assert.test.sh` after editing any standalone `.test.sh`.
5. **`shellcheck SC1126`/`SC2016` on trailing directive:** Placed `# shellcheck disable=SC2016` at end-of-line instead of the line immediately above `M2=...`.
   **Prevention:** Always place `# shellcheck disable=...` directives on the line directly preceding the command and verify `shellcheck` reports 0 findings on every newly added shell file.
6. **`! grep -qF '.soleur'` false-failed on comments (`adc1` and `B1`):** `scripts/lib/test-affected-derive-cache.sh` mentions `.soleur` in header comments, causing a bare substring grep to reject a properly patched sandbox copy.
   **Prevention:** When asserting absence of a path/token from executable shell code, exclude comment-only occurrences (`! grep -qE '^[[:space:]]*[^#]*\.soleur'`).
7. **`review-scan-gate.sh` hit `unscannable-timeout-high-load` on `scripts/test-all.sh`:** Ran while heavy local test suites saturated CPU (`load=51/16`, `21.54/16`).
   **Prevention:** Run `review-scan-gate.sh` only after heavy local test suites finish and host load settles below the core count.
8. **PR 2 guidance in `overcap-suites-14159.sh` initially used `--group scripts-heavy` and omitted `gh issue edit 14159 --remove-label follow-through`:** `regenerate-shard-manifest.py` accepts `--group heavy`, and deleting a follow-through probe while the issue retains `follow-through` triggers `SCRIPT_REFUSAL=1` in `sweep-followthroughs.sh` for 14 days.
   **Prevention:** Always verify CLI flag choices directly against the target script's argparse definition and include label removal in every one-shot follow-through probe's retirement checklist + unit test.
9. **Test assertions in fix-round Cases 18, 25, and `T19` were initially under-specified:** Case 18 masked single-predicate regressions (`only 4` still exited 2), Case 25 did not prove pre-API rejection, and `T19` line 2 lacked an `_inv_words` token so Pass 2 never tokenized it.
   **Prevention:** Assert exact counts/diagnostics and negative API-call logs on negative test cases, and verify every fixture line actually enters the parser pass it claims to exercise.
10. **Host-local `lint-shell-trace-credential-refusal.test.sh` hung on `curl http://127.0.0.1:9/f`:** Pre-existing host-environment hang unrelated to this branch.
    **Prevention:** When a host-local curl-to-discard-port test hangs, verify the underlying Python linter directly (`python3 scripts/lint-shell-trace-credential-refusal.py --changed --base origin/main` and repo-wide) and rely on CI for the full wrapper suite.

## Prevention

- Whenever a derive-cache consumer fails to warm (`misses > 0` on repeat calls), inspect `_ADC_REC_BAD` and check Pass 2's whitespace splitting (`IFS=$' \t'`) rather than assuming a cache-key mismatch.
- Before splitting a heavy test suite into new CI shards, profile sandbox overhead (`_repo_state`, orphan scan, keep-list breadth, derive cache) first — fixing sandbox waste + latent cache bugs reduced all four over-cap suites 3x–30x in place with zero shard-topology churn.
- Follow-through probes for temporary exemptions must verify both empirical CI medians AND committed measured provenance (`src == "measured"`, `w <= cap_ms`), and their retirement guidance must remove the `follow-through` label on closure.
