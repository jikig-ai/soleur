---
title: "Sub-processors"
description: "Third-party sub-processors and service providers engaged by Jikigai for the Soleur Web Platform, documentation site, and company operations."
layout: base.njk
permalink: legal/sub-processors/
---

<section class="page-hero">
  <div class="container">
    <h1>Sub-processors</h1>
    <p>Effective December 15, 2026 | Last Updated December 15, 2026</p>
  </div>
</section>

<section class="content">
  <div class="container">
    <div class="prose">

**Soleur -- AI Engineering Department**

**Effective Date:** December 15, 2026

**Last Updated:** December 15, 2026

## 1. Overview and Scope

Jikigai SARL ("Jikigai", "we", "our", "us"), incorporated in France, engages the third-party sub-processors and service providers listed on this page to operate the Soleur Web Platform (`app.soleur.ai`), the documentation website (`soleur.ai`), and supporting company operations.

This page serves as Soleur's canonical public sub-processor list under GDPR Article 28(2) and supplements our [Privacy Policy](/legal/privacy-policy/), [Data Protection Disclosure](/legal/data-protection-disclosure/), [GDPR Policy](/legal/gdpr-policy/), and [Terms & Conditions](/legal/terms-and-conditions/).

**Scope boundary for the local Plugin CLI:** When you run the self-hosted Soleur Plugin locally on your own machine with your own AI provider API keys, your prompts and code are sent directly from your machine to your chosen AI provider under your own agreement with that provider. Jikigai does not intermediate those requests, and third-party providers you configure directly for local Plugin use are not Jikigai sub-processors.

## 2. Web Platform & Infrastructure Sub-processors

The following sub-processors support hosting, data storage, edge routing, hosted AI inference, billing, transactional email, error monitoring, feature flagging, secrets management, and operational log aggregation for the Soleur Web Platform.

| Sub-processor | Purpose / Role | Processing Region | Transfer Mechanism & Safeguard | DPA Status & Vendor Reference | Scope |
|---|---|---|---|---|---|
| Hetzner Online GmbH | Web Platform compute hosting, encrypted workspace storage, and repository store | European Union (Finland and Germany) | Intra-EU (no third-country transfer) | Signed — [Hetzner Data Privacy](https://www.hetzner.com/legal/privacy-policy/) | Web Platform |
| Supabase Inc | Application database, authentication, storage, and dedicated job-scheduler event database | European Union (Ireland, `eu-west-1`) | EU-hosted region; EU Standard Contractual Clauses (Modules 2 and 3) | Signed — [Supabase DPA](https://supabase.com/legal/dpa) | Web Platform |
| Cloudflare Inc | Edge proxy, load balancing, DNS, documentation site hosting, and object storage | Global edge; WEUR placement hint for object storage | EU-US Data Privacy Framework + EU Standard Contractual Clauses | Auto-incorporated — [Cloudflare Customer DPA](https://www.cloudflare.com/cloudflare-customer-dpa/) | Web Platform & Docs |
| Anthropic PBC | Hosted AI model inference on Jikigai-keyed Web Platform, CI, and operational automation surfaces | United States | EU Standard Contractual Clauses (Modules 2 and 3) + UK IDTA + Swiss Addendum | Auto-incorporated — [Anthropic DPA](https://www.anthropic.com/legal/data-processing-addendum) | Web Platform & Ops |
| Stripe Inc | Payment processing and subscription billing infrastructure | United States | EU-US Data Privacy Framework + EU Standard Contractual Clauses | Auto-incorporated — [Stripe DPA](https://stripe.com/legal/dpa) | Web Platform |
| Resend Inc | Transactional notifications, inbound operational email custody, and approved outbound email delivery | United States and EU (`eu-west-1` outbound) | EU-US Data Privacy Framework + EU Standard Contractual Clauses | Auto-incorporated — [Resend DPA](https://resend.com/legal/dpa) | Web Platform & Ops |
| Sentry (Functional Software GmbH) | Application error tracking and scheduled-job monitoring | European Union (Frankfurt, Germany, `eu.sentry.io`) | Intra-EU processing; EU Standard Contractual Clauses incorporated as belt-and-suspenders | Auto-incorporated — [Sentry DPA](https://sentry.io/legal/dpa/) | Web Platform |
| Bullet Train Limited (Flagsmith) | Runtime feature-flag evaluation (transient identity traits; no server-side identity persistence) | United Kingdom and global AWS edge network | UK Adequacy Decision + UK IDTA + EU Standard Contractual Clauses (Modules 2 and 3) | Auto-incorporated — [Flagsmith Sub-processors](https://www.flagsmith.com/gdpr-sub-processor-list) | Web Platform |
| Doppler Inc | Secrets management and configuration delivery for operational infrastructure | United States | EU-US Data Privacy Framework | Verification pending — [Doppler Security](https://www.doppler.com/security) | Operations & Infra |
| Better Stack s.r.o. | Off-host operational log aggregation (pseudonymised/scrubbed operational streams, 90-day retention) | European Union (`eu-central-1a`; entity and locality attestation open) | Intra-EU processing under verification | DPA execution open — [Better Stack DPA](https://betterstack.com/dpa) | Web Platform |

## 3. Operational, Documentation & Communications Providers

The following service providers support email subscriptions, supply-chain security lookups, source-code hosting, privacy-focused website analytics, and corporate legal/operational mailboxes.

| Sub-processor | Purpose / Role | Processing Region | Transfer Mechanism & Safeguard | DPA Status & Vendor Reference | Scope |
|---|---|---|---|---|---|
| Buttondown LLC | Double opt-in newsletter and beta-update mailing lists | United States | EU Standard Contractual Clauses (Module 2 only — not EU-US DPF) | Auto-incorporated — [Buttondown DPA](https://buttondown.com/legal/data-processing-agreement) | Docs & Communications |
| Google LLC (osv.dev) | Open-source vulnerability advisory lookups (package name, ecosystem, and version metadata only; no personal data) | United States | Google Cloud DPA (EU Standard Contractual Clauses equivalent) | Auto-incorporated — [Google Cloud DPA](https://cloud.google.com/terms/data-processing-addendum) | Security Scanning |
| GitHub Inc | Source-code repository hosting, CI/CD workflows, plugin distribution, and GitHub App integrations | United States | EU-US Data Privacy Framework + EU Standard Contractual Clauses (Module 2) | Verification pending — [GitHub Customer DPA](https://github.com/customer-terms/customer-data-protection-agreement) | Operations & Platform |
| Plausible Analytics (Plausible Insights OÜ) | Privacy-focused aggregate web analytics (no cookies; 24-hour hashed IP processing) | European Union (Estonia) | Intra-EU (no third-country transfer on hosted EU service) | Verification pending — [Plausible DPA](https://plausible.io/dpa) | Operations & Docs |
| Proton AG | Encrypted mailbox hosting for legal and operational correspondence (`legal@jikigai.com`, `ops@soleur.ai`) | Switzerland | European Commission Adequacy Decision for Switzerland (Article 45 GDPR) | DPA execution open — [Proton Privacy](https://proton.me/legal/privacy) | Legal & Operations |

## 4. Non-Processor Technical Dependencies

**FreeTSA (`freetsa.org`):** Used for monthly RFC 3161 cryptographic timestamping of SHA-256 manifest hashes for contributor-license archive integrity. FreeTSA receives only cryptographic digests (zero personal data) and is not a GDPR Article 28 sub-processor.

## 5. Advance Notice of Sub-processor Changes

Jikigai updates this page before authorising any new sub-processor to process customer personal data. Under an executed Customer Data Processing Agreement, we provide at least **30 days' prior written notice** before authorising a new sub-processor for customer personal data.

- **Subscribe to updates:** Send an email to <legal@jikigai.com> with the subject line `"Sub-processor Notice Subscription"` and the email address(es) that should receive 30-day advance notices.
- **Object to a new sub-processor:** Customers with an executed Data Processing Agreement may object in writing on reasonable data-protection grounds within the notice period by emailing <legal@jikigai.com> with the subject line `"Sub-processor Objection"`.

## 6. Contact

For questions regarding this sub-processor list, data processing agreements, or transfer safeguards, contact:

- **Controller / Operator:** Jikigai SARL, 25 rue de Ponthieu, 75008 Paris, France
- **Email:** <legal@jikigai.com>

</div>
</div>
</section>
