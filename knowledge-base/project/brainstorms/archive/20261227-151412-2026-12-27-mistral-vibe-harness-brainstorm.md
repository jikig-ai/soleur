---
date: 2026-12-27
topic: mistral-vibe-harness
issue: 14819
lane: cross-domain
brand_survival_threshold: single-user incident
draft_pr: 14815
---

# Native Mistral Vibe (`v3.2+`) CLI Harness Adapter

## What We're Building

First-class local CLI harness support for **Mistral Vibe** (`mistralai/mistral-vibe`, `v3.2.9+`, Apache-2.0) in Soleur, matching the architecture and live-evidence support bar established for **OpenCode V2** (`ADR-291`, PR `#10571` + `#10745` + `#10815`) and **Antigravity CLI** (PR `#10362`).

This work is **decoupled** from open umbrella `#9648` (which bundled Mistral Large 4 API dogfood, BYOK web-platform provider integration, and open-weight self-hosting) and **supersedes** `#9650` (the Oct 6, 2026 deferral of TOML subagents and hooks when Vibe lacked native Agent Plugins 1.0, `SessionStart`, and documented blocking hooks).

## Verified Upstream & Repo Facts (2026-12-27)

- **Mistral Vibe `v3.2.9` (released 2026-12-23, verified from `mistralai/mistral-vibe` `main`):**
  - **Native Agent Plugins 1.0:** Discovered under `~/.vibe/plugins/<dir>/` (user scope) and `.vibe/plugins/<dir>/` (project scope, requires trusted folder). `detect_plugin_source_format()` checks `root/plugin.json` (`$schema: "https://agent-plugins.org/schemas/1.0.0/plugin.schema.json"`) before falling back to foreign formats (`.claude-plugin/plugin.json`, `.codex-plugin/plugin.json`, `opencode.json`). The foreign Claude adapter explicitly drops `agents/` as unsupported; native Agent Plugins 1.0 supports every component.
  - **Containment (`vibe/core/plugins/_paths.py`):** Every resolved file inside a plugin must satisfy `resolved_target.is_relative_to(root.resolve())` — symlinks escaping the plugin root are rejected.
  - **Plugin-bundled subagents (`ai.mistral.vibe/agents/*.toml`):** Cap 128 agents, 64 KiB each, strict Pydantic schema (`extra="forbid"`, `schema_version = 1`, `agent_type = "subagent"`, `description` `1..300` chars, `instructions` `<= 65_536` chars, `safety`, `enabled_tools`, `disabled_tools`, `tools`). Subagents are **depth-1 only** (`_session_api_subagents.py` — subagents cannot spawn nested subagents) and inherit session hooks and skills.
  - **Plugin-bundled hooks (`ai.mistral.vibe/hooks.toml`):** Cap 128 hooks, 64 KiB. Events: `session_start`, `session_end`, `pre_tool`, `post_tool`, `pre_agent`, `post_agent`, `notification`, `pre_llm`, `post_llm`. `strict = true` fails closed and blocks on `pre_tool`/`post_tool`/`pre_agent`/`pre_llm`/`post_llm` (`{"decision":"deny","reason":"..."}` on stdout, or non-zero exit). `session_end` is non-blocking. Plugin hooks run with `cwd = plugin_root`, receive `PLUGIN_ROOT` and `PLUGIN_DATA`, and get JSON on stdin carrying `cwd`, `session_id`, `hook_event_name`, `tool_name` (e.g. `file_system.bash`), `tool_call_id`, and `tool_input`.
  - **Skills:** Native plugins load `skills/<name>/SKILL.md` (NOT `commands/`), honoring `user-invocable: false` and `disable-model-invocation: true`.
  - **Built-in tools:** `bash`, `read_file`, `write_file`, `edit`, `grep`, `task`, `skill`, `todo`, `ask_user_question`, `web_fetch`, `web_search`.
  - **Programmatic CLI & telemetry:** `vibe -p` (`--output text|json|streaming`, `--auto-approve`, `--output-dir`); `enable_telemetry = true` by default (opt-out via `config.toml`).
- **Soleur repo state (`origin/main` `06f0974c78`):**
  - `Harness` union in `plugins/soleur/lib/harness.ts` has 8 members (`claude|grok|codex|devin|cursor|opencode|antigravity|unknown`).
  - Canonical corpus: **70 agents** (`<= 128` Vibe cap; max body 33,985 B `< 64 KiB`; **41 of 70** exceed Vibe's 300-char description limit, max 813 chars), **114 skills** (3 set `user-invocable: false`: `go`, `help`, `sync`, pinned by `test/components.test.ts`; 8 set `disable-model-invocation: true`).
  - Highest ADR ordinal: `ADR-355` on `origin/main`, `ADR-356` taken on `origin/feat-14799-git-data-backup-adr` → reserve **`ADR-357`**.
  - Governance: `#13980` soft freeze on new off-ICP multi-harness adapters (`knowledge-base/product/roadmap.md`), requiring a separate small roadmap PR logging a named exception (mirroring `#14518`); `#14491` D10 prohibits Jikigai-billed Mistral runs.

## User-Brand Impact

| Field | Value |
|-------|-------|
| **Artifact** | The Mistral Vibe CLI harness integration (`plugins/soleur/vibe/`, `harness.ts`, `install-vibe-adapter.ts`, `vibe-hook-bridge`, and install documentation) |
| **Vector** | Silent hook/guardrail bypass (commit-on-main, secret-scan, pre-push, or worktree safety failing open under Vibe), foreign `.claude-plugin` fallback silently dropping all 70 subagents, or publishing "supports Mistral Vibe" / "EU-sovereign" claims ahead of live-verified evidence and legal clearance |
| **Threshold** | `single-user incident` |

## Why This Approach

### Rollout Approaches Considered

1. **Approach A — Full ADR-291 two-PR rollout (Chosen):**
   - **PR 1 (`#14819`, draft `#14815`):** Dark native Vibe adapter + tests + `ADR-357` + live 4-point ADR-274 verification in `SHAPE-NOTE.md` / `measurements.md` (using the operator's own local `vibe` install and personal/non-Jikigai key). Zero public claims.
   - **Separate small roadmap PR:** Log the named `#13980` soft-freeze exception in `knowledge-base/product/roadmap.md` (mirroring `#14518`).
   - **PR 2 (`#14821`):** Public install docs, measured capability gaps, telemetry opt-out, and optional developer-channel launch copy after PR 1 reaches `ADR-357` `accepted` + `soleur:legal:clo` copy sign-off.
   - *Why chosen:* Matches the proven OpenCode `ADR-291` (`#10571` → `#10745` → `#10815`) bar, keeps public claims strictly behind live evidence and CLO review, and cleanly records the `#13980` soft-freeze exception outside the brainstorm/adapter PR.
2. **Approach B — Dark adapter only, park live verification & docs:** Lowest immediate effort, but leaves `ADR-357` indefinitely `adopting` (like Cursor `#9608`), increasing multi-harness drift without delivering a usable supported harness.
3. **Approach C — Full adapter + docs without announcement:** Drops developer-channel amplification even after paying the full live-verification and CLO-review cost.

### Packaging Architecture (CTO-Resolved)

- **Rejected Option A (root `plugins/soleur/plugin.json`):** `plugins/soleur/skills/{go,help,sync}/SKILL.md` must retain `user-invocable: false` (pinned by `test/components.test.ts` to prevent duplicate Claude Code `/` menu entries against `commands/`). Native Vibe Agent Plugins 1.0 ignores `commands/` and honors `user-invocable: false`, which would hide `/soleur:go`, `/soleur:help`, and `/soleur:sync`. Root `plugin.json` also breaks the dot-dir manifest convention (`components.test.ts`).
- **Chosen Option B (Hybrid Generated Adapter + Materializing Installer):** Commit generated `plugins/soleur/vibe/` (`plugin.json`, `INSTRUCTIONS.md`, `ai.mistral.vibe/{agents/*.toml,hooks.toml}`, hook bridge) via `scripts/sync-vibe-adapter.ts --check` (zero copied skills in git per ADR-245). `scripts/install-vibe-adapter.ts` materializes a containment-clean `~/.vibe/plugins/soleur/` (default) or `.vibe/plugins/soleur/` (`--project`) bundle copying canonical `skills/` (flipping `user-invocable: true` on materialized `go`/`help`/`sync`), `hooks/`, and generated `vibe/` files inside `root.resolve()`, with stale-install detection and refresh (`#14189`).

## Key Decisions

| Decision | Choice | Rationale |
|----------|--------|-----------|
| Scope boundary | Local CLI harness adapter only (`#14819`); decoupled from `#9648`, supersedes `#9650` | Keeps zero Jikigai sub-processor / BYOK / web-platform blast radius (`#14491` D10); leverages Vibe `v3.2.9` native plugins, subagents, and blocking hooks. |
| Packaging | Hybrid Option B: generated `plugins/soleur/vibe/` + `install-vibe-adapter.ts` materializer | Preserves `user-invocable: false` on canonical `skills/{go,help,sync}/SKILL.md`, satisfies `_paths.py` containment, and avoids copied skill trees in git (ADR-245). |
| Hook integration | Single `vibe-hook-bridge` dispatcher + `.claude/hooks/vibe-dispositions.tsv` (ADR-223) | Isolates Vibe protocol differences (`cwd = plugin_root`, `file_system.bash`, `strict = true` deny JSON, ADR-165 no-`ask`) without mutating canonical Claude hooks. `session_end` is non-blocking → `<promise>DONE</promise>` advisory (ADR-291). |
| Subagent generation | Generate all 70 `ai.mistral.vibe/agents/*.toml` with `disabled_tools = ["task"]` and compacted `description <= 300` chars | Fits Vibe's 128-agent / 64 KiB caps; enforces depth-1 constraint explicitly; avoids 41/70 schema validation errors on long descriptions (max 813 chars). |
| Detection (`detectHarness`) | Defer env-var lock until live measurement on real `vibe` `bash` tool call; never key on `VIBE_HOME` | `VIBE_HOME` can be set in shell profiles and shadow other harnesses (`harness.ts`, ADR-274). |
| Live verification credentials | Operator personal account/key or local/non-Jikigai provider ONLY | Hard CLO boundary (`#14491` D10): Jikigai-billed Mistral runs are prohibited without prior Art. 28 / Chapter V / Art. 30 onboarding. |
| Public claims & legal docs | Zero public claims in PR 1; PR 2 (`#14821`) gated on 4-point ADR-274 `SHAPE-NOTE.md` + CLO copy sign-off; canonical legal docs untouched | Follows ADR-291 / `#10815` precedent; zero `"EU-sovereign"` or `"zero telemetry"` claims; disclose Vibe's `enable_telemetry = true` default + opt-out. |
| ADR ordinal | Reserve `ADR-357` (`adopting` → `accepted` on live bar) | `ADR-355` is highest on `origin/main`; `ADR-356` is taken on `origin/feat-14799-git-data-backup-adr`. |
| Governance & Productize | Separate roadmap PR for `#13980` soft-freeze exception; Productize Candidate: `new-harness-adapter` checklist already tracked in `#9609` | Honors Phase 0.25 rule (never edit `roadmap.md` inside a brainstorm PR) and avoids duplicating `#9609`. |

## Open Questions

- **Live `vibe` `bash` environment marker:** What exact env var (if any) does Mistral Vibe `v3.2.9` inject into `bash` tool subprocesses? Must be measured on a real local `vibe` install in plan/work Phase 0 before locking `detectHarness()` (fallback: explicit `process.title`/`argv` or session-start exported marker — never `VIBE_HOME`).
- **Live slash invocation syntax & built-in collisions:** Confirm in a live `vibe` `v3.2.9` session whether materialized plugin skills appear as `/soleur:go` vs `/go` (and how Vibe's built-in `/help` interacts with `soleur:help` — recall `vibe:vibe` SKILL.md notes built-ins win on bare names while plugin skills show `plugin:name`).
- **Live `pre_tool` `ask` semantics:** Confirm on live `vibe` `v3.2.9` whether `pre_tool` supports an interactive `ask` decision or is 2-state (`continue` / `deny`) only; if 2-state, apply ADR-165 fail-closed mapping and mark `operator-stage-approval.sh` `absent-with-reason` in `vibe-dispositions.tsv`.
- **Model tier map (`harness-model-map.ts`):** Decide in planning whether `"vibe"` defaults to `"inherit"` (recommended initially, avoiding syncing 7 workflow `.js` blocks until model names stabilize) or defines an explicit Mistral tier map.
- **`#13980` soft-freeze exception PR:** Sequence the small `knowledge-base/product/roadmap.md` exception PR ahead of PR 1 merge (mirroring `#14518`).

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Product

**Summary:** Secondary developer surface (`Post-MVP / Later` milestone, off Phase 4 Segment B critical path). Worst single-user failure is silent guardrail bypass or foreign `.claude-plugin` fallback dropping all 70 subagents; requires logging an explicit `#13980` soft-freeze exception in `roadmap.md` (separate PR, like `#14518`), defaulting to one-command `~/.vibe/plugins/soleur/` install with telemetry opt-out notice, and gating all public claims behind the 4-point live ADR-274 bar, CLO review, and `#11833` (`L36`).

### Legal

**Summary:** Local CLI adapter with zero Jikigai-held Mistral credentials and zero Jikigai-run sessions creates no new sub-processor, does not trigger `soleur:gdpr-gate`, and requires no precondition edits to canonical `docs/legal/*` (ADR-291 / `#10815` precedent). Hard boundary: Jikigai-billed Mistral runs remain prohibited under `#14491` D10 (even for dev/CI verification). Public claims require 4-point live evidence + CLO copy sign-off; `"EU-sovereign"` and `"zero telemetry"` claims are prohibited; document Vibe's default `enable_telemetry = true` opt-out. Apache-2.0 is compatible with BSL-1.1 (author configs independently with zero vendored code).

### Engineering

**Summary:** Medium–large effort (3–5 days including live CLI measurement). Option A (root `plugins/soleur/plugin.json`) fails because `skills/{go,help,sync}/SKILL.md` require `user-invocable: false` on Claude Code while native Vibe ignores `commands/`; Option B (generated `plugins/soleur/vibe/` + `install-vibe-adapter.ts` materializer) satisfies `_paths.py` containment and ADR-245. Requires `vibe-hook-bridge` (cwd fix, tool-name normalization, `strict = true` deny JSON), `.claude/hooks/vibe-dispositions.tsv` (ADR-223), 70 generated subagent TOMLs with deterministic `<= 300`-char description compaction and `disabled_tools = ["task"]`, full `Harness` union sweep (`harness.ts`, sibling libs, `emit-decision.sh`, `seat-liveness.sh`, `operator-script.sh`, `go.md`, `help.md`, CI `harness-discovery` pinned to `v3.2.9`), and `ADR-357`.

### Marketing

**Summary:** Keep `README.md`, `plugins/soleur/docs/`, `docs/legal/`, and `blog/` completely untouched in PR 1. Once the 4-point live bar and CLO copy sign-off pass, PR 2 (`#14821`) updates `README.md`, `getting-started.njk`, `llms.txt.njk`, and comparison parentheticals with install steps and measured capability gaps (keeping Segment B primary pages `index.njk`/`pricing.njk` and legal canonicals untouched), plus optional technical developer-channel launch copy (GitHub/Discord/X/Bluesky, no founder blog, no `"EU-sovereign"` or legacy `"8 departments"` framing).

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.

## Next Steps

→ Use `soleur:plan` (rendered per active harness) to produce the implementation plan, live-measurement phase, and `tasks.md` for `#14819`.
