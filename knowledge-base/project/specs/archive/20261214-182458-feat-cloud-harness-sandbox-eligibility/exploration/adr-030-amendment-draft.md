# DRAFT Addendum to ADR-030 — Soleur-Owned Provider API Keys (Model 1)

**Status: DRAFT for CTO ruling at approach selection. Not recorded.** Prepared 2026-12-14. If adopted, this text lands as an addendum section in `knowledge-base/engineering/architecture/decisions/ADR-030-multi-tenant-deploy-substrate.md` via the architecture skill, not as a standalone file.

## Why an addendum is needed

ADR-030's hard constraint (verbatim): *"at no point may Soleur-owned infrastructure hold credentials for more than one tenant's cloud account at the same time"* — with the construction that each tenant's credentials live only in that tenant's repo, and Soleur holds only a 1-hour install-token-mint capability in steady state.

Model 1 (Soleur-paid API billing for customer sandboxes) puts **Soleur's own vendor API keys** on Soleur infrastructure. Those are not any tenant's cloud-account credentials, so the constraint's letter is arguably not engaged — but its spirit is: a vault of provider keys is an aggregation point whose compromise has cross-tenant blast radius (every tenant's run capacity and billing), and a single shared key re-creates the pooled-account failure the vendor terms prohibit besides. The CTO assessment for this brainstorm flagged the amendment; this draft records the compliant shape either way.

## Proposed addendum text

> **Addendum — Soleur-owned provider API keys (customer sandbox execution).** The hard constraint above governs *tenant* cloud-account credentials and is unchanged: Soleur holds zero long-lived tenant cloud credentials in steady state. Soleur-owned *model-provider* API keys used to power customer sandbox execution are a distinct credential class, permitted only under all of the following:
>
> 1. **Per-tenant keys, never shared.** Each tenant's sandbox jobs authenticate with a key minted for that tenant under Soleur's vendor organization (sub-org, project, or key scope as the vendor supports). No key serves two tenants; revoking one tenant's key affects no other tenant.
> 2. **Leased, not ambient.** Keys are injected per job by the credential broker/lease path (ADR-272 pattern generalized; #9773 Stage 1 executor when available) and denied to sandboxed shell tools by the measured mechanism for that harness — never present in tenant-readable environment, files, or logs.
> 3. **Spend-bounded.** Every key carries a per-tenant hard cap checked before every call (founder-set monthly ceiling, kill-switch ledger per Epic #13980 Wave 3). A compromised key's blast radius is capped at that tenant's monthly ceiling.
> 4. **Vendor-terms-gated.** A provider key may power customer execution only for routes whose register cell is CONFIRMED (see the harness-eligibility register); pooled/subscription credentials are prohibited by construction, not merely by policy.
> 5. **Revocable and rotatable per tenant** at the vendor console without affecting other tenants; rotation does not require redeploy.
>
> A Soleur-side compromise under this shape can abuse at most each tenant's capped, per-tenant key — the aggregation point ADR-030 exists to prevent (one credential matrix authorizing action across all tenants' infrastructure) is not recreated: these keys authorize only model inference, metered per tenant, and nothing in tenant cloud accounts.

## Explicit non-goals / boundaries

- This addendum does **not** relax the tenant-cloud-credential constraint in any part.
- BYOK (Model 2) needs no addendum: tenant's own key, tenant's own agreement (ADR-030's original shape).
- If a vendor cannot issue per-tenant-scoped keys under one org, that vendor's Model 1 route stays disabled until it can (or a proxy/broker pattern provides equivalent per-tenant attribution — Codex PAT-style workspace tokens are the candidate shape).

## Decision needed at selection

CTO ruling: adopt as ADR-030 addendum (recommended), or record a superseding ADR. Either way the recording happens in the same PR as approach selection, per the brainstorm's Key Decisions.
