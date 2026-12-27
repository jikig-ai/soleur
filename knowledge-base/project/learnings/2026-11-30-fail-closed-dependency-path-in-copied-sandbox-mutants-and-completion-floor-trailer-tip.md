---
title: Tightening a script's sibling-file check to fail-closed breaks $TMP-copied mutants unless env overrides are wired, and completion-floor --phase review checks only git log -1
date: 2026-11-30
category: test-failures
tags: [test-failures, mutation-testing, session-retrospective-compound, completion-floor, fixture-scan]
---

# Learning: Tightening a script's sibling-file check to fail-closed breaks $TMP-copied mutants unless env overrides are wired, and completion-floor --phase review checks only git log -1

## Problem

1. During the implementation and review of #12532's four open child issues (#12575, #12576, #12577, #12578), `proposal-queue.sh` resolved `GATED_SKILLS_JSON="${SOLEUR_GATED_SKILLS_JSON:-$SCRIPT_DIR/../../eval-harness/gated-skills.json}"` and initially failed open when `gated-skills.json` was missing. When review hardened `check_gated_target` to fail closed (`sys.exit(2)`) on a missing `gated-skills.json` and invoked `check_gated_target` inside `decide`, two Guard 2 mutation rows (`$MUT_Q1` and `$MUT_Q2`, which copy `proposal-queue.sh` into `$TMP` and mutate it with `sed`) began failing with `mut_rc=2` because `$SCRIPT_DIR` inside the copied mutant resolved to `$TMP`.
2. After running `emit-review-trailer.sh` for the main 13-agent panel and then `emit-review-trailer.sh --fix-round` for the 7-agent fix round, `completion-floor.sh --phase review` exited 1 (`missing=attestation-trailers`) because `check_review()` inspects only `git log -1 --format='%B'` for `Provenance:|Reviewed-Coverage:|Attestation:`, and a `--fix-round` commit carries `Reviewed-Fix-Round:` / `Reviewed-Fix-Range:` without `Reviewed-Coverage:`.

## Solution

1. For every script that resolves a sibling script or data file via `$SCRIPT_DIR/...` (`REDACT_ENGINE`, `REDACT_SH`, `GATED_SKILLS_JSON`), expose an environment variable override (`SOLEUR_REDACT_ENGINE_PATH`, `SOLEUR_RETROSPECTIVE_REDACT_SH`, `SOLEUR_GATED_SKILLS_JSON`) and pass that override to every `$TMP`-copied mutant invocation in the test suite so that fail-closed file-presence checks in the SUT still resolve the real sibling assets when the SUT copy runs out of `$TMP`.
2. Ensure the tip commit entering `completion-floor.sh --phase review` carries `Reviewed-Coverage:` alongside `Reviewed-Fix-Round:` / `Reviewed-Fix-Range:` (and re-post `Review-Evidence: head=<short-sha>` whenever a post-review commit advances `HEAD`).

## Key Insight

Copying a single script into `$TMP` for safe mutation testing severs every `$SCRIPT_DIR`-relative path to sibling scripts and JSON manifests. While a fail-open path check silently masks that broken link (making the mutant appear to run normally), the moment the path check is hardened to fail closed (`exit 2`), the mutant aborts before reaching the mutated guard. Every `$SCRIPT_DIR`-relative dependency in a mutation-tested script must have an explicit env-var seam passed by the mutation harness.

## Session Errors

1. **`fixture-scan.py --rule dir-operand` exited 1 with `unknown --rule 'dir-operand'`** — Recovery: checked `fixture-scan.py` error message and re-ran with `--rule operand`, `--rule cd`, and `--rule relative`. — **Prevention:** Use `fixture-scan.py`'s exact rule enum (`relative`, `operand`, `cd`) rather than the test suite's filename stem (`fixture-dir-operand-assert`).
2. **Embedded Python indentation error (` flags = os.O_WRONLY...`) and missing `SOLEUR_REDACT_ENGINE_PATH` in `$TMP/mut1-redact.sh` on first GREEN run** — Recovery: removed the stray leading space in `retrospective-redact.sh` and passed `SOLEUR_REDACT_ENGINE_PATH="$REDACT_ENGINE"` to `$MUT1`, `$MUT2`, and `$MUT3`. — **Prevention:** When a test copies a script to `$TMP` to mutate it, pass every `$SCRIPT_DIR`-relative sibling path via an environment variable override on all mutant invocations from the start.
3. **`gated-skills.json` parsed with `data.get("skills", [])` failed on first `proposal-queue.sh --discover` run** — Recovery: read `plugins/soleur/skills/eval-harness/gated-skills.json` (which is a top-level JSON array `[...]`) and updated `check_gated_target` to handle `entries = data if isinstance(data, list) else data.get("skills", [])`. — **Prevention:** Read any JSON manifest's top-level shape before writing its loader (`hr-always-read-a-file-before-editing-it`).
4. **`fixture-scan.py --rule relative` flagged `cp "$BODY_FILE" "$SCRUBBED_BODY"` inside a `sed` replacement literal on a redirected line (`> "$MUT_Q3"`)** — Recovery: replaced the shell-command replacement with a Python boolean toggle (`REDACT_REQUIRED = True # guard2-redact-body` mutated via `sed '/# guard2-redact-body/s/True/False/'`). — **Prevention:** In mutation tests scanned by `fixture-scan.py`, mutate boolean/constant markers (`s/True/False/`) rather than embedding `cp`/`mv` commands inside `sed` strings on lines that redirect to a file.
5. **Hardening `check_gated_target` to fail closed on missing `gated-skills.json` caused `$TMP` mutants `$MUT_Q1` and `$MUT_Q2` to exit `mut_rc=2`** — Recovery: passed `SOLEUR_GATED_SKILLS_JSON="$PLUGIN_DIR/skills/eval-harness/gated-skills.json"` to `$MUT_Q1` and `$MUT_Q2` in `proposal-queue.test.sh`. — **Prevention:** Whenever a review fix adds or tightens a fail-closed sibling-file check in a script that is mutation-tested from `$TMP`, audit every `$MUT_*` call site in the test file for the corresponding env-var path override before committing.
6. **`seat-liveness.sh` called with nonexistent `complete` subcommand** — Recovery: read `plugins/soleur/scripts/seat-liveness.sh` header and used `seat-liveness.sh sweep --run-dir "$RUN_DIR" --seat "$seat" --exited true --exit-code 0 --floor-passed true`. — **Prevention:** Check `seat-liveness.sh` subcommand usage (`init|heartbeat|sweep|decide|cleanup`) before invoking completion sweeps.
7. **`completion-floor.sh --phase review` failed with `missing=attestation-trailers` after `emit-review-trailer.sh --fix-round`** — Recovery: included `Reviewed-Coverage: full (13/13 agents)` alongside `Reviewed-Fix-Round:` on the tip commit and updated the `Review-Evidence:` PR comment for the new `HEAD`. — **Prevention:** When `completion-floor.sh --phase review` runs after a `--fix-round` trailer commit, ensure the tip commit message carries `Reviewed-Coverage:` (or `Provenance:`) because `completion-floor.sh` inspects only `git log -1`.

## Tags
category: test-failures
module: plugins/soleur/skills/session-retrospective-compound, plugins/soleur/scripts/completion-floor.sh
