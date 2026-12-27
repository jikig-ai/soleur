---
title: "Stage-3 dark prep planning: DSAR legal lockstep, PostgREST RETURNS SETOF, and advisory-locked legal-hold erasure"
date: 2026-12-24
category: workflow-patterns
module: web-platform
tags:
  - opencode
  - migration-212
  - postgrest
  - legal-lockstep
  - gdpr-art-17
  - plan-review
related_issues:
  - 14404
  - 14629
---

# Learning: Stage-3 Dark Prep Planning — DSAR Legal Lockstep, PostgREST `RETURNS SETOF`, and Advisory-Locked Legal-Hold Erasure

## Problem

During `/soleur:plan` for `#14404` (`feat-opencode-stage3-dark-prep`, PR `#14629`), four subtle cross-boundary traps surfaced across CLO review and the 5-seat Plan Review panel:

1. **Brainstorm `"zero edits to docs/legal/*"` vs required CI `enforce-legal-lockstep`:** Adding migration `212`'s two `users`-FK tables (`opencode_offboarding_states`, `opencode_offboarding_events`) to `apps/web-platform/server/dsar-export-allowlist.ts` automatically triggers `.github/workflows/pr-quality-guards.yml:172` (`enforce-legal-lockstep`), which fails CI unless `docs/legal/{privacy-policy,gdpr-policy,data-protection-disclosure}.md` and `knowledge-base/legal/compliance-posture.md` are updated in the same PR.
2. **PostgREST scalar composite `NOT FOUND` hazard:** Declaring nullable single-row `STABLE` read-back RPCs with `RETURNS public.<table_name>` causes PostgREST to return a truthy `{ id: null, ... }` object when zero rows match instead of `null`.
3. **Legal-hold vs `account-delete.ts` race & table-coverage blind spots:** `FOR UPDATE` locks cannot prevent a phantom `INSERT` on a non-existent `opencode_offboarding_states` row during concurrent `set_opencode_legal_hold` vs `anonymise_opencode_all_with_legal_hold_guard`; checking only `workspace_members` misses users whose memberships were already deleted at step `3.91` before step `3.9997` unless all 14 `users`-FK tables across `207`–`212` are checked.
4. **React 19 / Next.js 16 / repo-gate drift in plans:** Specifying uninstalled `import "server-only"` (not in `apps/web-platform/package.json`), mutable `useRef<Set>` dedup inside React 19 StrictMode reducers, or unescaped `|` unions inside Markdown tables causes avoidable work-phase churn.

## Solution

1. **Reconcile DSAR lockstep while preserving commercial/legal freeze (CLO `C1`, PR `#14403` precedent):** Keep `terms-and-conditions.md`, `TC_VERSION 2.6.2`, `sub-processors.md`, Art. 30 registers, `customer-dpa-register.md`, and `## Vendor DPA Status` 100% frozen, while updating only the minimal dark-at-merge DSAR metadata (`11 -> 13` excluded tables across `207`–`212`, phrased as `"zero rendered customer UI while flags remain off and tables remain empty"`) in the 3 DSAR docs, 3 Eleventy mirrors, 3 `LEGAL_DOC_SHAS` entries, `compliance-posture.md` top comment, and companion internal v1 audit memo — surfaced explicitly as a User-Challenge for operator confirmation.
2. **Always use `RETURNS SETOF` for nullable single-row PostgREST RPCs:** Declare `RETURNS SETOF public.<table_name> STABLE` (returning `[]` on 0 rows) and unwrap in TypeScript via `Array.isArray(data) ? (data[0] ?? null) : null` + `typeof row.id === "string"`.
3. **Serialize legal-hold mutations and Art. 17 anonymisation with sorted advisory locks:** Acquire `PERFORM pg_advisory_xact_lock(hashtext('opencode_offboarding:' || v_ws_id::text))` over candidate `workspace_id`s in deterministic `ORDER BY workspace_id ASC` across all 14 `users`-FK tables (`207`–`212`), place `has_active_opencode_legal_hold_for_user` at `account-delete.ts` step `1.1` (strict `typeof holdActive !== "boolean"` fail-closed), and reset `PERFORM set_config('app.worm_bypass', '', true);` immediately after WORM `UPDATE`s.
4. **Verify package/CI invariants before finalizing plans:** Omit `import "server-only"` (rely on `.dependency-cruiser.cjs`), register any `knowledge-base/`-reading Vitest file in `apps/web-platform/test/repo-wide-suites.ts`, and use pure StrictMode-safe reducer state (`reduceUsageUpdate`) instead of mutable refs.

## Key Insight

Whenever a migration adds any table with a `users` FK to `dsar-export-allowlist.ts`, check `.github/workflows/pr-quality-guards.yml` (`enforce-legal-lockstep`) during brainstorm/plan Premise Validation before promising `"zero edits to docs/legal/*"`. For Supabase PostgREST RPCs, treat `RETURNS <table_type>` as non-nullable only — nullable single-row reads must use `RETURNS SETOF`.

## Session Errors

1. **`gh pr view 14629 --json ...,merged,...` failed with `Unknown JSON field: "merged"`** — Recovery: Replaced `merged` with `mergedAt`. — **Prevention:** Use `mergedAt` (not `merged`) in `gh pr view --json` invocations.
2. **Markdown table cells containing TypeScript union pipes (`|`) broke `markdownlint-cli2` (`MD038`) plus 3 missing blank lines around lists (`MD032`)** — Recovery: Escaped `\|` inside table-cell code spans and added blank lines around lists; re-verified `0 issues`. — **Prevention:** Escape `\|` inside Markdown table cells and run `npx --no-install markdownlint-cli2` before presenting a plan for review.
3. **Intermediate shell command inspecting `OPENCODE_OBSERVABILITY_OP_REGISTRY` and `code-review` issues was canceled mid-run** — Recovery: Re-ran cleanly in the next turn. — **Prevention:** Keep independent read-only shell checks compact and bounded.
4. **Brainstorm premise `"zero edits to docs/legal/*"` conflicted with CI `enforce-legal-lockstep` triggered by `dsar-export-allowlist.ts`** — Recovery: Caught in Phase 2.5 CLO review, encoded minimal PR `#14403`-style DSAR lockstep keeping `TC_VERSION 2.6.2` frozen, and confirmed with operator as User-Challenge #1 at Plan Review. — **Prevention:** During Phase 0.6 Premise Validation of any migration adding `users`-FK tables, grep `.github/workflows/pr-quality-guards.yml` for `dsar-export-allowlist.ts` lockstep triggers before adopting a `"zero edits to docs/legal/*"` constraint.

## Tags

category: workflow-patterns
module: web-platform
