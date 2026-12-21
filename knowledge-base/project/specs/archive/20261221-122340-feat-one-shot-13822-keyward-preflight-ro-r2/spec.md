---
title: "keyward preflight: read the state bucket with a read-only R2 token, not the privileged write keys"
branch: feat-one-shot-13822-keyward-preflight-ro-r2
issue: 13822
date: 2026-12-21
lane: cross-domain
status: planned
plan: knowledge-base/project/plans/2026-12-21-feat-keyward-preflight-readonly-r2-token-plan.md
---

# Feature Specification: keyward preflight read-only R2 state credentials (#13822)

## Summary

Switch `keyward-admin preflight`'s Guard 6 state check from Tier-B write-capable R2 credentials (`soleur-infra-privileged/prd` `TF_STATE_AWS_ACCESS_KEY_ID` / `TF_STATE_AWS_SECRET_ACCESS_KEY`) to the existing Tier-A bucket-scoped Object Read R2 credentials (`soleur/prd_terraform` `AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY`), keep `deploy` on Tier-B `TF_STATE_AWS_*`, enforce the split via static tuple census and behavioral routing tests, and update `HELP`, `apps/keyward/README.md`, and `ADR-341`.

## Functional Requirements

- **FR-1 (Tier-A preflight state credential reader):** `apps/keyward/bin/keyward-admin.ts` defines `preflightStateCreds(get: DopplerGet)` reading `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` from Doppler `soleur/prd_terraform`. `preflightCore` calls `preflightStateCreds(d.dopplerGet)` and never queries `soleur-infra-privileged/prd`.
- **FR-2 (Tier-B deploy credential preservation):** `deployCore` continues calling `stateCreds(d.dopplerGet)` (`soleur-infra-privileged/prd` `TF_STATE_AWS_ACCESS_KEY_ID` / `TF_STATE_AWS_SECRET_ACCESS_KEY`) and passes that single write-capable pair to `stateGuard`, `recheckState`, `applyWithRepin`, and `terraform` `env` (CTO Ruling `T3`).
- **FR-3 (Static Doppler tuple census):** `apps/keyward/worker/test/account-census.test.js` updates `ALLOWED_DOPPLER[ADMIN]` to include `AWS_ACCESS_KEY_ID` and `AWS_SECRET_ACCESS_KEY` and adds `dopplerTuples` + `ALLOWED_DOPPLER_TUPLES` enforcing exact `(project, config, name)` triples across both comment-stripped code and raw source across all `SURFACES` (CTO Ruling `T2`).
- **FR-4 (Behavioral credential-routing tests):** `apps/keyward/worker/test/admin-cli.test.js` verifies end-to-end that `preflightCore` reads only `soleur/prd_terraform` (succeeding even when `soleur-infra-privileged` throws `Unmeasured`, failing as `unmeasured` exit 2 when `soleur/prd_terraform` `AWS_*` is unreadable) and passes Tier-A values to `store`, while `deployCore` passes Tier-B `TF_STATE_AWS_*` to `store` and `terraform` (CTO Ruling `T2`).
- **FR-5 (Documentation & ADR-341 closure):** `HELP` (`apps/keyward/bin/keyward-admin.ts`), `apps/keyward/README.md`, and `ADR-341` (`amended_by`, E2 superseded note, and `## Amendment 2026-12-21`) reflect the Tier-A read-only source and state the remaining honest residuals without overclaiming prefix-level scoping or Terraform-managed R2 tokens.

## Non-Functional Requirements

- **Security (least privilege, NFR-041):** Agent-run `preflight` holds zero write-capable R2 credentials and requires zero access to Tier-B `soleur-infra-privileged/prd`.
- **Zero production mutation:** No Terraform configuration under `apps/keyward/infra/` or `apps/web-platform/infra/` is edited; no infrastructure apply or new token minting is needed.
- **Fail-closed error handling:** Any unreadable `soleur/prd_terraform` `AWS_*` secret yields `state.status: "unmeasured"` and exit `2` with zero fallback to `soleur-infra-privileged/prd`.

## Out of Scope

- Creating a second, duplicate Object Read R2 token or a new Doppler project (rejected by CTO Ruling `T1`).
- Attempting to mint a Terraform-managed R2 token in `apps/keyward/infra` or `apps/web-platform/infra` (structurally blocked; CTO Ruling `T1`, `ADR-130`, `ADR-241 D3`, Guard 3).
- Splitting `deployCore`'s state guard credentials from Terraform's backend credentials (rejected by CTO Ruling `T3`).
- Addressing `#14341` (`keyward-custody-audit.sh` follow-ups).
