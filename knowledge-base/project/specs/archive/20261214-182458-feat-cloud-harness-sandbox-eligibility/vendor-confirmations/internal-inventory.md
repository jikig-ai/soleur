# Internal Agreements Inventory — what Soleur already has signed

**Checked 2026-12-14** against `knowledge-base/legal/data-processing-agreements/`, the Article 30 registers, and `compliance-posture.md`. Purpose: know which letter questions internal paper already answers before the 21 Dec chase.

## Anthropic — partially papered, two blockers on record

- **DPA in place:** auto-incorporated via Commercial Terms §C (DPA effective 2025-02-24), SCCs Modules 2+3 + UK IDTA + Swiss Addendum, EU-US DPF. Recorded in `data-processing-agreements/anthropic.md` and the Art. 30 vendor mapping.
- **ZERO-RETENTION AMENDMENT UNSIGNED** (`zero_retention_amendment: unsigned`, snapshot 2026-08-06, reaffirmed in register rows through 2026-11): default **30-day API retention** applies to everything egressed under the Jikigai key. This is letter Q4 — still genuinely open; existing paper does *not* answer it.
- **Account Commercial-vs-Consumer status unverified** (determination C6, open condition (i) in multiple register rows): whether the Jikigai Anthropic account sits under Commercial or Consumer Terms is not yet evidenced. Cheap to discharge internally (Console account check) — do before the chase so the follow-up asks only what's truly vendor-side.
- **Third-party-controller chain precedent:** PA-34 (2026-08-06, #7331) made Anthropic Jikigai's sub-processor for an alpha tester's repo — with Art. 28(2) authorisation from that controller **recorded as NOT yet obtained**. Segment B customer sandboxes are this shape at scale; the authorisation paperwork (customer DPA) is Epic Wave 3 work, independent of Anthropic's reply.

**Net:** DPA/transfer answer exists internally. ZDR (Q4) and §A.1/§D.4 coverage (Q1/Q2) remain vendor-side; C6 is ours to close.

## OpenAI — nothing tenant-specific signed or evidenced

- `data-processing-agreements/openai.md` (snapshot 2026-09-25): `customer_content_status: blocked`, `clo_disposition: pending`. Explicitly: **not a signed agreement**; runtime synthetic-only until conditions discharged per auth mode.
- Public DPA exists (effective 2026-01-01, SCC/adequacy for EEA) but the actual API org, contracting entity, region/transfer path, and retention configuration (default 30-day abuse logs; ZDR/MAM by approval) are all recorded **unverified**.
- **Net:** letter Q5 (DPA/ZDR) is fully open and now also carries the internal checklist (identify org/entity, region, retention config, deletion semantics). Nathalie's intake reply is the live thread for this.

## xAI — nothing on file

- No DPA snapshot file exists for xAI (directory holds only anthropic, flagsmith, openai). No agreement, DPA, or ZDR posture recorded anywhere checked.
- **Net:** the xAI letter is fully open; its reply (or silence at gate) decides the Grok route alone.

## What this changes for the chase (~21 Dec)

1. **Anthropic chase** narrows to: ZDR amendment path (Q4) + §A.1/§D.4 (Q1/Q2). Internally close C6 first so we don't ask what we can check.
2. **OpenAI:** wait for Nathalie's routing answer; the internal checklist above is the evidence list to work through once an account contact exists.
3. **xAI chase:** unchanged, full letter.
