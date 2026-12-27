# Tasks: Local DSH Plugin Adapter (Compatible with DeepSeek Harness)

> Derived from finalized plan [2026-12-27-feat-dsh-plugin-adapter-plan.md](../../../plans/2026-12-27-feat-dsh-plugin-adapter-plan.md) (`Ref #14820`, Draft PR `#14816`, `lane: cross-domain`, `brand_survival_threshold: single-user incident`).
>
> Recommended execution split: **PR 1** (Phases 0–1: live measurements + core harness + honest `absent-with-reason` dispositions + ADR-357 `adopting` + C4) → **PR 2** (Phase 2: thin Node.js ESM Cordis host seam + fail-closed plugin + 70 presets + local `packages/dsh-plugin/` bundle + `dsh-check.ts` + developer docs + `ADR-357` `accepted` + live canary).

## Phase 0: Live DSH Measurement Gate (Slice 0 — PR 1, AP-021)

- [x] 0.1 Pin and record the exact `@deepseek-ai/dsh` version/commit under test in an isolated temporary `DSH_HOME` (`mktemp -d`).
- [x] 0.2 Run and record all 10 live measurement anchors in `knowledge-base/project/specs/feat-dsh-harness/measurements.md`:
  - [x] 0.2.1 Node.js Cordis loader `.ts` execution vs `.js` emit (`dist/`) + exact export shape (`export const name` + `export function apply` vs `export default`).
  - [x] 0.2.2 Native `dsh plugin --profile <name> add <local-path>` / `remove` and `--patch` root resolution + `import.meta.dirname` behavior.
  - [x] 0.2.3 Child-shell env propagation (DSH-native runtime env vars + whether plugin-injected `SOLEUR_DSH_RUNTIME=1` and `CLAUDE_PLUGIN_ROOT` survive `workspace-write` shell calls).
  - [x] 0.2.4 Exact `tool/call` wire tool names, `tool_input` shape, and working-directory (`cwd`/`workdir`) field.
  - [x] 0.2.5 `agent_preset` values emitted for main session and DSH built-in agents (`DSH_BUILT_IN_CLASSIFICATIONS`), preset ID naming rules (`:` vs `-`), and `allowedAgentPresets` interaction with dynamic presets.
  - [x] 0.2.6 `@deepseek-ai/dsh-user-approval` live `approvalPolicy` read API (including mid-session `/permission` toggles) and `ask`/`deny` behavior under `policy: ask` and `policy: never`.
  - [x] 0.2.7 `agent/turn-stopping` re-entry safety and single-block cap semantics (mark `absent-with-reason` if unsafe).
  - [x] 0.2.8 `/compact` lifecycle hook or stateless system-prompt hook on `agent/request` (for `AGENTS.rules.md` persistence).
  - [x] 0.2.9 Linked git worktree writes under `workspace-write` after `registerWritableRoot(<gitCommonDir>)`.
  - [x] 0.2.10 `/plan` byte-0 UI collision vs model `skill("plan")`, `ctx.commands` `$ARGUMENTS` forwarding, and whether DSH exposes session-log upload config to plugins at boot.
- [x] 0.3 Evaluate hard Go/No-Go gate: if Cordis external bundles or non-forgeable `tool/call` guard hooks fail Slice 0, halt and report to the operator rather than proceeding.

## Phase 1: Core Harness Registration, Honest Dispositions & ADR/C4 (Slice 1 — PR 1)

- [x] 1.1 Write failing unit/parity tests first (`cq-write-failing-tests-before`):
  - [x] 1.1.1 Update `plugins/soleur/test/harness.test.ts` (`savedEnv` isolation + `"dsh"` detection precedence, formatters, spawn, poll, routing).
  - [x] 1.1.2 Update `plugins/soleur/test/workflow-fidelity.test.ts` (`HARNESS_ENV_KEYS` + `"dsh"` `formatSkillRef` / `workflowFidelityInstructions`).
  - [x] 1.1.3 Update `plugins/soleur/test/harness-tool-map.test.ts` (add `{ harness: "dsh", table: dsh }` to `TABLES`), `plugins/soleur/test/agent-liveness.test.ts` (`ALL_HARNESSES`), and `plugins/soleur/test/pr-merge-poll.test.ts` (hardcoded harness arrays).
  - [x] 1.1.4 Create `plugins/soleur/test/dsh-dispositions.test.ts` covering Guard 3 mutation matrix (1:1 `hooks.json` + `session-rules-loader.sh` set equality, non-empty floor, 7-column enum validation).
- [x] 1.2 Implement core harness widening and stage-approval guard:
  - [x] 1.2.1 Update `plugins/soleur/lib/harness.ts` (`"dsh"` union member, `DSH_RUNTIME_ENV_MARKERS`, `LIVENESS_CAPABILITIES`, `detectHarness()`, `formatSkillInvocation()` with `plan -> "/soleur-plan"`, `invokeSkill()`, `formatAgentSpawn()`, `spawnAgent()`, `pollInstructions()`, `routingInstructions()`, exhaustive `never` switches).
  - [x] 1.2.2 Export `DSH_INSTRUCTIONS` in `plugins/soleur/lib/harness-tool-map.ts` and add `"dsh"` arms in `plugins/soleur/lib/workflow-fidelity.ts`.
  - [x] 1.2.3 Add `SOLEUR_DSH_RUNTIME` (and any Slice-0 native DSH marker) to `soleur_op_in_agent_harness()` in `plugins/soleur/scripts/lib/operator-script.sh`.
- [x] 1.3 Author DSH instructions, honest PR 1 dispositions, and command/skill headers:
  - [x] 1.3.1 Create `plugins/soleur/dsh/INSTRUCTIONS.md` (all 47 `CLAUDE_CODE_TOOLS` rows, `/go` + `/soleur-plan` + accidental-`/plan` recovery note, Developer Preview + `SAFETY.md` notice, default-ON session-log upload & auxiliary-task DeepSeek egress warning, trademark/non-endorsement notice).
  - [x] 1.3.2 Create `.claude/hooks/dsh-dispositions.tsv` (7-column ADR-223 ledger, honestly marking runtime plugin hooks `absent-with-reason` until PR 2 lands).
  - [x] 1.3.3 Update `plugins/soleur/commands/go.md` (3 `<!-- harness-forms -->` blocks only — zero edits inside `<!-- eval-gate:block:go-routing -->`), `plugins/soleur/commands/help.md` (`### DSH (Developer Preview)`), `plugins/soleur/skills/{go,sync,help}/SKILL.md` headers (keep `user-invocable: false`; check `scripts/lint-skill-body-budget.py`), and `plugins/soleur/test/harness-parity-tree.test.ts` (`result.totals.EXEMPT`).
- [x] 1.4 Author ADR and update C4 model:
  - [x] 1.4.1 Verify next free ADR ordinal against `origin/main` (`scripts/check-adr-ordinals.sh`) and create `knowledge-base/engineering/architecture/decisions/ADR-357-add-a-dsh-plugin-adapter.md` (`status: adopting`, rich 8 sections, citing `measurements.md`, ADR-339, `AP-012`/`AP-020`/`AP-021`/`AP-023`/`AP-025`, and Developer Preview graduation criteria).
  - [x] 1.4.2 Update `knowledge-base/engineering/architecture/diagrams/model.c4` (add `#external` `dsh` system + edges without C8 `[0-9]+ domain agents across` collision) and `views.c4` (include `dsh` in `context` and `containers`), run `scripts/regenerate-c4-model.sh`, and verify `plugins/soleur/test/c4-count-parity.test.sh` + `apps/web-platform/test/{c4-code-syntax.test.ts,c4-render.test.ts}`.
- [x] 1.5 Verify PR 1 affected gates (`bun test plugins/soleur/test/{harness,workflow-fidelity,harness-tool-map,agent-liveness,pr-merge-poll,harness-parity-tree,dsh-dispositions}.test.ts`, `go-session-gates.test.sh`, `go-hold-routing.test.sh`, `apps/web-platform/test/plugin-root-anchoring.test.ts`, `lint-skill-body-budget.py`, `check-adr-ordinals.sh`) and confirm CI's required `test` check is green on the pushed head.

## Phase 2: Thin Cordis Seam, Fail-Closed Plugin, Local Bundle, Docs & Canary (Slice 2 — PR 2)

- [x] 2.1 Write failing tests first in `plugins/soleur/test/dsh-plugin.test.ts`:
  - [x] 2.1.1 Guard 1 mutation rows: canonical manifest `O_NOFOLLOW | O_NONBLOCK` validation (`AUTHORITY_INVALID`), empty guard dispatch refusal, review-seat `deny > ask > allow` aggregation, review-seat read-only `git log` must-PASS vs `git commit` must-DENY, main-session `DSH_BUILT_IN_CLASSIFICATIONS` must-PASS vs unknown `UNCLASSIFIED_AGENT`, live per-call `approvalPolicy` (`/permission` toggle, `"never"`/unknown -> `APPROVAL_POLICY_NEVER_DENIED`, interactive `policy: ask` approve/reject/timeout), whole `tool_input` + `workdir` correlation, and stub-Cordis-`ctx` exception fail-closed (`SOLEUR_DSH_GUARD_ERROR`).
  - [x] 2.1.2 Guard 2 mutation rows: `WorktreeResolution` (`ok` / `absent` / `denied`), real temp linked worktree (including nested subdir & OS ancestor symlink `/tmp`), cross-repo `.git` hijack refusal, symlinked `.git`/`commondir` `O_NOFOLLOW` refusal, non-git dir refusal, and `review` preset refusal (`SOLEUR_DSH_WORKTREE_GRANT_DENIED`).
  - [x] 2.1.3 70 dynamic `agent_preset`s (zero Claude `model:` aliases, `read-only` + write/edit/patch disallowed on review seats), `/go`/`/sync`/`/help`/`/soleur-plan` overlays (no `/version`), `AGENTS.rules.md` injection (non-Soleur silent no-op, symlink refusal, deduplicated `bare-root-cwd-guard.sh`), one-time first-load privacy warning, and `operator-script.sh` `SOLEUR_DSH_RUNTIME=1` check.
  - [x] 2.1.4 Guard 4 mutation rows for `plugins/soleur/scripts/dsh-check.ts` (`dsh-adapter: ok`, hardcoded `/home/`/`/Users/` rejection, `@deepseek-ai/*` dep rejection, non-empty check floor, `AP-021` `UNVERIFIABLE` vs `FAIL`).
- [x] 2.2 Implement Node.js ESM plugin, thin Cordis host seam, and offline verifier:
  - [x] 2.2.1 Create `plugins/soleur/dsh/plugin.ts` (pure Node.js ESM, `node:` built-ins only, `import.meta.dirname`, explicit import extensions, `erasableSyntaxOnly`, `/` root anchor, discriminated unions `ToolCallDecision` / `WorktreeResolution`, TSDoc on exports).
  - [x] 2.2.2 Create `plugins/soleur/dsh/cordis-host.ts` (~150 LOC thin seam, zero `@deepseek-ai/*` runtime imports, structural `CordisHostContext`, `unknown` narrowing, `try/catch` fail-closed `deny` + pinned-version recovery hint, one-time per-profile first-load privacy warning).
  - [x] 2.2.3 Create `plugins/soleur/dsh/cordis.patch.yml`, `packages/dsh-plugin/{package.json,tsconfig.json,README.md}` (`"name": "@soleur/dsh"`, `"private": true`, `"type": "module"`, `"license": "BUSL-1.1"`, explicit `"exports"`, zero `@deepseek-ai/*` deps), and `plugins/soleur/scripts/dsh-check.ts`.
- [x] 2.3 Upgrade dispositions, flip ADR-357, and publish Technical-register developer docs:
  - [x] 2.3.1 Upgrade `.claude/hooks/dsh-dispositions.tsv` runtime hook rows to `bind`/`downgraded` and flip `ADR-357-add-a-dsh-plugin-adapter.md` to `status: accepted`.
  - [x] 2.3.2 Update Technical-register developer docs (`README.md`, `plugins/soleur/README.md`, `plugins/soleur/docs/pages/getting-started.njk` keeping visible FAQ & `FAQPage` JSON-LD identical, `plugins/soleur/docs/llms.txt.njk`, `plugins/soleur/docs/pages/{skills,agents}.njk`) with Developer Preview badge, session-log privacy warning, BSL-1.1 vs MIT separation, and trademark non-endorsement notice; add DSH to `plugins/soleur/test/components.test.ts` `harness documentation parity`.
- [x] 2.4 Create and verify live canary & full affected gates:
  - [x] 2.4.1 Create `plugins/soleur/scripts/dsh-live-canary.sh` (scrubbing inherited `HARNESS_ENV_KEYS` at entry) and run it against the pinned `dsh` binary in an isolated temp `DSH_HOME` + temp linked git worktree.
  - [x] 2.4.2 Run `npx --no-install tsc -p packages/dsh-plugin/tsconfig.json --noEmit`, `bun plugins/soleur/scripts/dsh-check.ts`, affected `bun test` suites (`dsh-plugin.test.ts`, `dsh-dispositions.test.ts`, `components.test.ts`, `harness-claim-parity.test.ts`, `segment-b-positioning-guard.test.ts`, `marketing-content-drift.test.ts`, `seo-aeo-drift-guard.test.ts`), confirm zero diff under `apps/web-platform/**` or `docs/legal/**`, and verify CI's required `test` check passes on the pushed head.
