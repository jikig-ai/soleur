---
title: Uncontrolled temp directory paths break bare-substring negative assertions in shell tests
date: 2026-12-10
category: test-failures
module: plugins/soleur/skills/mastra/test/privacy-check.test.sh
tags: [shell-tests, tmpdir, bare-substring, determinism, shellcheck, bash]
issue: 13892
pr: 13893
---

# Learning: Uncontrolled temp directory paths break bare-substring negative assertions in shell tests

## Problem

In `plugins/soleur/skills/mastra/test/privacy-check.test.sh`, the `unlistable root` case asserted:

```bash
[[ "$rc" -eq 3 && "$out" == "mastra-privacy: error"* && "$out" != *"ok"* ]]
```

Because `plugins/soleur/skills/mastra/scripts/privacy-check.sh` embeds the canonicalized project root in its scan-error output (`mastra-privacy: error could not list files under <ROOT>`), any random `TMPDIR` or `mktemp -d` component containing the two-letter substring `ok` (such as `tJDokw12` in CI run `48522972247`, job `test-scripts (10/12)`) caused a false failure on an otherwise passing error path.

## Solution

1. Replaced the single `unlistable` case and bare `!= *"ok"*` check with a shared loop over `unlistable` and a deterministic `ok-unlistable` regression fixture:

```bash
mkdir -p "$WORK/shim"
printf '#!/bin/sh\nexit 1\n' > "$WORK/shim/find"; chmod +x "$WORK/shim/find"
for name in unlistable ok-unlistable; do
  p="$WORK/$name"; mkdir -p "$p"
  canon_p="$(CDPATH='' cd -- "$p" && pwd)"
  out="$(PATH="$WORK/shim:$PATH" HOME="$FAKE_HOME" bash "$CHECK" "$p" 2>/dev/null)"; rc=$?
  [[ -n "$canon_p" && "$rc" -eq 3 && "$out" == "mastra-privacy: error could not list files under $canon_p" ]] \
    && ok || bad "unlistable root ($name): rc=$rc canon='$canon_p' out='$out'"
done
```

2. Updated the final pass-count pin from `[[ "$fail" -eq 0 && "$pass" -eq 24 ]]` to `[[ "$fail" -eq 0 && "$pass" -eq 25 ]]`, preserving bare `-eq` so `scripts/guard-vacuity-floor.test.sh`'s `DEFERRED_DIRS` ratchet stays untouched.
3. Verified determinism across default `TMPDIR`, `ok`-containing `TMPDIR`, trailing-slash `ok`-containing `TMPDIR`, spaces, glob metacharacters, and `CDPATH` set/unset, plus M1–M8 mutation kills and sibling guards (`no-egress.test.sh`, `detect-mastra.test.sh`, `guard-vacuity-floor.test.sh`).

## Key Insight

- Treat `$TMPDIR` and `mktemp -d` paths as adversarial input for any negative substring check (`!= *"ok"*`), and prefer exact single-line literal equality (`"$out" == "expected $canon_p"`) with double-quoted RHS over prefix-plus-negative-substring assertions.
- Pin the colliding input shape deterministically inside the test suite (`$WORK/ok-unlistable`) so regressions fail on every CI run rather than depending on random `mktemp -d` characters.
- When copying `CDPATH= cd -- "$p" && pwd` from an existing script into a new/edited line, write `CDPATH=''` to satisfy `shellcheck` `SC1007` (`warning`) without changing POSIX semantics.

## Session Errors

1. **Initial target typo (`#1389` merged PR instead of open `#13892`)** — Caught at Step 0a.5 collision gate before creating a worktree; surfaced recent open issues and aborted cleanly before restarting on `#13892`. **Prevention:** Keep the Step 0a.5 `state == "MERGED"` check in `one-shot` and refuse to proceed when a merged PR is the sole argument.
2. **Scratch M1 mutant replaced line-19 comment `(exit 3)` instead of `scan_error()`'s `exit 3`** — Caught immediately because `M1: rc=0` failed to kill the mutant; narrowed replacement to the full `scan_error()` body and confirmed `M1_RC=1`. **Prevention:** Anchor mutation replacements on multi-line function context and assert non-zero kill status on every mutant rather than relying solely on `md5sum` change.
3. **`shellcheck` emitted `SC1007 (warning)` on `CDPATH= cd -- "$p" && pwd` hidden inside truncated command output** — Caught by explicitly checking `SHELLCHECK_RC` and running `shellcheck -S warning` directly; fixed to `CDPATH=''`. **Prevention:** Inspect each linter's exit code explicitly (`rc=$?`) and run `shellcheck -S warning` directly on edited shell files rather than inferring pass from a truncated aggregate log.
4. **Plan/spec drift after applying the `CDPATH=''` fix and M1–M8 mutation run** — Caught by `code-quality-analyst` review seat (P3-1, P3-2); synced all test-side `CDPATH=''` references in plan/`session-state.md` and M1–M8 in `tasks.md` in commit `b68d085b6d`. **Prevention:** Whenever implementation diverges from a planned snippet (even for lint hygiene like `CDPATH=''`), grep the branch's plan and spec files for the old spelling in the same commit.
5. **Untracked `session-state.md` failed `completion-floor.sh --phase work` (`missing=clean-tree`)** — Caught by the completion floor gate; committed `session-state.md` and re-verified `status=pass`. **Prevention:** Commit `knowledge-base/project/specs/<branch>/session-state.md` alongside the implementation commit before running `completion-floor.sh --phase work`.
6. **`token-sweep-preflight.sh --base <sha>` left an untracked file named `24` in the worktree root** — Caught by `Fix-Round Test Design Seat`; traced to `token-sweep-preflight.sh:76/101` naming a temp path variable `LINES`, which Bash `checkwinsize` overwrites with the PTY row count (`24`) after `git diff` returns. Removed stray `24` before pushing. **Prevention:** Check `git status --short` after running `token-sweep-preflight.sh` in PTY-backed shells, and avoid naming shell script variables `LINES` or `COLUMNS`.
