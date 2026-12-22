---
title: "Gate-A binding parser: Python $ vs \\Z anchor, CommonMark HTML-comment fence desync, and Doppler jq RMW traps"
date: 2026-12-21
category: security-issues
tags: [github-app, gate-a, customer-dpa-register, python-regex, commonmark, doppler, jq, adr-350]
issue: 14422
pr: 14517
related:
  - knowledge-base/engineering/architecture/decisions/ADR-350-dual-github-app-ops-vs-customer-repos.md
  - knowledge-base/engineering/operations/runbooks/segment-b-takeover-offboarding.md
---

# Gate-A binding parser: Python `$` vs `\Z` anchor, CommonMark HTML-comment fence desync, and Doppler `jq` RMW traps

## Context

Implementing the split-record Gate-A customer installation binding path (`#14422`, `ADR-350`) introduced a cross-language contract spanning TypeScript (`apps/web-platform/server/github/customer-bindings.ts`), a fail-closed Markdown/JSON CI parity guard (`scripts/customer-dpa-register-guard.sh`), a pre-activation verifier (`scripts/bootstrap-customer-github-app.sh --stage verify-binding`), and operator runbook procedures (`knowledge-base/engineering/operations/runbooks/segment-b-takeover-offboarding.md`). Multi-agent review surfaced four recurring defect classes across those boundaries.

## Key Solutions & Patterns

### 1. Anchor Python regexes with `\A...\Z`, never `^...$`, and pin cross-language parity

In Python `re`, `$` matches immediately before a trailing `\n` even without `re.MULTILINE` — unlike JavaScript `/...$/` and Bash POSIX ERE. Checking raw bytes for literal `b"\n"` does not block JSON-escaped `\n` / `\u000a` inside keys (`{"DPA-2026-002\n": ...}`), which decodes to a trailing newline and bypasses `$`-anchored `RECORD_ID_RE` and case-insensitive dedup.

- **Fix:** Anchor Python identifier regexes with `\A...\Z` (`re.compile(r"\A(?=.*[A-Za-z])[A-Za-z0-9][A-Za-z0-9._-]{0,63}\Z")`), add JSON-escaped `\n` regression tests in both shell suites, and add line-anchored cross-language parity assertions in `apps/web-platform/test/customer-dpa-register-parity.test.ts` pinning `DOGFOOD_ACCOUNT_IDS`, `MAX_BINDINGS_ENV_CHARS`, `FORBIDDEN_KEYS`, `RECORD_ID_RE`, and `MAX_SAFE_INT` across TS, guard Python, and bootstrap Python.

### 2. CommonMark §4.6 precedence in Markdown guards: `in_html_comment` before `match_fence_open`

Per CommonMark §4.6, HTML comments (`<!-- ... -->`) do not parse fenced code blocks, so a ```` ``` ```` line inside `<!-- ... -->` is literal comment text. Checking `match_fence_open` before `if in_html_comment:` enters fence mode inside the comment, skips the closing `-->` and the real table, and then parses a decoy table inside a later fenced code block.

- **Fix:** Always evaluate `if in_fence:` first, then `if in_html_comment:` **before** `match_fence_open(line)`, enforce CommonMark §4.5 backtick info-string exclusions (no backticks in backtick-fence info strings), break active pipe tables on fenced blocks, and test the exact `<!--\n```\n-->` desync attack (`M4d3` in `scripts/customer-dpa-register-guard.test.sh`).

### 3. Safe Doppler JSON read-modify-write: `jq -cj -e 'select(type == "object") | ...'` in two steps

- Plain `jq -c` appends a trailing `\n` byte, which triggers `doppler secrets download --format docker` newline corruption and is rejected by `--stage verify-binding`. Use **`jq -cj`** (`--compact-output --join-output`).
- Never pipe `doppler secrets get ... | jq ... | doppler secrets set ...` directly: pipeline stages execute concurrently, and on empty stdin (absent secret or transient error) `jq` outputs 0 bytes with exit 0, causing `doppler secrets set` to overwrite the live production secret with `""`.
- **Fix:** Capture `cur=$(doppler secrets get ...)` first, transform with `next=$(printf '%s' "$cur" | jq -cj -e ... 'select(type == "object") | ...')`, assert `[[ -n "$next" ]]`, and only then pipe `printf '%s' "$next"` to `doppler secrets set`. Keep first-partner initialization as a separate explicit `jq -cnj` command.

### 4. Piping stdin into inline Python in Bash

`cmd | python3 -I - "$OUT" <<'PY'` overrides `sys.stdin` with the heredoc, so `sys.stdin.read()` sees an empty string. When reading piped stdin in inline Python, use `python3 -I -c '...' "$OUT"` (keeping file writes via `os.open(..., 0o600)` to avoid shell redirection race windows and preserve `fixture-relative-assert` baselines).

### 5. Single-fd `O_NOFOLLOW | O_NONBLOCK` + `fstat` and `pwd -P`

Never use `os.stat(path)` followed by `open(path)` in security/compliance guards. Use single-fd `os.open(path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_NONBLOCK", 0))` + `os.fstat(fd)` + `S_ISREG`, resolve `REPO_ROOT` with `pwd -P`, and reject `..` / `realpath != abspath` under `REPO_ROOT`.

## Session Errors

1. **`pr-overlap-preflight.sh` informational exit 13 aborted chained shell command under `set -e`.**
   - **Recovery:** Captured exit code explicitly and continued Phase 0.5 checks cleanly.
   - **Prevention:** Always capture non-zero informational exit codes (`|| rc=$?`) on preflight probes rather than chaining with `&&`.
2. **Bash heredoc `<<'PY'` overrode piped `doppler ... --json` stdin in `bootstrap-customer-github-app.sh`.**
   - **Recovery:** Switched to `python3 -I -c '...' "$BINDINGS_ENV_FILE"` so `sys.stdin` reads the pipe.
   - **Prevention:** Never combine a pipe into `python3 -` with a stdin heredoc `<<'PY'`; use `-c` or a file descriptor.
3. **Python `re` `$` anchor admitted trailing `\n` in JSON-escaped Record IDs in both scripts.**
   - **Recovery:** Switched both `RECORD_ID_RE` patterns to `\A...\Z`, added regression tests (`M5g`, `CLI3`, `SELF2`, `T18o`), and pinned the regex in `customer-dpa-register-parity.test.ts`.
   - **Prevention:** Always use `\A...\Z` in Python validation regexes and pair cross-language constants with a line-anchored parity test.
4. **Markdown guard checked `match_fence_open` before `in_html_comment`, creating a CommonMark §4.6 parser desync.**
   - **Recovery:** Reordered `if in_html_comment:` ahead of `match_fence_open` and added `M4d3` regression test.
   - **Prevention:** Model CommonMark nesting precedence explicitly (`in_fence` -> `in_html_comment` -> `fence_open`) and include mixed HTML-comment + fence attack fixtures.
5. **Runbook prescribed `jq -c` (trailing newline) and direct `doppler get | jq | doppler set` RMW pipe (empty-stdin wipe hazard).**
   - **Recovery:** Rewrote runbook §2/§4 to two-step validated `jq -cj -e 'select(type == "object") | ...'` with explicit Partner #1 `jq -cnj` initialization and byte-verified all commands.
   - **Prevention:** Test every documented shell/jq snippet against empty, non-object, and valid inputs and inspect output bytes for trailing newlines before committing runbook prose.
6. **`customer-dpa-register-guard.test.sh` `M4a`–`M4d` passed literal `\n` in double quotes and checked only generic error prefixes.**
   - **Recovery:** Switched to `$(printf ...)` real newlines and exact per-case error substrings on every negative assertion.
   - **Prevention:** Always assert specific per-case failure substrings in negative guard tests so every fixture proves it reached its target branch.
7. **`github-app-find-installation.test.ts` placed `_resetCustomerBindingStateForTesting()` inside the `"ops"` `describe` block instead of file-level hooks.**
   - **Recovery:** Hoisted `_resetCustomerBindingStateForTesting()` to top-level `beforeEach`/`afterEach` covering both `describe` blocks.
   - **Prevention:** Place shared module-state resets at file scope whenever a test file contains multiple `describe` blocks exercising the module.
8. **`token-sweep-preflight.sh` run inside a 24-row PTY left untracked `./24` in the worktree (bash `checkwinsize` clobbered its `LINES` variable).**
   - **Recovery:** Removed untracked `./24` before staging/shipping.
   - **Prevention:** Verify `git status --short` is clean before commit/ship; avoid naming shell variables `LINES` or `COLUMNS` in scripts.
