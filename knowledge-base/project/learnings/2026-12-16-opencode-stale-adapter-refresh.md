---
module: Soleur OpenCode adapter
date: 2026-12-16
problem_type: bug_fix
component: tooling
symptoms:
  - "Unknown agent: engineering/review/typescript-reviewer on OpenCode although canonical agent and generated stub exist"
  - "Installed ~/.config/opencode/agents held 67 stubs while checkout generated 70"
  - "Refreshing via check-only --check changed nothing"
root_cause: configuration_error
resolution_type: code_fix
severity: medium
tags: [opencode, adapter, stale-install, agent-registry, freshness-gate, smoke]
---

# Learning: a generated adapter tree is not the installed copy

## Problem

On OpenCode `subagent` resolves agent ids from the installed `<configdir>/agents/` tree, which
`install-opencode-adapter.ts` writes once and never refreshes when the checkout advances. On
hosts installed before newer canonical agents landed, the committed generated tree and
`sync-opencode-adapter.ts --check` are clean while `GET /api/agent` omits the new ids and a
spawn fails `Unknown agent: engineering/review/typescript-reviewer`. The bootstrap problem is
circular: the installed plugin module has no check either, so only the canonical go command
body (read fresh from the checkout) can reach a pre-fix host.

## Solution

- Added an OpenCode-only freshness gate in the Step 0 fence of canonical `commands/go.md`
  (no extra resolver copy): it runs `install-opencode-adapter.ts --check`, auto-runs the
  idempotent installer on drift, emits `SOLEUR_OPENCODE_ADAPTER refreshed=1`, and stops
  routing with a restart instruction; failures/refusals and an unverified root fail closed
  with distinct markers.
- Added a `createSetup` freshness collaborator in `opencode/plugin.ts` defaulting to
  `defaultAdapterFreshness` (once per plugin load, 15s spawn cap, never throws, still binds
  guards), announcing `adapter-refreshed` / `adapter-refresh-failed` and injecting a one-shot
  session context notice requiring restart.
- Extended `harness-discovery-smoke.ts` OpenCode arm with `GET /api/agent` registry checks
  derived from canonical `walkAgents`, pure parser/verdict helpers, session creation when the
  server answers built-ins only, and `UNRESOLVED` on unreadable payloads.
- Aligned config-dir defaults on `XDG_CONFIG_HOME`, pruned stale Soleur config entries, made
  generated-stub detection root-independent, and added unit tests for the gate, default
  freshness collaborator, real-tree drift, and mutation rows.

## Key Insight

A check command that only inspects (`--check`) is not a refresh command; docs and stop
messages must name the actual mutating invocation. A guard-shaped contract must state the
residual it cannot cover (direct skill/spawn entry on a host whose installed plugin predates
the fix) rather than overclaiming "before any agent spawn". On OpenCode the go gate is the
only bootstrap surface for pre-fix installs, and a running server never reloads agent stubs,
so a refresh must stop routing and require a restart.

## Session Errors

- **H3 real-harness row could not run:** `go-session-gates.test.sh` spawns `claude -p`, which
  returned the weekly usage limit; static rows ran with `SOLEUR_GO_GATES_SKIP_H3=1` (251/0).
  Recovery: relied on static gate rows + live OpenCode smoke; CI carries H3. Prevention: none
  (external quota); CI pre-merge runs H3.
- **Affected-test exit gate deferred:** host 1-minute load 46.57 on 16 cores exceeded the 2x
  cap; printed `LOCAL_SUITES_DEFERRED reason=host-load`. Recovery: targeted suites (187 + 498)
  and live OpenCode discovery smoke passed; affected gate remains owed at ship/CI. Prevention:
  existing host-load gate is the safeguard.
- **Review found gaps in the first implementation:** `--check` cited as refresh remedy,
  plugin setup message weaker than restart, default config dir divergent from installer, and
  ignored `POST /api/session` result. Recovery: fixed inline in commit `f4c800f789` with tests.
  Prevention: covered by the new freshness tests and this learning.

## Tags
category: bug-fix
module: OpenCode adapter
