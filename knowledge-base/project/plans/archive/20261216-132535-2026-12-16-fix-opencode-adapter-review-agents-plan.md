---
title: "fix: detect and refresh stale OpenCode adapter installs so review agents are spawnable"
type: fix
date: 2026-12-16
slug: fix-opencode-adapter-review-agents
branch: feat-one-shot-14189-opencode-adapter-review-agents
issue: 14189
closes: 14189
priority: p2-medium
domain: engineering
brand_survival_threshold: none
---

## Enhancement Summary

**Deepened on:** 2026-12-16
**Sections enhanced:** 6 (Research Insights, Implementation Phases, Guard Contract, Risks & Mitigations, Test Scenarios, Acceptance Criteria)
**Research agents used:** sequential inline fallback (no child agents at nesting depth 1; `Reviewed-Coverage: sequential-fallback`)

### Key Improvements
1. Confirmed live that #14189 is open and that #14165, #13263, #10571 are merged/verified, with commit `97926a0427` adding the typescript-reviewer stub; added the verification note to Research Insights.
2. Clarified that `install-opencode-adapter.ts --check` writes `MISSING`/`STALE`/`EXTRA` to stderr and exits 1, so the `/go` gate and plugin collaborator must capture combined output and never treat an unreadable/stderr-only result as clean.
3. Tightened the OpenCode agent probe: expected ids must come from the canonical walk (not generated stubs), and a pre-session built-in-only listing must trigger session creation rather than being graded as missing.
4. Added the hook-binding failure guarantee explicitly to the plugin freshness check and its tests: a missing `bun` or installer refusal announces `adapter-refresh-failed` and still binds permission/tool/session hooks.

### New Considerations Discovered
- The committed-tree drift assertion belongs in the existing `opencode-adapter-drift.test.ts` (runs under the normal bun suite) instead of adding `--check` to a workflow file, so no `.github/workflows/` edit is needed; the live OpenCode arm already runs in `guards-advisory` and picks up the new agent verdict automatically.
- `opencode debug agents` on the operator HOME confirmed the exact failure surface: 74 agents total (7 built-in + 67 Soleur), with both named review ids absent, matching `install-opencode-adapter.ts --check`'s three `MISSING` entries.

## Overview

Spawning `engineering/review/typescript-reviewer` (and `engineering/review/session-forensics-analyst`) on OpenCode can fail with `Unknown agent: engineering/review/typescript-reviewer`. The committed generated OpenCode adapter tree is **not** the defect: `plugins/soleur/opencode/agents/engineering/review/typescript-reviewer.md` and `.../session-forensics-analyst.md` already exist with `mode: subagent`, and `bun plugins/soleur/scripts/sync-opencode-adapter.ts --check` prints `opencode-adapter ok` with 70 stubs matching the 70 canonical agents. OpenCode discovers agents from the **installed copy** under `<configdir>/agents/`, which is written once by `install-opencode-adapter.ts` and is never refreshed when the checkout advances. The operator's `~/.config/opencode` copy dates from 2026-10-20: it has 67 stubs (missing `engineering/research/session-retrospective-analyst.md`, `engineering/review/session-forensics-analyst.md`, `engineering/review/typescript-reviewer.md`) plus stale `semgrep-sast.md`, `plugins/soleur-plugin.ts` and `soleur/INSTRUCTIONS.md`; `opencode debug agents` reports 74 agents (7 built-in + 67 Soleur) and omits both ids. `Unknown agent` is the `subagent` tool rejecting an id that is absent from that installed registry.

The fix therefore targets the stale-install class: detect an installed adapter that diverges from the checkout and refresh it before routing can spawn an agent, make the refresh reach hosts whose installed copy predates this fix by placing the bootstrap gate in the always-fresh canonical `/go` command body (its installed stub reads `<root>/commands/go.md` from the checkout), keep future sessions fresh from the installed plugin's `setup` hook, and add an OpenCode agent-registration smoke that proves every canonical agent id registers as `mode: subagent` after a hermetic install.

Spec lacks valid `lane:` — defaulted to cross-domain (TR2 fail-closed).

## Research Reconciliation — Spec vs. Codebase

| Spec claim | Reality | Plan response |
|---|---|---|
| #14189: "Register the typescript-reviewer agent in the generated OpenCode adapter tree" | `plugins/soleur/opencode/agents/engineering/review/typescript-reviewer.md` already exists (`mode: subagent`, path-derived id), added in commit `97926a0427`; same for `session-forensics-analyst.md`. `sync-opencode-adapter.ts --check` prints `opencode-adapter ok`. | Do not regenerate these stubs; treat the generated tree as correct and add a real-tree drift assertion + agent-registration smoke instead. |
| Failure is specific to `typescript-reviewer` | Installed `/home/jean/.config/opencode/agents` has 67 stubs vs 70 committed; all three agents added after the 2026-10-20 install are missing (`session-retrospective-analyst`, `session-forensics-analyst`, `typescript-reviewer`), plus 3 stale files (`semgrep-sast.md`, `plugins/soleur-plugin.ts`, `soleur/INSTRUCTIONS.md`). `opencode debug agents` lists 74 agents and omits both named ids. | Fix the whole stale-install class, not one agent id. |
| "Verify with a spawn smoke test after regeneration" | `harness-discovery-smoke.ts --harness opencode` installs hermetically and probes only `GET /api/skill`; no CI arm checks `GET /api/agent`. `opencode-adapter-drift.test.ts` only exercises fixture roots, never the committed tree. | Extend the OpenCode arm to verify agent registration against canonical ids/modes, and assert the committed tree is drift-free in unit tests. |
| "operator runs install once" is enough | `install-opencode-adapter.ts` is manual; nothing refreshes `<configdir>` when the checkout moves, and `opencode.json` + `sync --check` both look healthy while the installed copy is stale. | Add an `/go` freshness gate (always-fresh bootstrap) and a plugin setup freshness check (steady-state self-heal), interrupting routing with a restart instruction when a refresh writes files. |

## Research Insights

### Premise Validation (Phase 0.6)

- Issue #14189 is open, labeled `bug`, `p2-medium`, `domain/engineering`; no linked PR.
- Verified on the worktree: both OpenCode stubs exist and contain `mode: subagent`; the canonical agent files exist; `bun plugins/soleur/scripts/sync-opencode-adapter.ts --check` prints `opencode-adapter ok`; the canonical agent count constant is `EXPECTED_SOLEUR_AGENT_COUNT = 70` (and 70 files under `plugins/soleur/opencode/agents`).
- Verified the installed copy: `bun plugins/soleur/scripts/install-opencode-adapter.ts --check --target /home/jean/.config/opencode --plugin-root /data/git-repositories/jikig-ai/soleur/plugins/soleur` exits 1 reporting `MISSING` for the three agents and `STALE` for `semgrep-sast.md`, `plugins/soleur-plugin.ts`, `soleur/INSTRUCTIONS.md`. Running `opencode debug agents` on the operator HOME returns 74 agents; `engineering/review/typescript-reviewer` and `engineering/review/session-forensics-analyst` are absent.
- Cited paths were confirmed against the branch base with `git show`/`ls`; cited PRs #14165, #13263 and #10571 are merged, and open issue #14189 is the work target. No external premise is stale.

### Property List (Phase 0.6b)

| # | Property (observable outcome) | Mechanism |
|---|---|---|
| P1 | On an OpenCode host whose installed adapter predates the checkout, the next go command detects the divergence before routing, refreshes the installed files on the default config dir, and refuses to route until a restart so an agent id cannot be spawned stale. Residual: direct skill/direct-spawn entry on a host whose installed plugin predates this fix and never runs the go command is not intercepted; run the go command once after checkout updates. | Canonical `commands/go.md` freshness gate (read fresh from checkout through the installed command stub) calling `install-opencode-adapter.ts --check` then the installer. |
| P2 | After the installed plugin itself is current, every plugin load detects adapter drift without relying on the go command, refreshes or reports loudly, and injects a session notice requiring restart rather than leaving a stale registry. | `opencode/plugin.ts` `createSetup` freshness collaborator calling the same installer check; announce on stderr/event log and session context. |
| P3 | The generated OpenCode tree in the repo stays byte-identical to the canonical walk and every canonical agent has a `mode: subagent` stub. | Real-tree assertion in `opencode-adapter-drift.test.ts` using `expectedOpenCodeAdapter`/`openCodeAdapterProblems`. |
| P4 | A hermetic OpenCode install registers every canonical agent id with `mode: subagent`, including `engineering/review/typescript-reviewer` and `engineering/review/session-forensics-analyst`, so any future agent added without registration reds the smoke. | Extend `harness-discovery-smoke.ts` OpenCode arm to probe `GET /api/agent` and compare against canonical `walkAgents` ids; pure parser/verdict fixture tests. |
| P5 | A documented user can see how to check/refresh the installed adapter and why `/go` self-heals it. | Update generator `instructions()` text, regenerate `opencode/INSTRUCTIONS.md`, update `CONTRIBUTING.md` OpenCode section. |

### Cut List (Phase 0.6b)

- **Regenerating/adding the two stubs to `opencode/agents`** → property P3 already satisfied on `origin/main`; covered by existing generator walk. Cut.
- **A live model-turn spawn in CI** (actually invoking a review agent and paying a turn) → P4's property is registry membership, the exact condition the `subagent` tool checks before returning `Unknown agent`; a hermetic install + `GET /api/agent` probe proves it deterministically without network/model cost. Cut.
- **Auto-reloading the running OpenCode server after a refresh** → no measured plugin hook can trigger a config reload; P1 stops routing with a restart instruction instead, which is deterministic. Cut.
- **Reinstalling the operator's live `~/.config/opencode` from the worktree** → would point installed stubs at an ephemeral worktree path; the `/go` bootstrap from the merged checkout performs the one-time refresh safely. Cut.
- **New uninstall/versioning flags on the installer** → out of scope; existing `--check`/install modes cover P1/P2. Cut.

### Codebase findings and conventions

- `plugins/soleur/scripts/sync-opencode-adapter.ts` owns the generated tree; `expectedOpenCodeAdapter(root)` maps `agents/<path>.md` → `opencode/agents/<path>.md` and emits `mode: subagent` with no `model:` line (measurement §3.0/§3.1). `openCodeAdapterProblems(root)` compares committed tree to a fresh walk.
- `plugins/soleur/scripts/install-opencode-adapter.ts` compares `<configdir>` to `expectedInstalled` via `installProblems` (`MISSING`/`STALE`/`EXTRA`), copies stubs/hook module, refuses an unparseable `opencode.json` (no `--force` auto-replace), and resolves `__SOLEUR_PLUGIN_ROOT__` to the checkout path.
- `plugins/soleur/opencode/plugin.ts` is a hand-written source file (`ADAPTER_SOURCE_FILES`), installed to `<configdir>/plugins/soleur-plugin.ts`; `createSetup(runner, pluginRoot, write, report)` already injects collaborators for tests. It resolves `INSTALLED_ROOT` (checkout path) and cannot import checkout scripts at runtime (must spawn, with an announced failure path, never throw from `setup`).
- `plugins/soleur/commands/go.md` is read fresh from the checkout on OpenCode because the installed `commands/go.md` stub tells the model to read `<root>/commands/go.md`; this is the only entry surface fresh enough to bootstrap a host whose installed copy predates this fix. It is guarded by `go-session-gates.test.sh` (three byte-identical plugin-root resolver copies) and `harness-parity-tree.test.ts` (EXEMPT site count inside `harness-forms` regions) — the new gate must stay outside those regions / not add a fourth resolver copy, and any expected-count change must be updated in the same diff.
- `plugins/soleur/scripts/harness-discovery-smoke.ts` OpenCode arm installs via `install-opencode-adapter.ts` into a hermetic `HOME`, boots `opencode serve --port 0 --hostname 127.0.0.1`, reads the server URL/password from the log, calls `opencode api GET /api/skill` and polls until settled. Measurement §3.0: agent `id` is path-derived with `/`, `mode: subagent` is the spawn gate, `name:` is ignored; §11.1: `GET /api/agent` can return only the 7 built-ins until the location has a session — create a session when the agent listing is empty (do not grade an empty pre-session read as a loss).
- `opencode debug agents` on a live host lists registered agents as JSON (`id`, `mode`, `system`, `description`) and is usable as a manual verification, but the hermetic CI arm should use the already-booted server's `GET /api/agent`.

### Institutional learnings that bind the fix

- `knowledge-base/project/learnings/2026-10-20-docs-edits-regressed-a-guarded-prose-gate.md`: `plugins/soleur/opencode/INSTRUCTIONS.md` is generated by `instructions()` in `sync-opencode-adapter.ts`; never hand-edit it, regenerate with `sync-opencode-adapter.ts`, and re-run prose/parity gates after generator edits.
- `plugins/soleur/test/harness-parity-tree.test.ts` pins generated stub path sets to the canonical agent set and pins the EXEMPT site count in `go.md` harness-forms regions; edits to `go.md` must preserve those invariants or update the literal counts with a comment.
- `plugins/soleur/test/opencode-adapter-drift.test.ts` fixtures must use synthesized roots, never the developer's real tree (`cq-test-fixtures-synthesized-only`); the new real-tree assertion is a separate explicit test reading `pluginRoot`.

### Related issues and PRs

- #14189 (this issue)
- #14165 — PR where `Unknown agent` was observed during review rounds on OpenCode.
- #13263 — added `typescript-reviewer` and its OpenCode stub (`97926a0427`).
- #10571 — OpenCode adapter implementation and measurements.

### Deepen verification notes

- `gh issue view 14189 --json state,title` → `{"number":14189,"state":"OPEN","title":"opencode harness: engineering/review/typescript-reviewer agent not registered for subagent spawn"}`.
- `gh pr view 14165 --json state,title` → `MERGED`; `gh issue view 13263` / `10571` → `MERGED`; `git log -1 --format='%h %s' 97926a0427` → `97926a0427 feat(plugin): TypeScript / Node.js skill and reviewer, selected by review for TypeScript diffs (#13263)`.
- `install-opencode-adapter.ts --check` prints `MISSING`/`STALE`/`EXTRA` to stderr and exits 1, so callers must read stderr as well as stdout and treat any non-zero/unparseable outcome as drift, never clean.
- The plan cites only the active rule `cq-test-fixtures-synthesized-only` (present in `AGENTS.md`/`AGENTS.rules.md`) and no literal PAT-shaped token.

### Sequential-fallback disclosure

Research and plan-review fan-outs were executed inline sequentially in this planning session (nesting depth 1; no child agents could be spawned). `Reviewed-Coverage: sequential-fallback`.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — developer tooling / harness plugin infrastructure change with no user-facing product surface, data store, or regulated-data surface.

## User-Brand Impact

- **If this lands broken, the user experiences:** an OpenCode user who updates the plugin checkout still gets `Unknown agent: engineering/review/typescript-reviewer` (or another newly added agent) when a review seat spawns, or a blocking `/go` gate that cannot complete its freshness check and stops routing with no clear remedy.
- **If this leaks, the user's [data / workflow / money] is exposed via:** the freshness check never prints file contents or environment secrets; it only reports path-level `MISSING`/`STALE` counts and the config-dir path. A failure to spawn the installer is reported, not silently ignored, so a stale guard module is not mistaken for current.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** this is a local developer-tooling adapter refresh with no customer data or serving surface; a stale installed copy's resolution is visible locally via `--check`/`opencode debug agents`.

## Observability

```yaml
liveness_signal:
  what: "committed OpenCode adapter tree matches the canonical agent/command walk (70 agent stubs, every canonical agent at mode: subagent)"
  cadence: "per CI run (opencode-adapter-drift unit test) and per local check"
  alert_target: "CI test-bun failure; local operator stdout/stderr on sync-opencode-adapter --check"
  configured_in: "plugins/soleur/scripts/sync-opencode-adapter.ts and plugins/soleur/test/opencode-adapter-drift.test.ts"
error_reporting:
  destination: "CI job log (test-bun / guards-advisory harness-discovery-opencode) and OpenCode plugin stderr [soleur] prefix"
  fail_loud: "sync-opencode-adapter --check exits 1 naming MISSING/DRIFT/EXTRA paths; install-opencode-adapter --check prints MISSING/STALE/EXTRA; plugin freshness failure prints [soleur] adapter-refresh-failed and event-log line"
failure_modes:
  - mode: "canonical agent added or edited with no regenerated OpenCode stub"
    detection: "openCodeAdapterProblems(pluginRoot) assertion in opencode-adapter-drift.test.ts and sync-opencode-adapter --check in CI"
    alert_route: "CI test-bun failure naming the stub path"
  - mode: "installed OpenCode config dir has stale/missing stubs (the #14189 failure)"
    detection: "install-opencode-adapter --check reports MISSING/STALE; /go gate and plugin setup spawn the installer; opencode debug agents omits canonical ids"
    alert_route: "operator-visible SOLEUR_OPENCODE_ADAPTER marker / [soleur] stderr line; routing stops with restart instruction when refreshed"
  - mode: "installed adapter registers an agent as mode primary or omits an id"
    detection: "harness-discovery-smoke OpenCode arm GET /api/agent verdict compares canonical ids and mode: subagent"
    alert_route: "guards-advisory harness-discovery-opencode red log naming the missing/primary id"
logs:
  where: "CI job logs and [soleur] stderr / SOLEUR_OPENCODE_EVENT_LOG TSV when armed"
  retention: "CI log retention; operator event log at the path they arm"
discoverability_test:
  command: "bun plugins/soleur/scripts/sync-opencode-adapter.ts --check"
  expected_output: "opencode-adapter ok"
```

## Implementation Phases

### Phase 1 — Freshness gate in canonical `/go` (bootstrap) and plugin setup (steady state)

1. **`plugins/soleur/commands/go.md`** — add an OpenCode-only adapter freshness gate immediately after the Step 0 session-start preamble, outside the `harness-forms` regions and without adding a fourth plugin-root resolver copy. On OpenCode, resolve the config dir as `<configdir>` = `${XDG_CONFIG_HOME:-$HOME/.config}/opencode`, run `bun <root>/scripts/install-opencode-adapter.ts --check --target <configdir> --plugin-root <root>`; on exit 0 emit nothing and continue. On non-zero, run the installer (no `--check`, same target/root; do not pass `--force` unless `opencode.json` refused — surface the refusal text instead), emit `SOLEUR_OPENCODE_ADAPTER refreshed=1` plus the MISSING/STALE paths, and **stop routing** with one plain sentence telling the operator to restart OpenCode and re-run `/go` (a running server may not see newly copied agent files until restart; do not attempt to spawn an agent in the same session after a refresh). If `bun` or the installer is unavailable, print the exact command and stop with `SOLEUR_OPENCODE_ADAPTER refreshed=0 reason=<unavailable|refused>` rather than continuing. Do not run this check on non-OpenCode harnesses. Keep any canonical names inside `harness-forms` untouched; if a test pins the EXEMPT count and the gate adds an exempt site, update the literal count with a comment.
2. **`plugins/soleur/opencode/plugin.ts`** — extend `createSetup`'s injected collaborators with a freshness check (default implementation uses `spawnSync("bun", [join(pluginRoot, "scripts/install-opencode-adapter.ts"), "--check", "--target", configDir, "--plugin-root", pluginRoot])`, then the install command on non-zero; `configDir` derived from `resolve(import.meta.dir, "..")` when installed under `<configdir>/plugins`, with a supplied override for tests). The check runs once in `setup` before hooks bind, wrapped in `try/catch`: it never throws and never blocks guard binding. On drift refreshed, emit `[soleur] installed OpenCode adapter was stale and has been refreshed; start a new session for new agent stubs to register` via `report` and an event-log TSV token `adapter-refreshed`; on check/spawn failure emit `[soleur] adapter-refresh-failed: <clip(reason)> — run \`bun "${INSTALLED_ROOT}/scripts/install-opencode-adapter.ts" --check\`` and `adapter-refresh-failed` log token. Clean state writes nothing. Use only `node:` builtins and tolerate a missing `bun` binary.
3. **`plugins/soleur/scripts/sync-opencode-adapter.ts`** — extend `instructions()` under Agents/Commands (or a short "Freshness" paragraph) to document that the installed stubs/commands/plugin are a snapshot refreshed by `/go` or `install-opencode-adapter.ts --check`, that the canonical `/go` body is read from the checkout, and that a stale install causes `Unknown agent: <path-derived-id>` / old guard code. Regenerate `plugins/soleur/opencode/INSTRUCTIONS.md` with `bun plugins/soleur/scripts/sync-opencode-adapter.ts` and confirm `--check` prints `opencode-adapter ok`.
4. **`CONTRIBUTING.md`** — in the OpenCode section, note that after updating the checkout the installed adapter is refreshed by the next `/go` or by re-running `bun plugins/soleur/scripts/install-opencode-adapter.ts` (default target `~/.config/opencode`); `--check` reports `MISSING`/`STALE`/`EXTRA`, and `opencode debug agents` lists the registered agent ids.

### Phase 2 — Agent-registration smoke and committed-tree drift guard

1. **`plugins/soleur/scripts/harness-discovery-smoke.ts`** — extend the OpenCode arm (`driveOpenCode` / `openCodeSkillProbe` path) to also probe agent registration on the same hermetically installed server:
   - Expected set derived from the canonical tree's `walkAgents(PLUGIN_ROOT)` (path-derived id via `pathToAgentId`), not from a hardcoded list of 70 ids; each expected id must appear in the server's agent listing with `mode: "subagent"`. Missing ids and non-`subagent` modes are distinct failures naming the id.
   - Read `GET /api/agent` through the same log-file/`opencode api` transport as `/api/skill`; if the listing is the 7 built-in set before a session exists (measurement §11.1), open one session (`POST /api/session` with `{}`) and poll until the agent set settles or the deadline expires. Treat a structurally unparseable payload as UNRESOLVED (exit 3), never as a clean empty list.
   - Add pure exported helpers (`expectedOpenCodeAgentModes`, `parseOpenCodeAgentList`, `agentVerdict`) and wire them into the arm's verdict/exit resolution so `resolveExit` reports missing/primary agents with exit 1, parse failure with exit 3.
2. **`plugins/soleur/test/harness-discovery-smoke.test.ts`** — add synthesized-fixture unit tests: clean listing passes (must-PASS, not equal to expected by construction — construct observed independently); a fixture omitting `engineering/review/typescript-reviewer` fails naming it; a fixture with `mode: "primary"` for `engineering/review/session-forensics-analyst` fails; a fixture missing a second agent after a compliant first still reports both; an unparseable payload yields UNRESOLVED, not a clean pass.
3. **`plugins/soleur/test/opencode-adapter-drift.test.ts`** — add a real-tree case: `openCodeAdapterProblems(pluginRoot)` equals `[]`; and assert `expectedOpenCodeAdapter(pluginRoot)` has `opencode/agents/engineering/review/typescript-reviewer.md` and `opencode/agents/engineering/review/session-forensics-analyst.md` with `mode: subagent`, no `model:` line, and the path-derived id coverage for every canonical agent. This makes `sync-opencode-adapter.ts --check`'s drift detection CI-blocking without new workflow YAML.
4. **`plugins/soleur/test/opencode-adapter-install.test.ts`** — add a regression test that a target installed from a fixture then edited to remove one agent stub (`engineering/review/typescript-reviewer.md`) reports it as `MISSING`, and a re-install restores it while leaving an operator-authored non-stub file untouched (existing extras semantics). Add a test that a target with a `mode: primary` stub is `STALE` and restores to `subagent`.

### Phase 3 — Plugin setup tests and verification

1. **`plugins/soleur/test/opencode-plugin.test.ts`** — extend `createSetup` tests with an injected freshness collaborator: clean check writes nothing and reports nothing; stale check that refreshes emits the `adapter-refreshed` stderr sentence + log token; a throwing/missing-bun collaborator emits `adapter-refresh-failed` without aborting permission/tool/session hook registration (guards still bound).
2. Run the affected suites: `cd plugins/soleur && bun test test/opencode-adapter-drift.test.ts test/opencode-adapter-install.test.ts test/opencode-plugin.test.ts test/harness-discovery-smoke.test.ts test/opencode-npm-package.test.ts test/harness-parity-tree.test.ts test/harness-claim-parity.test.ts test/harness-tool-map.test.ts` and `bash plugins/soleur/test/go-session-gates.test.sh` (plus any other go-gate suite the diff's paths touch).
3. Run generator checks: `bun plugins/soleur/scripts/sync-opencode-adapter.ts --check` (expects `opencode-adapter ok`) and, if `go.md` touched harness-forms expected counts, update the literal in `harness-parity-tree.test.ts` in the same commit.
4. If the OpenCode binary is available locally, exercise the live arm: `bun plugins/soleur/scripts/harness-discovery-smoke.ts --harness opencode` (or the pinned CI `guards-advisory` OpenCode step on PR). Also simulate the stale target in a scratch dir: install to a temp target, delete `agents/engineering/review/typescript-reviewer.md`, run `--check` and confirm `MISSING`, run install and confirm the file returns and `--check` prints `opencode-install ok`.

## Guard Contract

### Guard 1 — OpenCode adapter freshness gate

**Property.** An OpenCode host whose installed adapter under `<configdir>` diverges from the checkout's generated tree (`MISSING`, `STALE`, or `EXTRA`) is detected before routing or agent spawning, refreshed from the checkout, and routed only after a restart if files changed; a clean install is a silent no-op.

**Assembly.** The expected installed file set is produced by `expectedInstalled`/`expectedOpenCodeAdapter` over every canonical agent (`walkAgents`), every command (`walkCommands`), the hook module, `soleur/INSTRUCTIONS.md` and `opencode.json`, resolved against the checkout plugin-root token; every OpenCode session entry flows through the single installer (`install-opencode-adapter.ts`) — the canonical `go.md` gate for bootstrap and `createSetup` in `plugins/soleur/opencode/plugin.ts` for steady state both call that same `--check` then install path rather than re-deriving expectations.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Remove `agents/engineering/review/typescript-reviewer.md` from an installed target fixture | `--check` reports `MISSING: agents/engineering/review/typescript-reviewer.md`; install restores it; setup/gate reports refreshed |
| 2 | Make the gate's `--check` dispatch treat any exit status as clean (guard reports nothing checked) | Gate fixture test at the injected `adapterFreshness` collaborator / installer check reds; refresh does not run |
| 3 | Remove a second agent stub (`session-forensics-analyst.md`) after a first compliant agent fixture | Both missing paths are reported; a check that stops at the first member fails the fixture |
| 4 | Change `semgrep-sast.md` or `plugins/soleur-plugin.ts` in the installed target to an older/different body | `--check` reports `STALE: <path>` and install rewrites the file |

Must-PASS row: a freshly installed target yields `installProblems(target, checkout) === []` and the gate emits no marker. **Anchor:** expected bytes come from a fresh walk of the canonical checkout, not from the installed copy or a checked-in manifest.

### Guard 2 — OpenCode agent registration smoke

**Property.** After a hermetic install of the generated adapter, OpenCode's agent registry lists every canonical plugin agent under its path-derived id with `mode: subagent`.

**Assembly.** Expected ids derive from the canonical tree walk (`walkAgents` → `pathToAgentId`); observed ids/modes come from the OpenCode server's `GET /api/agent` listing (parsed from the API payload file) after install and any required session creation, covering all canonical agents rather than a named subset.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete `plugins/soleur/opencode/agents/engineering/review/typescript-reviewer.md` from a fixture install (the registry omits that id) | Verdict fails naming `engineering/review/typescript-reviewer` |
| 2 | Change the agent stub frontmatter to `mode: primary` | Verdict fails naming the id with observed mode `primary` |
| 3 | Omit a second agent id (`engineering/review/session-forensics-analyst`) after a compliant first id | Both missing ids are named; a parser/verdict that returns at the first match fails |
| 4 | Feed an empty/structurally unparseable agent payload without a structural marker | Exit 3 UNRESOLVED, never exit 0 clean |

Must-PASS row: a synthesized listing carrying every expected id at `mode: subagent` plus an unrelated built-in agent passes (the built-in is not counted as an expected Soleur agent). **Anchor:** expected agent id set is read from the canonical agent files independently of the generated stubs' contents, so a generator omission reds the check.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "on the OpenCode harness, spawning engineering/review/typescript-reviewer (and engineering/review/session-forensics-analyst) fails with \"Unknown agent: engineering/review/typescript-reviewer\" even though the canonical agent file exists." | Phase 1 freshness gates (P1/P2) + Phase 2 registration smoke (P4) | mapped |
| 2 | "Register/ensure the generated OpenCode adapter tree carries both agents (mode: subagent, path-derived id engineering/review/<name>), same as sibling review agents, with a spawn-verification smoke test." | Phase 2 real-tree drift assertion and OpenCode agent-registration smoke; generated stubs already present and verified | mapped |
| 3 | "Context observed at start (verify, don't assume): plugins/soleur/opencode/agents/engineering/review/{typescript-reviewer,session-forensics-analyst}.md already exist in the repo and `bun plugins/soleur/scripts/sync-opencode-adapter.ts --check` printed `opencode-adapter ok`; an installed /home/jean/.config/opencode/agents tree had 67 vs 70 stubs, missing session-retrospective-analyst, session-forensics-analyst, typescript-reviewer, plus stale semgrep-sast.md and plugin.ts. Investigate the true root cause and scope the fix accordingly." | Research Reconciliation + Premise Validation + Phase 1 freshness repair of all drift kinds | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| Phase 1 `go.md` freshness gate | "Investigate the true root cause and scope the fix accordingly." | asked |
| Phase 1 `plugin.ts` setup freshness check | "Investigate the true root cause and scope the fix accordingly." | asked |
| Phase 1 generator `instructions()` / `INSTRUCTIONS.md` / `CONTRIBUTING.md` | "Investigate the true root cause and scope the fix accordingly." | asked |
| Phase 2 `harness-discovery-smoke.ts` agent-registration smoke + parser tests | "with a spawn-verification smoke test." | asked |
| Phase 2 `opencode-adapter-drift.test.ts` real-tree drift assertion | "Register/ensure the generated OpenCode adapter tree carries both agents (mode: subagent, path-derived id engineering/review/<name>), same as sibling review agents" | asked |
| Phase 2 `opencode-adapter-install.test.ts` stale/missing restore regression test | "an installed /home/jean/.config/opencode/agents tree had 67 vs 70 stubs … plus stale semgrep-sast.md and plugin.ts" | asked |
| Phase 3 `opencode-plugin.test.ts` freshness collaborator tests | "Investigate the true root cause and scope the fix accordingly." | asked |

### Split Assessment

- Subsystems touched: 2 — `plugins/soleur`, repo-root docs (`CONTRIBUTING.md`)
- Planned files: 10 | Estimated changed lines: ~320
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Files to Edit

- `plugins/soleur/commands/go.md` — OpenCode adapter freshness gate after Step 0.
- `plugins/soleur/opencode/plugin.ts` — setup freshness collaborator, stderr/event-log announcements, tests injection seam.
- `plugins/soleur/scripts/sync-opencode-adapter.ts` — `instructions()` freshness paragraph.
- `plugins/soleur/opencode/INSTRUCTIONS.md` — regenerated output (never hand-edit).
- `plugins/soleur/scripts/harness-discovery-smoke.ts` — OpenCode agent-registration probe, parsers, verdict wiring.
- `plugins/soleur/test/harness-discovery-smoke.test.ts` — synthesized parser/verdict fixtures.
- `plugins/soleur/test/opencode-adapter-drift.test.ts` — real-tree drift + named-agent stub assertions.
- `plugins/soleur/test/opencode-adapter-install.test.ts` — stale/missing restore regression fixtures.
- `plugins/soleur/test/opencode-plugin.test.ts` — freshness collaborator cases.
- `CONTRIBUTING.md` — OpenCode refresh/check note.

## Files to Create

- None.

## Risks & Mitigations

- **Bootstrap circularity:** a fix that only edits installed copies cannot reach a stale host. Mitigation: the bootstrap gate lives in canonical `commands/go.md`, which the installed command stub reads from the checkout when the go command runs; restart is required only if a refresh wrote files. Residual: direct skill or agent spawns on a host whose installed plugin predates this fix and never runs the go command are not intercepted — run the go command once after checkout updates. A custom `--target` install must be refreshed by re-running the installer for that target.
- **OpenCode server may not see new agent stubs mid-session:** the go gate stops routing after a refresh rather than assuming live reload; the installed plugin setup path injects a session notice with the same restart requirement. Verified with the live OpenCode arm/hermetic server behavior during implementation.
- **Startup cost / bun absence in plugin setup:** the check is one bounded spawn with failure caught and announced; if `bun` is missing the plugin reports `adapter-refresh-failed` and continues binding guards (never fails open silently, never crashes setup).
- **go.md parity gates:** edits must preserve the three byte-identical resolver copies and EXEMPT site count; run `go-session-gates.test.sh`, `harness-parity-tree.test.ts`, `sync-opencode-adapter.ts --check`, and regenerate INSTRUCTIONS via the generator.
- **Precedent-diff:** no novel pattern — reuses existing installer `--check`/install modes and existing `createSetup` injected-collaborator pattern in `plugin.ts`.

## Test Scenarios

- Given a synthesized installed target missing `agents/engineering/review/typescript-reviewer.md`, when `installProblems` and install run, then it reports `MISSING: agents/engineering/review/typescript-reviewer.md` and reinstall restores a `mode: subagent` stub. (unit, `opencode-adapter-install.test.ts`)
- Given an installed target whose `semgrep-sast.md` or `plugins/soleur-plugin.ts` body differs from the checkout expectation, when `--check` runs, then it reports `STALE` and install rewrites it. (unit, `opencode-adapter-install.test.ts`)
- Given `createSetup` with a freshness collaborator reporting drift and a successful install, when `setup` runs, then the `adapter-refreshed` stderr sentence and log token are emitted, and guards/hooks still register. Given a collaborator that throws/missing bun, then `adapter-refresh-failed` is emitted and hooks still register. (unit, `opencode-plugin.test.ts`)
- Given the real plugin root, when `openCodeAdapterProblems(pluginRoot)` runs, then it returns `[]`, and `expectedOpenCodeAdapter` contains both named review stubs with `mode: subagent`, no `model:` line, and one path-derived stub per canonical agent. (unit, `opencode-adapter-drift.test.ts`)
- Given a synthesized OpenCode agent listing omitting `engineering/review/typescript-reviewer` or carrying `mode: primary` for `session-forensics-analyst`, when the verdict runs, then it fails naming the id; given an unparseable payload, then exit is 3 UNRESOLVED; given an independently constructed clean listing with all canonical ids at `mode: subagent`, then it passes. (unit, `harness-discovery-smoke.test.ts`)
- Given a hermetic `HOME` with the adapter installed and a live `opencode serve`, when the OpenCode arm queries `GET /api/agent` (creating a session if needed), then every canonical agent id is present at `mode: subagent`. (e2e, CI `guards-advisory` opencode arm; `pyramid-justified: vendor CLI registry behavior is only observable through a live OpenCode server`)
- Given a stale installed copy and the OpenCode `/go` gate, when the check exits non-zero, then the gate runs the installer, emits `SOLEUR_OPENCODE_ADAPTER refreshed=1`, and stops routing with the restart instruction; on a clean target it emits no marker and continues. (integration, `go-session-gates.test.sh` / script-level fixture)

## Acceptance Criteria

- [x] Canonical `commands/go.md` carries an OpenCode-only adapter freshness gate placed outside `harness-forms` regions, with no fourth resolver copy; clean target continues silently, stale target installs and stops routing with a restart instruction (`SOLEUR_OPENCODE_ADAPTER` marker).
- [x] `plugins/soleur/opencode/plugin.ts` `setup` runs the injected freshness check, refreshes stale installs, announces `adapter-refreshed` / `adapter-refresh-failed` without throwing, and still binds permission/tool/session hooks; unit tests cover clean, refreshed, and failure cases.
- [x] `plugins/soleur/opencode/INSTRUCTIONS.md` is regenerated from `sync-opencode-adapter.ts` and `bun plugins/soleur/scripts/sync-opencode-adapter.ts --check` prints `opencode-adapter ok`.
- [x] `plugins/soleur/scripts/harness-discovery-smoke.ts` OpenCode arm verifies every canonical agent id registers with `mode: subagent` via `GET /api/agent`, with pure parser/verdict helpers and synthesized unit tests covering missing id, `mode: primary`, second-member omission, unparseable payload, and clean must-pass.
- [x] `plugins/soleur/test/opencode-adapter-drift.test.ts` asserts `openCodeAdapterProblems(pluginRoot)` is `[]` and both `engineering/review/typescript-reviewer.md` and `engineering/review/session-forensics-analyst.md` stubs exist with `mode: subagent`, no `model:` line, and path-derived ids across all canonical agents.
- [x] `plugins/soleur/test/opencode-adapter-install.test.ts` covers missing/stale restore behavior for an agent stub and hook/instructions staleness; `opencode-plugin.test.ts` covers the freshness collaborator failure path without losing hook bindings.
- [x] `CONTRIBUTING.md` OpenCode section documents the refresh/check path and `opencode debug agents` verification; the affected suites (`opencode-adapter-drift`, `opencode-adapter-install`, `opencode-plugin`, `harness-discovery-smoke`, `opencode-npm-package`, `harness-parity-tree`, `harness-claim-parity`, `harness-tool-map`, `go-session-gates`) pass.
- [x] `python3 scripts/lint-guard-contract.py` accepts this plan's `## Guard Contract` section and `plans/` markdown lint passes for the added plan.
