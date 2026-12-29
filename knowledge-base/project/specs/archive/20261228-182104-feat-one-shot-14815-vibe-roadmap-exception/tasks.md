---
feature: feat-one-shot-14815-vibe-roadmap-exception
issue: 14819
lane: docs
plan: knowledge-base/project/plans/2026-12-28-docs-mistral-vibe-roadmap-soft-freeze-exception-plan.md
---

# Tasks: Record Mistral Vibe `#13980` Roadmap Soft-Freeze Exception

Rulings: `decision-challenges.md` in this folder. Target file: `knowledge-base/product/roadmap.md` only.

## 1. Edit `knowledge-base/product/roadmap.md`

- [x] 1.1 Update YAML frontmatter `last_updated: 2026-12-28` (keep `last_reviewed: 2026-12-25` unchanged).
- [x] 1.2 Add the `2026-12-28` named `#13980` soft-freeze exception sub-bullet under `### Program Governance (Reconciliation 2026-12-11)` → `- **Soft freeze:**`, directly below the `2026-12-21` `#14404` sub-bullet.
- [x] 1.3 Append the `L47` / `#14819` / `#14821` cross-reference to the `| Post-MVP / Later |` row in `## Current State (2026-12-12)` without introducing any frozen open/closed count.
- [x] 1.4 Append row `L47` (`P3`, `#14819` / `#14821`, dark-launched `PR #14815`, `ADR-359` `adopting`, zero public claims, zero Jikigai-billed Mistral credentials/runs per `#14491` D10, and all four `#14821` unblock gates) to `### Post-MVP / Later` immediately after `L46`.
- [x] 1.5 Append the `2026-12-28` provenance note inside the closing italic `*Generated: ...*` footer paragraph.

## 2. Verify

- [x] 2.1 Run `bash scripts/markdown-lint.sh knowledge-base/product/roadmap.md` and confirm exit `0` (`clean`).
- [x] 2.2 Run `bash plugins/soleur/skills/product-roadmap/scripts/roadmap-reconcile.sh validate` and confirm exit `0` (`roadmap-validate: clean`).
- [x] 2.3 Run `bash plugins/soleur/test/roadmap-reconcile.test.sh` and `bash scripts/test-all.sh --affected` and confirm exit `0`.
- [x] 2.4 Verify scope via `git diff --stat origin/main...HEAD` — zero edits to `README.md`, `plugins/soleur/docs/**`, `docs/legal/**`, `ADR-359`, or `### Phase 4: Validate + Scale`.

## 3. Review & Ship

- [x] 3.1 Run `soleur:review` (risk tier `none`, single-file governance docs).
- [ ] 3.2 Run `soleur:ship` (archives plan + spec directory under `knowledge-base/project/{plans,specs}/archive/`, updates PR `#14887` body with `Refs #14815, #14819, #14821, #13980, #14491, #11833` — no auto-close keywords).
