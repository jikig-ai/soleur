# Tasks: fix OpenCode adapter stale install for review agents (#14189)

Plan: `knowledge-base/project/plans/2026-12-16-fix-opencode-adapter-review-agents-plan.md`

## Phase 1: Setup and failing tests

- [x] 1.1 Add synthesized-fixture failing tests in `plugins/soleur/test/opencode-adapter-install.test.ts` for a target missing `agents/engineering/review/typescript-reviewer.md` (`MISSING`) and a `mode: primary` stub (`STALE`), confirming install restores them.
- [x] 1.2 Add failing real-tree assertions in `plugins/soleur/test/opencode-adapter-drift.test.ts`: `openCodeAdapterProblems(pluginRoot)` is `[]`, both `engineering/review/typescript-reviewer.md` and `engineering/review/session-forensics-analyst.md` exist with `mode: subagent`, no `model:` line, and every canonical agent has a stub.
- [x] 1.3 Add synthesized OpenCode agent-listing fixture tests in `plugins/soleur/test/harness-discovery-smoke.test.ts` for missing `engineering/review/typescript-reviewer`, `mode: primary` on `engineering/review/session-forensics-analyst`, second-member omission, unparseable payload (exit 3), and independent clean must-pass.

## Phase 2: Core implementation

- [x] 2.1 Add the OpenCode-only adapter freshness gate to `plugins/soleur/commands/go.md` after the Step 0 session-start preamble, outside `harness-forms` regions and with no new resolver copy: `--check` clean continues silently; drift runs install, emits `SOLEUR_OPENCODE_ADAPTER refreshed=1`, and stops routing with a restart instruction; spinner/install refusal prints exact command and stops.
- [x] 2.2 Extend `createSetup` in `plugins/soleur/opencode/plugin.ts` with an injected freshness collaborator (default `spawnSync` of `bun` installer `--check` then install against the config dir), running once in `setup` inside `try/catch`; emit `[soleur] adapter-refreshed` / `adapter-refresh-failed` stderr and event-log tokens, never throw or lose hook bindings. Add unit tests in `plugins/soleur/test/opencode-plugin.test.ts` for clean, refreshed, and throwing/missing-bun cases.
- [x] 2.3 Extend `plugins/soleur/scripts/harness-discovery-smoke.ts` OpenCode arm to derive expected ids from `walkAgents(PLUGIN_ROOT)` → `pathToAgentId`, query `GET /api/agent` through the file/`opencode api` transport, create a session if the listing is pre-session built-ins, and fail on missing id / non-`subagent` mode / unparseable payload; export `expectedOpenCodeAgentModes`, `parseOpenCodeAgentList`, `agentVerdict` and wire verdict/exit resolution.
- [x] 2.4 Update `instructions()` in `plugins/soleur/scripts/sync-opencode-adapter.ts` with the adapter-freshness note and regenerate `plugins/soleur/opencode/INSTRUCTIONS.md` via `bun plugins/soleur/scripts/sync-opencode-adapter.ts`; confirm `--check` prints `opencode-adapter ok`.
- [x] 2.5 Update `CONTRIBUTING.md` OpenCode section: after checkout updates the installed adapter refreshes on next `/go` or re-run `bun plugins/soleur/scripts/install-opencode-adapter.ts`; `--check` reports `MISSING`/`STALE`/`EXTRA`; `opencode debug agents` lists registered ids.

## Phase 3: Verification

- [x] 3.1 Run `cd plugins/soleur && bun test test/opencode-adapter-drift.test.ts test/opencode-adapter-install.test.ts test/opencode-plugin.test.ts test/harness-discovery-smoke.test.ts test/opencode-npm-package.test.ts test/harness-parity-tree.test.ts test/harness-claim-parity.test.ts test/harness-tool-map.test.ts` and `bash plugins/soleur/test/go-session-gates.test.sh` (plus any other go-gate suite the diff touches); update pinned literals in the same commit if the go gate changes a pinned count.
- [x] 3.2 Run `bun plugins/soleur/scripts/sync-opencode-adapter.ts --check` (expect `opencode-adapter ok`) and `python3 scripts/lint-guard-contract.py knowledge-base/project/plans/2026-12-16-fix-opencode-adapter-review-agents-plan.md`.
- [x] 3.3 If `opencode` is available locally, run the live arm `bun plugins/soleur/scripts/harness-discovery-smoke.ts --harness opencode` (or rely on CI `guards-advisory` opencode step) and a scratch stale-target drill: install to a temp target, remove `agents/engineering/review/typescript-reviewer.md`, confirm `--check` reports `MISSING`, re-install, confirm file returns and `--check` prints `opencode-install ok`.
