---
title: PQC GDPR-Gate & Legal Guardrails — Read-Surface Anchoring, Polynomial ReDoS, and ADR-203 NOTICE Isolation
date: 2026-12-16
category: security-issues
tags: [pqc, gdpr-gate, legal-audit, legal-generate, clo, notice, redos, plugin-root-anchoring, testing]
issue: '#13776'
pr: '#14285'
---

# PQC GDPR-Gate & Legal Guardrails — Read-Surface Anchoring, Polynomial ReDoS, and ADR-203 NOTICE Isolation

## Context

While implementing Wave 2.4 of Epic `#13780` (`#13776`: adding the Soleur-authored `layers/crypto-pqc.md` layer to `soleur:gdpr-gate` and PQC over-claim guardrails to `legal-compliance-auditor.md`, `legal-document-generator.md`, and `clo.md`), a 12-seat review panel plus deterministic `semgrep-sast` and ADR-267 fix rounds surfaced four high-signal defect classes that recur across plugin-authoring and contract-test PRs.

## Key Findings & Solutions

### 1. ADR-179 A20 Read-Surface Anchoring on New Skill Reference Files

- **Root cause:** Referencing a sibling skill's reference file via `${CLAUDE_PLUGIN_ROOT}/skills/plan/references/pqc-posture-defaults.md` inside a non-`SKILL.md` file (`plugins/soleur/skills/gdpr-gate/references/layers/crypto-pqc.md`) classifies that file as a Read-surface doc under `apps/web-platform/test/plugin-root-anchoring.test.ts` (W4a/W4b), failing CI unless the file carries the full `**Plugin root in this file:**` notice and a matching `${CLAUDE_PLUGIN_ROOT}` pointer in `SKILL.md`.
- **Fix:** Use a relative markdown link (`[pqc-posture-defaults.md](../../../plan/references/pqc-posture-defaults.md)`) for cross-skill doc references inside `references/` files and verify `cd apps/web-platform && npx vitest run test/plugin-root-anchoring.test.ts` (never `bun test`, which cannot load the vitest harness) before recomputing `NOTICE` `local-blob-sha`.

### 2. Polynomial ReDoS and YAML-Order Bypasses in Contract Tests

- **Unanchored / multiline whitespace backtracking:**
  - `^\s*` in `forbid-critical-severity` matched across `\n`, causing quadratic backtracking (**683 ms** on 20k chars). Tightening to horizontal whitespace `^[ \t]*` dropped runtime to **0.22 ms**.
  - `` `?PQC-\d+[^`\n]* `` inside `forbid-pqc-critical-in-fr4-table` backtracked quadratically across repeated `PQC-1` cells (**2,443 ms** at 4k chars). Replacing the negated class with a bounded word-terminated atom (`` `?\bPQC-\d+(?!\d) ``) dropped 20k-char execution to **0.33 ms** (strictly linear O(N)).
- **YAML field-order coupling:** Matching `NOTICE` frontmatter with `[\s\S]*?` regexes breaks on reordered YAML keys or extra lines. Parsing `NOTICE` frontmatter structurally with the `yaml` package and asserting exact `local-blob-sha`, `status: soleur-authored`, `last-verified`, and 4-site parity (`crypto-pqc.md` line 2 == `crypto-pqc.md` prose == `NOTICE` YAML item == `NOTICE` table) closes both ReDoS and key-order fragility.

### 3. ADR-203 `NOTICE` Top-Level vs. Indented `last-verified` Isolation

- **Root cause:** `cron-content-vendor-drift.ts` matches `^last-verified:` and `notice-frontmatter.sh` `cmd_field` skips leading-whitespace lines (`!/^[[:space:]]/`), so top-level `last-verified: 2026-12-07` stays strictly cron-owned for upstream `lifted-files`.
- **Fix:** Place per-item freshness for Soleur-authored layers indented at 4 spaces under the `soleur-authored:` list item (`    last-verified: 2026-12-16`), document the optional indented field in `knowledge-base/engineering/policies/content-vendoring.md` §2, and pin isolation in `plugins/soleur/test/notice-frontmatter.test.sh` (TS4d table parity + TS4e indented-field isolation).

### 4. Accurate Node.js / OpenSSL 3.5 Hybrid-TLS Error Facts

- **Root cause:** Early prose cited a non-existent Node.js error code (`ERR_TLS_INVALID_ECDH_CURVE`) and implied colon-chaining `X25519MLKEM768:X25519` avoids startup failure on older OpenSSL.
- **Fix:** Verify runtime behavior directly: invalid `ecdhCurve` throws `Error: Failed to set ECDH curve` (`ERR_CRYPTO_OPERATION_FAILED`), official Node `v22.20.0+` and Node `24+` bundle OpenSSL `3.5+`, and OpenSSL `< 3.5` (Node 20 LTS, Node 22 `< 22.20.0`, or older system OpenSSL) rejects unknown curve names even when colon-chained (`X25519MLKEM768:X25519`).

## Session Errors

1. **`gh issue view 13776 --comments --json comments` failed (`specify only one of --comments or --json`).**
   - **Prevention:** Pass `--json comments --jq ...` without `--comments` when fetching structured GitHub issue comments.
2. **Invoked `bash "$CLAUDE_PLUGIN_ROOT/scripts/test-all.sh" --capacity` at the wrong path (`test-all.sh` lives at repo-root `scripts/test-all.sh`).**
   - **Prevention:** Resolve repo-level scripts under `$(git rev-parse --show-toplevel)/scripts/` rather than `${CLAUDE_PLUGIN_ROOT}/scripts/`.
3. **`technical-ruling-gate.sh --branch` failed (exit 1) because Row 2 (`Class: technical`) in `decision-challenges.md` lacked a real CTO ruling.**
   - **Prevention:** Spawn `soleur:engineering:cto` for every `technical` row in `decision-challenges.md` and record the exact `Ruled by CTO agent, <date>: <decision> - <rationale>` line before advancing past plan phase.
4. **Three initial regex ordering mismatches in `pqc-legal-guardrails.test.ts` (dot escape in `TLSv1\.2`, `[HIGH]` position, and `DRAFT` banner order).**
   - **Prevention:** Verify regex patterns against the exact target section order and run `bun test` immediately after writing contract rules.
5. **`python3 scripts/lint-window-closure-assertion.py` exited 1 when run without `--allowlist`, and later flagged helper names ending in `Section` (`parentSection`/`tableSection`/`getSection`).**
   - **Prevention:** Always invoke with `--allowlist scripts/lint-window-closure-assertion.allowlist.txt`, and reserve `*Section`/`*Window`/`*Region` names exclusively for `// window-assembly:` helpers.
6. **`apps/web-platform/test/plugin-root-anchoring.test.ts` failed W4a/W4b after adding `${CLAUDE_PLUGIN_ROOT}/` inside `references/layers/crypto-pqc.md`.**
   - **Prevention:** Use relative markdown links inside `plugins/soleur/skills/*/references/` files and run `cd apps/web-platform && npx vitest run test/plugin-root-anchoring.test.ts` before shipping.
7. **Factual inaccuracies in `crypto-pqc.md` (`ERR_TLS_INVALID_ECDH_CURVE` error code and OpenSSL `< 3.5` colon-chaining behavior) caught during 12-seat review.**
   - **Prevention:** Verify exact Node.js/OpenSSL error names and version cutoffs empirically or against official runtime behavior before pinning them in advisory rules.
8. **Polynomial ReDoS in two `pqc-legal-guardrails.test.ts` regexes (`^\s*` and `` PQC-\d+[^`\n]* ``) caught by `security-sentinel` and `performance-oracle`.**
   - **Prevention:** Use `[ \t]*` instead of `\s*` on line-scoped multiline patterns, avoid unbounded negated classes after `\d+` in repeating-row scans, and time adversarial 20k-char inputs during review.
9. **`notice-frontmatter.test.sh` TS4d failed with `NOTICE: unbound variable` under `set -u` (`$LIVE_NOTICE` was the defined variable).**
   - **Prevention:** Check exact local variable names in bash test scripts before adding new test cases and run the suite immediately.
10. **Guard 2 mutation #4 asserted a stale rule ID and failed to mutate backticked `` **`[HIGH]`** ``.**
    - **Prevention:** Assert `mutated !== original` in every mutation test so a no-op `.replace()` fails loudly instead of masking the rule ID under test.
11. **A stray untracked file `./24` was left at the worktree root during an earlier shell command (`token-sweep-preflight.sh` / shell `$LINES` collision class).**
    - **Prevention:** Check `git status -sb` before every commit and ready gate and remove stray untracked files immediately.
