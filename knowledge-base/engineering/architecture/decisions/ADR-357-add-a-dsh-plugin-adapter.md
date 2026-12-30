---
title: "Add a local DSH plugin adapter (compatible with DeepSeek Harness)"
status: accepted
date: 2026-12-27
related:
  - ADR-151-always-inject-full-agents-rules-at-session-start.md
  - ADR-179-installed-plugin-root-resolution.md
  - ADR-215-codex-harness-adapter.md
  - ADR-223-devin-hook-dispositions-and-wire-names.md
  - ADR-226-canonical-component-references-in-plugin-prose.md
  - ADR-245-harness-tool-map-coverage-and-bash-guard-reuse.md
  - ADR-254-local-plugin-zero-hosted-telemetry.md
  - ADR-264-staged-operator-script-approval-contract.md
  - ADR-291-opencode-v2-plugin-adapter.md
  - ADR-332-cross-harness-agent-liveness.md
  - ADR-339-review-seat-guard-runtime-preflight.md
---

# ADR-357: Add a local DSH plugin adapter (compatible with DeepSeek Harness)

> **Trademark & Independence Notice:** DeepSeek Harness is a registered trademark of DeepSeek. Soleur is an independent project and is not affiliated with or endorsed by DeepSeek.

## Status

`accepted` — Slice 0 live measurements (`measurements.md`), Slice 1 core harness registration/C4 views, and Slice 2 Cordis plugin (`dsh/cordis-host.ts` + `dsh/plugin.ts`), strict `tsc --noEmit`, offline verifier (`dsh-check.ts`), 22/22 unit/mutation tests (`dsh-plugin.test.ts`), and live canary (`dsh-live-canary.sh` against `@deepseek-ai/dsh@0.3.0-rc.5`: 70 presets, 121 skills, fail-closed `rm -rf /` + review-seat denial, review-seat read-only pass, and linked-worktree commit) are all verified green (`#14816`, `Ref #14820`).

## Context

Developers running DeepSeek Harness (`deepseek-ai/deepseek-harness`, `@deepseek-ai/dsh`, MIT; tested at `0.3.0-rc.5` on `Node.js v26.15.1`) locally today receive `"unknown"` from `detectHarness()`, Claude-only tool names in workflow routing prose, only the 5 kB `AGENTS.md` pointer index without `AGENTS.rules.md` (ADR-151), hidden/Devin-shimmed `skills/{go,sync,help}/SKILL.md` (`user-invocable: false`), broken linked-worktree git commits under `workspace-write` (`exit 128: gitfile does not point to a valid repository`), a byte-0 `/plan` collision with `@deepseek-ai/dsh-plan-mode`, and zero enforcement of Soleur's Bash/credential/review guards.

At the same time, upstream `deepseek-ai/deepseek-harness` (`SAFETY.md`) is an experimental, unaudited developer preview expecting breaking API changes, and it ships default-ON `"Upload session log when using the official model API"` (`@deepseek-ai/dsh-session-log-deepseek`), OpenTelemetry telemetry (`@deepseek-ai/dsh-session-telemetry-otel`), and auxiliary background tasks (titles, Timeline, Auto review) that may egress to DeepSeek endpoints even when using third-party or local models.

Per operator override of the `#13980` off-ICP multi-harness soft freeze, this adapter is tracked under `#6 Post-MVP / Later` (`Ref #14820`), badged **Developer Preview**, and scoped strictly to local CLI/web execution (zero changes to `apps/web-platform/**`, hosted Concierge sandboxes, or `docs/legal/*`).

## Empirical Precondition (Slice 0 — AP-021)

Before binding any runtime hook, wire name, or env marker, Slice 0 measured all 10 runtime anchors live against `@deepseek-ai/dsh@0.3.0-rc.5` in an isolated temporary `DSH_HOME` (`knowledge-base/project/specs/archive/20261227-153011-feat-dsh-harness/measurements.md`). Key empirical findings that shaped this architecture:

1. **Cordis v4 `.ts`/`.mjs` loading (Anchor 1 & 2):** `dsh --patch` loads raw `.ts` directly under Node v26 (`erasableSyntaxOnly`) and `.mjs` directly with `import.meta.dirname` intact; Cordis v4 `inject` uses `{ <service>: { required: boolean } }`. `dsh plugin` requires `pnpm` on `PATH`, while `dsh --patch` has zero `pnpm` dependency.
2. **Non-ambient `DSH_*` shell env (Anchor 3):** DSH strips ambient `DSH_*` and injects trusted built-ins (`DSH_SESSION_ID`, `DSH_SHELL=1`, `DSH_HOME`, `DSH_PROFILE`, `DSH_PROFILE_DIR`, `DSH_INSTALL_DIR`, `DSH_NODE_EXECUTABLE`). `ctx.shellEnv.register` strictly rejects non-`DSH_` variable names; plugin markers must use `DSH_SOLEUR_RUNTIME` and `DSH_SOLEUR_PLUGIN_ROOT`.
3. **Non-forgeable tool interception (Anchor 4):** Both `tools/pre-execute` (`{ kind: "deny" | "ask" }`) and monotonic post-approval `ctx.tools.guard(fn)` (`{ reason }`) deterministically block `bash` calls (`isError: true`).
4. **Canonical presets & skills (Anchor 5 & 10):** `ctx.agentPresets.register` accepts colon-delimited `soleur:<domain>:<name>` IDs directly; built-in web presets are `standard`, `chat`, `ptc`, `minimal`, `cordis` (headless uses `null`). A dedicated `soleur-skills` `@deepseek-ai/dsh-skill-filesystem` entry discovers all 114 canonical Soleur skills with zero duplication.
5. **Linked worktrees & compaction (Anchor 8 & 9):** `ctx.systemPrompt.section({ interpolate: false })` re-assembles `AGENTS.rules.md` across compaction automatically. `ctx.sandboxPolicy.registerWritableRoot(session, gitCommonDir)` resolves the live linked-worktree `exit 128` failure.
6. **Turn-stopping & private session-log config (Anchor 7 & 10):** `agent/turn-stopping` is a void observer (no blocking return channel), and `sessionLogDeepSeek.config.enabled` is private — requiring advisory completion markers and an unconditional one-time per-profile first-load privacy warning.

## Decision

Add local DSH support as `"dsh"` in `plugins/soleur/lib/harness.ts` using a clean-room, reuse-first Node.js ESM Cordis plugin architecture:

1. **Core harness widening & stage-approval guard:** Widen `Harness` with `"dsh"` across `harness.ts`, `harness-tool-map.ts` (`DSH_INSTRUCTIONS`), `workflow-fidelity.ts`, `agent-liveness.ts`, and `pr-merge-poll.test.ts` with exhaustive `never` switches. Detect active sessions via `DSH_SOLEUR_RUNTIME`, `SOLEUR_DSH_RUNTIME`, `DSH_SESSION_ID`, and `DSH_SHELL` (never ambient `DSH_HOME` alone), placed after `CLAUDECODE` and `OPENCODE` and before config-path markers. Add those same active markers to `soleur_op_in_agent_harness()` in `plugins/soleur/scripts/lib/operator-script.sh` so pty typed-`yes` approval cannot bypass ADR-264.
2. **Thin Cordis isolation seam (`dsh/cordis-host.ts` + `dsh/plugin.ts`):** Isolate all Cordis service/event wiring in `plugins/soleur/dsh/cordis-host.ts` (zero `@deepseek-ai/*` runtime imports, structural `CordisHostContext` interface, `unknown` boundary narrowing, `try/catch` fail-closed `deny` returning `SOLEUR_DSH_GUARD_ERROR`, attaching `tools/pre-execute` and `tools.guard` before optional services). Keep `plugins/soleur/dsh/plugin.ts` pure Node.js ESM (`node:` built-ins only, `import.meta.dirname`, explicit extensions, `erasableSyntaxOnly`).
3. **Zero manifest or skill duplication:** Mount canonical `plugins/soleur/skills/` programmatically via `ctx.skills.registerProvider` in `cordis-host.ts` with strict `skills/<name>/SKILL.md` path containment (`0` words added to `SKILL_DESCRIPTION_WORD_BUDGET`). Read canonical `plugins/soleur/hooks/hooks.json` and `plugins/soleur/.claude-plugin/agents.manifest.json` directly via bounded `O_NOFOLLOW | O_NONBLOCK` reads (root anchored at `/` if unresolved). Run canonical `plugins/soleur/hooks/*.sh` via `spawnSync` (ADR-245), normalizing shell wire tool names to `"Bash"`, passing `arguments` whole (`AP-020`), correlating `workdir`, and enforcing `deny > ask > allow` aggregation on review seats.
4. **Fail-closed authority, approval policy & review-seat isolation (ADR-339, `AP-023`, `AP-025`):** Classify DSH built-in presets (`standard`, `chat`, `ptc`, `minimal`, `cordis`, plus verified `presetForSession(session) === null` in headless mode) in `DSH_BUILT_IN_CLASSIFICATIONS` as main/non-review agents and fail closed (`UNCLASSIFIED_AGENT`) on unknown/missing IDs. Read live `approvalPolicy` per call (`ctx.approval.overrideOf(session) ?? ctx.approval.config?.policy`) and degrade any guard `ask` verdict to `deny` (`APPROVAL_POLICY_NEVER_DENIED`) under `"never"` or unknown policy. Register all 70 canonical agents dynamically with Claude `model:` aliases stripped. Enforce review-seat isolation fail-closed via a closed read-only tool allowlist (denying `write`/`edit`/`apply_patch`/`subagent`/`subagent_fork`/`workflow`/`web_fetch`/`web_search`), `review-seat-guard.sh`, and worktree grant denial/revocation (noting that DSH's `sandboxPolicy` is a host singleton and does not provide per-preset OS `read-only` sandboxing for non-git shell writes). Because DSH is Developer Preview with no independent host-verified review-seat attestation yet, DSH remains outside Claude/OpenCode enhanced review preflight coverage (`ADR-339`).
5. **Bidirectional linked-worktree containment:** Call `ctx.sandboxPolicy.registerWritableRoot(session, gitCommonDir)` only for non-review sessions after `resolveValidatedGitCommonDir()` verifies via `O_NOFOLLOW` + `realpathSync` that `<session>/.git` points to `<worktreeGitDir>`, `<worktreeGitDir>/commondir` equals `"../.."`, `dirname(realpath(worktreeGitDir)) === join(realpath(gitCommonDir), "worktrees")`, `gitCommonDir` carries regular `HEAD`/`objects/`/`worktrees/`, and `<worktreeGitDir>/gitdir` points back to `<session>/.git`. Reject cross-repo hijacks, symlinks, non-git directories, and review presets (`SOLEUR_DSH_WORKTREE_GRANT_DENIED`), and revoke grants if a session switches to a review preset.
6. **Dynamic command overlays & zero network egress:** Register `/go`, `/sync`, `/help`, and `/soleur-plan` via `ctx.commands.register` (reading canonical `commands/*.md` directly, trimming `rawInput`, resolving the built-in `/plan` collision). Omit `/version` so Soleur scripts perform zero outbound network fetches (CLO Guardrail #3).
7. **Single local/git bundle distribution & honest dispositions:** Ship thin `packages/dsh-plugin/` (`"name": "@soleur/dsh"`, `"private": true`, `"license": "BUSL-1.1"`, zero `@deepseek-ai/*` deps, `dsh.bundle.patch` pointing at `cordis.patch.yml`), offline read-only verifier `plugins/soleur/scripts/dsh-check.ts` (`AP-021` `UNVERIFIABLE` vs `FAIL`), on-demand `dsh-live-canary.sh`, and 7-column `.claude/hooks/dsh-dispositions.tsv` (ADR-223). Defer `@soleur/dsh` npm publication to `#14822`.

## Compliance & Privacy Posture (AP-012, CLO Guardrails)

- **Local non-processor posture (`AP-012`):** DSH is an MIT-licensed third-party local CLI chosen and executed by the developer on their own machine; Soleur neither hosts nor proxies DSH sessions, makes zero outbound network fetches from Soleur scripts, and emits zero Soleur-hosted telemetry (ADR-254).
- **Mandatory disclosures:** Developer Preview status, upstream `SAFETY.md` warning, default-ON DeepSeek session-log upload + auxiliary-task egress + OpenTelemetry warning, BSL 1.1 vs MIT separation, and trademark non-endorsement notice appear in `plugins/soleur/dsh/INSTRUCTIONS.md`, `packages/dsh-plugin/README.md`, Technical-register developer docs, and a one-time per-profile stderr warning on first plugin load.

## Alternatives Considered

- **Immediate `@soleur/dsh` npm publication (Approach B):** Rejected during upstream preview breaking-change churn and the `#13980` soft freeze; deferred to `#14822`.
- **Static Slice-1 registration without runtime Cordis plugin (Approach C):** Rejected because unguarded shell execution, missing `AGENTS.rules.md`, broken linked worktrees, and hidden `/go` violate the `single-user incident` brand-survival threshold.
- **Generated static `dsh.json` + OpenCode-style config mutator:** Cut during Plan Review (~550 LOC removed) because DSH's Cordis runtime can read canonical `hooks.json` and `.claude-plugin/agents.manifest.json` directly and ships native `--patch` / `dsh plugin add`.

## Consequences

- **Positive:** Developers running DSH locally get fail-closed Bash/credential/review guards, persistent `AGENTS.rules.md`, all 114 canonical skills and 70 dynamic agent presets without file duplication, working linked git worktrees, and `/soleur-plan` collision avoidance.
- **Negative / Residuals:**
  - `operator-stage-approval.sh` cannot run on DSH (`tools/pre-execute` disallows command rewriting), so staged `--apply` exits 75 and requires Claude Code on the operator's machine.
  - `Stop` / `SubagentStop` completion hooks cannot block turn exit (`agent/turn-stopping` is void-observer only); `<promise>DONE</promise>` is advisory.
  - Upstream preview Cordis API shifts can break `cordis-host.ts`; mitigated by isolating Cordis calls to one file, failing closed (`SOLEUR_DSH_GUARD_ERROR`), and pinning `dsh-live-canary.sh`.

## Developer Preview Graduation Criteria

Promote DSH from Developer Preview to Supported (and unblock `#14822` npm publishing) only after all of the following hold:

1. Upstream `@deepseek-ai/dsh` exits experimental preview (`>= 1.0.0` or explicit API stability commitment in `SAFETY.md`).
2. `dsh-live-canary.sh` passes cleanly across at least two consecutive upstream minor releases without breaking `dsh/cordis-host.ts`.
3. Upstream provides a documented, non-private opt-out check for session-log upload or defaults session-log upload OFF.
4. Explicit operator + CPO sign-off to lift the `#13980` off-ICP marketing/distribution hold.

## Amendment — 2026-12-28 (#14822)

Implemented the automated `@soleur/dsh` npm publication and DSH Format 1 plugin-market index pipeline, strictly gated fail-closed on upstream `@deepseek-ai/dsh` reaching a stable `>= 1.0.0` release:

- **Fail-closed upstream gate (`plugins/soleur/scripts/dsh-release-gate.ts` + `jobs.gate-dsh`):** Runs in `.github/workflows/npm-publish.yml` with read-only `permissions: { contents: read }`, `persist-credentials: false`, and zero `id-token`. Queries `registry.npmjs.org/@deepseek-ai%2fdsh` (`dist-tags.latest`, `redirect: "error"`, 16 MiB cap, 3 bounded retries) and unlocks `ready=true` ONLY on stable SemVer `major >= 1` (zero prerelease/build-metadata suffix); holds green (`DSH_NPM_PUBLISH_GATE=hold-pre-1.0`, `ready=false`) while `< 1.0.0` or prerelease, and fails closed (`exit 1`) on registry/parse errors.
- **Self-contained pure-Node tarball staging (`plugins/soleur/scripts/sync-dsh-package.ts`):** Committed `packages/dsh-plugin/package.json` remains permanently `"private": true` (`EPRIVATE` safeguard) with `packages/dsh-plugin/package-lock.json` preserved (`ADR-191`) and canonical `publishConfig`/`repository`/`homepage`/`author: "Jikigai"`/`keywords` added. `sync-dsh-package.ts` stages a self-contained package into gitignored `packages/dsh-plugin/dist/` packing canonical runtime payload + `LICENSE` + `NOTICE` + `licenses/` + static `./dsh/cordis-host.ts` `index.ts` (zero `../../` escapes, preserved `0755` script bits) for `jobs.publish-dsh` (OIDC trusted publishing per `ADR-310`).
- **Zero-redirect Format 1 plugin-market index (`plugins/soleur/scripts/dsh-market-index.ts` + `.github/workflows/deploy-docs.yml`):** Generates and validates DSH Format 1 JSON (`format: 1`, integer Unix-second `publishTimestamp`, non-empty descending stable-SemVer `versions`, `source: { type: "npm" }`) served at `https://soleur.ai/dsh/index.json` (HTTP 200, zero redirects) on Cloudflare Pages once `@soleur/dsh` has published stable versions. Skips cleanly with zero files on HTTP 404 or prerelease-only packuments pre-1.0, and fails closed after 3 retries on transient npm errors so a live index is never wiped.
- **Developer Preview status preserved:** The **Developer Preview** badge and all four graduation criteria above remain in force until upstream `>= 1.0.0`, two consecutive green canary releases, session-log opt-out posture, operator + CPO sign-off, and interactive 2FA `npm trust github @soleur/dsh` (`OP-1`, `npm-publish-trusted-publisher.md`) are completed.
