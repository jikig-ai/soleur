---
title: PQC Static Scanner Regex ReDoS, Prefilter, and Portability Traps
date: 2026-12-15
category: security-issues
tags: [pqc, regex, redos, semgrep, python, portability, preflight]
issue: '#13773'
pr: '#14211'
---

# PQC Static Scanner Regex ReDoS, Prefilter, and Portability Traps

## Context

While upgrading Soleur's `plan`, `deepen-plan`, `preflight`, `review`, `launch-check`, and `deploy` skills to hybrid Post-Quantum Cryptography (PQC) by default (`#13773`, Epic `#13780`, ADR-343), we built a portable stdlib Python validator (`plugins/soleur/skills/preflight/scripts/pqc-posture-check.py`), added 5 custom PQC Semgrep rules (`plugins/soleur/skills/review/references/semgrep-custom-rules.yaml`), and widened PEM private-key redaction for NIST ML-KEM / ML-DSA headers across `redact-engine.py`, `digest-scrub.sh`, and `retrospective-redact.sh`.

Two review rounds (12-seat main panel + 8-seat targeted fix rounds + fresh-eyes verifier) surfaced six recurring static-scanner traps that directly apply to Wave 2.3 (`#13775` `pqc-crypto-lint`) and Wave 2.4 (`#13776`).

## Key Findings & Solutions

### 1. Bounded Disjoint Character Classes Eliminate Catastrophic ReDoS
- **PEM headers:** `-----BEGIN [A-Z0-9 -]*PRIVATE KEY-----` is both quadratic `O(N^2)` and spans across adjacent `-----` headers on the same line (turning a `PUBLIC KEY` followed by text containing `PRIVATE KEY` into a false match).
  - **Fix:** Use bounded hyphenated-word tokens: `-----BEGIN (?:[A-Z0-9]+(?:-[A-Z0-9]+)* ){0,4}PRIVATE KEY-----` (and the POSIX ERE equivalent in `digest-scrub.sh`). Linear `<4 ms` on 50 KB adversarial inputs; never spans `-----`.
- **`curl` short-flag clusters:** `\bcurl(?:\s+[^\n]{0,200})?\s(?:-[a-zA-Z]*k[a-zA-Z]*(?:\s|$)|--insecure\b)` has two nested `O(N^2)` traps: (a) `\s+` overlapping `[^\n]{0,200}`, and (b) `k` belonging to `[a-zA-Z]` on both sides of `k`. An 811-byte input took 3.15 s.
  - **Fix:** `\bcurl\s(?:[^\n]{0,200}\s)?(?:-[A-Za-jl-z]{0,16}k[A-Za-z]{0,16}(?![a-zA-Z0-9_=-])|--insecure\b)` — disjoint before `k`, bounded lengths, no `\s+` overlap (`0.27 ms` on 6k chars), and catches quoted/subshell `curl ... -k`.

### 2. CPython `re` Multi-Branch `(?i)` Alternation Prefilters Are Slow
- A 32-branch unanchored `(?i)` regex `PREFILTER_RE.search(text)` cost ~810 ms/MiB on clean files in CPython (25.3 s across the 3,219-file Soleur repo) because CPython's backtracking engine tests all 32 branches at every offset.
- **Fix:** `lower = text.lower()` followed by C-level substring checks `any(tok in lower for tok in PREFILTER_LITERALS)` (plus compound checks like `("verify" in lower and "false" in lower)`). Measured **15.3x faster** on 100 x 1 MiB clean files while maintaining 100% recall across all 53 rule arms.

### 3. Nested Parentheses Break `[^)\n]{0,200}` Call-Argument Matchers
- Tightening `[^\n]*` to `[^)\n]{0,200}` stops at the first inner `)`:
  - False positive HIGH on idiomatic Python `hashlib.md5(val.encode("utf-8"), usedforsecurity=False)` (`exclude_match` never saw `usedforsecurity=False`).
  - False negatives on `hmac.new(k.encode(), v.encode(), hashlib.sha1)` and `pbkdf2Sync(Buffer.from("pw"), "salt", 100000, 32, "sha1")`.
- **Fix:** Disjoint single-level balanced-paren matcher `(?:[^()\n]|\([^()\n]{0,120}\)){0,200}` (zero ambiguity between `[^()\n]` and `\(`; linear runtime), paired with `for match in rule.pattern.finditer(line):` and per-line `emitted_rule_ids` deduplication so an excluded first call on a line cannot mask a vulnerable second call.

### 4. Multi-Algorithm OpenSSH `KexAlgorithms -alg1,alg2` Exclusion Masking
- In OpenSSH config, a single leading `-` removes the entire comma-separated list (`KexAlgorithms -mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com`). Using `(?<![-])(?:mlkem|sntrup)` as a negative exclusion lets `,sntrup` match the exclusion and silently suppress the finding.
- **Fix:** Split negative `-` removal into its own `Rule` / `pattern-either` arm with no hybrid-KEX exclusion.

### 5. `.lstrip("./")` Strips Leading Dots from Dotfiles & Traversals
- `".env".lstrip("./")` becomes `"env"`, `".github/workflows/ci.yml".lstrip("./")` becomes `"github/workflows/ci.yml"`, and `"../secret.ts".lstrip("./")` becomes `"secret.ts"` (matching a repo-root decoy!).
- **Fix:** Strip only literal `"./"` prefixes (`while rel.startswith("./"): rel = rel[2:]`), reject empty `Path(rel).parts` (e.g. `.` / `./.`) before indexing `parts[-1]`, reject `".."` in `parts`, and enforce `resolve(strict=True).relative_to(root_real)` + `is_file()`.

### 6. Hybrid PQC Compatibility Guardrails
- Do NOT tell Node 20/22 LTS users (OpenSSL 3.0) to hardcode `ecdhCurve: "X25519MLKEM768"` without OpenSSL 3.5+ runtime gating — it throws at startup on OpenSSL 3.0. Omit `ecdhCurve` or use `ecdhCurve: "auto"` (excluded from `classical-only-kex`).
- Scope WebCrypto `wrapKey` Semgrep AST rules to 4-argument `"RSA-OAEP"` forms so custom KMS wrappers (`kmsClient.wrapKey(dek)`) and symmetric `AES-KW` calls stay warning-free.

## Session Errors

1. **`technical-ruling-gate.sh --branch` failed (`trg_rc=1`) on backticked Class cells in `decision-challenges.md`.**
   - **Prevention:** Emit plain tokens (`technical`, `product`) in `decision-challenges.md` table cells without markdown backticks, and run `technical-ruling-gate.sh --branch` immediately after writing the table.
2. **`plugin-root-anchoring.test.ts` W4b failed on relative markdown links to Read-surface docs (`plan-issue-templates.md`).**
   - **Prevention:** Link Read-surface reference docs in `SKILL.md` files using `${CLAUDE_PLUGIN_ROOT}/skills/...` and run `vitest run test/plugin-root-anchoring.test.ts` after editing any `SKILL.md`.
3. **`semgrep-custom-rules.yaml` initial edit matched two identical metadata blocks and left an unquoted `: ` in an AST pattern.**
   - **Prevention:** Include surrounding rule-unique anchor lines in `edit_file`, single-quote Semgrep patterns containing `: `, and run `SEMGREP_REQUIRED=1 bash plugins/soleur/skills/review/test/semgrep-custom-rules.test.sh` immediately.
4. **Initial `TLSv1(?![.0-9])` Semgrep regex false-positived on `TLSv1_2` / `TLSv1\.2`, and `hashlib\.md5\s*\(` did not span `usedforsecurity=False`.**
   - **Prevention:** Include `_` and `\\` in version lookaheads (`(?![.\\0-9_])`), span call arguments with bounded single-level balanced parens, and test both positive and negative fixtures in every supported language.
5. **Gitleaks pre-commit blocked literal PEM headers in `redact-sentinel.test.sh` and `user:pass@` in `preflight-pqc-posture.test.ts`.**
   - **Prevention:** Synthesize PEM markers and connection URLs via runtime string concatenation (`cq-test-fixtures-synthesized-only`) before staging.
6. **Review Round 1 found PEM O(n^2) ReDoS, candidate-budget amplification in `redact-engine.py`, `.lstrip("./")` dotfile/traversal bug, Node 20/22 `ecdhCurve` crash risk, and ledger enum drift.**
   - **Prevention:** Always benchmark new regexes against repeated-prefix adversarial inputs, verify enum literals verbatim against `scripts/encryption-posture-ledger.schema.json`, and avoid `.lstrip("./")` on paths.
7. **`components.test.ts` flagged backticked `scripts/encryption-posture-ledger\.json$` in `preflight/SKILL.md`, and a mutation stub appended after `if __name__ == "__main__":` did not override `scan_file`.**
   - **Prevention:** Never backtick `scripts/...`, `references/...`, or `assets/...` inside `SKILL.md`; inject Python mutation overrides before `if __name__ == "__main__":`.
8. **Fix-Round 1 introduced `curl` short-flag ReDoS, slow CPython alternation `PREFILTER_RE`, nested-paren `[^)\n]` truncation, single-match `search()` bypass, multi-alg SSH `-` KEX exclusion masking, and `.` `IndexError`.**
   - **Prevention:** Always run a targeted fix-round review with adversarial regex benchmarking, test nested calls + multi-call lines + `.` / `./.` path inputs, and prefer C-level literal prefilters over large case-insensitive regex alternations in Python.
9. **`retrospective-redact.test.sh` Case 22 omitted `--` in `grep -qF "$PQ_CROSS"` when the needle started with `-----`.**
   - **Prevention:** Always pass `--` before variable patterns in `grep` calls (`grep -qF -- "$VAR" "$FILE"`).
