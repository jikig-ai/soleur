# DRAFT — Vendor confirmation request: Anthropic

> Status: **draft prepared 2026-12-14. Not sent.** Requires operator and legal-counsel approval before sending. Send via enterprise sales / account team; request a written reply referencing the clauses below.

---

14 December 2026

Jikigai SARL (RCS Paris 927 585 729)
25 rue de Ponthieu, 75008 Paris, France
Jean Deruelle, Gérant, Jikigai SARL <legal@jikigai.com>

Anthropic, PBC — Commercial / Enterprise team

**Re: Request for written confirmation — Soleur SaaS product powered by the Claude API / Agent SDK**

Dear Anthropic team,

We are building Soleur, a SaaS product marketed as an AI engineering department for small B2B software companies. End customers interact only with Soleur's product (plans, approvals, results in our web application). We are writing to confirm how your terms apply to two contemplated shapes, before we commit to either.

**Facts common to both shapes**

- The agent runs in an isolated per-customer sandbox operated by Soleur; the customer never receives raw Claude access, API keys, or subscription credentials from us.
- We do not offer "Login with Claude" in our application, do not route requests through Free/Pro/Max/Ultra plan credentials, and do not collect, store, or intermediate Claude.ai credentials or session tokens.
- We would not use outputs to train competing models.

**Shape 1 — Soleur's own account.** Soleur contracts for the Claude API under your Commercial Terms, authenticates with API keys from our own Claude Console organization, and powers Soleur's product with the Agent SDK. Usage is billed per-token to Soleur.

**Shape 2 — Customer's own API key (BYOK).** A customer supplies its own Anthropic API key, stored in its Soleur workspace and leased into its sandbox per job. Usage is billed to the key owner under the customer's own agreement with Anthropic. We do not sell or transfer keys.

**Questions**

1. Does Commercial Terms §A.1 (permission to use the Services "to power products and services Customer makes available to its own customers and end users") cover Shape 1 as described?
2. Does the §D.4 restriction on building a "competing product or service" apply to Shape 1 — i.e., is a coding-agent SaaS of this kind treated as competing with Claude Code? If §D.4 is engaged, what approval or amendment path do you offer, and on what terms?
3. Is Shape 2 permitted as described (customer's own key, billed to the key owner, Soleur as the customer's processor running the sandbox)?
4. Is Zero Data Retention available for our organization under the API-key configuration for Shape 1, and what is the approval process?
5. Separately, please confirm our reading of your Claude Code legal page: running the unmodified Claude Code binary in a hosted sandbox is permitted only where each end user authenticates with their own key/credentials and is billed directly — i.e., Soleur may not pay for or intermediate Claude Code usage on end users' behalf. We intend to comply with that reading and will not use the binary in Shape 1.

We would appreciate a written reply referencing the governing clauses, or a proposed amendment/order-form clause if Shape 1 requires one. We are happy to provide further architectural detail.

Yours faithfully,
Jean Deruelle

---

**Corrigendum (appended 2026-12-14, append-only record).** The "Not sent" status line at the head of this letter is superseded: vendor-confirmations/register.md records this letter as **sent on 2026-12-14** (channel and confirmation recorded per register row). The original text above is preserved unchanged; this note is the correction of record.
