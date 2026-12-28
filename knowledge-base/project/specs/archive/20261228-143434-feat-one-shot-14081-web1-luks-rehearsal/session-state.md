# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-28-feat-web1-luks-rehearsal-plan.md
- Status: complete

### Errors
None

### Decisions
- Build Gate G1 Layer 2 disposable Hetzner LUKS rehearsal harness as a strictly non-mutating ("build it, do not fire it") PR per CTO Ruling Items 1–2 (`2026-12-28`).
- Place standalone Terraform root at `infra/web1-luks-rehearsal/` with R2 key `web1-luks-rehearsal/terraform.tfstate`, `.pr-plan-skip`, and verbatim `hetznercloud/hcloud` `1.63.0` lockfile hashes so `apply-web-platform-infra.yml` NEVER fires on merge.
- Ship manual-only AP-024 `.github/workflows/web1-luks-rehearsal.yml` (`preview` zero-secret, `rehearse` reviewer-gated, `teardown` `if: always()`, `teardown_only` recovery) with standalone `confirm == "REHEARSE-WEB1-LUKS"` and fail-closed `scripts/web1-luks-rehearsal-plan-shape.sh` + `tests/scripts/lib/web1-luks-rehearsal-gate.sh` pre-F volume metadata parity verifier.
- Keep Gate G2 GDPR Art. 32 personal-data restore runbook + evidence verifier as a separate sequential non-mutating follow-up PR per CTO Ruling Item 3.

## Operator Constraints
- Always use `Ref #14081` ONLY — NEVER auto-close `#14081`.
- Keep all live cloud and production mutations on strict HOLD unless explicitly authorized verbatim per command (`hr-menu-option-ack-not-prod-write-auth`).
- Zero edits to `apps/web-platform/infra/**`, `.github/workflows/apply-web-platform-infra.yml`, or legal/canonical-ledger files during HOLD.
- Zero literal production Hetzner numeric server/volume IDs, zero PII, zero real credentials in committed files (LC-02).
