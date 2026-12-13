---
title: Cross-workspace ICP/MVP pivots hide 3-way contradictions across Notion, UX, and repo KB
date: 2026-12-11
category: workflow-patterns
tags:
  - brainstorm
  - positioning
  - notion
  - ux-alignment
  - playwright
module: knowledge-base
---

# Cross-Workspace ICP/MVP Pivots Hide 3-Way Contradictions Across Notion, UX, and Repo KB

## Context

During the Segment B ICP & MVP realignment brainstorm (`feat-segment-b-icp-mvp-realignment`, Ref #13980, PR #13979), strategy truth lived across three separate surfaces: the Soleur Notion workspace, an external UX designer's separate Notion workspace (`Soleur UX/UI Redesign`), and Soleur's committed repo Knowledge Base / codebase.

## Findings

1. **Capabilities DB "Implemented" status drifted from multi-tenant reality:** Six capabilities marked "Implemented" in Notion (Deployment+Rollback, CI/CD & Hosting, Production Monitoring, Incident Escalation, Feature/Bug loop, Persistent AI CTO) existed only for Soleur's internal/CLI repo, not multi-tenant customer repos.
2. **UX Redesign contradicted Notion safety gates and repo brand/tooling rules:** The external UX designer's workspace dropped staging/preview/rollback in favor of feature flags + fix-forward, targeted Summer 2027 (vs. Nov 2026-Mar 2027 paid pilots), assumed no brand guide existed (missing `knowledge-base/marketing/brand-guide.md`), and standardized on Figma MCP (vs. repo Pencil `.pen` gate).
3. **Repo KB carried stale licensing and commercial premises:** Docs still claimed Apache-2.0 (repo `LICENSE` has been BSL 1.1 since v3.1.0+) and `$49/$149/$499` BYOK tiers (undercutting Segment B's `~$1,000/mo` managed-credit model).

## Solution

Always audit all external workspaces (Notion + designer docs) against verified codebase symbols before Phase 2 approach selection, and treat external "Implemented" labels and "no brand guide" statements as claims to verify against git state.

## Session Errors

1. **Closed Playwright tab after hitting a Notion login wall on the external designer workspace:** Closed the browser tab instead of leaving it open at the login page per `knowledge-base/project/constitution.md` (`hr-when-playwright-mcp-hits-an-auth-wall`). Self-corrected by re-opening the tab when the operator offered to sign in.
   - **Prevention:** Whenever Playwright MCP hits an auth wall on a user-supplied URL, leave the tab open at the login page and ask the operator whether they want to sign in there or share the page into the MCP-connected workspace.
2. **Invoked `npx markdownlint-cli2` without checking local `node_modules/.bin/`:** `npx` prompted interactively to install `markdownlint-cli2@0.24.2`, blocking a non-interactive shell.
   - **Prevention:** Check `./node_modules/.bin/` or pass `npx --no-install` when running linters in non-interactive shells.
