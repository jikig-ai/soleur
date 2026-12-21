# Decision Challenges — `feat-one-shot-14019-byok-sbyk-default`

Tracked rulings and classifications for Issue `#14019` (Phase 2 follow-up to `#13772` / PR `#14016`; Parent Epic `#13780`, `ADR-343`).

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1-soak Discharge `#13772` CTO `T1-r` and activate `"SBYK"` BYOK envelope writer default-ON in `#14019` | technical | Ruled by CTO agent, 2026-12-21: remove `isByokEnvelopeWriteEnabled()` (`BYOK_ENVELOPE_V1`) in `apps/web-platform/server/byok.ts` so `encryptKey()` unconditionally writes `"SBYK"` v1 AAD-bound envelopes - live soak verified across `web-1` and `web-2` from `web-platform-release.yml` run `48902342632` (2026-12-11, PR `#14016` merge commit `1c9073ccb9`) through run `50688048799` (2026-12-20, both `deploy: success` and `verify-peer-deploy: success`), preserving multi-step rollback safety back to 2026-12-11. Dissent: pre-existing unprefixed v2 rows are not backfilled and remain unprefixed until re-saved or rotated. |
| P1 `byok.encryption_envelope` `does_not_defend` wording refinement in `scripts/encryption-posture-ledger.json` | taste | Adopt CLO-drafted precision wording removing the expand-phase `BYOK_ENVELOPE_V1=1` / `#14019` gate clause and naming both unprefixed vintages (`legacy v1` and `pre-#14019 v2`) lacking SBYK AAD header authentication until re-saved, lazily migrated, or rotated, with zero edits to `docs/legal/**` or `plugins/soleur/docs/pages/legal/**` (upholding `#13772` `T3-legal` and `ADR-343` C1–C6). |
| P2 Static zero-reference grep (AC4) vs runtime `BYOK_ENVELOPE_V1="0"` test in `apps/web-platform/test/byok.test.ts` | taste | Rely on AC4 static repo-wide zero-reference grep (`\bBYOK_ENVELOPE_V1\b\|isByokEnvelopeWriteEnabled`) rather than re-introducing `process.env.BYOK_ENVELOPE_V1 = "0"` in `byok.test.ts` — statically proving the env var is never read is strictly stronger and keeps the test file free of dead-flag references. |
| P3 Rollback horizon documentation in `Dependencies & Risks` | taste | Document the explicit `2026-12-11` (`PR #14016`) rollback horizon in the plan rather than adding a new deploy/rollback guard script. |
