---
title: Record Mistral Vibe #13980 roadmap soft-freeze exception
type: docs
date: 2026-12-28
slug: docs-mistral-vibe-roadmap-soft-freeze-exception
branch: feat-one-shot-14815-vibe-roadmap-exception
issue: 14819
priority: p3-low
domain: product
brand_survival_threshold: none
requires_cpo_signoff: false
---

# Record Mistral Vibe `#13980` Roadmap Soft-Freeze Exception

Record the named `#13980` soft-freeze exception for PR `#14815` (native Mistral Vibe `v3.2.9+` Agent Plugins 1.0 local CLI harness adapter, closing `#14819`, `ADR-359` `adopting`, follow-up `#14821`) in `knowledge-base/product/roadmap.md`, mirroring precedent PR `#14518` (`#14404`).

## Context & Verified Ground Truth

- **Precedent (`#14518`, merged 2026-12-21, `5463e352f4`, `Reviewed-Risk-Tier: none`):** Logged the `#14404` named `#13980` soft-freeze exception in a standalone single-file `knowledge-base/product/roadmap.md` PR by updating three sections: (1) a nested sub-bullet under `### Program Governance (Reconciliation 2026-12-11)` → `- **Soft freeze:**`, (2) a cross-reference in the corresponding `## Current State` table row, and (3) a row in the corresponding phase/backlog table.
- **Adapter PR (`#14815`, merged 2026-12-28T14:43:44Z, `467387cfd0`):** `feat(vibe): add native Mistral Vibe v3.2+ CLI harness adapter`, closed `#14819` (`priority/p3-low`, `domain/engineering`, `type/feature`). Landed dark with zero public support claims (`README.md`, `plugins/soleur/docs/`, and `docs/legal/` untouched) and zero Jikigai-billed Mistral credentials or runs (`#14491` D10).
- **Architecture record (`ADR-359`):** `knowledge-base/engineering/architecture/decisions/ADR-359-add-a-mistral-vibe-plugin-adapter.md` is in **`adopting`** status (not `accepted`). It supersedes `#9650` (October 2026 skills-only deferral) and stays strictly decoupled from `#9648` (Mistral Large 4 API dogfood / BYOK web-platform provider / open-weight self-hosting).
- **Follow-up issue (`#14821`, `OPEN`, `priority/p3-low`, milestone `Post-MVP / Later`):** `docs(harness): publish Mistral Vibe install docs and dev-channel announcement`. Explicitly blocked on:
  1. Live operator-keyed (non-Jikigai-billed, per `#14491` D10) `SHAPE-NOTE.md` §7.1.6 capture reproducing the two substituted ADR-274 points (§7.1.2 live pipeline skill gates and §7.1.3 live `task` subagent spawn; `knowledge-base/project/specs/archive/20261227-151412-feat-mistral-vibe-harness/SHAPE-NOTE.md`),
  2. `ADR-359` flipping from `adopting` to `accepted`,
  3. `soleur:legal:clo` copy sign-off (French *Code de la consommation* Art. L.121-2; zero `"EU-sovereign"`, `"GDPR-certified"`, or `"zero telemetry"` phrasing; default-on `enable_telemetry = false` opt-out and measured capability gaps disclosed), and
  4. Supported-tool list alignment with `#11833` (`L36`).
- **Governance & lint invariants checked:**
  - `scripts/markdown-lint.sh knowledge-base/product/roadmap.md` currently passes clean (`0` errors).
  - `plugins/soleur/skills/product-roadmap/scripts/roadmap-reconcile.sh validate` currently passes clean (`roadmap-validate: clean — Current State counts match GitHub milestones.`). `extract_phase_counts` only parses `| Phase N (...) |` rows with `X open, Y closed` counts; the `Post-MVP / Later` row intentionally carries no frozen count and must remain count-free.
  - Affected test consumers recorded in `scripts/test-affected-kb-consumers.baseline.txt`: `plugins/soleur/test/roadmap-reconcile.test.sh`, `plugins/soleur/test/fixture-env-adoption.test.sh`, `plugins/soleur/test/real-sdk-ask-probe-workflow.test.sh`, `.claude/hooks/pre-merge-rebase-parity.test.sh`.

## User-Brand Impact

- **If this lands broken, the user experiences:** None directly — `knowledge-base/product/roadmap.md` is an internal product-governance document not published to `soleur.ai`, `app.soleur.ai`, or `README.md`. A broken internal entry would only misstate governance status to internal agents or operators (e.g., falsely implying Mistral Vibe is publicly supported or on the Phase 4 Segment B critical path).
- **If this leaks, the user's data / workflow / money is exposed via:** None — the diff adds internal governance prose referencing public GitHub issue/PR numbers and `ADR-359`, with zero credentials, zero customer data, zero runtime behavior changes, and zero public claims.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** Internal governance-only documentation edit mirroring PR `#14518` (`Reviewed-Risk-Tier: none`), with zero public support claims and zero runtime, legal, or billing surface changes; a defect cannot cause a single-user product incident.

## Observability

Pure-docs internal governance change (`knowledge-base/product/roadmap.md` only); no production runtime, infrastructure, or telemetry surface is touched. Skipped per plan Phase 2.9.

## Non-Goals

- **No public documentation edits:** Do NOT touch `README.md`, `plugins/soleur/docs/**`, `llms.txt.njk`, or marketing distribution files (owned by blocked follow-up `#14821`).
- **No `ADR-359` status flip:** `ADR-359` stays `adopting` until live operator-keyed `SHAPE-NOTE.md` §7.1.6 evidence lands.
- **No legal document edits:** Do NOT touch `docs/legal/**` or `knowledge-base/legal/**` (zero Jikigai-held Mistral credentials or runs per `#14491` D10).
- **No Phase 4 Segment B table row:** Mistral Vibe is a secondary local CLI harness surface off the Phase 4 Segment B critical path (unlike `#14404` hosted OpenCode onboarding in row `4.4a`); it belongs exclusively in `Post-MVP / Later` (`L47`), not in `### Phase 4: Validate + Scale`.
- **No `last_reviewed` bump or full CPO weekly audit:** Keep `last_reviewed: 2026-12-25` unchanged (per `L35` freshness honesty) and do not modify unrelated roadmap rows or frozen milestone counts.
- **No auto-close keywords for `#14819` or `#14821`:** `#14819` is already closed by PR `#14815`, and `#14821` remains open until its blockers clear. Use `Refs #14815, #14819, #14821, #13980, #14491, #11833` in the PR body.

## Exact Changes to `knowledge-base/product/roadmap.md`

Only `knowledge-base/product/roadmap.md` is edited during implementation (5 targeted anchors):

### 1. Frontmatter `last_updated` (anchor: YAML frontmatter at top of file)

Update `last_updated` from `2026-12-25` to `2026-12-28`. Keep `last_reviewed: 2026-12-25` unchanged.

```yaml
last_updated: 2026-12-28
last_reviewed: 2026-12-25
```

### 2. Program Governance soft-freeze sub-bullet (anchor: `### Program Governance (Reconciliation 2026-12-11)` → immediately after the `2026-12-21, [#14404]` sub-bullet)

Add one 2-space-indented nested sub-bullet under `- **Soft freeze:**`:

```markdown
  - **Named soft-freeze exception (2026-12-28, [#14819](https://github.com/jikig-ai/soleur/issues/14819) / PR [#14815](https://github.com/jikig-ai/soleur/pull/14815), follow-up [#14821](https://github.com/jikig-ai/soleur/issues/14821)):** Native Mistral Vibe (`v3.2.9+`, Agent Plugins 1.0) local CLI harness adapter is an explicit operator-approved, CTO-owned (`priority/p3-low`, secondary local CLI surface off the Phase 4 Segment B critical path, tracked in Post-MVP / Later `L47`) exception linked to `#13980`. PR `#14815` merged dark on 2026-12-28 (`ADR-359` `adopting`, superseding `#9650` and decoupled from `#9648`) with **zero public support claims** and **zero Jikigai-billed Mistral credentials or runs** (`#14491` D10). Public install docs and dev-channel announcement remain gated in [#14821](https://github.com/jikig-ai/soleur/issues/14821) on live operator-keyed `SHAPE-NOTE.md` §7.1.6 capture (reproducing substituted §7.1.2/§7.1.3 points), `ADR-359` flipping to `accepted`, `soleur:legal:clo` copy sign-off, and supported-tool list alignment with [#11833](https://github.com/jikig-ai/soleur/issues/11833) (`L36`).
```

### 3. Current State `Post-MVP / Later` cross-reference (anchor: `## Current State (2026-12-12)` → `| Post-MVP / Later |` row)

Append the `L47` exception cross-reference to the existing parenthetical without introducing any frozen issue counts:

```markdown
| Post-MVP / Later | counts are not frozen here — derive them from the milestone itself: `gh api repos/jikig-ai/soleur/milestones --paginate -q '.[] | select(.title=="Post-MVP / Later") | "open=\(.open_issues) closed=\(.closed_issues)"'`. (Includes parked Phase 2+ CaaS items, secondary site refresh `#14001`, and named `#13980` soft-freeze exception **L47 / [#14819](https://github.com/jikig-ai/soleur/issues/14819) / [#14821](https://github.com/jikig-ai/soleur/issues/14821)** for the dark-launch Mistral Vibe CLI harness adapter.) |
```

### 4. `### Post-MVP / Later` table row `L47` (anchor: immediately after row `| L46 |`)

Add row `L47` matching the 5-column table schema (`| # | Item | Priority | Issue | Status |`) and `priority/p3-low` (`P3`) GitHub labels on `#14819` and `#14821`:

```markdown
| L47 | Native Mistral Vibe (`v3.2.9+`, Agent Plugins 1.0) local CLI harness adapter *(named `#13980` soft-freeze exception, CTO-owned, secondary local CLI surface off Phase 4 Segment B critical path; supersedes `#9650`, decoupled from `#9648`)* — PR [#14815](https://github.com/jikig-ai/soleur/pull/14815) landed dark (`ADR-359` `adopting`) with zero public support claims and zero Jikigai-billed Mistral credentials/runs (`#14491` D10); public docs & dev-channel announcement ([#14821](https://github.com/jikig-ai/soleur/issues/14821)) blocked on live operator-keyed `SHAPE-NOTE.md` §7.1.6 capture (§7.1.2/§7.1.3), `ADR-359` `accepted`, `soleur:legal:clo` copy sign-off, and [#11833](https://github.com/jikig-ai/soleur/issues/11833) (`L36`) alignment | P3 | [#14819](https://github.com/jikig-ai/soleur/issues/14819), [#14821](https://github.com/jikig-ai/soleur/issues/14821) | Dark-launched (PR [#14815](https://github.com/jikig-ai/soleur/pull/14815) merged 2026-12-28; `ADR-359` `adopting`; [#14821](https://github.com/jikig-ai/soleur/issues/14821) blocked) |
```

### 5. Provenance footer note (anchor: closing italic `*Generated: 2026-03-23. ...*` line at EOF)

Append one provenance sentence inside the existing closing `*...*` block (no internal `*` characters):

```markdown
... BYOK model void for Segment B). Named #13980 soft-freeze exception recorded 2026-12-28: Mistral Vibe v3.2.9+ local CLI harness adapter (PR #14815 merged dark, tracked in #14819, ADR-359 adopting, zero public claims, zero Jikigai-billed Mistral credentials/runs per #14491 D10; follow-up #14821 tracked in Post-MVP / Later row L47).*
```

## Acceptance Criteria

- [ ] `knowledge-base/product/roadmap.md` is the sole product/KB content file edited (aside from archived planning/spec artifacts under `knowledge-base/project/{plans,specs}/`).
- [ ] Frontmatter sets `last_updated: 2026-12-28` while preserving `last_reviewed: 2026-12-25`.
- [ ] `### Program Governance (Reconciliation 2026-12-11)` → `- **Soft freeze:**` carries the named `2026-12-28` exception sub-bullet linking `#14819`, PR `#14815`, `#14821`, `#13980`, `ADR-359` (`adopting`), `#14491` D10, `SHAPE-NOTE.md` §7.1.6, `soleur:legal:clo`, and `#11833` (`L36`).
- [ ] `## Current State (2026-12-12)` → `| Post-MVP / Later |` cross-references `L47` / `#14819` / `#14821` without adding any frozen `X open, Y closed` count.
- [ ] `### Post-MVP / Later` contains row `L47` with priority `P3`, issues `#14819` and `#14821`, dark-launch status (`PR #14815` merged `2026-12-28`, `ADR-359` `adopting`), zero public claims, zero Jikigai-billed Mistral credentials/runs (`#14491` D10), and all four `#14821` unblock gates named verbatim.
- [ ] The provenance footer line appends the `2026-12-28` `#13980` soft-freeze exception entry with valid closing italics.
- [ ] Zero edits to `README.md`, `plugins/soleur/docs/**`, `docs/legal/**`, `ADR-359`, or `### Phase 4: Validate + Scale`.
- [ ] `bash scripts/markdown-lint.sh knowledge-base/product/roadmap.md` exits `0` (`clean`).
- [ ] `bash plugins/soleur/skills/product-roadmap/scripts/roadmap-reconcile.sh validate` exits `0` (`roadmap-validate: clean`).
- [ ] Affected test suites (`bash plugins/soleur/test/roadmap-reconcile.test.sh` and `bash scripts/test-all.sh --affected`) exit `0`.

## Test Scenarios

1. **Markdown lint gate:** Run `bash scripts/markdown-lint.sh knowledge-base/product/roadmap.md` → exits `0` with `1 file(s) clean.` (verifies list indentation, table syntax, emphasis balance in footer, and clean MD rules).
2. **Roadmap reconcile validate:** Run `bash plugins/soleur/skills/product-roadmap/scripts/roadmap-reconcile.sh validate` → exits `0` with `roadmap-validate: clean — Current State counts match GitHub milestones.` (verifies `## Current State` table formatting and no spurious frozen counts).
3. **Roadmap reconcile unit suite:** Run `bash plugins/soleur/test/roadmap-reconcile.test.sh` → exits `0` with all assertions passing.
4. **Affected test runner:** Run `bash scripts/test-all.sh --affected` → exits `0` with all suites selected for `knowledge-base/product/roadmap.md` green.
5. **Scope & negative assertions:** Run `git diff --name-only origin/main...HEAD` and verify zero files outside `knowledge-base/product/roadmap.md` and `knowledge-base/project/{plans,specs}/` are modified, and grep `knowledge-base/product/roadmap.md` to confirm `### Phase 4: Validate + Scale` contains no Mistral Vibe row, `ADR-359` is described strictly as `adopting`, and `#14821` lists all four unblock gates.
