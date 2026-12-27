---
title: "Legal disclosure sweep exclusions and audit code-symbol verification"
date: 2026-12-07
category: workflow-patterns
module: legal-disclosures
tags: [legal, gdpr, erasure, audit, coverage-consult, review]
related_issues: ["#13364", "#13365", "#13366", "#13387"]
related_prs: ["#13664"]
---

# Learning: Legal disclosure sweep exclusions and audit code-symbol verification

## Problem

During the 10-seat review and coverage consult of PR `#13664` (docs PR-A closing `#13364`, cross-host erasure qualification revert), two subtle documentation defects surfaced after automated legal CI gates were already green:

1. **Negative-pregnant omission in public sweep disclosure (DPD §10.3(b)):** The draft DPD text stated that a December 4, 2026 check of workspace and working-copy directories found zero deleted-account directories and noted that the check "did not read unused disk space or non-directory entries." Naming only two exclusions implied everything else was checked, while `apps/web-platform/server/workspace-tree-orphan-sweep.ts` also skips conversation-resume directories (`~/.claude/projects`, cleared at the Dec 4 redeploy without overwrite), renamed/temporary directories (non-UUID names like `<id>.orphaned-*` / `.dsar-export-*`), and directories modified within the preceding hour (`ORPHAN_MIN_AGE_MS = 60 * 60_000`).
2. **Unverified code symbols in internal counsel-review audit prose:** The appended `## Addendum — 2026-12-07` in `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` cited `WEB_HOST_ROSTER` (non-existent; actual env var is `SOLEUR_HOST_ROSTER` in `apps/web-platform/server/host-roster.ts`) and `*.orphaned-*` (actual reap scope is tenant-scoped `<id>.orphaned-<digits>` / `<slug>-*` / `<slug>.orphaned-<digits>` matched via `isOrphanOf` in `apps/web-platform/server/workspace.ts`).

## Solution

1. Escalated both leads to `soleur:legal:clo` (`R-L2-DPD-r1`, `R-L2-SEMANTIC-r1`, `R-L2-AUDIT-CODE-SYMBOLS`) rather than deciding legal phrasing unilaterally.
2. Updated DPD §10.3(b) and the `**Last Updated:** December 7, 2026` summary in lockstep across canonical (`docs/legal/data-protection-disclosure.md`) and Eleventy mirror (`plugins/soleur/docs/pages/legal/data-protection-disclosure.md`) to list every `workspace-tree-orphan-sweep.ts` exclusion explicitly, and re-pinned `LEGAL_DOC_SHAS["data-protection-disclosure"]`.
3. Corrected `SOLEUR_HOST_ROSTER` and tenant-scoped `isOrphanOf` descriptions inside the new addendum (preserving zero edits above line 535 of the signed audit).

## Key Insight

- **List every filter of a sweep when stating a negative count publicly.** Whenever a legal disclosure reports a zero-count verification check and names *any* exclusion ("did not read X"), audit every early-return / `continue` filter in the backing code (root list, filename regex, `lstat` type check, min-age cutoff, disk-layer scope) so no unmentioned filter creates a negative-pregnant overstatement. Apply this directly on upcoming `#13366` (docs PR-B) and `#13365` (docs PR-C).
- **Grep every backticked code symbol in legal audit addenda against the worktree** before the first review commit — audit prose written from memory drifts easily on env-var names and helper scopes.

## Session Errors

1. **Detached HEAD on bare/main checkout masked `2026-12-counsel-review-13311.md`** — Recovery: read via `git show origin/main:...` and branched worktrees from `origin/main`. **Prevention:** Always read target repo files from the feature worktree or `origin/main`, never from a detached main checkout.
2. **`strict-additivity` grep flagged git `diff.mnemonicPrefix` header (`--- c/...`)** — Recovery: widened header filter to `^--- ([aciw]/|/dev/null)` and verified `0` deleted lines via `--numstat`. **Prevention:** Use `git diff --numstat` or filter `^--- ([aciw]/|/dev/null)` when checking append-only additivity under `diff.mnemonicPrefix=true`.
3. **`pnpm: command not found` masked by `| tail -n 20` without `pipefail`** — Recovery: noticed the error line in output and ran `npx vitest` inside `apps/web-platform` with `set -euo pipefail` (32/32 legal suites green). **Prevention:** Always enable `set -euo pipefail` on verification scripts and use `npx`/`./node_modules/.bin/vitest` in `apps/web-platform` instead of assuming `pnpm`.
4. **CLI path/flag lookup misses (`prepush-secret-scan.sh`, `technical-ruling-gate.sh`, `seat-liveness.sh mark-done`, `run-health-emit.sh --dir`)** — Recovery: resolved paths via `find` / `--help` and re-ran cleanly (`--run-dir`). **Prevention:** Check script `--help` or `find` before chaining flags in a multi-step command.
5. **DPD §10.3(b) sweep exclusion omission & `WEB_HOST_ROSTER` / `*.orphaned-*` audit symbols caught in review/coverage consult** — Recovery: obtained binding CLO rulings (`R-L2-DPD-r1`, `R-L2-AUDIT-CODE-SYMBOLS`), patched canonical/mirror/SHA/addendum, and verified clean across 6 targeted fix-round seats. **Prevention:** Cross-check every exclusion branch of a cited sweep script and `git grep` every code symbol in legal audit addenda prior to review.

## Tags
category: workflow-patterns
module: legal-disclosures
