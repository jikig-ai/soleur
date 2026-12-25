---
title: "@pen.dev/cli save() injects gitleaks-tripping fileToken, and negative-polarity claim guards bypass themselves under local-negation windows"
date: 2026-12-25
category: engineering
tags: [pencil, pen-cli, gitleaks, guards, regex, negation, review-panel, od-08]
symptoms:
  - "gitleaks pre-commit blocked Phase 5 commit with generic-api-key hits on 5 .pen files right after headless @pen.dev/cli save()"
  - "negative-polarity banned-claim rules ('no automatic overage', 'no middle layer', 'We never: Spend over...') self-excused when marked negatable: true or paired with comma-crossing negation windows"
  - "legal Last Updated Previous: strip regex crossed </p> into body prose and fastProbe TS-concat regex diverged from flushParagraph"
module: apps/web-platform/test/financial-claim-census-guard.test.ts, plugins/soleur/test/segment-b-positioning-guard.test.ts, @pen.dev/cli
synced_to: []
component: guards
problem_type: workflow_issue
resolution_type: structural-guard-fix
root_cause: "Headless @pen.dev/cli save() serializes a top-level fileToken field that looks like an API key; separately, sharing a single local-negation window across positive-polarity and negative-polarity banned-claim rules lets a claim's own leading 'no'/'never' or an unrelated clause before a comma silence the guard."
severity: medium
---

# Strip `@pen.dev/cli` `fileToken` on headless saves, and never apply local negation to negative-polarity claim guards

## Context

During `#14514` (`OD-08` hard-cap / overage claim reconciliation, PR `#14685`), we updated 6 active `.pen` wireframes via headless `@pen.dev/cli` and shipped two complementary financial-claim regression guards: Guard 2 (`apps/web-platform/test/financial-claim-census-guard.test.ts`, registered in `REPO_WIDE_SUITES`) and Guard 1 (`plugins/soleur/test/segment-b-positioning-guard.test.ts`).

## Root Causes & Structural Solutions

### 1. `@pen.dev/cli` `save()` injects top-level `"fileToken"`

- **Cause:** Saving a `.pen` JSON file through headless `@pen.dev/cli` writes a top-level `"fileToken"` string into the JSON object. Gitleaks flags that high-entropy token as `generic-api-key` on `git commit`, even though `origin/main`'s `.pen` files have zero `"fileToken"` keys.
- **Fix:** Immediately after headless `@pen.dev/cli` saves and PNG exports complete, strip any top-level `"fileToken"` key from modified `.pen` files and re-validate JSON syntax before staging. Verify `git grep -c '"fileToken"' -- '*.pen'` returns `0`.

### 2. Negative-polarity claim rules + punctuation-crossing negation windows + policy exemption scope

- **Cause:** Several OD-08 banned phrases are already negative-polarity (`"no automatic overage"`, `"no middle layer"`, `"We never: Spend over..."`). Marking them `negatable: true` — or applying a generic 28-character negation window that crosses commas — allowed real pre-PR offenders (`"No markup, no middle layer"`, `"We never: Spend over the monthly limit you set."`) to pass the guard silently. Separately, a global `POLICY_PROHIBITION_RE` (matching `prohibited` / `never say`) across customer-facing legal and public pages allowed sentences like `"Where prohibited by law, we guarantee a hard cap and no automatic overage"` to bypass the guard, and a multi-line `[\s\S]*?` `Last Updated:` strip regex crossed `</p>` into legal body prose.
- **Fix (structural):**
  1. Never set `negatable: true` / `descriptivelyNegatable: true` on negative-polarity rules; restrict immediate noun-phrase descriptive negation (`not|no|never|rather than` + optional markdown emphasis + `a/an/any` + at most 2 modifiers, zero punctuation crossing) strictly to positive-polarity noun-phrase rules (`od08-hard-cap`).
  2. Scope meta-policy prohibition exemptions (`POLICY_PROHIBITION_FILES`) to an explicit allowlist of internal brand/policy specification docs — never customer-facing `docs/legal/*`, `plugins/soleur/docs/*`, or `apps/web-platform/*`.
  3. Bound legal `**Last Updated:**` `Previous:` stripping to the single leading paragraph (`exec` + case-insensitive `/<\/p>/i` + single `slice` in HTML; `^\*\*Last Updated:\*\*` line-only in Markdown) in $O(N)$ time.
  4. Hoist `foldedProbe` once per file before `.filter(...)`, unify TS string-concat folding (`/["'`]\s*\+\s*["'`]/g`) across pre-check, single-line, and multi-line paragraph passes, and replace overlapping `\s*:?\s+` alternations with disjoint `(?:\s*:\s*|\s+)` to avoid $O(k^2)$ backtracking.

## Session Errors

1. **`worktree-manager.sh` `npm install` timeout (300s) on `apps/web-platform`:** Re-ran `rm -rf node_modules && bun install --frozen-lockfile` inside `apps/web-platform` (completed in 19.35s, zero lockfile drift).
   - **Prevention:** Prefer `bun install --frozen-lockfile` when hydrating `apps/web-platform/node_modules` in a fresh worktree if `npm install` stalls.
2. **Gitleaks pre-commit block on Phase 5 commit (`leaks found: 5`, `"fileToken"` injected by `@pen.dev/cli` `save()`):** Stripped top-level `"fileToken"` from all 6 modified `.pen` files, validated JSON, and re-committed cleanly (`0` leaks).
   - **Prevention:** Always strip top-level `"fileToken"` from `.pen` files immediately after headless `@pen.dev/cli` saves before staging or committing.
3. **First Guard 1/Guard 2 runs caught 2 stale `.pen` layer names (`"Boundary - Spend over the limit you set"`) and plain-paren `Previous:` changelog history in legal docs:** Renamed both `.pen` layers cleanly and updated `stripLegalLastUpdatedHistoryLine` to strip `Previous:` strictly on `^\*\*Last Updated:\*\*` lines.
   - **Prevention:** Inspect `.pen` layer names (not only `content` strings) during copy sweeps, and test legal history stripping against actual canonical/mirror `**Last Updated:**` headers.
4. **Markdownlint failures (`MD038` backtick on `$2.00` in `anthropic.md` and `MD022`/`MD032` blank lines in `session-state.md`):** Fixed formatting and re-verified `0 issues`.
   - **Prevention:** Run `npx --yes markdownlint-cli2` over every modified `.md` file before committing.
5. **Local `screenshot-gate.mjs` `ERR_MODULE_NOT_FOUND: playwright`:** Verified `check-critical-css-coverage.mjs` locally (`40/40` above-fold classes, `3224B` gzip) and confirmed `deploy-docs.yml` runs `screenshot-gate.mjs` inside CI's official Playwright container (`CI/critical-css-gate`).
   - **Prevention:** Run `check-critical-css-coverage.mjs` locally for fast Eleventy CSS checks and verify `CI/critical-css-gate` on the PR rather than assuming root `node_modules` carries Playwright.
6. **Review panel & fix-round findings on Guard 1/Guard 2 (negation bypass on negative-polarity rules, cross-`</p>` strip regex, global `POLICY_PROHIBITION_RE`, TS-concat `fastProbe` divergence, polynomial `\s*:?\s+` backtracking, `ALWAYS_BANNED` vision-page parity, and `delegation-acceptance-modal.tsx` missed `"billed back to you within one turn"`):** Applied structural class fixes across both guards, aligned all 3 delegated-BYOK UI siblings with `PA-23`/`ADR-208`, and verified with 9 targeted fix-round seats + fresh-eyes verifier (`0 P1 / 0 P2`).
   - **Prevention:** Always seed claim-guard regression tests with literal pre-PR offending sentences (including comma-preceded and wrapped/concatenated forms) and never mark negative-polarity rules `negatable: true`.
