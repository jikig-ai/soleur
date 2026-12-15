---
title: PQC Agent Contracts — CodeQL HTML Comment Stripping, FIPS 140-3 IG D.S, and Polarity-Anchored Tests
date: 2026-12-15
category: security-issues
tags: [pqc, agents, codeql, fips-140-3, testing, regex, security]
issue: '#13774'
pr: '#14244'
---

# PQC Agent Contracts — CodeQL HTML Comment Stripping, FIPS 140-3 IG D.S, and Polarity-Anchored Tests

## Context

While implementing Wave 2.2 of Epic `#13780` (`#13774`, PR `#14244`) — embedding NIST FIPS 203/204/205 hybrid PQC defaults, HNDL triage, and anti-symmetric-churn rules across 5 engineering and infra agents (`platform-strategist.md`, `terraform-architect.md`, `infra-security.md`, `security-sentinel.md`, and `cto.md`) with a Bun contract suite (`plugins/soleur/test/pqc-agents.test.ts`) — the 12-seat review panel, 2 targeted fix rounds, and fresh-eyes verification pass surfaced four directly reusable lessons for remaining PQC waves (`#13775`, `#13776`) and future agent-contract suites.

## Key Findings & Solutions

### 1. CodeQL `js/incomplete-multi-character-sanitization` on Single-Pass HTML Comment Regexes
- Using `.replace(/<!--[\s\S]*?-->/g, "")` in TypeScript test helpers triggers GitHub CodeQL High alert `js/incomplete-multi-character-sanitization` (alert #466 on PR `#14244`) AND mis-handles reconstituted comments (`<!<!-- inner -->-- hidden --> keep` collapses to `<!-- hidden --> keep` on pass 1).
- **Fix:** Replace regex comment stripping with an iterative `indexOf("<!--")` / `indexOf("-->", openIdx + 4)` loop (after masking inline backtick code spans so literal `` `<!-- ... -->` `` tokens in docs stay intact). Every iteration shrinks the string by at least 7 characters or truncates an unterminated comment and breaks — zero CodeQL alerts, guaranteed-terminating, and handles nested/reconstituted comments cleanly.

### 2. Accurate Cryptographic & Probe Citations (`FIPS 140-3 IG D.S` and `Go >= 1.25`)
- **FIPS 140-3 IG D.S (not IG C.G):** Hybrid KEMs under NIST SP 800-56C Rev. 2 (e.g., `SecP256r1MLKEM768` executing at least one approved component inside a FIPS-validated boundary) are governed by **FIPS 140-3 IG D.S**; `IG C.G` was the withdrawn 3DES block-count limit.
- **Pre-FIPS-203 OpenSSH KEX:** `sntrup761x25519-sha512` (the OpenSSH 9.0–9.8 Streamlined NTRU Prime hybrid) is a pre-standardization hybrid fallback, not a NIST FIPS 203 ML-KEM hybrid — state it separately from FIPS 203 `mlkem768x25519-sha256`.
- **Go TLS KEX inspection floor:** `Go 1.24` added `tls.X25519MLKEM768` negotiation, but inspecting the negotiated group via `tls.ConnectionState.CurveID` requires **Go >= 1.25** (matching `scripts/lib/pqc_probe/tls_probe.go` and `scripts/probe-pqc-compliance.sh`).

### 3. Section-Scoped, Polarity-Anchored Contract Tests & Linear Curl Guards
- Bare-token regexes (`/\bX25519MLKEM768\b/`) and ungrouped alternations (`/10[–-]15\s*yr|10[–-]15\s+years[\s\S]{0,220}rotat/i`) survive polarity inversion and clause deletion.
- **Fix:** Scope every positive contract rule to its extracted target markdown heading (`extractSection`), require polarity-bearing clauses (plus a cross-section relocation mutation test), extract live bash-fence commands (`extractBashFenceCommands`) with `#`-comment stripping and `\`-continuation joining, and keep negative curl argv-bearer guards strictly linear and intra-line (`(?:[ \t]*=)?[ \t]*(?:\$?['"][ \t]*)?` with `-[A-Za-z0-9]*H` and `--oauth2-bearer`).

### 4. External User-Repo Plugin-Cache Parity
- Repo-relative `../../../../../knowledge-base/engineering/architecture/decisions/ADR-343-...md` links do not exist in external Soleur user repositories or installed plugin caches.
- **Fix:** Pair repo-relative ADR links in plugin agent bodies with portable `${CLAUDE_PLUGIN_ROOT}/skills/plan/references/pqc-posture-defaults.md` references and explicitly scope `scripts/encryption-posture-ledger.json` to `jikig-ai/soleur`. Keep agent YAML frontmatter byte-identical when adding behavioral guidance so Grok/Cursor/OpenCode adapter stubs and `cto-interface-selector.test.sh` remain zero-drift.

## Session Errors

1. **Narrow `[\s\S]{0,N}` spans in initial `pqc-agents.test.ts` rules failed against valid prose.**
   - **Prevention:** Measure exact prose span lengths before committing new regex assertions and run `bun test plugins/soleur/test/pqc-agents.test.ts` immediately after editing prose or regexes.
2. **Initial `cto.md` cited `FIPS 140-3 IG C.G` instead of `IG D.S`, grouped `sntrup761x25519` inside FIPS 203, and `infra-security.md` cited `Go >= 1.24` instead of `Go >= 1.25`.**
   - **Prevention:** Cross-check NIST IG section letters against authoritative guidance and verify Go/OpenSSL version floors against existing repo probes (`scripts/probe-pqc-compliance.sh`, `scripts/lib/pqc_probe/tls_probe.go`) before committing.
3. **Initial `pqc-agents.test.ts` had an ungrouped `|` alternation (`10–15yr|10–15 years...rotat`) and adjacent `\s*\s*` quantifiers in `ARGV_BEARER_CURL_RE`.**
   - **Prevention:** Always wrap alternations inside `(?:...)`, avoid adjacent `\s*` quantifiers in favor of disjoint `[ \t]` groups, and write negative mutation tests that delete the trailing clause while keeping the left branch intact.
4. **Single-pass `.replace(/<!--[\s\S]*?-->/g, "")` in `stripHtmlComments` triggered CodeQL alert #466 (`js/incomplete-multi-character-sanitization`).**
   - **Prevention:** Use an iterative `indexOf("<!--")` / `indexOf("-->", openIdx + 4)` loop instead of regex `.replace()` for HTML comment stripping in TypeScript utilities, and test nested/reconstituted comments (`<!<!-- inner -->-- hidden --> keep`).
5. **A stray untracked file `24` appeared in the worktree root during shell redirection.**
   - **Prevention:** Check `git status --short` before committing or finishing review rounds and remove any stray untracked files immediately.
