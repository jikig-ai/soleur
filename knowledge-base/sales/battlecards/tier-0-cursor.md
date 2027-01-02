---
last_updated: 2027-01-01
last_reviewed: 2026-12-25
review_cadence: monthly
owner: CRO
depends_on:
  - knowledge-base/product/competitive-intelligence.md
competitor: Cursor (Anysphere)
tier: 0
convergence_risk: High
---

# Battlecard: Cursor (Segment B)

> **[2026-12-12 Segment B Rewrite (#13980)]** Reframed from solo-developer CaaS comparison to **Segment B (non-technical founders and small teams `≤5` with an existing SaaS MVP)**. Competitor pricing/product figures below were last web-verified 2026-05-30 / 2026-06-08 and must be re-checked before external citation. **[2027-01-01] The Cursor price re-check due 2026-12-31 was not done: the scheduled scan had no web access. Do not quote any Cursor price on this card to a prospect until someone checks [cursor.com/pricing](https://cursor.com/pricing).** Note: Cursor is also a partial CLI harness in `plugins/soleur/lib/harness.ts` — do **not** claim full Cursor harness support publicly.

## Quick Facts

| Field | Value |
|---|---|
| **Product** | Cursor — AI-native code editor (IDE) with background cloud agents, Bugbot review, and developer plugin marketplace. |
| **Target Buyer** | Software engineers and technical founders who read code, manage branches, debug errors, and own production operations themselves. |
| **Pricing** | Hobby (`$0`), Pro (`$20/mo`), Pro+ (`$60/mo`), Ultra (`$200/mo`), Teams (`$40/seat`), Enterprise — subscription + usage credit pool *(last checked 2026-06-08; re-check overdue since 2026-12-31; do not quote)*. |
| **Where Segment B Founders Meet It** | Either the founder built/patched their MVP themselves in Cursor ("DIY vibe coding") and now fears breaking production, or their freelancer/part-time dev uses Cursor and the founder lacks independent technical oversight. |

## When You Will Encounter This

- A non-technical founder says: *"I built my MVP in Cursor with YouTube tutorials — why shouldn't I just keep fixing things myself?"*
- A founder with a part-time developer asks: *"My developer already uses Cursor. What does Soleur add?"*
- A founder compares Soleur's commercial model against a `$20–$200/mo` IDE subscription.

## Differentiator Table (Segment B Lens)

| Dimension | Cursor | Soleur (AI Engineering Department) | Advantage |
|---|---|---|---|
| **Who owns technical decisions** | The user — you must read diffs, debug failures, decide architecture, and verify security yourself | Persistent **AI CTO** translates business goals into scoped plans with cost, time, and risk in plain language; **human team reviews during beta** | Soleur (for non-technical founders) |
| **Production readiness & go-live gating** | None — Cursor edits files you ask it to edit | Read-only **Production Readiness Checklist** (security, auth, tenant isolation, backups, CI/CD) before launch | Soleur |
| **Approval & spend governance** | Metered credit pool per editor seat; no business-level change-approval gate | **You approve every production release before it ships**; upfront cost estimates and a founder-set monthly spending limit that pauses new work until you approve more (work already running still finishes, and connected provider accounts follow their own billing limits) | Soleur |
| **Code & infrastructure ownership** | Code stays in your repo; you manage CI/CD, deployments, monitoring, and incidents | Code, GitHub repo, cloud accounts, and domains stay yours; deploys run through your GitHub Actions + Environments with Mon–Fri CET business-hours escalation | Soleur (full lifecycle) |
| **IDE code-editing speed for engineers** | Best-in-class interactive code editor for full-time developers | Not an IDE — built for founders who want accountable engineering delivery, not a code editor | Cursor (for hands-on developers) |
| **Works alongside a developer?** | Yes (developer tool) | Yes — having an in-house developer or freelancer is **not** a disqualifier; Soleur provides independent readiness checks and structured delivery | Complementary |

## Talk Tracks

### "I built my MVP in Cursor — why can't I just keep patching it myself?"

**Response:** "Cursor is great for getting a prototype working fast. The risk changes once real paying customers depend on your app — one bad auth edit, an untested database migration, or a leaked key can take your SaaS down or expose customer data, and an IDE won't stop you from shipping it. Soleur gives you an AI Engineering Department led by a persistent AI CTO: we start with a read-only readiness check on your existing GitHub repo so you see what could break before launch, propose every fix with a plain-language plan and cost estimate, run tests and security checks, and review every change with our human team during beta before you approve shipping it."

### "Why is this different from paying $20–$200/month for Cursor?"

**Response:** "Cursor is a tool for someone who is acting as the engineer. You're still the one debugging broken builds at midnight, answering customer security questionnaires, and figuring out what went wrong after a deploy. Soleur is an engineering department, not an editor — you compare it to hiring a freelancer, an agency, or a fractional CTO, with upfront estimates, a founder-set monthly spending limit that pauses new work until you approve more (while running work finishes and your own provider accounts bill under their own limits), and full ownership of your repo and cloud accounts."

### "My freelancer already uses Cursor."

**Response:** "That's completely fine — having a developer or freelancer is not a disqualifier. Cursor makes an individual developer type faster, but it doesn't give you an independent production-readiness check, a permanent engineering record that stays in your repo if that contractor leaves, or a plain-language approval gate on cost and risk before changes ship. Soleur gives you that continuity and oversight."

## Guardrails for Reps

- **Never bash Cursor** — acknowledge it is an excellent developer IDE; frame the gap around *non-technical founder accountability and production readiness*, not editor features.
- **Do not quote or confirm Cursor prices** until the overdue re-check is done. The `$20–$200` in the scenario and talk-track heading above is what a founder might say, not a current fact. If a founder names a price, answer on who does the engineering work, not on the number.
- **Never quote public Soleur prices** (`$49/$149/$499` are retired; terms are agreed one-to-one during beta).
- **Never claim full Cursor harness support** for the self-hosted CLI (partial in code; not publicly supported).
- **Never promise banned claims** (`"fully autonomous"`, `"24/7"`, `"automatic rollback"`, unqualified spend-ceiling or zero-overage guarantees per `brand-guide.md` §Banned claims, compliance certifications).
