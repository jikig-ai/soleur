---
date: 2026-12-27
topic: dsh-harness-adapter
issue: 14820
pr: 14816
lane: cross-domain
brand_survival_threshold: single-user incident
---

# Local DSH Plugin Adapter (Compatible with DeepSeek Harness)

## What We're Building

A local developer plugin adapter for **DSH** (compatible with DeepSeek Harness, `deepseek-ai/deepseek-harness`, MIT) at OpenCode/Codex parity. It enables developers running DSH locally (CLI or local Web UI) to use Soleur's canonical skills, 70 domain agents, lifecycle workflows, and fail-closed safety guards without duplicating Soleur's skill tree or hook scripts.

The adapter is strictly **local self-hosted CLI/web only** (`plugins/soleur/**`, `packages/dsh-plugin/`, developer docs, and tests). It makes **zero** changes to `apps/web-platform/**`, hosted Concierge sandboxes, or `docs/legal/*`, and carries an explicit **Developer Preview** badge reflecting upstream `SAFETY.md` (experimental, unaudited, compatibility-breaking changes expected).

> **Trademark & Independence Notice:** DeepSeek Harness is a registered trademark of DeepSeek. Soleur is an independent project and is not affiliated with or endorsed by DeepSeek.

## User-Brand Impact

- **Artifact:** Local DSH plugin adapter for Soleur (`plugins/soleur/dsh/`, `packages/dsh-plugin/`, `plugins/soleur/lib/harness.ts` `"dsh"` member, and developer onboarding docs).
- **Vector:** Untrusted/preview Cordis API drift silently disabling Soleur safety guards (fail-open destructive/credential/review bypass), unsafe `gitdir:` worktree sandbox escalation, or DSH's default-ON session-log upload and auxiliary-task egress to DeepSeek's official model API leaking proprietary or EU-regulated repository context without operator awareness.
- **Brand-survival threshold:** `single-user incident` (set unconditionally per `#5175`; carries forward to `spec.md` and plan Phase 2.6).

## Lane

`cross-domain` (auto-assigned via `USER_BRAND_CRITICAL=true` in Phase 0.1; mandatory CPO + CLO + CTO triad plus CMO for new user-facing harness capability).

## Why This Approach

### Approaches Considered

1. **Approach A (Chosen): Thin Cordis Bundle (Local/Git Install First) + Full Guardrail Parity (3 Slices)**
   - **Slice 0 (Live Measurement Gate):** Measure live `dsh` runtime behavior into `measurements.md` before binding any hook or schema (AP-021).
   - **Slice 1 (Core Harness + Tool-Map + Docs + Drift Gates):** Widen `Harness` union with `"dsh"`, update `harness-tool-map.ts`, `workflow-fidelity.ts`, `pr-merge-poll.ts`, `operator-script.sh`, `dsh/INSTRUCTIONS.md` (with privacy/trademark disclosures), `.claude/hooks/dsh-dispositions.tsv` (ADR-223), a new rich ADR, developer docs, and CI drift/parity tests.
   - **Slice 2 (Thin Cordis Host Seam + Runtime Guards + Local/Git Bundle):** Isolate all `@deepseek-ai/dsh*` Cordis calls in one thin `dsh/cordis-host.ts` seam (~150 LOC); reuse canonical bash guards via `spawnSync` (ADR-245) fail-closed; inject `AGENTS.rules.md` (ADR-151) and `SOLEUR_DSH_RUNTIME=1`; expose `/go`, `/sync`, `/help`, `/version` entry overlay + `/soleur-plan` alias; register 70 dynamic `agent_preset`s (omitting Claude `model:` aliases, `read-only` for review seats); validate `gitdir:` before calling `registerWritableRoot` on linked worktrees; package as `packages/dsh-plugin/` (`dsh.bundle`) for local/git install; run live canary.
   - Defer `@soleur/dsh` npm publication and external marketing announcements until upstream DSH exits breaking developer preview.
2. **Approach B (Rejected): Same 3-Slice Thin Cordis Bundle + Immediate `@soleur/dsh` npm Publication**
   - Adds npm publish automation and preview release-churn maintenance while upstream warns of compatibility-breaking changes and while the `#13980` soft freeze is active.
3. **Approach C (Rejected): Slice-1 Static Filesystem Registration Only**
   - Immune to Cordis churn, but fails the `single-user incident` guardrail bar: no Bash/credential/review guards, no `AGENTS.rules.md` injection, `/go` hidden by `user-invocable: false`, linked git worktrees fail under `workspace-write`, and no 70 agent presets. Retained only as an emergency fallback if Slice 0 proves Cordis external bundles broken upstream.

### Why Approach A Won

Approach A delivers real single-user-incident safety parity with zero duplication of Soleur's 114 skills or canonical bash guards, confines upstream Cordis API churn to a single ~150 LOC host-seam file, avoids npm release churn during developer preview, and preserves `docs/legal/*` immutability (zero outbound network fetches from Soleur scripts).

## Key Decisions

| Decision | Rationale |
|---|---|
| **Soft-freeze override (`Ref #13980`) + `#6 Post-MVP / Later` milestone** | Operator explicitly approved an override of the `#13980` off-ICP multi-harness soft freeze; placed under `Post-MVP / Later` (not Phase 4) so Segment B validation exit criteria stay clean. |
| **Explicit `Developer Preview` support tier** | Upstream `SAFETY.md` declares DSH experimental and unaudited with breaking changes; badging as Developer Preview sets honest pinned-version and best-effort maintenance expectations. |
| **Trademark-safe naming (`dsh` IDs, `"compatible with DeepSeek Harness"` prose)** | Complies with upstream `BRAND_GUIDELINES.md`: zero `"DeepSeek Harness"` in package, directory, script, command, or union identifiers; explicit non-endorsement notice in `INSTRUCTIONS.md` and docs. |
| **Mandatory privacy/residency disclosure (CLO condition)** | Upstream `docs/user/guide/providers.md` confirms `"Upload session log when using the official model API"` is ON by default and auxiliary tasks (titles, Timeline, Auto review) can call DeepSeek even when using third-party/local models. Prominent warning required in `dsh/INSTRUCTIONS.md`, installer output, and docs; DeepSeek explicitly denied as a Jikigai processor. |
| **Zero outbound fetches from Soleur scripts + zero `docs/legal/*` edits** | Preserves the closed 4-path outbound CLI list in `docs/legal/privacy-policy.md` §4.1 (`Ref #14067`), avoids a `TC_VERSION` (`2.6.2`) bump, and keeps `soleur:gdpr-gate` non-triggered. |
| **Strict local-only boundary & clean-room code** | Zero `apps/web-platform/**` changes; `OPENCODE_PRODUCTION_ROUTE_ROWS` (`opencode-deepseek-model1` `EXCLUDED` / `euEligible: false`) untouched; zero MPL-2.0 (`dsh-libreoffice-kit`) dependency; verbatim MIT notice in `plugins/soleur/NOTICE` only if any upstream MIT code is copied. |
| **Canonical skill reuse + entry overlay + `/soleur-plan` alias** | DSH's `@deepseek-ai/dsh-skill-filesystem` natively reads bare kebab-case `SKILL.md` (`^[a-z0-9]+(?:-[a-z0-9]+)*$`). Higher-rank DSH overlay exposes `/go`, `/sync`, `/help`, `/version` (avoiding `user-invocable: false` and Devin shim bodies in `skills/{go,sync,help}/SKILL.md`) and `/soleur-plan` (resolving DSH's built-in `/plan` byte-0 collision). Consumes `0` words from `SKILL_DESCRIPTION_WORD_BUDGET` (`2605`). |
| **Thin Cordis host seam (`dsh/cordis-host.ts`) + fail-closed guards** | Isolates preview Cordis API churn; wraps canonical bash guards (`browser-snapshot-credential-guard.sh`, `destructive-command-guard.sh`, `review-seat-guard.sh`) via `spawnSync`; injects `AGENTS.rules.md` + `bare-root-cwd-guard.sh` + `SOLEUR_DSH_RUNTIME=1`; adds DSH marker to `operator-script.sh` (`soleur_op_in_agent_harness`). |
| **Validated worktree writable root + `read-only` review isolation** | Validates `<git-common-dir>` (`realpathSync`, regular dir with `HEAD`/`objects/`/`worktrees/`) before `registerWritableRoot` on non-review sessions; review presets stay `read-only` with write/exec tools disallowed. |
| **Quiet developer-docs ship; defer npm publish & external marketing** | Technical-register surfaces only (`README.md`, `plugins/soleur/README.md`, `dsh/INSTRUCTIONS.md`, `getting-started.njk`, `llms.txt.njk`, `skills.njk`, `agents.njk`); zero Segment B offer pages or founder blog posts (`segment-b-positioning-guard.test.ts`). Defer `@soleur/dsh` npm package and external developer-channel launch until upstream preview stabilizes. |
| **New rich ADR (`soleur:architecture create`)** | Captures cross-cutting `Harness` widening, Cordis host-seam isolation, `/plan` collision, hook disposition ledger, and AP-021 measurement contract. |
| **Productize Candidate (Phase 2.5):** `harness-support-policy` / single-source harness registry | Adding an 8th harness exposes recurring support-tier, privacy-disclosure, and doc-drift overhead (tracked partially by open `Ref #11833` and `Ref #13021`). Capture a reusable harness support-tier + privacy-disclosure template as follow-up work rather than expanding this brainstorm. |

## Open Questions

### Slice 0 Live Measurement Questions (Resolved Empirically Before Slice 2 Binding)

1. **Child-shell env propagation:** Does DSH's sandboxed shell preserve plugin-injected env vars (`SOLEUR_DSH_RUNTIME=1`, `CLAUDE_PLUGIN_ROOT`) or strip them?
2. **Wire tool names & `workdir` field:** What exact tool names and working-directory payload fields arrive on Cordis `tool/call` pre-waterfalls (and do any require 3-way updates in `hook-tool-kind.sh` + `security_reminder_hook.py`)?
3. **`agent_preset` visibility on `tool/call`:** Does `tool/call` expose an unforgeable `agent_preset` identity needed by `review-seat-guard.sh`?
4. **`ask` under `approvalPolicy: "never"`:** Does routing a guard's `ask` decision through `@deepseek-ai/dsh-user-approval` deterministically degrade to `deny` under headless `policy: never`?
5. **`agent/turn-stopping` re-entry semantics:** Can `stop-hook.sh` safely cap blocks at 1 per chain without wedging a turn (otherwise keep `absent-with-reason` like OpenCode)?
6. **Linked worktree `registerWritableRoot`:** Confirm live `git commit`/`git push` inside `.worktrees/feat-*` under `workspace-write` once `<git-common-dir>` is registered.
7. **`/plan` UI vs `skill("plan")` model tool call:** Confirm model-invoked `skill("plan")` does not collide with built-in `/plan` and that higher-rank DSH entry overlays cleanly shadow `skills/{go,sync,help}/SKILL.md`.

### Parked / Deferred Branches

- **`@soleur/dsh` npm publication & DSH plugin-market index entry (deferred — Ref #14822):** Tracked as a follow-up issue; re-evaluate when `deepseek-ai/deepseek-harness` exits breaking developer preview.
- **External developer-channel announcement (deferred, out of scope for build PR):** Draft separate `distribution-content/` item (Discord/GitHub/X/HN — never Segment B blog) only after upstream stabilizes and a pinned release passes live smoke.
- **Hosted Concierge / `apps/web-platform/` DSH runtime (out of scope):** Explicitly excluded by operator scope and CLO PRC/unaudited-preview posture.
- **Antigravity doc-parity cleanup in `README.md` / `llms.txt.njk` (out of scope):** Tracked separately by open `Ref #11833` and `Ref #13021`; do not bundle unrelated harness doc repairs into this PR beyond ensuring DSH itself satisfies all parity gates.
- **`harness-model-map.ts` SKU mapping for DSH (parked):** Keep DSH inheriting session model initially (matching Codex/Devin/Antigravity) until provider/model slugs stabilize.

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Product

**Summary:** Flagged the active `#13980` off-ICP multi-harness soft freeze and Segment B beachhead isolation; recommended an explicit operator override placing DSH under `#6 Post-MVP / Later` badged as **Developer Preview** (pinned-version, best-effort cap), prominent first-run privacy disclosure for default-ON session-log uploads, clean install/`--check`/uninstall UX, and zero leakage onto Segment B founder surfaces.

### Legal

**Summary:** Returned a **Conditional Pass** for strictly local-only scope (`plugins/soleur/**` + docs/tests) with zero `docs/legal/*` or `TC_VERSION` edits and `soleur:gdpr-gate` not triggered, conditioned on five mandatory guardrails: trademark-safe `dsh` naming + non-endorsement notice (`BRAND_GUIDELINES.md`), prominent disclosure of DSH's default-ON session-log upload and auxiliary-task DeepSeek egress + unaudited preview disclaimer, zero outbound network fetches from Soleur scripts (preserving `privacy-policy.md` §4.1), clean-room code with zero MPL-2.0 dependency, and strict exclusion of hosted/Jikigai-keyed DeepSeek API runs.

### Engineering

**Summary:** Recommended **Option A** (thin Cordis adapter + fail-closed `dsh/cordis-host.ts` seam + canonical bash guard reuse + 70 dynamic `agent_preset`s) across 3 slices starting with a mandatory **Slice 0 live measurement gate** (`measurements.md`, AP-021) and a new rich ADR; identified critical failure modes including `user-invocable: false` Devin shims in `skills/{go,sync,help}/SKILL.md`, `AGENTS.md` pointer-index blind spot (ADR-151), linked-worktree `gitdir:` validation for `registerWritableRoot`, `SOLEUR_DSH_RUNTIME=1` in `operator-script.sh` (ADR-264), and full drift-gate pins (`components.test.ts`, `harness-parity-tree.test.ts`, `harness-tool-map.test.ts`, `pr-merge-poll.test.ts`, `.claude/hooks/dsh-dispositions.tsv`).

### Marketing

**Summary:** Required strict **Technical register** developer-surface scoping (`README.md`, `plugins/soleur/README.md`, `dsh/INSTRUCTIONS.md`, `getting-started.njk`, `llms.txt.njk`; zero Segment B offer pages or founder blog post per `segment-b-positioning-guard.test.ts` and `blog-audience-contract.test.ts`), trademark-compliant `DSH` / `"compatible with DeepSeek Harness"` naming, BSL-1.1 vs MIT license separation, Developer Preview + session-log honesty callouts, and decoupling external developer-channel announcements from the build PR.

## Capability Gaps

1. **No formal harness support-tier & sunset policy (`GA` vs `Developer Preview` vs `Paused`) (Product):** Verified via `plugins/soleur/lib/harness.ts` (`Harness` union now reaching 8 members) and `knowledge-base/product/roadmap.md` (no written tier/churn-cap rubric exists for preview harnesses). Needed to bound recurring maintenance cost for a 4-person team.
2. **No single-source supported-harness doc registry (Product / Marketing):** Verified via `README.md`, `plugins/soleur/README.md`, `plugins/soleur/docs/pages/getting-started.njk`, `plugins/soleur/docs/llms.txt.njk`, and open `Ref #11833` / `Ref #13021` (Antigravity already drifted across surfaces). Needed to eliminate manual multi-page harness list sync.
3. **No standardized local-harness privacy/telemetry disclosure contract (Product / Legal):** Verified via `knowledge-base/engineering/grok-onboarding.md` (ad-hoc single-paragraph warning) vs `plugins/soleur/opencode/INSTRUCTIONS.md` (hook caveats only). Needed so third-party harness telemetry defaults (Grok training opt-in, DSH default-ON session-log uploads) follow one uniform disclosure bar.

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.

## Next Steps

→ Proceed to `soleur:plan` using this brainstorm and `knowledge-base/project/specs/feat-dsh-harness/spec.md` to produce the phased implementation plan (Slices 0–2) and ADR.
