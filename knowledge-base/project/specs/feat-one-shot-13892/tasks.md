# Tasks: fix-privacy-check-unlistable-root-assertion

## Phase 1: Setup

- [x] 1.1 Verify the reproduction on current branch before editing: confirm `bash plugins/soleur/skills/mastra/test/privacy-check.test.sh` passes (`PASS=24 FAIL=0`) under default `TMPDIR` and fails (`FAIL: unlistable root`) under a temporary `TMPDIR` whose name contains `ok`.

## Phase 2: Core Implementation

- [x] 2.1 Update the `# error and usage` block in `plugins/soleur/skills/mastra/test/privacy-check.test.sh`:
  - [x] 2.1.1 Replace the single `unlistable` case and bare `"$out" != *"ok"*` check with a shared loop over `unlistable` and `ok-unlistable` using `canon_p="$(CDPATH='' cd -- "$p" && pwd)"` and asserting `[[ -n "$canon_p" && "$rc" -eq 3 && "$out" == "mastra-privacy: error could not list files under $canon_p" ]]`.
  - [x] 2.1.2 Update the final tally assertion from `[[ "$fail" -eq 0 && "$pass" -eq 24 ]]` to `[[ "$fail" -eq 0 && "$pass" -eq 25 ]]` (preserving bare `-eq` form so `scripts/guard-vacuity-floor.test.sh` ratchets stay untouched).
  - [x] 2.1.3 Ensure no `http(s)://` URLs or `no-egress.test.sh` `DENY` phrases are introduced in comments.

## Phase 3: Testing

- [x] 3.1 Run `bash plugins/soleur/skills/mastra/test/privacy-check.test.sh` under default `TMPDIR`, an `ok`-containing `TMPDIR`, and an `ok`-containing `TMPDIR` with trailing slash; confirm all three exit `0` with `privacy-check: PASS=25 FAIL=0`.
- [x] 3.2 Run negative/mutation checks on scratch copies of `privacy-check.sh` and `privacy-check.test.sh` (M1: non-3 exit code, M2: appended second `mastra-privacy: ok` line, M3: omitted `$ROOT`, M4: wrong `$ROOT`, M5: stderr-only `>&2` error, M6: reverted `!= *"ok"*`, M7: dropped loop case, M8: non-executable `$WORK/shim/find`) and confirm the updated assertion kills each mutant.
- [x] 3.3 Run sibling guards: `bash plugins/soleur/skills/mastra/test/no-egress.test.sh` (`no-egress: PASS=43 FAIL=0 (expected 43)`), `bash plugins/soleur/skills/mastra/test/detect-mastra.test.sh` (`detect-mastra: PASS=29 FAIL=0 CHECKS=29`), and `bash scripts/guard-vacuity-floor.test.sh`.
- [x] 3.4 Verify product diff scope (`git diff --quiet origin/main...HEAD -- plugins/soleur/skills/mastra/scripts/privacy-check.sh` exits `0` and no code files outside `plugins/soleur/skills/mastra/test/privacy-check.test.sh` are modified).
