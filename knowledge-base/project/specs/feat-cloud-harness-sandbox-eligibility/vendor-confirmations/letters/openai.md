# DRAFT — Vendor confirmation request: OpenAI

> Status: **draft prepared 2026-12-14. Not sent.** Requires operator and legal-counsel approval before sending. Send via enterprise sales / account team; request a written reply referencing the clauses below.

---

14 December 2026

Jikigai SARL (RCS Paris 927 585 729)
25 rue de Ponthieu, 75008 Paris, France
Jean Deruelle, Gérant, Jikigai SARL <legal@jikigai.com>

OpenAI — Enterprise / Services Agreement team

**Re: Request for written confirmation — Codex/API integration in Soleur SaaS; customer-key (BYOK) reading**

Dear OpenAI team,

We are building Soleur, a SaaS product marketed as an AI engineering department for small B2B software companies. End customers interact only with Soleur's product. We seek written confirmation on two contemplated shapes before committing to either.

**Facts common to both shapes**

- The agent runs in an isolated per-customer sandbox operated by Soleur; customers never receive raw API or Codex access from us.
- We will **not** use Sign-in-with-ChatGPT tokens, ChatGPT subscription credentials, or Codex app-server authentication in our hosted service. Our understanding is that app-server authentication has never been permitted for commercial/hosted services, and SIWC requires local, user-controlled runtime and persistent token storage under the user's control — neither compatible with our hosted sandbox. Please confirm or correct that understanding.
- We would not use outputs to develop competing models (Services Agreement §3.3(e)).

**Shape 1 — Soleur's own account.** Soleur contracts under the Services Agreement, calls the API/Codex with API keys from Soleur's own organization, and integrates it into the Soleur application made available to end users. Billed per-token to Soleur.

**Shape 2 — Customer's own API key (BYOK).** A customer supplies its own OpenAI API key, stored encrypted in its Soleur workspace, leased into its sandbox per job, and never sold, transferred onward, or shared between customers. Usage is billed to the key owner. Soleur acts solely as the customer's processor for this processing.

**Questions**

1. Does Services Agreement §2.2 (right to integrate the API into Customer Applications and make them available to End Users) cover Shape 1 as described?
2. As a "model-access intermediary platform" under your Usage Policies, must Soleur obtain prior review and approval — or does the exemption for applications that integrate OpenAI models to power their own features apply to Shape 1? If prior review is required, what is the process and timeline?
3. Does §3.3(g)'s prohibition on buying/selling/transferring API keys "from, to, or with a third party" prohibit Shape 2 — i.e., a customer entrusting its own key to its SaaS provider to run jobs on the customer's behalf? If Shape 2 is not permitted as described, is there a sanctioned pattern (e.g. a proxy/broker arrangement) you can point to?
4. Are any hosted Codex subscription-embedding paths available to service providers (e.g. Business/Enterprise access tokens) that we should be evaluating instead of the API shapes above?
5. Please confirm DPA coverage and Zero Data Retention eligibility for qualifying endpoints under Shape 1.

We would appreciate a written reply referencing the governing clauses. We are happy to provide further architectural detail.

Yours faithfully,
Jean Deruelle

---

**Corrigendum (appended 2026-12-14, append-only record).** The "Not sent" status line at the head of this letter is superseded: vendor-confirmations/register.md records this letter as **sent on 2026-12-14** (channel and confirmation recorded per register row). The original text above is preserved unchanged; this note is the correction of record.
