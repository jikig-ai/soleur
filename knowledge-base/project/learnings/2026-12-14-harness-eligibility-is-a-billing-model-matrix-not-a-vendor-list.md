# Learning: Harness eligibility is a (harness × billing-model) matrix, verified live — and the June 2026 Agent SDK credit supersession

## Problem

Asked "which cloud AI harnesses (Claude, Codex, Grok, Devin, Antigravity, OpenCode, DeepSeek Harness) may we run in a per-tenant sandbox for SaaS customers?", four parallel assessments (CLO, CTO, CPO, independent researcher) initially diverged on three cells: Claude Model 1 (permitted vs guardrails), Grok Model 1 (permitted-as-Bundled-Service vs unverified-conflict), and Codex BYOK (permitted-with-guardrails vs unverified). Training-data answers were also stale twice over: Anthropic's announced 2026-06-15 Agent SDK subscription-credit change was **paused** the same day and replaced 2026-10-07 with monthly API credits tied to a linked Console-org key (support article 15036540, live 2026-12-14) — superseding the mechanism recorded in `2026-06-02-brainstorm-framing-split-flips-tos-verdict-and-verify-vendor-terms-live.md`.

## Solution

- Never answer "is harness X allowed?" — answer the (harness × billing-model) matrix: Soleur-paid API vs customer BYOK vs pooled subscription have opposite verdicts for the same vendor. Pooled consumer subscriptions are prohibited by all seven vendors checked (verbatim no-share/no-pool clauses) and independently non-viable technically (per-account quota pools exhaust at small tenant counts).
- Re-fetch the single most load-bearing clause at the parent level (here Anthropic's hosted-sandbox legal page: "Customers may not pay for, resell, or intermediate Claude usage on their end users' behalf" vs the Agent SDK section directing product builders to Console API-key auth) and grade cells UNVERIFIED where texts conflict (xAI Bundled-Service grant vs AUP competing-service bar) instead of letting two subagents' emphases harden into a verdict.
- Record the supersession explicitly so the next brainstorm does not cite the dead June-15 credit mechanism.

## Key Insight

Eligibility questions about third-party platforms decompose by actor and billing, and the decisive clause is usually on a docs/legal page the vendor wrote for exactly the embedding shape in question — cheaper to fetch verbatim than to infer. Where two official texts conflict, UNVERIFIED + a written-confirmation target is the correct terminal state, not a coin-flip "permitted".

## Session Errors

1. **worktree-manager.sh feature exceeded the 120s shell timeout** and completed in the background. — Recovery: background completion delivered the worktree; no work was duplicated. — Prevention: none adopted (one-off; no recurrence vector measured — the command's npm installs dominate its runtime).
2. **Subagent verdict variance on ambiguous ToS cells** (Claude/Codex/Grok above). — Recovery: parent re-fetched the decisive Anthropic clause and downgraded conflicted cells to UNVERIFIED with written-confirmation targets. — Prevention: already covered by the live-verify-vendor-terms learning; no new rule proposed.
3. **Assumed a prior spec example path existed in the fresh worktree** (`feat-segment-b-icp-mvp-realignment/spec.md` absent there). — Recovery: read the spec-templates template skill instead. — Prevention: none adopted (one-off).

Triage: all three one-off; no fix-now-inline or file-tracked items.

## Tags
category: workflow-patterns
module: brainstorm
