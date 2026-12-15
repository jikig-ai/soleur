# Vendor Confirmation Register — Cloud Harness Sandbox Eligibility (Option C)

Drafted 2026-12-14; **all three letters sent 2026-12-14** (channels per row below; operator-approved text; personal form data used for submission was not recorded in this repository). A cell flips from UNVERIFIED only on a written reply referencing the governing clause or an order-form/amendment clause. Silence at the gate date leaves the cell UNVERIFIED and the route excluded (fail-closed).

## Track

| # | Cell | Question (short) | Letter | Sent | Gate (sent + 14 days) | Outcome | Effect on approaches |
|---|---|---|---|---|---|---|---|
| 1 | Anthropic Model 1 | §A.1 covers Soleur API/Agent-SDK product? §D.4 competing-product reading? | [anthropic.md](./letters/anthropic.md) | 2026-12-14 via claude.com/contact-sales form (full letter text in message field; page confirmed "We've received your submission!") | 2026-12-28 | SENT — awaiting reply (cell still UNVERIFIED) | CONFIRMED → Approach A viable as written. DENIED/CONDITIONAL → A needs amendment or drops to B/D with non-Anthropic primary |
| 2 | Anthropic Model 2 (BYOK key) | Customer's own key leased by Soleur sandbox permitted? | [anthropic.md](./letters/anthropic.md) | 2026-12-14 (same form submission as #1) | 2026-12-28 | SENT — awaiting reply (cell still UNVERIFIED) | *Legal-page text already contemplates customer-key auth billed to the owner; letter seeks confirmation. DENIED → B/D become Model-1-only for Claude |
| 3 | OpenAI Model 2 (BYOK key) | §3.3(g) key-"transfer" reading for processor-held customer keys? | [openai.md](./letters/openai.md) | 2026-12-14 via openai.com/contact-sales form (page confirmed "Thank you. Our sales team is looking forward to connecting with you"). Form message field caps at 600 chars, so a condensed 536-char version of the letter's five questions was submitted, offering the full letter on request | 2026-12-28 | REPLIED 2026-12-14 (sales intake questions only). Operator sent details reply the same day (use-case, not yet in production, pilot usage low-hundreds USD/mo; re-asked for written enterprise-terms answers) — substantive answer awaited (cell still UNVERIFIED) | CONFIRMED → BYOK routes exist in B/D. DENIED → B/D Model-1-only for Codex |
| 4 | OpenAI Model 1 | §2.2 Customer Application + Usage Policies intermediary-review bucket? | [openai.md](./letters/openai.md) | 2026-12-14 (same form submission as #3) | 2026-12-28 | REPLIED 2026-12-14 (same intake reply as #3; cell still UNVERIFIED) | DENIED/review-required → Codex route delayed pending approval process |
| 5 | xAI Model 1 | §1.1 Bundled Service vs AUP competing-service bar for standalone AI-engineering SaaS? | [xai.md](./letters/xai.md) | 2026-12-14 (email to sales@x.ai; Resend id 01a27459-880a-7263-83e0-046aafafb83f; from legal@soleur.ai, Reply-To legal@jikigai.com) | 2026-12-28 | SENT — awaiting reply (cell still UNVERIFIED) | CONFIRMED → Grok eligible as a D route. DENIED → Grok excluded; D proceeds without it |
| 6 | xAI Model 2 (BYOK key) | Non-transferability reading for processor-held customer keys? | [xai.md](./letters/xai.md) | 2026-12-14 (same email as #5) | 2026-12-28 | SENT — awaiting reply (cell still UNVERIFIED) | As #3, for the Grok route |
| 7 | DeepSeek API (EU DPA/ZDR) | Docs check only — no letter (see [deepseek-dpa-check.md](./deepseek-dpa-check.md)) | — | n/a | Done 2026-12-14 | **EXCLUDED for EU tenant data** — CN Open Platform Privacy Policy §七.2 reserves training use on de-identified API inputs/outputs; no EU DPA/ZDR/transfer mechanism found | Reopen only via written enterprise agreement varying §七.2. Harness still usable self-hosted with other providers |

## Already-decided cells (no letter needed)

- **Pooled subscriptions:** prohibited for all seven vendors (verbatim no-share/no-pool clauses, fetched 2026-12-14). Excluded.
- **Devin (any model):** prohibited absent Cognition's express written approval (Platform Terms §2.1/§2.3). No letter unless/until a Devin route is actually wanted.
- **OpenCode harness:** MIT, self-hostable — no letter. Hosted Zen/Console pooling excluded by its hosted terms; self-host the binary.
- **DeepSeek Harness code:** MIT, self-hostable — no letter. Open Platform §1.1 already permits integrating DeepSeek models for external end users on Soleur's own key.
- **Antigravity:** consumer-entitlement pooling prohibited (§6(c)); own-entitlement unmodified-harness use permitted (§6). Paid Gemini API/Vertex is a separate, already-documented surface.
- **Claude Code binary billed to end users by Soleur:** prohibited by Anthropic's legal page (re-fetched 2026-12-14). Not pursued.

## Pre-send checklist

1. Internal inventory: existing signed vendor agreements (enterprise/DPA/ZDR status) checked against each question — do not ask what signed paper already answers.
2. Operator + legal counsel approve final letter text and sender entity details.
3. Letters sent via enterprise sales/account teams; sent dates recorded above; one chase at day 7; gate at day 14.
4. Replies filed beside the letters; register outcome + clause/order reference recorded; brainstorm matrix updated in the same PR as any flip.
