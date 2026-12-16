---
title: PQC Verification Scaffold — git cat-file Pipe Deadlock, Unanchored Regex ReDoS, Quote-Depth MD5 Exclusions, and Marker Safety
date: 2026-12-16
category: security-issues
tags: [pqc, verification-scaffold, python, bash, redos, git, awk, testing]
issue: '#13775'
pr: '#14258'
---

# PQC Verification Scaffold — git cat-file Pipe Deadlock, Unanchored Regex ReDoS, Quote-Depth MD5 Exclusions, and Marker Safety

## Context

While adding the portable, advisory-first `pqc-crypto-lint` guardrail to `soleur:verification-scaffold` (`#13775`, Wave 2.3 of Epic `#13780`), we shipped a stdlib-only Python 3.9+ scanner (`scripts/verification/pqc-crypto-lint.py.template`), generalized `verification-scaffold.sh` for incremental workflow merge + in-place `VERIFICATION.md` refresh + marker-based `--uninstall`, and ran a 13-seat review panel plus targeted/escalated fix rounds and a fresh-eyes verification pass.

## Key Findings & Solutions

### 1. `git cat-file --batch` Bidirectional Pipe Deadlock on Large Staged Commits
- **Root cause:** Feeding blob SHAs into `subprocess.Popen(["git", "cat-file", "--batch"], stdin=PIPE, stdout=PIPE)` via `stdin.write(...)` before reading `stdout` deadlocks once the input exceeds the OS pipe buffer (~64 KiB on Linux, ~1,560 staged files × 41 B/SHA) while `git` blocks writing blob bytes to `stdout`.
- **Fix:** Write all NUL/newline-delimited SHAs to a seeked `tempfile.TemporaryFile()`, pass `stdin=sha_fh` to `Popen`, validate `hparts[0] == sha` and `0 <= bsize <= max_file_bytes` before `stdout.read(bsize)`, and catch `BaseException` (not just `Exception`) to kill/reap the child without letting `SIGPIPE` (`rc=-13`) mask `KeyboardInterrupt` or the primary error. Verified on 2,000+ staged files (~500 ms, < 2 MiB peak RAM).

### 2. Unanchored Regex & Self-Overlapping Character Classes Cause Multi-Second ReDoS
- **Unanchored Envoy regex:** `r"(?i)(?:^|[ \t]-?[ \t]*)ecdh_curves[ \t]*:[ \t]*$"` retries `[ \t]-?[ \t]*` at every whitespace offset when `$` fails (`" " * 20_000 + "ecdh_curves: x"` took **5,170 ms** CPU). Anchoring to `^` (`r"(?i)^[ \t]*(?:-[ \t]+)?ecdh_curves[ \t]*:[ \t]*$"`) dropped it to **~5 ms** CPU (~1,000x faster).
- **TLS PQ-negation helper:** Replacing a complex regex arm with `_check_tls_pq_negation()` eliminated false positives on hyphenated hybrid group names (`X25519-ML-KEM-768`), but two subtleties mattered:
  1. Adding `(?<![A-Za-z0-9_-])[!-](?![!-])` plus a per-line `_TLS_PQ_NEG_TOKENS` substring gate closed both hyphen-run backtracking (`"-" * 200_000 + "mlkem"`: **996 ms -> 47 ms**) and `--mlkem` CLI-flag false positives.
  2. Slicing the directive context to `code_line[max(0, m.start() - 200) : m.start() + 1]` (inclusive of the leading `-`/`!`) was essential for space-separated directives (`ssl_ecdh_curve !X25519MLKEM768:SecP256r1MLKEM768;`, `curves -X25519MLKEM768:auto`).

### 3. Single-Line + Multiline Quote/Depth-Aware Exclusions for `hashlib.md5(..., usedforsecurity=False)`
- **Root cause:** A regex `exclude_match=_USEDFORSECURITY_FALSE_RE` on `hashlib.md5\(` + `_CALL_ARGS` failed three ways: (a) `hashlib.md5(b"usedforsecurity=False")` suppressed a real finding via string literal, (b) `hashlib.md5(hashlib.md5(x, usedforsecurity=False).digest())` let a nested call suppress an outer vulnerable call, and (c) `+ _CALL_ARGS` consumed up to 200 chars in `finditer()`, letting an excluded outer call hide a nested vulnerable `hashlib.md5(b"inner")`.
- **Fix:** Drop `+ _CALL_ARGS` from `hashlib.md5\(`/`hashlib.new\(...md5` so `finditer()` visits every nested call, and unify single-line + multiline exclusion in one O(n) quote-aware (including Python `"""`/`'''` triple quotes), exact-paren-depth-scoped helper `_compute_md5_exclusions()` that separates continuation lines with `"\n"`.

### 4. Incremental Scaffold Safety: Dangling Symlinks, `awk END` Guards, and P1b Fixture Ratchets
- **Dangling symlinks:** Bash `[[ -e "$p" ]]` returns false on dangling symlinks, allowing `> "$out"` to create files at external targets. Refuse-if-exists must check `[[ -e "$p" || -L "$p" ]]` and emitters must assert `[[ ! -L "$out" ]]`.
- **Fail-closed `awk` marker replacement:** Every marker-range `awk` editor (`render_workflow`, `--uninstall` workflow strip, and `emit_doc` in-place refresh) must carry `END { if (!replaced || in_block) exit 1 }` so inverted markers (`end` before `start`) or missing `end` markers never truncate trailing user content to EOF.
- **Pass file paths via `ENVIRON[...]`:** Passing `$TMPDIR`-rooted paths to `awk -v` mangles literal backslashes; export `VS_SNIPPET="$snippet"` and read `ENVIRON["VS_SNIPPET"]`.
- **Fixture-relative P1b ratchet:** `fixture-relative-assert.test.sh` pins exact per-file P1b counts (`plugins/soleur/test/fixture-relative-assert.baseline.txt`). Guarding `$TARGET` writes with the canonical `assert_fixture_dir "$TARGET"` tightened `verification-scaffold.sh` from `29` down to `25` sites, updated monotonically via `--write-baseline` in the same commit.

### 5. Non-Vacuous Test Design for Scanners & ReDoS Benchmarks
- Never test a new negation rule with a trailing classical curve (`!X25519MLKEM768:X25519`) because `:X25519` triggers the classical-curve rule even if the negation detector is deleted; pair it with a hybrid curve (`!X25519MLKEM768:SecP256r1MLKEM768`).
- Never place a ReDoS stress payload on a `#`-comment line if comments are stripped before the regex runs (`adv4.yaml`), and always test both cross-line and same-line trigger layouts (`adv10.ts`) using `time.process_time()` with non-empty finding assertions.

## Session Errors

1. **Bash syntax error in `generator.test.sh:329` (`&& grep -qF ...` placed inside `[[ ... ]]`).**
   - **Prevention:** Close `]]` before chaining external commands with `&&` and run `bash -n` or execute the test script immediately after editing.
2. **Duplicate `edit_file` replacement in `bite-proof.test.sh` (identical summary line matched lines 53 and 158).**
   - **Prevention:** Include 2–3 unique surrounding context lines in `edit_file` `Target` blocks whenever editing common patterns like summary `printf` lines.
3. **`fixture-relative-assert.test.sh` failed on baseline drift (`29 -> 31 -> 30 -> 25`) when adding redirects/guards in `verification-scaffold.sh`.**
   - **Prevention:** Run `python3 plugins/soleur/test/lib/fixture-scan.py --rule relative <file>` immediately after editing any baselined `.sh` file, guard `$TARGET`/`$fx` writes with canonical `assert_fixture_dir`, and run `--write-baseline` in the same commit when strictly tightening site counts.
4. **`lint-window-closure-assertion.py` failed when invoked without `--allowlist scripts/lint-window-closure-assertion.allowlist.txt`.**
   - **Prevention:** Pass `--allowlist scripts/lint-window-closure-assertion.allowlist.txt` (matching CI) whenever running `lint-window-closure-assertion.py` locally.
5. **Mutation 3 in `pqc-crypto-lint.test.ts` only mutated the first `return results, truncated` via `.replace()` instead of `.replaceAll()`.**
   - **Prevention:** Use `.replaceAll()` (or assert exact replacement count) when mutating functions with multiple return statements.
6. **`edit_file` target mismatch on `emit_doc` in `verification-scaffold.sh` caused a zero-edit batch failure.**
   - **Prevention:** Re-read the target region (`hr-always-read-a-file-before-editing-it`) after compaction or prior edits before issuing multi-hunk `edit_file` batches.
7. **Invoked `pipeline-tally.sh` at wrong path `plugins/soleur/skills/one-shot/scripts/pipeline-tally.sh` (exit 127).**
   - **Prevention:** Use `plugins/soleur/scripts/pipeline-tally.sh` (top-level `scripts/`, not `skills/one-shot/scripts/`).
8. **Review rounds surfaced real defects in newly written parser/scanner code (`git cat-file --batch` pipe deadlock, unanchored `_ENVOY_BLOCK_START_RE` ReDoS, `_check_tls_pq_negation` `m.start()` slice & missing per-line gate, `line_lower` `NameError`, `_compute_md5_exclusions` quote/depth/triple-quote & `_CALL_ARGS` overlap, `emit_doc` `END` guard & incremental `README.md` duplication, dangling symlink `-e` check, and vacuous fixtures).**
   - **Prevention:** Always anchor line-matching regexes at `^`, benchmark adversarial inputs with `time.process_time()` across both cross-line and same-line layouts, verify every new test fixture fails under targeted mutation, and use seeked `TemporaryFile` stdin for bidirectional `git --batch` subprocesses.
9. **`token-sweep-preflight.sh` created a stray untracked file `./24` at the worktree root (pre-existing bash `$LINES` collision).**
   - **Prevention:** Always run `git status --short` after `token-sweep-preflight.sh` and remove any stray untracked artifact before committing or shipping.
