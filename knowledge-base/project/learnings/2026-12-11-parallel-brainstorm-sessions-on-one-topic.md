---
title: Two brainstorm sessions ran on the same topic in parallel
date: 2026-12-11
category: workflow-patterns
module: brainstorm
tags: [brainstorm, worktree, lease, duplicate-work, notion, playwright]
---

# Learning: two brainstorm sessions ran on the same topic in parallel

## Problem

The operator started two brainstorm sessions on the same ICP/MVP realignment about ten minutes apart. One produced issue #13980, draft PR #13979 and a brainstorm plus spec. The other produced draft PR #13978, a second brainstorm, CTO rulings and wireframes. The second session only found the first at Phase 3.6, when it searched for an existing issue before filing one. By then both sessions had spawned the full domain-leader set and made decisions that conflicted on the pricing page, the design-tool rule and the app UX timing.

## Solution

1. Asked the operator how to reconcile. The choice was to merge into the earlier issue.
2. Added a "Reconciliation" table to the earlier brainstorm. It lists each conflicting decision, the superseded text, and the decision now in force.
3. Folded the new requirements into the earlier spec and copied the second brainstorm over as a companion record.
4. Cherry-picked the wireframe commits onto the surviving branch and closed the duplicate PR with a pointer.

## Key Insight

The session-lease directory already records what each worktree is doing: `<git-common-dir>/soleur-session-state/leases/*.lease` carries `skill=brainstorm` and `started_at`. A brainstorm can check it at Phase 0, before any agent is spawned, and catch a sibling session on the same topic for the cost of one `ls`. Searching issues alone is not enough: the sibling may not have filed its issue yet.

Two smaller points:

- A Notion page in an external collaborator's separate Notion workspace is not reachable through the Notion connector, which only sees the operator's workspace. Use the plugin's Playwright server and have the operator sign in themselves; never type their credentials. Notion virtualizes long pages, so scroll and collect text per `data-block-id`.
- `mcp__playwright__*` needs a Chrome install. `mcp__plugin_soleur_playwright__*` worked on this host.

## Session Errors

1. **Notion connector `object_not_found` on a page in another workspace.** Recovery: Playwright, with the operator signing in. **Prevention:** when a Notion URL fails through the connector, go straight to the plugin's Playwright server instead of retrying search.
2. **`mcp__playwright__browser_navigate` failed (Chrome not installed).** Recovery: `mcp__plugin_soleur_playwright__*`. **Prevention:** prefer the plugin's Playwright server.
3. **`browser_run_code_unsafe` could not `require('fs')`.** Recovery: returned the text inline. **Prevention:** return data from the function instead of writing files from it.
4. **Duplicate brainstorm session found only at Phase 3.6.** Recovery: merged into #13980 with a reconciliation table. **Prevention:** brainstorm Phase 0 lists active brainstorm leases on other branches and surfaces them before spawning agents (the brainstorm SKILL.md has 43 bytes of budget left, so the bullet is filed as a route-to-definition issue, #13996).
5. **`taste-profile-update.sh` rejected a value over 40 characters.** Recovery: shorter token. **Prevention:** keep taste tokens to 2–5 words.
6. **The session CWD moved to the sibling worktree mid-session, so the wireframe commits landed on the other branch.** Recovery: cherry-pick. **Prevention:** give subagents absolute worktree paths (already the convention).

## Tags

category: workflow-patterns
module: brainstorm
