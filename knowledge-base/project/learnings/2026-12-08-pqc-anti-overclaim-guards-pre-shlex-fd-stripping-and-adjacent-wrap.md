---
title: "PQC Anti-Overclaim Guards: Pre-Shlex FD Stripping, Adjacent-Line Citation Wraps, and Schema/Validator Totality"
date: 2026-12-08
category: security-guards
module: scripts/lint-encryption-posture.py
pr: 13766
issue: 13767
epic: 13780
tags:
  - pqc
  - encryption-posture
  - parser-hardening
  - shlex
  - yaml
  - guard-design
---

# Learning: PQC Anti-Overclaim Guards — Pre-Shlex FD Stripping, Adjacent-Line Citation Wraps, and Schema/Validator Totality

## Problem

While building and hardening the four Wave 0 Post-Quantum Cryptography (PQC) anti-overclaim guards in `scripts/lint-encryption-posture.py` (ADR-343, PR #13766 / `#13767`), a 13-seat review panel plus two verification rounds surfaced subtle parser and totality defects:

1. **Post-`shlex` fd-redirect stripping corrupted flag values (P1 regression in Round 1):** Running `shlex.split()` before stripping shell redirections collapsed token boundaries so `cryptsetup luksFormat --key-size 512 >/dev/null` tokenized as `['--key-size', '512', '>/dev/null']`. A token-level heuristic that treated `<digits>` immediately preceding `>` as a file descriptor swallowed `512` (and `timeout 30 >/dev/null` swallowed `30`), bypassing the `--key-size >= 512` floor.
2. **Guard 4 shell/YAML extraction missed POSIX option clusters and YAML flow-array escapes:** `bash -co pipefail '...'`, `bash -c -o pipefail -- '...'`, `bash -O extglob -c '...'`, `crypt\\\nsetup` line continuations, dashless multiline YAML flow arrays (`- \n  [cryptsetup, ...]`), and escaped `\"` inside quoted YAML flow-array strings each created bypasses or false negatives.
3. **Guard 1 legal prose checks had normalization and line-wrap blind spots:** Post-`html.unescape()` entities like `&#x200b;` or fullwidth characters needed NFKC normalization *after* unescaping (not only before); Unicode `re.IGNORECASE` case-folding (`İ`/`ı`/`ſ`) could slip past an ASCII-only prefilter; and Markdown line wraps splitting a PQC claim from its `disclosed_as` citation across an adjacent previous or next line needed bounded neighbor checks that never cross blank lines or sibling list items.
4. **Guard 2 & Guard 3 trust boundaries allowed self-certification and cross-provider laundering:** Without pinning `providers[k].compliance_posture_key` to a vendor name match, a provider could borrow an unrelated `SIGNED` DPA row; omitting open-DPA vendors from the ledger escaped validation; and checking every `enforced_at` path blindly as non-test broke pre-existing entries that list a prod IaC path alongside a companion regression test.
5. **Optional-key totality:** Schema fields (`pqc_status`, `pqc_kex`, `providers`, `asymmetric_primitives`) checked only when present silently passed when deleted.

## Solution

1. **Pre-`shlex` quote-aware fd-prefix stripping (`_strip_shell_fd_prefixes`):** Strip redirections at the raw character level *before* `shlex.split()`, treating `2>` as an fd redirect only when `<digits>` is directly adjacent to `>`/`<` with no intervening whitespace and outside single/double quotes. Keep `512 >/dev/null` intact so `shlex.split()` preserves `512` as the value of `--key-size`.
2. **POSIX option-state parsing and quote-aware YAML flow-array scanning:**
   - Parse `sh`/`bash`/`dash` `-c` payloads with a `seen_c` boolean across all flags (`--`, `-`, `-o`/`+o`/`-O`/`+O`, `--rcfile`/`--init-file`, combined short clusters like `-co pipefail`, `-oO pipefail extglob`, `-euo pipefail -c`), returning the first positional operand after options.
   - Scan YAML flow arrays with an explicit `while` loop honoring `\"` escapes and `''` doubled single quotes, supporting both dashed (`- [...]`) and dashless multiline flow arrays while letting shell test expressions (`[ -b "$DEV" ] && ...`) fall through to the shell extractor.
   - Widen the raw-text prefilter to pass files containing `cryptsetup` OR line continuations (`\\\n`, `\\\r\n`).
3. **Post-unescape NFKC + case-folded prefilter + bounded prev/next wrap:**
   - Run `html.unescape()` before `unicodedata.normalize("NFKC", ...)` and invisible-character stripping; fold the prefilter via explicit Unicode case-fold translation (`_PQC_PREFILTER_FOLD` for `İ`/`ı`/`ſ`) + `.lower()`.
   - In `resolve_disclosed_as`, check the exact line first, then bounded preceding and following wrapped lines without crossing blank lines, headings, table rows, or sibling list bullets (`- `, `* `, `+ `, `#`, `|`).
4. **Provider-key matching + `enforced_at` prod-path floor + totality assertions:**
   - Require every `providers` entry's `compliance_posture_key` to match its vendor identity and verify every non-empty open-DPA row in `compliance-posture.md` is ledgered.
   - In `check_enforced_at_paths`, forbid ledger JSON and `.md` on every path and require `>= 1` non-test prod path (allowing companion regression tests alongside prod code).
   - Enforce totality floors on `pqc_status`, `pqc_kex`, `providers`, and `asymmetric_primitives`, and batch synthetic unit cases into a single in-process Python runner with main-shell TSV accounting so `guard-vacuity-floor.test.sh` conservation stays intact while keeping full suite runtime under 60s.

## Key Insight

Never strip shell syntax (redirections, fd prefixes, continuations) *after* `shlex.split()` — tokenization erases the whitespace boundary that distinguishes `512 >/dev/null` (argument + redirect) from `2>/dev/null` (fd-prefixed redirect). Likewise, in any static guard that combines a fast prefilter with a full parser or regex, the prefilter must account for every normalization transform (line continuations, HTML entity unescaping, NFKC, Unicode case-fold equivalents `İ`/`ı`/`ſ`) that the full matcher applies, or adversarial inputs will bypass the prefilter before the guard runs.

## Session Errors

1. **`review-scan-gate.sh --base origin/main` returned `skip engine=none files=0`** — Recovery: passed positional changed file paths via `git diff --name-only --diff-filter=ACMR origin/main...HEAD | tr '\n' '\0' | xargs -0 bash plugins/soleur/skills/review/scripts/review-scan-gate.sh` — **Prevention:** Read a script's CLI contract (`--help` or header) before passing flag-style options like `--base`.
2. **`semgrep-core 1.188.0` segfault (`-11`) on `scripts/lint-encryption-posture.py`** — Recovery: ran `review-scan-gate.sh` on the modified `.sh` files (`shellcheck` 0 findings), performed manual AST/import/ReDoS audit via `security-sentinel`, and verified `CodeQL/Analyze (python)` PASS in GitHub CI — **Prevention:** Modularize `scripts/lint-encryption-posture.py` into `scripts/lib/encryption_posture/` (scheduled in ADR-343 before Wave 1 `#13768`) to keep per-file AST size well below host `semgrep-core` crash thresholds, and verify CI CodeQL on Python diffs.
3. **Keyward PR `#13760` merged to `origin/main` mid-session before review panel** — Recovery: ran `git log HEAD..origin/main` before spawning the panel, merged `origin/main`, and reconciled `keyward.age_recovery_escrow` (`hybrid-pqc`, `#13762`) and `keyward.durable_objects` in `scripts/encryption-posture-ledger.json` — **Prevention:** Always run `git fetch origin main && git log HEAD..origin/main` before spawning review seats and before shipping so ledger facts match the live `main` tree.
4. **Round-1 `check_enforced_at_paths` failed on pre-existing `dedicated inngest host -> web-platform app sdk_url poll`** — Recovery: updated `check_enforced_at_paths` to forbid ledger/markdown on every path while requiring `>= 1` non-test prod path so entries citing prod IaC + companion regression tests stay valid — **Prevention:** Run `--repo-sweep` against the live repository immediately after tightening any ledger-wide invariant before committing.
5. **Round-1 `MIN_CASES=352` mismatched actual `TOTAL=351` (`TEST_RC=2`)** — Recovery: aligned `MIN_CASES` to the measured green run count (`351`, then `355`, then `356`) — **Prevention:** Always verify exact assertion-floor constants (`MIN_CASES`) from a live green run output before committing (already documented in `risk-tier-and-fix-rounds.md`).
6. **Round-1 P1 regression: post-`shlex` fd-redirect heuristic swallowed `512 >/dev/null` and `timeout 30 >/dev/null`** — Recovery: replaced with pre-`shlex` quote-aware `_strip_shell_fd_prefixes()` in Round 2 (`c2cf0ebb20`) and added dedicated regression rows — **Prevention:** Strip whitespace-sensitive shell redirection grammar *before* `shlex.split()` and include a numeric-flag-adjacent-to-redirect test row (`--key-size 512 >/dev/null`) in every shell-flag guard suite.
7. **Round-2 parser edge cases (`\"` escapes & dashless multiline YAML flow arrays, POSIX `bash -co pipefail` / `-c --` / `-O`, `crypt\\\nsetup` prefilter, preceding-line wrap in `resolve_disclosed_as`)** — Recovery: closed all four in Round 3 (`4a2009244a`) with unit rows in `g1-wrap-prev-cited` and `g4-shell-yaml-hardened` — **Prevention:** Test prefilters against continuation-split tokens, test shell `-c` parsers against combined option clusters and `--`, and test line-context resolvers symmetrically for both preceding and following wrapped lines.
8. **`pipeline-tally.sh status` returned `bad-flag`** — Recovery: used `pipeline-tally.sh show` — **Prevention:** Use `pipeline-tally.sh show` (or check `--help` on unfamiliar helper scripts).

## Tags
category: security-guards
module: scripts/lint-encryption-posture.py
