# Session State

## Plan Phase
- Plan file: /data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-14848-14964-pqc-ledger-ratchet/knowledge-base/project/plans/2026-12-31-chore-pqc-ledger-ratchet-and-cf-tls-reeval-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-14848-14964-pqc-ledger-ratchet-20261231T151509Z

### Errors
None

### Decisions
- CTO Ruling T1 (Cloudflare TLS & #14964): keep apps/web-platform/infra/cloudflare-settings.tf untouched (min_tls_version=1.2), roll connections[6] and connections[7] pqc_exception.expires_on to 2027-03-31 (exact 90-day ADR-140 R3 cap from 2026-12-31) with refreshed pqc_evidence, refresh providers[3] (Cloudflare) retrieved_on (2026-12-31), verify_by (2027-06-29), and notes (scoping the refresh to #14964 TLS/PQC without discharging open CLO Cloudflare DPA checks), and keep #14964 OPEN (Ref #14964, never Closes #14964).
- CTO Ruling T2 (connections[18] anti-overclaim): ratchet providers[23] (Canonical: archive.ubuntu.com:443, security.ubuntu.com:443) endpoints and top-level expected_kex_group to X25519MLKEM768 while keeping connections[18] (bastion -> Ubuntu apt mirrors) at vendor-blocked and min_tls_version=1.2.
- CTO Ruling T3 (Provider DPA freshness clock integrity): keep providers[2] (Stripe) and providers[23] (Canonical) retrieved_on (2026-12-09) and verify_by (2027-06-07) unchanged so TLS-only probes never extend MB-P4b 180-day DPA freshness clocks without a DPA review.
- Preserve 1-space JSON indentation in scripts/encryption-posture-ledger.json, keep does_not_defend and disclosed_as untouched, avoid private IP literals, and make zero edits to apps/web-platform/infra/**, docs/legal/**, or knowledge-base/legal/public-security-claim-ledger.md.

### Components Invoked
- soleur:plan, soleur:deepen-plan, soleur:spec-templates, soleur:engineering:cto

## Operator Constraints

- constraint: Keep all live cloud and production mutations on HOLD and keep apps/web-platform/infra untouched during the #14081 production hold.
- constraint: Keep docs/legal and knowledge-base/legal/public-security-claim-ledger.md untouched to preserve the #14967 C1 two-PR split.
