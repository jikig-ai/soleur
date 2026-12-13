---
title: "Tier-B Census G1e/G3g: Expression-Scoped Non-Static Secrets Allowlist, YAML Key-Walk, and sed Backslash Trap"
date: 2026-12-12
category: security-issues
tags:
  - github-actions
  - secrets
  - census
  - yaml
  - testing
  - bash
issue: "#13832"
pr: "#14022"
---

# Tier-B Census G1e/G3g: Expression-Scoped Non-Static Secrets Allowlist, YAML Key-Walk, and sed Backslash Trap

## Problem & Context

Issue `#13832` (one of the three remaining `#13199` R2 migration cutover residuals under Epic `#13201`) reported that `G1e` in `tests/scripts/test-infra-privileged-tier-census.sh` matched only `tojson\s*\(\s*secrets\s*\)|secrets\s*\[` against `json.dumps(doc)`. That denylist missed GitHub Actions' `secrets.*` object filter (`${{ join(secrets.*, ' ') }}`, `${{ toJSON(secrets.*) }}`), letting any `infra-privileged` step dump every environment secret including `DOPPLER_TOKEN_INFRA_PRIVILEGED` with the census green.

## Root Causes & Solutions

1. **Denylist vs. expression-scoped allowlist (CTO T1 / Security S1):** Naively appending `|secrets\s*\.\s*\*` over `jdump(doc)` false-redded 14 prose/comment `secrets.*` occurrences across 6 compliant `.github/` files while still missing `toJSON((secrets))`, `format('{0}', secrets)`, and bare `${{ secrets }}`. Replaced `DYNAMIC` in both `G1e` (`ipt.py`) and sibling `G3g` (`tests/scripts/test-git-data-root-token-census.sh`, CTO T2) with a byte-identical (`H3f`-pinned) expression-scoped allowlist (`# dynamic-secrets-scanner:start`..`:end`): parse YAML with bool-disabled SafeLoader, walk every string key and value via `has_dynamic_secrets`, extract `${{ ... }}` via quote-aware fail-closed `extract_gha_exprs` (GHA `''`-only escapes, never `\`), scan case-insensitive `if:` values directly, and reject any standalone `secrets` identifier not followed by an ASCII-space-only static ` *\. *[A-Za-z_][A-Za-z0-9_]*` (closing the `json.dumps` `\n`/`\t` cross-guard bypass).
2. **YAML mapping-key channel in named-token walkers (`SEC-1`):** Multi-agent review caught that `r2t_walk` (used by `G8e` and `G8h`) walked only leaf values and skipped mapping keys, allowing `"${{ secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED }}": x` in step `env:` to bypass `G8h`. Fixed `r2t_walk` to emit `(path + ["<key:%s>" % k], k)`, guarded `<key:` out of `g8h_shape`, and pinned `g8h-step-env-key-binds-broad-token` (`g8h-m9`).
3. **Non-dict YAML root fail-closed (`SEC-2` / `PR-3`):** `raw_doc` previously coerced non-dict YAML roots to `{}`. Updated `raw_doc` to record non-dict non-None YAML roots into `parse_err` (pinned by `g1-5o-nondict-root`) and aligned both suites on `.lower().endswith((".yml", ".yaml"))`.
4. **Claim-text alignment (CTO T3):** Updated `G8e` comment, `G8h` comment/message (also removing the stale broad-R2-copies phrase deleted by R2-O4 on 2026-12-10), and `scripts/lib/doppler-read.sh` `run)` comment (comment-only edit, zero executable diff).

## Session Errors

1. **Controlling-TTY hang in `scripts/lint-shell-trace-credential-refusal.test.sh` (`curl -U*`):** Running `scripts/test-all.sh --affected` under a PTY-backed shell blocked indefinitely inside `curl -U*` because `curl` opens `/dev/tty` directly to prompt for a proxy password when a controlling terminal is attached, bypassing `-m 1` and `</dev/null`. Resolved by detaching the controlling TTY with `setsid -w ... </dev/null`.
   **Prevention:** Launch detached `setsid -w ... </dev/null` when running local test batteries from interactive agent shells that allocate a controlling TTY, and ensure curl oracle tests run without a controlling terminal.

2. **GNU `sed a\` stripped backslash in `g1-5f-braces-in-quoted-string` (and introduced `SC1003`):** Fix round 1 passed `'a\'` inside `mutate`'s `sed -E -i` `a\` replacement text. GNU `sed` strips single backslashes before quotes in `a\` text, landing `format('a', '}}', ...)` (making the non-backslash-escape assertion vacuous) and adding a new `SC1003` shellcheck warning. Caught by three concurring fix-round seats (`security-sentinel`, `test-design-reviewer`, `verifier`) and fixed by writing the fixture via a single-quoted `cat <<'EOF'` heredoc (matching `g3-6g`).
   **Prevention:** Always use a single-quoted `cat <<'EOF'` heredoc (never `sed a\`) for YAML/expression test fixtures containing backslashes or mixed single/double quotes, and compare `review-scan-gate.sh` finding counts against the pre-fix baseline after every edit.

3. **Initial `r2t_walk` blind spot on YAML mapping keys (`SEC-1`):** The initial PR closed YAML mapping-key scanning in `G1e`/`G3g` (`g1-5i`) but did not check sibling walker `r2t_walk` (`G8e`/`G8h`), leaving static `secrets.DOPPLER_TOKEN_INFRA_PRIVILEGED` in an `env:` key unchecked. Caught by `security-sentinel` + `structural-enumeration` and fixed in fix round 1 with `g8h-m9` and `<key:` rejection in `g8h_shape`.
   **Prevention:** Whenever a guard fix closes a structural channel (such as YAML mapping keys), grep every sibling walker in the same census file (`r2t_walk`, `has_dynamic_secrets`, `step_sites`) and verify each covers the same channel.

4. **Stray untracked file `24` in worktree root:** An untracked file named `24` was left in the worktree root and caught by the fix-round verifier seat before shipping; removed immediately.
   **Prevention:** Always check `git status --short` (including untracked `??` entries) before emitting review trailers and before `soleur:ship`.
