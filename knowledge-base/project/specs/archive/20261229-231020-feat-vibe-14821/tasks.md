# Tasks — feat-vibe-14821

Derived from `knowledge-base/project/plans/2026-12-29-docs-mistral-vibe-install-docs-plan.md`.

## Phase 1: ADR Comment Updates

- [ ] 1.1 Update `.claude/hooks/vibe-dispositions.tsv` line 1: `ADR-357` → `ADR-359`
- [ ] 1.2 Update `.github/workflows/ci.yml` line 1203: `ADR-357` → `ADR-359`
- [ ] 1.3 Verify: `grep -rn "ADR-357" .claude/hooks/vibe-dispositions.tsv .github/workflows/ci.yml` returns zero results

## Phase 2: README.md — Mistral Vibe Install Docs

- [ ] 2.1 Add "Mistral Vibe" to intro harness list (line 5)
- [ ] 2.2 Add `**Mistral Vibe:**` installation subsection with:
  - [ ] 2.2.1 Install command: `uv tool install --python 3.14 mistral-vibe==3.2.9`
  - [ ] 2.2.2 Materialize plugin: `bun plugins/soleur/scripts/install-vibe-adapter.ts`
  - [ ] 2.2.3 Telemetry opt-out: `enable_telemetry = false`
  - [ ] 2.2.4 Usage: `/soleur:go <what you want to do>`
- [ ] 2.3 Add "Mistral Vibe" column to command matrix tables (entry/sync/help/version/next-skill)
- [ ] 2.4 Add capability gap disclosures in Mistral Vibe section:
  - [ ] 2.4.1 Depth-1 subagents only (`disabled_tools = ["task"]`)
  - [ ] 2.4.2 `session_end` advisory/non-blocking; `<promise>DONE</promise>` advisory
  - [ ] 2.4.3 Telemetry default-on; opt out with `enable_telemetry = false`

## Phase 3: getting-started.njk — Mistral Vibe Install Docs

- [ ] 3.1 Add "Mistral Vibe" to hero text harness list (line 16)
- [ ] 3.2 Add "Mistral Vibe" to citations list harness list (line 35)
- [ ] 3.3 Add "Mistral Vibe" to self-hosted section intro harness list
- [ ] 3.4 Add Mistral Vibe `<h3>` install subsection (same content as README Phase 2)

## Phase 4: llms.txt.njk — Mistral Vibe Mention

- [ ] 4.1 Add "Mistral Vibe" to self-hosted plugin section harness list (line 31)
- [ ] 4.2 Add "Mistral Vibe" to Getting Started link description (line 37)

## Phase 5: Comparison Pages — Parenthetical Updates

- [ ] 5.1 Update `compare-soleur-vs-cursor.njk` line 34 harness parenthetical to include Mistral Vibe
- [ ] 5.2 Update `compare-soleur-vs-devin.njk` line 38 harness parenthetical to include Mistral Vibe

## Phase 6: Legal Copy Review Gate

- [ ] 6.1 Invoke `soleur:legal:clo` to review all draft copy from Phases 2-5
- [ ] 6.2 Verify zero "EU-sovereign", "GDPR-certified", or "zero telemetry" phrasing
- [ ] 6.3 (Optional, out of scope) Developer-channel announcement after CLO clearance

## Verification

- [ ] V1: Run all Test Scenarios TS1-TS10 from the plan
- [ ] V2: Eleventy docs build succeeds without errors
- [ ] V3: `git diff --name-only` shows only the 7 expected files
- [ ] V4: Cross-check all harness lists consistently include Mistral Vibe
