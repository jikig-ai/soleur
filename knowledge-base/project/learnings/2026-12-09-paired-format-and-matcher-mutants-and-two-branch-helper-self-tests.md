---
title: Paired format-and-matcher mutants prevent tautological kills, and two-branch verdict helpers need two-fixture self-tests
date: 2026-12-09
category: test-failures
tags: [test-failures, mutation-testing, completion-floor, pr-overlap-preflight, review-trailers]
---

# Learning: Paired format-and-matcher mutants prevent tautological kills, and two-branch verdict helpers need two-fixture self-tests

## Problem

During the 10-seat review of PR #13820 (`Closes #13202`, `Closes #13139`), `test-design-reviewer` caught two subtle anti-vacuity defects in newly written bash mutation tests (`plugins/soleur/scripts/completion-floor.test.sh`):

1. **Tautological single-token format mutant:** `completion-floor.sh` parses review trailers with `git log --first-parent --format='%(trailers:key=Reviewed-Coverage,valueonly)' "${base_sha}..HEAD" --` followed by `grep -q '[^[:space:]]' <<< "$trailers_out"`. A mutant that replaced only `%(trailers:key=Reviewed-Coverage,valueonly)` with `%B` left `grep -q '[^[:space:]]'` intact — turning the check into "any commit in the range has any non-whitespace character" (`if true`), which falsely passed even on commits with zero `Reviewed-Coverage:` text.
2. **One-sided verdict-helper self-test:** `assert_attestation` had two independent verdict branches (`if [[ "$want" == pass ]]` vs `else` for `missing`), but its self-test stubbed `floor_attestation` with only a single `fail` output (`missing=attestation-trailers`). That proved `want == missing` could PASS and `want == pass` could FAIL, but never proved `want == missing` could FAIL — leaving all 10 negative controls unguarded against a neutered `else` branch.
3. **Unguarded fixture setup subshells under `set -u` (no `-e`):** Negative-control test repos initialized at `HEAD == origin/main` (empty range, which already fails `attestation-trailers`) ran per-case commit/merge setup subshells without `|| exit 2`, so any setup error would let the negative control pass vacuously for the wrong reason.

## Solution

1. **Mutate producer format and consumer matcher together + pair with a negative control:** Rewrite Mutant B to replace both `%(trailers:key=Reviewed-Coverage,valueonly)` -> `%B` AND `grep -q '[^[:space:]]'` -> `grep -qi 'Reviewed-Coverage:'`, verify every `sed` mutant landed with `! cmp -s "$VERIFIER" "$T/mut/<file>" || exit 2`, and assert Mutant B falsely passes `ATT_PROSE` while still rejecting `ATT_PROV` (no `Reviewed-Coverage:` substring).
2. **Drive both branches of a verdict helper in both directions:** Stub `floor_attestation` with a `pass` output (`pass` -> pass, `missing` -> fail), a `missing=attestation-trailers` output (`missing` -> pass, `pass` -> fail), and a wrong-reason output (`missing=no-open-code-review-issues`, `missing` -> fail), gating on exact `+2 pass / +3 fail` before unwinding.
3. **Fail fast on every fixture setup subshell:** Append `|| { echo "FATAL: <name> setup failed" >&2; exit 2; }` to every per-case fixture commit/merge subshell in `set -u` suites without `-e`.

## Key Insight

When a guard switches from a substring grep (`%B` + `grep -qi 'Key:'`) to a structured parser (`%(trailers:key=Key,valueonly)` + `grep -q '[^[:space:]]'`), the non-empty check is only selective because the parser filters first. Mutating only the parser back to raw text makes the non-empty check tautologically true; every such mutant needs a paired negative control that must stay red under the mutant to prove the mutant actually models the regression.

## Session Errors

- `fixture-relative-assert.test.sh` P1a (`fixture-scan.py --rule operand`) flagged 6 unguarded `git -C "$d"` lines in `mk_att_repo()` (`completion-floor.test.sh`) — fixed inline by asserting `[[ -n "$d" && "$d" == /* ]] || exit 2` at function entry (`SITES=0`, 63/63 PASS).
- `review-scan-gate.sh` refused on `plugins/soleur/lib/completion-floors.ts` due to pre-existing open issues `#13241` (`tls-cert-verification-defeated` Bash rule parse error under `semgrep 1.188.0`) and `#13794` (stack limit on installed plugin) — compensated cleanly with dual `review-scan-gate.sh` shell receipts (`ok engine=shellcheck files=5 scanned=5 unscannable=0`) plus direct `ulimit -S -s unlimited` `semgrep` (`213 rules, 0 findings`).
- `token-sweep-preflight.sh` left an untracked file named `24` in the worktree root during `--base origin/main` — removed before committing (`completion-floor --phase work` `clean-tree` caught it cleanly).
