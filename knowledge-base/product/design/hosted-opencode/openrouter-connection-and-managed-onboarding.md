---
date: 2026-12-18
issue: 14404
pr: 14403
status: design-target-flag-off
brand_survival_threshold: single-user incident
---

# OpenRouter hosted OpenCode wireframes

Source: `knowledge-base/product/design/hosted-opencode/openrouter-connection-and-managed-onboarding.pen`

Screenshots: `knowledge-base/product/design/hosted-opencode/screenshots/`

## Screens

1. `01-phase1-flag-off-eligibility.png` — current flag-off state; no real key invitation.
2. `02-phase1-connect-key.png` — post-gate customer-direct connection, custody, and region limits.
3. `03-phase1-connected-rotate.png` — connected status and replacement-key rotation.
4. `04-phase1-rotation-validation-error.png` — failed rotation preserves the current key.
5. `05-phase1-key-rejected.png` — rejected key, paused runs, and no fallback substitution.
6. `06-phase1-remove-confirmation.png` — destructive confirmation and local-versus-provider revocation.
7. `07-phase1-remove-failed.png` — failed deletion preserves the connected status.
8. `08-phase1-deleted-locally.png` — local deletion confirmation and provider-revocation reminder.
9. `09-phase2-managed-onboarding.png` — no founder key handling; managed custody and unresolved residency.
10. `10-phase2-budget-spend-approval.png` — synthetic used-versus-cap budget and approval before extra spend.
11. `11-phase2-hard-cap-reached.png` — synthetic cap pause and written-extension approval.

## Assumptions and gates

- Desktop frames use a 1440 px canvas and one consistent Solar Forge variant. Persistent navigation chrome is omitted to keep the changed surfaces legible.
- Phase 1 reuses the generic `PROVIDER_CONFIG`-driven Connected Services card. There is no provider marketplace or second write path in the design.
- Frame 1 is the current flag-off state. Every other Phase 1 frame is explicitly a target state only after production gates pass.
- The fixed model is intentionally unnamed because operator selection and binary compatibility remain unresolved. No silent substitution or automatic failover is shown.
- Credential inputs contain only the obvious fake placeholder `your-openrouter-key-here` or masked bullets. No real credentials, key suffixes, customer data, or real dates are shown.
- Deleting Soleur's encrypted copy is explicitly distinguished from revoking the key at OpenRouter. A confirmation step is included because deletion stops dependent runs.
- Phase 2 intentionally omits provider and model names. Managed execution remains pending eligibility, and region status remains unconfirmed.
- Spend values are synthetic examples, not public pricing. In-flight request accounting and post-cap behavior must be verified and disclosed before enablement.

## Verification

- Final Pencil `save` succeeded; no `REFUSED save:` or `NOT PERSISTED:` marker remains unresolved.
- Post-save gate: SHA-256 `2b31fed957dae6922b240ccf7b9b4578a75c3d1416313c838dceed75459f6c43`, 108,118 bytes, 11 top-level children.
- Whole-document measured-bounds audit reported no clipping. The synthetic 42% budget fill measures 551 of 1312 px; the cap frame measures 100%.
- Eleven direct-child PNG exports were verified at 4320 px width (3× scale) and confirmed unignored with `git check-ignore -q` and `git ls-files --others --exclude-standard`.

## Authoring recovery

The first authoring block rolled back because a helper named `R` collided with Pencil's built-in Replace alias. The empty document and original SHA were verified, the helper was renamed to `Row`, and the corrected block was replayed. No partial design or unresolved save refusal resulted.
