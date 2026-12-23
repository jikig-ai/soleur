# Runbook: Hosted OpenCode Scratch-Only Replacement & Rollback Rehearsal (`W21`/`W22`)

- **Owner:** Infrastructure Engineering
- **Status:** Stage-2 PR C — **SCRATCH REHEARSAL ONLY; NOT PRODUCTION PROOF** (`D5` production verification remains separately gated under `OD-13`; all independent `W45` strict-boot artifacts remain excluded to future `W45-NNNN`).
- **Observability Layer Citation:** Layer 4 (`apps/web-platform/infra/scripts/fresh-host-boot-trail.sh`, `apps/web-platform/infra/cron-egress-enforce-probe.sh`).

## Rehearsal Boundaries

- Rehearsals run strictly against ephemeral scratch hosts or local test harnesses — never live production `web-1` or `web-2`, and never SSH into production (`hr-no-ssh-fallback-in-runbooks`).
- Report-only strict boot checks (`BOOT_TRAIL_STRICT=1`) record and alert only; they **never** drain, block, or remove a serving host from rotation.
- Flag-off rollback (`FLAG_OPENCODE_OPENROUTER_BYOK=0`) preserves additive migrations `207`–`211` while keeping safe owner lifecycle actions (`DELETE /api/services` for legacy `public.api_keys` providers, `POST /api/services/grants/[grantId]/withdraw` for W42 authorization grants) operational. Per CTO T44 (`api_key_versions` is the sole hosted-OpenCode credential store with zero `public.api_keys` projection), `DELETE /api/services` does not target `api_key_versions`; Stage-3 PR D wires OpenRouter credential revocation through `revoke_opencode_credential_version`.
