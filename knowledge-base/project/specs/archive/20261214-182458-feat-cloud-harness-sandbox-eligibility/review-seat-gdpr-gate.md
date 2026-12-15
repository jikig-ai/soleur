**This is not legal review. Findings are heuristic. Consult `soleur:legal:clo` + `soleur:legal:legal-compliance-auditor` before merging.**

Scope: diff `origin/main...HEAD` (48 files) against canonical regex `^(apps/web-platform/supabase/migrations/|apps/web-platform/lib/auth/|apps/web-platform/server/.*auth.*\.(ts|tsx|js)|apps/web-platform/app/api/.*\.(ts|tsx)$|.*\.sql$)`. Matched: `apps/web-platform/server/agent-auth-env-vars.ts` only.

gdpr-gate: path scan complete — 48 examined, 1 matched

### GDPR-Chapter-V — Provider routes are config data behind CONFIRMED-cell gating

**Severity:** Suggestion
**Article:** GDPR Art. 44–49 (Chapter V cross-border transfers)
**Location:** apps/web-platform/server/opencode-route-config.ts (route table), knowledge-base/project/specs/feat-cloud-harness-sandbox-eligibility/vendor-confirmations/register.md (cell states)
**Pattern matched:** new provider-routing surface naming non-EEA-capable providers (route config), no new vendor env var or SDK added by this diff (verified: no `*_API_KEY`/vendor SDK additions in `lib/feature-flags/server.ts` or `.env.example`)
**Why this matters:** A future route flip (Phase 5) transfers EU tenant payloads to the route's provider; Chapter V safeguards (adequacy/SCCs/DPA) must hold per provider at flip time, not at adapter-build time. This diff enables nothing (flag OFF, all cells UNVERIFIED, synthetic-only qualification), so no transfer exists yet — the gate records the obligation at the flip seam.
**What to do:** At each route flip, confirm the provider's DPA/transfer row in `compliance-posture.md` alongside the CONFIRMED register cell (plan Phase 5 criteria (a)–(f) already sequence this); no action in this PR.

### Checks with no findings

- `GDPR-Art-6` (lawful basis): no new schema columns (zero `.sql`/migration files in diff).
- `GDPR-Art-5e` (retention): no new PII tables; per-tenant opencode roots are erased with the run root per the adapter contract (data-integrity seat owns the completeness check).
- `GDPR-Art-17` / `GDPR-Art-17-caller` (erasure): no FKs, no `ON DELETE` constructs, no RPCs in diff.
- `GDPR-Art-9` (special-category, Critical): no new columns matching the Art. 9 field catalogue. No Critical finding; no `compliance/critical` escalation.
