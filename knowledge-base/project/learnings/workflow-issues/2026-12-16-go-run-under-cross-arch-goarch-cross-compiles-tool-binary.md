---
title: "go run under cross-arch GOARCH cross-compiles the tool binary itself; stub go must refuse go run"
date: 2026-12-16
category: workflow-issues
module: keyward-host
tags:
  - govulncheck
  - go-run
  - cross-compilation
  - github-actions
  - keyward
  - mutation-testing
---

# Learning: `go run` under cross-arch `GOARCH` cross-compiles the tool binary itself

## Problem

The first scheduled run of `.github/workflows/scheduled-keyward-host-watch.yml` on `main` (run `49692200108`, `2026-12-16T01:22:46Z`) failed in `watch` (`Scan the toolchain, filippo.io/age and govulncheck`) on the `arm64` iteration:

```text
##[error]govulncheck linux/arm64 exited 1
fork/exec /tmp/go-build2233419832/b001/exe/govulncheck: exec format error
```

The workflow ran `GOOS=linux GOARCH="$arch" go run golang.org/x/vuln/cmd/govulncheck@v1.10.0 -scan symbol -format json ./...` inside `for arch in amd64 arm64`. Setting `GOARCH=arm64` on `go run` cross-compiles the `govulncheck` tool binary itself to `linux/arm64` and immediately tries to execute it on the `linux/amd64` runner. The existing unit suite (`plugins/soleur/test/scheduled-keyward-host-watch.test.sh`) stayed green because its stub `go` explicitly accepted `go run ...` for any `GOARCH` without modeling host-arch execution.

## Solution

1. **Install once natively into an isolated bin directory before the arch loop** in `.github/workflows/scheduled-keyward-host-watch.yml`:
   ```bash
   mkdir -p "$out/findings" "$out/bin"
   install_rc=0
   env -u GOOS -u GOARCH GOENV=off GOFLAGS= GOBIN="$out/bin" go install golang.org/x/vuln/cmd/govulncheck@v1.10.0 \
     > "$out/govulncheck-install.err" 2>&1 || install_rc=$?
   ```
   Verify `[[ -f "$out/bin/govulncheck" && -x "$out/bin/govulncheck" ]]`, emit bounded sanitized stderr via a shared `log_err_tail()` helper (stripping C0 controls, DEL, and `U+2028`/`U+2029` and prefixing every line with `  | ` so leading-whitespace `::` workflow-command injection is impossible), then execute the native binary per target arch with `CGO_ENABLED=0 GOOS=linux GOARCH="$arch" "$out/bin/govulncheck" -scan symbol -format json ./...` (matching `apps/keyward/host/build.sh`).
2. **Harden `plugins/soleur/test/scheduled-keyward-host-watch.test.sh` statically, behaviourally, and via mutation rows:**
   - Static `shape.py`: step allowlists, YAML `env:` override bans, quote/comment-aware `S4-no-go-run`, single native `S4-govulncheck-install` before the arch loop, and loop-bounded `S4-govulncheck-exec-binary`.
   - Behavioural stub `go`: refuses `go run` (and under `STUB_GO_RUN_EXEC_HOST=1` reproduces `exec format error` on `arm64`), enforces empty `GOOS`/`GOARCH`, `GOENV=off`, empty `GOFLAGS`, and isolated `GOBIN="$RUNNER_TEMP/keyward-watch/bin"`.
   - Mutation rows `M9`–`M14` plus `C7`/`C10`–`C12` prove each static and behavioural guard bites.

## Key Insight

`go run` applies `GOOS`/`GOARCH` to the **tool being compiled and executed**, not only to the packages the tool later inspects. Whenever a Go analysis CLI (`govulncheck`, `staticcheck`, etc.) must analyze multiple target `GOOS`/`GOARCH` pairs on one runner, install the pinned binary once for the native host architecture into an isolated `GOBIN` (with `GOOS`/`GOARCH` unset and `GOENV=off GOFLAGS=`) and pass target `GOOS`/`GOARCH`/`CGO_ENABLED` only when invoking the installed binary. Equally, a shell stub for `go` must model host-arch execution failure on cross-arch `go run` rather than accepting any `GOARCH` unconditionally.

## Session Errors

1. **Unquoted regex in `shape.py` matched `echo "::error::go install ..."` as a second `go install` command.** — Recovery: Added `strip_quotes()` before matching `\bgo\s+install\b` / `\bgo\s+run\b` in `shape.py`. — **Prevention:** Always strip quoted string literals (and inline comments) before counting command occurrences in shell static checkers.
2. **Initial `M9`/`M12` single-replacement anchor (`"$out/bin/govulncheck"`) matched the earlier `[[ -f ... ]]` check instead of the arch-loop invocation.** — Recovery: Caught before execution and anchored on the full command prefix `CGO_ENABLED=0 GOOS=linux GOARCH="$arch" "$out/bin/govulncheck"`. — **Prevention:** Anchor single-occurrence (`replace(..., 1)`) test mutations on a unique full-command prefix rather than a repeated path token.
3. **Invoked `emit-review-trailer.sh` under `${CLAUDE_PLUGIN_ROOT}/scripts/` instead of `${CLAUDE_PLUGIN_ROOT}/skills/review/scripts/`.** — Recovery: Located the script with `find` and ran the canonical path. — **Prevention:** Verify skill-owned script paths under `skills/<skill>/scripts/` before calling.
4. **`bash scripts/test-all.sh --print-selection` stalled while running concurrently with the fixture ratchet suites.** — Recovery: Cancelled the stalled task and verified affected suites directly. — **Prevention:** Avoid running `test-all.sh` concurrently with repo-wide ratchet suites in the same worktree.
5. **Initial review panel identified 1 structural-enumeration class gap and 5 P2 gaps (`U+2028`/`U+2029` stderr sanitization, `GOENV=off GOFLAGS=` stub enforcement, `C7` stderr sanitization, `M11` comment-stripping mutation proof, and `S4-govulncheck-exec-binary` mutation proof).** — Recovery: Closed all findings inline in commit `225733d02c` and passed 5/5 targeted fix-round and verification seats cleanly. — **Prevention:** When hardening a workflow command (`GOENV=off GOFLAGS=`, `LC_ALL=C sed` stderr neutralization, new static guards), immediately add corresponding stub assertions and mutation-bite rows for every added clause in the same edit.

## Tags
category: workflow-issues
module: keyward-host
