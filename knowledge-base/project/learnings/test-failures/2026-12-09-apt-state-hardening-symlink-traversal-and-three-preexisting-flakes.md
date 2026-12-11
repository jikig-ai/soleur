---
title: Hardening a sticky apt state dir with per-entry chmod -R opened a symlink traversal, plus fixing three CI/test flakes
date: 2026-12-09
category: engineering
tags: [apt, docker, security, symlink, sigpipe, pipefail, test-flakes, ci]
symptoms:
  - "ci-path-gating.test.sh flakes intermittently under set -uo pipefail across random B2/B4a members"
  - "ship-battery-refusal-wait.test.sh G R11 intermittently reports still-green"
  - "git-data-runcmd-rehearsal exhausts 420s apt budget across 13 attempts on CI runners"
  - "chmod -R a+rwX on a child entry inside a 1777 sticky dir dereferences attacker-created directory symlinks"
module: infra
synced_to: []
component: ci_testing
problem_type: test_failure
resolution_type: code_fix
root_cause: test_harness_and_permissions
severity: high
---

# Learning: Hardening a sticky apt state dir with per-entry `chmod -R` opened a symlink traversal, plus fixing three CI/test flakes

## Problem

Three pre-existing flakes landed together in PR #13811 (`#13305`, `ship-battery-refusal-wait.test.sh` `G R11`, and `#12549`), and the first review-fix commit (`6dd143fee2`) introduced a subtle symlink-traversal regression while hardening `_gd_apt_open_state`:

1. **`ci-path-gating.test.sh` (#13305):** `member_slice()` piped a ~29 KB `$ADV` block into an early-exiting `awk ... {exit}` under `set -uo pipefail`, causing `printf` to fail with SIGPIPE (141 locally) or EPIPE (1 in CI) on 12/15 local runs.
2. **`ship-battery-refusal-wait.test.sh` G R11:** The `battery-refusal-wait.sh` stub compared `head -n 1 "$log"` against async `wc -l < "$REC/aff.argv"` instead of synchronous `wait.argv`, and `run_recipe()` reused a single `$RECROOT/rec` path while launch #2 relied on a 0.3s wall-clock sleep.
3. **`lib/apt-bounded.sh` (#12549):** Stock pinned `ubuntu:24.04` containers bypassed the GitHub runner's regional `azure.archive.ubuntu.com` mirrorlist, lacked `Acquire::http(s)::Timeout=15` / `Acquire::Retries=1`, and re-ran `apt-get update` across all 12 serial containers. When Round-1 review hardening replaced `chmod -R a+rwX "$1"` with per-entry `if [ -d "$_f" ]; then chmod -R a+rwX "$_f"` inside `1777` `lists/`/`archives/`, it omitted `[ ! -L "$_f" ]` — allowing `_apt` (uid 42) to plant `lists/pwn -> /work/apt` and trick GNU `chmod -R` (which dereferences command-line symlink operands by default on coreutils `<= 9.4` / `-H`) into re-opening every protected file to `0666`.

## Root Cause & Solution

- **SIGPIPE elimination (`plugins/soleur/test/ci-path-gating.test.sh`):** Replaced `printf | awk {exit}` in `member_slice()` with herestring `<<< "$ADV"` + EOF-draining `f=0; done=1; next`, replaced `grep | head -1` with direct-file `awk`, and scoped `A6`/`B4b` to their respective `dependency-review` / `detect` job blocks.
- **Deterministic R11 harness (`plugins/soleur/test/ship-battery-refusal-wait.test.sh`):** Compared `head -n 1 "$log"` against synchronous `wait.argv` count, allocated monotonic `$RECROOT/rec-$REC_SEQ` per `run_recipe()` call, and gated R11 launch #2 on `$REC/wait.done` (`REC_HOLD_LAUNCH2=1`, 2s safety cap).
- **Mirrorlist + timeouts + warm-lists + symlink-safe hardening (`apps/web-platform/infra/lib/apt-bounded.sh`):**
  - Staged `LC_ALL=C`-validated `http://`-only `mirrors.txt` (with explicit `\tpriority:<n>`) + `ubuntu.sources` (`Signed-By`, zero `Trusted:`) gated to `APT_CONFIG` unset + Ubuntu `noble` + `x86_64|i686|i386` (missing `ubuntu.sources` or `mirrors.txt` exits `98`).
  - Added `-o Acquire::http::Timeout=15 -o Acquire::https::Timeout=15 -o Acquire::Retries=1` (aligned with `#13577`) and pre-created `$dir/updated` (avoiding `fs.protected_regular=2` `EACCES` with `_apt`) to warm-skip `update` on `try == 1` and truncate in-place on any non-zero rc.
  - Hardened `_gd_apt_open_state()` with sticky `1777` on `$1`/`lists`/`archives`, direct `a+r,go-w` on all 6 top-level state files and `chown root:root` + `a+r,go-w` on cached `lists/*`/`archives/*` files, `[ ! -L ]` guards on every target, and `find -P "$_f" ! -type l -exec chmod a+rwX -- {} +` for scratch `partial/` subdirs.
  - Pinned a `lists/symlink-escape -> $W/state` regression and non-vacuous `G4-11` warm-truncation inode/next-container checks in `apps/web-platform/infra/apt-bounded.test.sh` (42/42 rows).

## Session Errors

1. **`gh issue view --comments --json comments` CLI flag conflict** — Recovery: dropped `--comments` and queried `--json comments --jq ...`. — **Prevention:** Use `--json comments` alone (never combine `--comments` and `--json`).
2. **`G4-13` `UBUNTU_BASE` single-quote mismatch caused silent loud-skip** — `sed` matched double quotes while `git-data-runcmd-rehearsal.test.sh` pins single quotes `UBUNTU_BASE='...'`, causing `G4-13` to skip even with the pinned image local. Recovery: read the full test log, switched to direct-file `awk -F"'"` matching the exact digest pin, and verified live execution. — **Prevention:** Inspect full output of every Docker-gated row (confirm `ok` rather than `SKIP (loud)`) and match sibling pin syntax from source rather than memory.
3. **`G4-9` shell redirect stderr (`Permission denied`) interleaved with `END` marker** — `echo tamper >> "/w/$f" 2>/dev/null` only redirected `echo`'s stderr, not the `>>` open failure. Recovery: grouped `{ echo tamper >> "/w/$f"; } 2>/dev/null`. — **Prevention:** Wrap failing shell redirections in `{ ...; } 2>/dev/null` when testing permission refusal.
4. **`G4-13` `$(URI)` command-substituted inside double quotes** — `apt-get indextargets --format "$(URI)"` ran `URI` as a command. Recovery: switched to `apt-get update --print-uris` + `apt-config shell`. — **Prevention:** Always probe container-side commands directly inside the pinned image before embedding them in a test string.
5. **Round-1 review fix (`6dd143fee2`) introduced symlink-to-directory traversal P1 in `_gd_apt_open_state`** — replacing `chmod -R a+rwX "$1"` with per-entry `if [ -d "$_f" ]; then chmod -R a+rwX "$_f"` inside `1777` `lists/`/`archives/` without `[ ! -L "$_f" ]` let `_apt` plant a directory symlink traversed by GNU `chmod -R` (`-H` default). Recovery: caught by 4 fix-round seats; replaced with `[ -e "$_f" ] && [ ! -L "$_f" ] || continue` and `find -P "$_f" ! -type l -exec chmod a+rwX -- {} +` plus a `G4-7` symlink-escape regression. — **Prevention:** Whenever iterating children of a `1777`/world-writable directory as root, reject symlinks (`[ ! -L ]`) BEFORE `[ -d ]`/`[ -f ]` and use `find -P <dir> ! -type l -exec chmod ... -- {} +` instead of `chmod -R`.
6. **Round-1 review fix (`6dd143fee2`) dropped `[ -e ]` existence check in `G4-7`** — `find "$W/state/$_pf" ! -perm -004 2>/dev/null` returns empty on ENOENT, silently passing if a protected file disappears. Recovery: caught by Fix-Round 1 `test-design-reviewer`; restored `[ -e "$W/state/$_pf" ] || { ...="missing:$_pf"; continue; }`. — **Prevention:** Always pair `find <single-path> ... 2>/dev/null` negative-empty assertions with an explicit `[ -e <single-path> ]` guard.
7. **Micro-repro `awk` backtick quoting & `G4-12` `IFS` subshell env scoping (`VAR=val . "$LIB"; fn`)** — both failed loud immediately on execution and were corrected inline (`bash <<'EOF'` heredoc; `. "$LIB"; VAR=val fn`). — **Prevention:** Remember in bash that variable assignments prefixed to `.` do not persist to the following command.

## References

- PR #13811, Issues #13305, #12549
- `apps/web-platform/infra/lib/apt-bounded.sh` (`_gd_apt_write_sources`, `_gd_apt_open_state`, `_gd_apt_install_bounded_cycle`)
- `apps/web-platform/infra/apt-bounded.test.sh` (`A8`, `G4-5`, `G4-7`, `G4-9`, `G4-10..G4-14`)
- `plugins/soleur/test/ci-path-gating.test.sh`, `plugins/soleur/test/ship-battery-refusal-wait.test.sh`
- `knowledge-base/engineering/architecture/decisions/ADR-188-a-transient-environment-decline-is-reachable-under-ci.md`
