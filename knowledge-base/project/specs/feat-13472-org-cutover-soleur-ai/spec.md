---
feature: 13472-org-cutover-soleur-ai
status: planned
lane: cross-domain
brand_survival_threshold: single-user incident
issue: 13472
epic: 13478
branch: feat-13472-org-cutover-soleur-ai
plan: knowledge-base/project/plans/2026-12-04-chore-phase-b-org-cutover-soleur-ai-plan.md
brainstorm: knowledge-base/project/brainstorms/archive/20261203-190541-2026-12-03-org-migration-soleur-ai-brainstorm.md
created: 2026-12-04
---

# Feature: Phase B Org Cutover PR (`jikig-ai` → `soleur-ai`, Issue `#13472`)

## Summary

Pre-staged atomic Draft PR (`#13472`, under Epic `#13478`) flipping Soleur's three Terraform `provider "github"` roots, seven live `soleur-infra` installation-ID workflow/script sites (`166065653` → `188937241`), repository guards, all five OCI/GHCR/Zot pipelines (with live-first non-starving dual-org Zot mirroring per ADR-340 Option C), the `soleur-marketplace` manifest and validation/drift/canary/policy guards, Day-0 public conversion/manifest/Eleventy core data surfaces, `.github/FUNDING.yml`, `@soleur/opencode` npm OIDC package metadata, and `ADR-340`/`ADR-285`/C4 `model.c4` architecture records from `jikig-ai` to lowercase `soleur-ai`.

## Authoritative Plan

See `knowledge-base/project/plans/2026-12-04-chore-phase-b-org-cutover-soleur-ai-plan.md` for all binding CTO rulings, CPO plan-time sign-off conditions, Infrastructure (IaC), Encryption Posture, Guard Contract, Scope Check, Acceptance Criteria (AC1–AC7), Test Scenarios (TS1–TS8), and the `#13473` Cutover Handoff Contract.
