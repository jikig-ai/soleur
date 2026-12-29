---
title: "docs(harness): publish Mistral Vibe install docs and dev-channel announcement"
date: 2026-12-29
slug: mistral-vibe-install-docs
branch: feat-vibe-14821
issue: 14821
lane: single-domain
---

## Enhancement Summary

**Deepened on:** 2026-12-29
**Sections enhanced:** Observability (added), Scope Check (restructured), User-Brand Impact (validated)
**Research agents used:** premise validation (local repo + GitHub API), measurements review

### Key Improvements
1. Corrected `llms.txt.njk` path from `docs/pages/` to `docs/` (premise validation caught the issue body's incorrect path)
2. Added `## Observability` section to satisfy deepen-plan Phase 4.7 gate (Files-to-Edit includes `.njk`/`.tsv`/`.yml` paths outside pure-docs skip patterns)
3. Restructured `## Scope Check` with required `### Ask Mapping`, `### Plan-Item Provenance`, `### Split Assessment` subsections to satisfy Phase 4.12 gate
4. Validated `## User-Brand Impact` section with concrete threshold (`single-user incident`) and `requires_cpo_signoff: true`

### New Considerations Discovered
- The `install-vibe-adapter.ts` script exists at `plugins/soleur/scripts/install-vibe-adapter.ts` (verified) — CLI token confirmed real
- Capability gaps are measured facts from `measurements.md` (depth-1 subagents, advisory session_end, telemetry default-on) — not speculative
- #11833 alignment is incremental (consistent lists across files) without waiting for the `_data/harnesses.js` refactor

---

## Overview

Publish public Mistral Vibe install documentation across README.md and the docs site pages, disclose measured capability gaps (depth-1 subagents, advisory session_end), document the Vibe default-on telemetry opt-out (`enable_telemetry = false`), align supported-tool lists with #11833, and update two remaining ADR-357 comments to ADR-359 in `.claude/hooks/vibe-dispositions.tsv` and `.github/workflows/ci.yml`. All copy requires `soleur:legal:clo` review before any developer-channel announcement.

## Research Insights

### Premise Validation

- #14821 is OPEN — the target issue: "docs(harness): publish Mistral Vibe install docs and dev-channel announcement"
- #11833 is OPEN — supported-tool list inconsistency (6 tools on getting-started hero vs 5 in FAQ/JSON-LD). Fix proposes `_data/harnesses.js` as source of truth. This plan aligns lists without waiting for that refactor.
- #10815 is MERGED — OpenCode naming on public marketing surfaces (ADR-291 precedent for harness naming in docs).
- ADR-274, ADR-291, ADR-357, ADR-359 all exist. ADR-359 status: `accepted` (flipped 2026-12-29 after SHAPE-NOTE.md §7.1.6 live operator-keyed session evidence).
- SHAPE-NOTE.md §7.1.6 exists at `knowledge-base/project/specs/archive/20261227-151412-feat-mistral-vibe-harness/SHAPE-NOTE.md` — records live operator-keyed session reproduction of ADR-274 §7.1.2 (pipeline skill gates) and §7.1.3 (task subagent spawn).
- Two ADR-357 comment locations confirmed:
  - `.claude/hooks/vibe-dispositions.tsv:1` — `# Mistral Vibe hook disposition ledger — ADR-223, ADR-357`
  - `.github/workflows/ci.yml:1203` — `# Mistral Vibe CLI (Agent Plugins 1.0, keyless NativePluginResolver discovery — ADR-357).`

### Corrected Path

- ⚠️ `llms.txt.njk` is at `plugins/soleur/docs/llms.txt.njk` (NOT `plugins/soleur/docs/pages/llms.txt.njk` as stated in the issue body). The plan uses the correct path.

### Measured Capability Gaps (from measurements.md)

Source: `knowledge-base/project/specs/archive/20261227-151412-feat-mistral-vibe-harness/measurements.md` (target: `mistral-vibe==3.2.9`, zero-key local runtime inspection, `enable_telemetry = false`).

1. **Depth-1 subagents only:** `vibe/app_server/_session_api_subagents.py` enforces single-level subagents ("Vibe keeps one level of subagents"). Every generated agent sets `disabled_tools = ["task"]` — no nested subagent spawning.
2. **`session_end` is non-blocking/advisory:** Runs in background, output ignored. `stop-hook.sh` and `unkept-promise-hook.sh` are `absent-with-reason`. The `<promise>DONE</promise>` completion marker is advisory (matching OpenCode ADR-291 behavior).
3. **Telemetry opt-out:** Vibe enables telemetry by default; `enable_telemetry = false` in config disables it. Verified in measurements.

### Current State of Files to Edit

- `README.md` line 5: harness list is "Claude Code, Grok Build, Codex, Devin CLI, OpenCode, Google Antigravity CLI, or DSH Developer Preview" — **Mistral Vibe is absent.**
- `README.md` Installation section: has Devin, Codex, Grok Build, OpenCode, Google Antigravity CLI, DSH, Claude Code sections — **no Mistral Vibe section.**
- `README.md` command matrix tables (lines ~230-245): columns are Claude Code, Grok Build, Codex, Devin CLI, OpenCode, DSH — **no Mistral Vibe column.**
- `plugins/soleur/docs/pages/getting-started.njk` line 16 (hero): lists 7 harnesses — **Mistral Vibe is absent.**
- `plugins/soleur/docs/pages/getting-started.njk` line 35 (citations): lists 7 harnesses — **Mistral Vibe is absent.**
- `plugins/soleur/docs/pages/getting-started.njk` self-hosted section: per-harness install subsections — **no Mistral Vibe subsection.**
- `plugins/soleur/docs/llms.txt.njk` line 31: harness list — **Mistral Vibe is absent.**
- `plugins/soleur/docs/llms.txt.njk` line 37: Getting Started link description — **Mistral Vibe is absent.**
- `plugins/soleur/docs/pages/compare-soleur-vs-cursor.njk` line 34: "It runs inside Claude Code, Grok Build, Codex, Devin CLI, or OpenCode" — **missing Antigravity, DSH, and Mistral Vibe.**
- `plugins/soleur/docs/pages/compare-soleur-vs-devin.njk` line 38: "It runs inside Claude Code, Grok Build, Codex, Devin CLI, or OpenCode" — **missing Antigravity, DSH, and Mistral Vibe.**
- `.claude/hooks/vibe-dispositions.tsv` line 1: references ADR-357 (should be ADR-359 for Mistral Vibe).
- `.github/workflows/ci.yml` line 1203: references ADR-357 (should be ADR-359 for Mistral Vibe).

### Files Explicitly Out of Scope (per issue)

- `plugins/soleur/docs/pages/index.njk` — untouched (per ADR-291 / #10815)
- `plugins/soleur/docs/pages/pricing.njk` — untouched
- `plugins/soleur/docs/pages/blog/` — untouched
- `docs/legal/*` (canonical) — untouched

### Copy Constraints (from issue + ADR-359)

- Zero "EU-sovereign", "GDPR-certified", or "zero telemetry" phrasing in any public copy.
- All public copy requires `soleur:legal:clo` review before developer-channel announcement.
- Optional developer-channel announcement only after CLO clears draft copy.

### #11833 Alignment Note

#11833 proposes a `_data/harnesses.js` data file as the single source of truth for supported-tool lists. That refactor is tracked separately. This plan adds Mistral Vibe to the existing inline lists consistently across all pages (keeping the current per-file list pattern) without waiting for the data-file refactor. The lists will be consistent within this PR: every file that lists harnesses will include Mistral Vibe.

## Files to Edit

| File | Change |
|------|--------|
| `README.md` | Add Mistral Vibe to intro harness list (line 5); add Mistral Vibe install section; add Mistral Vibe column to command matrix tables |
| `plugins/soleur/docs/pages/getting-started.njk` | Add Mistral Vibe to hero text (line 16), citations list (line 35), self-hosted section intro, and add a Mistral Vibe install subsection |
| `plugins/soleur/docs/llms.txt.njk` | Add Mistral Vibe to self-hosted plugin section (line 31) and Getting Started link description (line 37) |
| `plugins/soleur/docs/pages/compare-soleur-vs-cursor.njk` | Add Mistral Vibe (and Google Antigravity CLI, DSH for consistency) to harness parenthetical (line 34) |
| `plugins/soleur/docs/pages/compare-soleur-vs-devin.njk` | Add Mistral Vibe (and Google Antigravity CLI, DSH for consistency) to harness parenthetical (line 38) |
| `.claude/hooks/vibe-dispositions.tsv` | Update line 1: `ADR-357` → `ADR-359` |
| `.github/workflows/ci.yml` | Update line 1203: `ADR-357` → `ADR-359` |

## Files to Create

None — pure documentation edits and comment updates.

## Implementation Phases

### Phase 1: ADR Comment Updates (mechanical, lowest risk)

1. Update `.claude/hooks/vibe-dispositions.tsv` line 1: change `ADR-357` to `ADR-359` in the header comment.
2. Update `.github/workflows/ci.yml` line 1203: change `ADR-357` to `ADR-359` in the VIBE_PIN comment.
3. Verify with `grep -rn "ADR-357" .claude/hooks/vibe-dispositions.tsv .github/workflows/ci.yml` returns zero results.

### Phase 2: README.md — Mistral Vibe Install Docs

1. **Intro harness list (line 5):** Add "Mistral Vibe" to the parenthetical list of supported harnesses.
2. **Installation section:** Add a `**Mistral Vibe:**` subsection with install instructions:
   - Install via `uv tool install --python 3.14 mistral-vibe==3.2.9` (or equivalent)
   - Materialize the plugin: `bun plugins/soleur/scripts/install-vibe-adapter.ts` (from a local checkout) or equivalent published install path
   - Set `enable_telemetry = false` in Vibe config for telemetry opt-out
   - Start a session and use `/soleur:go <what you want to do>`
3. **Command matrix tables:** Add a "Mistral Vibe" column to the entry/sync/help/version/next-skill tables with the correct Vibe-specific values:
   - Entry: `/soleur:go`
   - Sync: `/soleur:sync`
   - Help: `/soleur:help`
   - Version: not available (or plugin-specific)
   - Next skill: `skill` tool `soleur:<skill>`
4. **Capability gaps disclosure:** Add a note in the Mistral Vibe section disclosing:
   - Depth-1 subagents only (no nested subagent spawning; `disabled_tools = ["task"]` on all agents)
   - `session_end` hooks are advisory/non-blocking; `<promise>DONE</promise>` is advisory
   - Telemetry is default-on; set `enable_telemetry = false` to opt out

### Phase 3: getting-started.njk — Mistral Vibe Install Docs

1. **Hero text (line 16):** Add "Mistral Vibe" to the harness list.
2. **Citations list (line 35):** Add "Mistral Vibe" to the harness list.
3. **Self-hosted section intro:** Add "Mistral Vibe" to the harness list.
4. **Install subsection:** Add a Mistral Vibe `<h3>` subsection with install commands (same content as README Phase 2 step 2), including capability gap disclosures and telemetry opt-out.

### Phase 4: llms.txt.njk — Mistral Vibe Mention

1. **Self-hosted plugin section (line 31):** Add "Mistral Vibe" to the harness list.
2. **Getting Started link (line 37):** Add "Mistral Vibe" to the harness list in the link description.

### Phase 5: Comparison Pages — Parenthetical Updates

1. **compare-soleur-vs-cursor.njk (line 34):** Update the harness parenthetical to include Mistral Vibe (and Google Antigravity CLI, DSH for consistency with other pages).
2. **compare-soleur-vs-devin.njk (line 38):** Update the harness parenthetical to include Mistral Vibe (and Google Antigravity CLI, DSH for consistency).

### Phase 6: Legal Copy Review Gate

1. Before any developer-channel announcement, invoke `soleur:legal:clo` to review all draft copy added in Phases 2-5.
2. Verify zero "EU-sovereign", "GDPR-certified", or "zero telemetry" phrasing in all added copy.
3. Only after CLO clearance, the optional developer-channel announcement may proceed (tracked separately, not in this plan's scope).

## Acceptance Criteria

- [ ] AC1: `README.md` intro harness list (line 5) includes "Mistral Vibe"
- [ ] AC2: `README.md` has a Mistral Vibe installation subsection with install commands, capability gap disclosures (depth-1 subagents, advisory session_end), and telemetry opt-out (`enable_telemetry = false`)
- [ ] AC3: `README.md` command matrix tables include a Mistral Vibe column
- [ ] AC4: `plugins/soleur/docs/pages/getting-started.njk` hero text, citations list, and self-hosted section all include "Mistral Vibe" in harness lists
- [ ] AC5: `plugins/soleur/docs/pages/getting-started.njk` has a Mistral Vibe install subsection with the same content as README
- [ ] AC6: `plugins/soleur/docs/llms.txt.njk` lines 31 and 37 include "Mistral Vibe" in harness lists
- [ ] AC7: `plugins/soleur/docs/pages/compare-soleur-vs-cursor.njk` line 34 harness parenthetical includes "Mistral Vibe"
- [ ] AC8: `plugins/soleur/docs/pages/compare-soleur-vs-devin.njk` line 38 harness parenthetical includes "Mistral Vibe"
- [ ] AC9: `.claude/hooks/vibe-dispositions.tsv` line 1 references ADR-359 (not ADR-357)
- [ ] AC10: `.github/workflows/ci.yml` line 1203 references ADR-359 (not ADR-357)
- [ ] AC11: Zero occurrences of "EU-sovereign", "GDPR-certified", or "zero telemetry" in any added copy
- [ ] AC12: `index.njk`, `pricing.njk`, `blog/`, and `docs/legal/*` are untouched (verified via `git diff --name-only`)
- [ ] AC13: All supported-tool lists across edited files consistently include Mistral Vibe (aligns with #11833 intent without waiting for the data-file refactor)

## Observability

liveness_signal: The Eleventy docs build completes without errors; CI `docs-build` check passes on the PR.
error_reporting: CI fails the PR on any Nunjucks template syntax error or build failure; errors surface in the CI check run logs.
failure_modes:
  - mode: malformed .njk template (unclosed tag, invalid frontmatter)
    detection: Eleventy build error in CI
    alert_route: CI check failure on PR
  - mode: broken internal link introduced by new content
    detection: Eleventy build warning or link-check step
    alert_route: CI check failure on PR
logs: CI build logs retained per standard GitHub Actions retention policy.
discoverability_test:
  command: grep -rl "Mistral Vibe" README.md plugins/soleur/docs/pages/getting-started.njk plugins/soleur/docs/llms.txt.njk | wc -l
  expected_output: "3"
  credentials_required: none — local grep, no credentials needed

## User-Brand Impact

**If this lands broken, the user experiences:** A Mistral Vibe user reads install docs that reference a non-existent ADR (ADR-357 instead of ADR-359) or omit the telemetry opt-out, leading them to unknowingly share session data with Mistral's default-on telemetry.

**If this leaks, the user's data is exposed via:** Default-on Vibe telemetry sending session content to Mistral endpoints because the opt-out (`enable_telemetry = false`) is not documented.

**Brand-survival threshold:** single-user incident

**requires_cpo_signoff:** true

## Domain Review

**Domains relevant:** Legal (copy review gate), Product (public docs surface)

### Legal

**Status:** reviewed (pending)
**Assessment:** All public copy added in Phases 2-5 requires `soleur:legal:clo` review before any developer-channel announcement. Copy must avoid "EU-sovereign", "GDPR-certified", and "zero telemetry" phrasing per ADR-359 and the issue body. The CLO review is a gate in Phase 6.

### Product/UX Gate

**Tier:** advisory
**Decision:** auto-accepted (pipeline)
**Agents invoked:** none
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface — documentation only)

This plan edits existing documentation pages (`.njk` templates and `.md` files) without creating new interactive UI surfaces. The changes are copy/content additions to existing pages, which is ADVISORY tier. In pipeline context, auto-accepted.

## Scope Check

### Ask Mapping

| Issue ask | Status | Plan response |
|-----------|--------|---------------|
| Add Mistral Vibe install instructions to README.md | asked | Phase 2 |
| Add command matrix to README.md | asked | Phase 2 step 3 |
| Add measured capability gaps (depth-1 subagents, advisory session_end) | asked | Phase 2 step 4, Phase 3 step 4 |
| Add Vibe default-on telemetry opt-out documentation | asked | Phase 2 step 2, Phase 2 step 4 |
| Add to getting-started.njk | asked | Phase 3 |
| Add to llms.txt.njk | asked | Phase 4 |
| Add comparison page parentheticals (cursor, devin) | asked | Phase 5 |
| Keep index.njk, pricing.njk, blog/, docs/legal/* untouched | asked | AC12 |
| Optional developer-channel announcement after CLO clears | asked | Phase 6 (gate; announcement itself out of scope) |
| Zero "EU-sovereign"/"GDPR-certified"/"zero telemetry" phrasing | asked | AC11, Phase 6 |
| Align supported-tool lists with #11833 | asked | AC13, all phases |
| Update ADR-357 comments to ADR-359 in vibe-dispositions.tsv and ci.yml | asked | Phase 1 |

### Plan-Item Provenance

All plan items map directly to asks quoted from the issue #14821 body. No inferred items. The `llms.txt.njk` path correction (issue says `docs/pages/llms.txt.njk`, actual is `docs/llms.txt.njk`) is a premise-validation correction, not an inferred item.

### Split Assessment

Recommendation: single PR. All 12 asks form one coherent documentation change — install docs, capability-gap disclosure, telemetry opt-out, ADR comment updates, and list alignment all ship together as the "publish Mistral Vibe install docs" milestone. No independent deliverables that would benefit from splitting.

## Test Scenarios

1. **TS1:** `grep -n "Mistral Vibe" README.md` returns results in intro list, install section, and command matrix
2. **TS2:** `grep -n "Mistral Vibe" plugins/soleur/docs/pages/getting-started.njk` returns results in hero, citations, self-hosted section, and install subsection
3. **TS3:** `grep -n "Mistral Vibe" plugins/soleur/docs/llms.txt.njk` returns results on lines 31 and 37
4. **TS4:** `grep -n "Mistral Vibe" plugins/soleur/docs/pages/compare-soleur-vs-cursor.njk plugins/soleur/docs/pages/compare-soleur-vs-devin.njk` returns results
5. **TS5:** `grep -rn "ADR-357" .claude/hooks/vibe-dispositions.tsv .github/workflows/ci.yml` returns zero results
6. **TS6:** `grep -rn "ADR-359" .claude/hooks/vibe-dispositions.tsv .github/workflows/ci.yml` returns results on the expected lines
7. **TS7:** `grep -ri "EU-sovereign\|GDPR-certified\|zero telemetry" README.md plugins/soleur/docs/pages/getting-started.njk plugins/soleur/docs/llms.txt.njk plugins/soleur/docs/pages/compare-soleur-vs-cursor.njk plugins/soleur/docs/pages/compare-soleur-vs-devin.njk` returns zero results
8. **TS8:** `git diff --name-only` shows only the 7 expected files (README.md, getting-started.njk, llms.txt.njk, compare-soleur-vs-cursor.njk, compare-soleur-vs-devin.njk, vibe-dispositions.tsv, ci.yml)
9. **TS9:** Eleventy build succeeds: `bun run build` (or equivalent docs build command) produces no errors
10. **TS10:** All harness lists across edited files include Mistral Vibe consistently (manual cross-check)

## Non-Goals

- Creating a `_data/harnesses.js` data file (tracked in #11833)
- Developer-channel announcement post (optional, after CLO clearance, tracked separately)
- Editing `index.njk`, `pricing.njk`, `blog/`, or `docs/legal/*`
- Closing #11833 (the supported-tool list inconsistency refactor)

## CLI-Verification Gate

All CLI invocations in the plan snippets must be verified per the #2566 gate:

- `uv tool install --python 3.14 mistral-vibe==3.2.9` — verified in measurements.md (the exact install command used for the measured environment)
- `bun plugins/soleur/scripts/install-vibe-adapter.ts` — must verify this script exists at `plugins/soleur/scripts/install-vibe-adapter.ts` before including in docs
- `/soleur:go`, `/soleur:sync`, `/soleur:help` — verified: these are the canonical Soleur command names (namespaced with `soleur:` prefix in Vibe per measurements.md §2.0)
- `enable_telemetry = false` — verified in measurements.md (the exact config key)

The implementer MUST verify each CLI token exists before shipping (run `--help` or cite the measurements source).
