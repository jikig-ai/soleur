---
title: "Wave 3B PR 5 Learnings — Action-Class Retirement Prototype Guards, Dead-Branch Sweep & Path-Pinned KB Archival"
date: 2026-12-25
category: workflow-patterns
tags: [scope-grants, action-class-retirement, prototype-guard, sentry-cron-routing, kb-archive, lint-infra-no-human-steps, wave-3b]
issue: 14421
pr: 14704
---

# Wave 3B PR 5 Learnings (Closes `#14421`, Ref `#14420`, Ref `#13980`)

## Context

PR `#14704` delivered three coordinated changes on `feat-one-shot-14421-14420-wave3b-pr5-cron-routing`:

1. Remediating the 10 legacy advisory hits in `scripts/lint-infra-no-human-steps.py` across 4 path-pinned legacy KB files (`#14421`) without weakening the linter or moving path-pinned files.
2. Retiring the inactive `security.cve_alert` ops-only GitHub advisory routines (`#14420`) with a WORM-safe `RETIRED_ACTION_CLASSES` / `isRetiredActionClass` leaf, fail-closed `isGranted()` composition, `410 action_class_retired` on `POST /api/scope-grants/grant`, and merge-conditioned updates to four internal legal registers.
3. Completing the two-PR Sentry follow-up (`Ref #13980`) moving `sentry_cron_monitor.cron_repo_binding_recheck` (`2970385`) from `cron_monitor_alert_unrouted` into `sentry_alert.cron_monitor_failure.monitor_ids` (`25 -> 26`) with `alert-reference.json` / `README.md` parity.

## Key Technical Lessons

1. **Sweep every `Record<ActionClass, ...>` map for `Object.prototype.hasOwnProperty.call` when retiring an action class:**
   - Tightening `GITHUB_EVENT_STRATEGIES` in `github-event-strategies.ts` with `Object.prototype.hasOwnProperty.call` left a sibling dynamic lookup (`LEADER_PROMPTS[actionClass]` in `agent-on-spawn-requested.ts` and `getLeaderPromptModule`) unprotected against prototype-chain keys (`"toString"`, `"constructor"`), and left an unreachable `case "createPullRequest"` branch in `executeTool`.
   - **Prevention:** Whenever retiring an action class or narrowing a strategy registry, grep all callers of `LEADER_PROMPTS`, `GITHUB_EVENT_STRATEGIES`, and `ACTION_CLASSES`, export a shared `Object.prototype.hasOwnProperty.call`-backed type guard (`isKnownLeaderActionClass`), add explicit `never` exhaustiveness rails on event switches, and test `"toString"` / `"constructor"` inputs alongside retired class strings.
2. **Never run `archive-kb.sh` blindly when a PR intentionally edits path-pinned legacy plans:**
   - `archive-kb.sh` (`discover_branch_diff`) sweeps every `M` row under `knowledge-base/project/plans/*` and would `git mv` path-pinned legacy plans (`2026-05-12-feat-bg-readiness-concurrency-hardening-plan.md` pinned by `scripts/lib/test-affected-paths.sh`, and `2026-05-18-feat-soleur-ai-uptime-alerting-plan.md` pinned by `apps/web-platform/infra/uptime-alerts.tf`) into `archive/`.
   - **Prevention:** When a PR edits path-pinned legacy plans in place, explicitly `git mv` only the PR's own plan and spec directory into `archive/` with a shared UTC timestamp prefix, bump escaping relative links, apply the `kb-archive-exempt` label before `gh pr ready`, and verify the non-archive `AMT` set equals solely the pinned legacy files before both `gh pr ready` and `gh pr merge`.
3. **Verify default vs named export shape with `tsc --noEmit` whenever mocking a logger in Vitest:**
   - `apps/web-platform/server/logger.ts` uses `export default logger`. A Vitest mock shaped `{ logger: { warn } }` passed unit tests even though `import { logger } from "@/server/logger"` failed `tsc --noEmit` with `TS2614`.
   - **Prevention:** Check the target module's export style before writing route imports or mocks, and run `npx next typegen && npx tsc --noEmit` immediately after adding any new route test.

## Session Errors

1. **`import { logger }` vs default export `import logger from "@/server/logger"` (`TS2614`):** `grant/route.ts` imported a named `logger` while `server/logger.ts` exports default; Vitest passed under a matching named mock until `tsc --noEmit` caught `TS2614`.
   - **Prevention:** Read the module's export signature before authoring imports or mocks, and run `tsc --noEmit` alongside Vitest on every TypeScript edit. (Already covered by CI `lint-webplat` and `web-platform-typecheck`.)
2. **`MD012` multiple consecutive blank lines in `ADR-036`:** An extra trailing newline at the end of `ADR-036-github-app-webhook-as-second-multi-source-ingress.md` failed `markdownlint`.
   - **Prevention:** Run `markdownlint` across all modified `.md` files before committing documentation edits. (Already covered by pre-commit and CI `markdown-lint`.)
3. **Staged `git rm` deletion swept into Workstream A commit (`5259c8f486`):** `git rm apps/web-platform/server/inngest/leader-prompts/security.cve_alert.ts` stayed staged during Commit 1, causing Workstream B's `git add` to fail with `pathspec did not match any files`.
   - **Prevention:** Run `git status --short` (inspecting staged vs unstaged sections) before every `git commit` when splitting work across multiple commits.
4. **Asymmetric prototype-key lookup on `LEADER_PROMPTS` & dead `case "createPullRequest"` branch (review panel P2-1 / P2-2):** `LEADER_PROMPTS[actionClass]` lacked an own-property guard while `GITHUB_EVENT_STRATEGIES` had one, and `executeTool` retained an unreachable `case "createPullRequest"` branch after retiring `security.cve_alert`.
   - **Prevention:** Export and reuse an `Object.prototype.hasOwnProperty.call` type guard (`isKnownLeaderActionClass`) across every dynamic `Record<string, ...>` lookup in the retired surface, add `"toString"` / `"constructor"` regression tests, and grep every tool-name literal removed from retired prompts. Null-guardrail check (Phase 1.5 step 3.6): `Rule violated: none (null guardrail)`, `Existing enforcement: none` (ESLint `security/detect-object-injection` is not enabled repo-wide; security review panel and unit tests remain the enforcement layer).
5. **`deadletterCall()?.[0]` plain-object assertion mismatch in `agent-on-spawn-requested.test.ts`:** `String(deadletterCall()?.[0])` evaluated to `"[object Object]"` because `reportSpawnDeadLetter` passes `{ name, message }`.
   - **Prevention:** Inspect the helper's parameter shape before writing assertions and match structured error objects via `toMatchObject({ message: expect.stringContaining(...) })`.
6. **Wrong script path for `format-lint-gate.py` and concurrent `npm run lint` 600s timeout:** Invoked `scripts/format-lint-gate.py` instead of `plugins/soleur/scripts/format-lint-gate.py`, and ran `format-lint-gate.py check` concurrently with `tsc` and `eslint-config.test.ts`, saturating the host and hitting the 600s timeout.
   - **Prevention:** Always invoke `${CLAUDE_PLUGIN_ROOT}/scripts/format-lint-gate.py` and run heavy lint/typecheck commands sequentially rather than concurrently on a single checkout.
7. **`seat-liveness.sh mark` invalid subcommand:** Invoked `seat-liveness.sh mark` instead of `seat-liveness.sh sweep`, causing an immediate usage failure before re-initializing and sweeping all 14 seats cleanly.
   - **Prevention:** Use `seat-liveness.sh sweep --exited true --exit-code 0 --floor-passed true --stop-class completed` per the script's documented subcommand contract.
