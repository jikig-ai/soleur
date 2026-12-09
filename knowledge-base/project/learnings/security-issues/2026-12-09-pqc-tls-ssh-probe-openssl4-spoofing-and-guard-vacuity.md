---
title: "PQC TLS/SSH Probe: OpenSSL 4.1.1 App-Data Spoofing, Go 1.25 Discovery, and Guard-Vacuity Traps"
date: 2026-12-09
category: security-issues
tags:
  - pqc
  - tls
  - ssh
  - openssl
  - go
  - testing
  - workflow-security
issue: "#13768"
pr: "#13804"
---

# PQC TLS/SSH Probe: OpenSSL 4.1.1 App-Data Spoofing, Go 1.25 Discovery, and Guard-Vacuity Traps

## Problem & Context

During Wave 1 of Epic `#13780` (PR `#13804`, Issue `#13768`), we modularized the 4,830-line `scripts/lint-encryption-posture.py` into `scripts/lib/encryption_posture/` and built a zero-secret weekly TLS 1.3 (`X25519MLKEM768`) + SSH (`SSH_MSG_KEXINIT`) compliance probe (`scripts/probe-pqc-compliance.sh`, `scripts/lib/pqc_probe/{evaluate.py,tls_probe.go}`) riding `.github/workflows/scheduled-terraform-drift.yml`.

Multi-agent review (12 seats + Coverage Consult + CLO batched ruling + 2 fix rounds) surfaced four high-yield technical classes that passed initial unit tests.

## Root Causes & Solutions

### 1. OpenSSL 4.1.1 Post-Handshake Application-Data Spoofing

- **Root cause:** On OpenSSL 4.1.1, classical TLS 1.3 handshakes print `Peer Temp Key: X25519, 253 bits` without a `Negotiated TLS1.3 group:` line, and `openssl s_client` echoes immediate server application data to stdout before closing on `DEVNULL` EOF. Scanning full `stdout + stderr` and preferring `Negotiated TLS1.3 group:` over `Peer Temp Key:` allowed a classical server sending `\nNegotiated TLS1.3 group: X25519MLKEM768\n` after the handshake to spoof a hybrid PQC result (and unbounded `capture_output=True` allowed memory DoS).
- **Fix:** Parse `stdout` only, slice strictly at the **first** `Verify return code: 0 (ok)` line (inclusive), reject duplicate group matches, and read `Popen` pipes via bounded 64 KiB reader threads. Pinned by `P24` in `plugins/soleur/test/pqc-provider-probe.test.sh`.

### 2. Unversioned `command -v go` Shadowing `/opt/hostedtoolcache/go/1.25+`

- **Root cause:** `tls.ConnectionState.CurveID` landed in Go 1.25. Calling `command -v go` before checking version `>= 1.25` short-circuited onto older system Go (1.22–1.24) even when Go 1.25+ sat in `/opt/hostedtoolcache/go/`. Also, `go build` without `CGO_ENABLED=0 GOTOOLCHAIN=local GO111MODULE=off` and `env -u GOROOT` risked cgo overhead, toolchain network fetches, or mismatched `GOROOT`.
- **Fix:** Gate every Go candidate with `go_is_ge_125()` (`env -u GOROOT "$bin" env GOVERSION`), scan `{x64,arm64}` toolcache paths sorted via `sort -V`, and prove via a sentinel file (`P30b`) that a Go 1.24 stub on `PATH` never reaches `go build`.

### 3. Workflow Dedupe Truncation & Comment-Truncated Static Guards

- **Root cause:** (a) Querying `gh issue list --label type/chore --state open --limit 100` silently missed standing chores because `jikig-ai/soleur` has `>= 500` open `type/chore` issues; (b) `extract_job_block` lookahead `(?=^  (?:# |[a-z0-9-]+:\n)|\Z)` stopped on any 2-space `# ` comment, hiding trailing lines from static security scans; (c) `pqc_file_regression` interpolating raw `r.get("error")` inside Markdown backticks allowed hostile cert text containing backticks to break out of inline code spans.
- **Fix:** Narrow server-side dedupe (`--label type/chore --label domain/engineering --author "app/github-actions" --search 'in:title "..."'`), parse workflow structure with `yaml.safe_load` plus a job-key-only raw boundary (verified by `W9-mut`), and replace backticks with `'` before Markdown interpolation.

### 4. Repo-Global Guard Invariants (`guard-vacuity-floor`, `fixture-relative-assert`, `components.test.ts`)

- **Root cause:** New bash suites easily fail repo-global meta-guards when (a) `MIN_CASES` is separated from its `if` by `printf` (breaking backward-slice mutant construction), (b) `TOTAL` is incremented inside `pass()`/`fail()` (making accounting conservation tautological), (c) redirection `> "$JSON_OUT"` triggers `fixture-relative-assert`, or (d) bare `` `scripts/...` `` backticks in a `SKILL.md` fail `components.test.ts` while `../../../../` links break marketplace installs.
- **Fix:** Increment `CASES` at call sites outside `pass()`/`fail()`, place `MIN_CASES=<N>` directly above `if [[ "$CASES" -lt "$MIN_CASES" ]]` with `[FATAL] assertion floor:` + `exit 1`, write `--json-out` via Python `Path.write_text`, and reference `$GITHUB_WORKSPACE/scripts/...` in skill prose.

## Session Errors

1. **Initial `scripts/lint-encryption-posture.py` split exceeded 250 lines and missed cross-module imports.**
   - Recovery: Ran `symtable` AST scan across all modules, moved `main`/`load_json` into `sweep.py`, and re-exported test symbols cleanly.
   - **Prevention:** Run an AST/import smoke check immediately after splitting any monolithic script before running the full test suite.
2. **`fixture-relative-assert.test.sh` flagged positional-rooted writes in `_make_mutated_overlay` and `> "$JSON_OUT"` in `probe-pqc-compliance.sh`.**
   - Recovery: Anchored overlay writes directly on `$TMPDIR_TEST/...` and wrote `--json-out` via Python `Path.write_text`.
   - **Prevention:** Run `bash plugins/soleur/test/fixture-relative-assert.test.sh` before committing any new or edited `.sh` file.
3. **`guard-vacuity-floor.test.sh` failed twice on `pqc-provider-probe.test.sh` (unbound `MIN_CASES` slice + `TOTAL` incremented inside `pass()`/`fail()`).**
   - Recovery: Placed `MIN_CASES` directly above the `if` with `[FATAL] assertion floor:` + `exit 1`, and moved `CASES=$((CASES + 1))` to call sites outside `pass()`/`fail()`.
   - **Prevention:** Run `bash scripts/guard-vacuity-floor.test.sh` whenever authoring a new floor-bearing `*.test.sh`.
4. **`grep-q-pipe-guard.test.sh` matched literal `| openssl` inside `probe-pqc-compliance.sh` `usage()` prose.**
   - Recovery: Rewrote `usage()` option list with commas (`auto, openssl, go, or fixture`).
   - **Prevention:** Avoid literal `| <tool>` alternation syntax in shell help text when tests stub `<tool>`.
5. **`components.test.ts` failed on bare backtick `` `scripts/encryption-posture-ledger.json` `` in `operator-digest/SKILL.md`; relative `../../../../` link broke marketplace portability.**
   - Recovery: Switched to `` `$GITHUB_WORKSPACE/scripts/encryption-posture-ledger.json` `` with `Grep` + `Read` (`offset`/`limit`) instructions.
   - **Prevention:** In plugin `SKILL.md` files referencing consumer-repo `scripts/` paths, prefix with `$GITHUB_WORKSPACE/` so both `components.test.ts` and installed marketplace plugins resolve cleanly.
6. **CI `quality-guards` failed on two `MD032/blanks-around-lists` errors (`ops-provisioner.md:28`, `operator-digest/SKILL.md:168`).**
   - Recovery: Added blank lines before both lists and ran `bash scripts/markdown-lint.sh --repo-sweep` (2,054 files clean).
   - **Prevention:** Run `bash scripts/markdown-lint.sh --repo-sweep` locally before pushing edits to Markdown files.
7. **`semgrep-core` 1.188.0 segfaulted (`-11`) under default OCaml 5 Eio executor in `review-scan-gate.sh` on Linux.**
   - Recovery: Verified full 409-rule Semgrep scan via `--x-parmap` (0 findings across 13 files) and disclosed the host Eio crash truthfully.
   - **Prevention:** Track adding `--x-parmap` fallback in `review-scan-gate.sh` in a dedicated plugin-tooling PR (separate subsystem, out of `#13768` scope).
8. **OpenSSL 4.1.1 post-handshake app-data spoofing vector in `parse_openssl_output` (live-reproduced by `security-sentinel`).**
   - Recovery: Sliced `stdout` at the first `Verify return code: 0 (ok)` line, rejected duplicate group lines, capped stdout/stderr at 64 KiB, and added `P24`.
   - **Prevention:** Never parse `openssl s_client` handshake metadata past the first `Verify return code:` terminator.
9. **`pqc_file_upgrade` `--label type/chore --limit 100` truncated across 500+ open chores.**
   - Recovery: Added `--label domain/engineering --author "app/github-actions" --search 'in:title "..."'`.
   - **Prevention:** Never dedupe GitHub issues on a high-volume repo-wide label without author + title search narrowing.
10. **Fix-round `probe_ssh_kex` buffered banner loop exited before scanning the final chunk hitting byte 4,096.**
    - Recovery: Changed loop condition to `while lines_seen < 32:` and broke on `total_read >= 4096` only when `nl_idx == -1`; added 4,096-byte loopback regression test in `P28`.
    - **Prevention:** In bounded buffered socket scanners, drain buffered delimiters before checking the total-bytes exit condition.
11. **CI `test-scripts (2/12)` `P23` caught Go 1.25 `GO111MODULE=off` silently defaulting `GODEBUG=tlsmlkem=0` (`remote error: tls: handshake failure` on `X25519MLKEM768`).**
    - Recovery: Added `//go:debug tlsmlkem=1` before `package main` in `scripts/lib/pqc_probe/tls_probe.go`, appended `tlsmlkem=1` to `GODEBUG` in `probe_tls_go()`, and added static guard `P23a`.
    - **Prevention:** Any zero-dependency Go binary compiled with `GO111MODULE=off` that relies on Go 1.24+ `GODEBUG` defaults (like `tlsmlkem=1`) must declare `//go:debug <key>=<val>` before `package main`, because GOPATH mode defaults `DefaultGODEBUG` to Go 1.20 compat mode and Go 1.25 `crypto/tls` strips `X25519MLKEM768` even from explicit `CurvePreferences` when `tlsmlkem=0`.
