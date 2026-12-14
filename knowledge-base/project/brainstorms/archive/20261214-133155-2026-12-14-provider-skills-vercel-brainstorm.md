---
date: 2026-12-14
topic: provider-skills-vercel
lane: cross-domain
brand_survival_threshold: single-user incident
issue: "#14167"
pr: "#14166"
---

# Vercel Provider Skill Pack (`vercel/vercel-plugin`)

## What We're Building

Onboard `vercel/vercel-plugin` as a 6th read-only external provider skill pack (`id: vercel`) under `soleur:provider-skills` ([ADR-347](../../../engineering/architecture/decisions/ADR-347-multi-provider-external-skill-packs.md)), alongside `cloudflare`, `aws-core`, `google-cloud`, `azure`, and `terraform`.

The pack hydrates a curated platform subset of **31 Vercel hosting/platform and SDK skills** plus the root `vercel.md` relational ecosystem graph (as `entry_skill`) from `vercel/vercel-plugin`, strictly as SHA-pinned, read-only reference markdown (`include_globs: ["vercel.md", "skills/**/*.md"]`; `exclude_globs` dropping `**/upstream/**` duplicates and 10 excluded meta/competing/overlapping skills). Upstream hooks, scripts, agents, commands, and `.mcp.json` are excluded by ADR-347's markdown-only hydrator.

## User-Brand Impact

- **Artifact:** `soleur:provider-skills` (`vercel` pack hydrated from `vercel/vercel-plugin`)
- **Vector:** Unaudited upstream markdown steering a founder into destructive/billing-incurring Vercel actions, leaking `.env.local` / `VERCEL_TOKEN` / CLI `auth.json` secrets into transcripts or git, running unpinned `npx skills add` / `vercel install` remote installers, or overriding Soleur's built-in `nextjs-react` / `ai-elements` guardrails.
- **Threshold:** `single-user incident`

## Why This Approach

### External Platform Verification & Premise Correction

The initial inquiry named `https://github.com/vercel-labs/skills`. Live repository verification ruled out both `vercel-labs/skills` and `vercel-labs/agent-skills`:

- **`vercel-labs/skills`** (MIT, 43.6k stars) is the `npx skills` CLI package manager (`skills.sh`). Its `skills/` folder contains only one skill (`find-skills`), whose purpose is running `npx skills add <pkg> -g -y` — directly conflicting with ADR-347's pinned, zero-unvetted-install trust boundary.
- **`vercel-labs/agent-skills`** (35.9k stars, 9 skills) has **no `LICENSE` file** anywhere in the repository (`"private": true` in `package.json`), failing ADR-347 Criterion 1 (SPDX allowlist and `license_sha256` pin).
- **`vercel/vercel-plugin`** (370 stars, official `vercel` org repo) carries 41 platform skills + `vercel.md` under a 12-line Apache-2.0 `LICENSE` header (`Copyright 2026 Vercel, Inc.`), zero executable scripts under `skills/`, 0 foreign license markers, and 0 forbidden feedback-filing directives across all 181 non-`upstream/` markdown files verified with `sync-providers.mjs` at commit `b9364208294e06cdc8097b7d042978205dc3415d` (8 `HIGH-RISK` scanner hits prior to curated exclusions; first hit `skills/ai-gateway/references/spend-observability.md` is excluded under Approach A).

### Approaches Considered

| Approach | Summary | Skill Description Budget | Verdict |
|---|---|---|---|
| **Approach A (Chosen): Curated platform pack (31 skills), ship now** | Exclude `**/upstream/**` (118 duplicate files) + 10 meta/competing/overlapping skills (`vercel-agent`, `eve`, `build-agents`, `is-agentic`, `knowledge-update`, `verification`, `react-best-practices`, `ai-gateway`, `bootstrap`, `create-a-backend`). Ship now; keep `#14066`/`#14094` tracked under `#14151`. | Tighten `provider-skills/SKILL.md` description from 18 → 15 words (**2581/2605**, headroom **24**, ≥20 required by `compound-promote` dry-render; zero cap bump). | **Selected** — high ICP value for Segment B Next.js/Vercel founders with minimal vendor-steering, security, and allowlist-churn surface. |
| **Approach B: Broader pack (35 skills), ship now** | Exclude only 6 hard-conflict/meta skills; keep `ai-gateway`, `bootstrap`, `create-a-backend`, `build-agents` behind router guardrails. | Same 15-word description (headroom 24). | Rejected — conflicts with `soleur:ai-elements`'s hard no-AI-Gateway rule and widens vendor-pitch / `scan_allowlist` surface. |
| **Approach C: Curated pack (31 skills), blocked on `#14066`/`#14094`** | Same 31-skill scope as A, deferred until weekly sync noise-reduction issues land. | Same 15-word description (headroom 24). | Rejected — adds unnecessary delay for a high-ICP platform; `#14151` already tracks sync-noise prioritization independently. |

## Key Decisions

| Decision | Choice | Rationale |
|---|---|---|
| **Upstream repository & ID** | `vercel/vercel-plugin`, provider ID `vercel`, `entry_skill: "vercel.md"` | Official Vercel org repo with comprehensive hosting/platform docs, Apache-2.0 grant, and an umbrella ecosystem graph (`vercel.md`). Zero `sync-providers.mjs` or `schema_version: 1` changes needed (Ruled by CTO agent). |
| **License & Apache-2.0 §4(a)** | Admit under `Apache-2.0`; pin upstream 12-line `LICENSE` via `license_sha256`; add `plugins/soleur/NOTICE` block reproducing the 12-line grant verbatim with `Full licence text: licenses/Apache-2.0.txt` | 12-line header is Apache-2.0's Appendix grant (`NOASSERTION` on GitHub is a matcher artifact); `licenses/Apache-2.0.txt` already ships (Ruled by CLO agent — Conditional Pass). |
| **Duplicate mirror exclusion** | Exclude `**/upstream/**` (118 `.md` files across 10 skills) | Removes redundant raw upstream copies and reduces provenance/churn surface (`verifyHydratedPack` confirmed 0 foreign license markers across the remaining 181 files). |
| **Curated skill exclusions (10 skills)** | Exclude `vercel-agent`, `eve`, `build-agents`, `is-agentic`, `knowledge-update`, `verification`, `react-best-practices`, `ai-gateway`, `bootstrap`, `create-a-backend` | Eliminates competing assistant (`vercel-agent`), opinionated agent/backend scaffolds (`eve`, `build-agents`, `bootstrap`, `create-a-backend`), external `npx` scorer (`is-agentic`), session promo (`knowledge-update`), QA overlap (`verification`), `nextjs-react` duplicate (`react-best-practices`), and `ai-elements` conflict (`ai-gateway`). Leaves **31 core platform/SDK skills**. |
| **Router guardrails (`provider-skills/SKILL.md` Step 3 item 8)** | Add explicit Vercel rules: never read/grep/print `.env.local` or Vercel CLI `auth.json` (Linux/macOS/Windows paths); verify `.env.local` is gitignored before `vercel env pull`; consume `VERCEL_TOKEN`/`VERCEL_OIDC_TOKEN` inline only; prohibit unapproved `npx skills add`, `vercel install` (auto-installs `skills.sh`), `pnpm i -g vercel`, or `vercel telemetry` edits; use `mcp.vercel.com` only if already connected; never fetch excluded skills linked from `vercel.md`; enforce `soleur:nextjs-react` and `soleur:ai-elements` precedence over overlapping Vercel docs | Preserves single-user-incident trust boundary across CLI and Hosted Concierge without editing `.mcp.json` or triggering `docs/legal/*` / `soleur:gdpr-gate` (Ruled by CTO + CLO agents). |
| **Description word budget** | Tighten `provider-skills/SKILL.md` (and Cursor mirror) description to 15 words (`"Load read-only reference skills for cloud providers (Cloudflare, AWS, Google Cloud, Azure, Vercel) and Terraform."`) | Current model-visible total is `2584 / 2605` (21 headroom; `compound-promote` dry-render needs ≥20). Tightening from 18 → 15 words increases headroom to **24** with zero budget bump (Ruled by CTO agent). |
| **Legal & compliance docs** | Add `Vercel, Inc.` to `provider-skills/SKILL.md` Non-endorsement, add `plugins/soleur/NOTICE` attribution, add ADR-347 Amendment (4), add merge-conditioned `knowledge-base/legal/compliance-posture.md` row/comment. No `docs/legal/*`, `TC_VERSION`, or `soleur:gdpr-gate` edits. | Zero Concierge egress; unchanged `codeload.github.com` host; `#14067` (OPEN) already owns CLI GitHub-fetch disclosure (Ruled by CLO agent). |
| **Weekly sync noise & messaging** | Ship now without blocking on `#14066`/`#14094` (tracked in `#14151`); minimize `scan_allowlist` entries by excluding borderline churning files if needed. Keep launch copy docs/changelog-only (no Segment B homepage/onboarding copy edits). | Balances immediate ICP value against 82-commits/30d upstream velocity; avoids premature marketing claims. |
| **Productize check (Phase 2.5)** | No separate productize skill candidate needed | ADR-347 + `sync-providers.mjs` + `scheduled-provider-skills-sync.yml` already productize provider pack onboarding and weekly syncs. |

## Open Questions

- **Plan/Work audit of remaining `HIGH-RISK` files in the 31-skill subset:** The full 181-file scan flagged 8 `HIGH-RISK` files (first: excluded `skills/ai-gateway/references/spend-observability.md`). During `soleur:plan` / `soleur:work`, audit every remaining `HIGH-RISK` file inside the 31-skill subset: exclude true positives via `exclude_globs` and allowlist only audited, hash-pinned false positives.
- **Plan/Work provenance spot-check:** Spot-check retained skills in the 31-skill subset for any non-Vercel third-party copyright notices before pinning (CLO Condition 4).
- **Segment B onboarding / supported-stacks copy expansion** *(out of scope)*: Highlighting Vercel on public Segment B onboarding pages is deferred to a future marketing pass once the pack ships.
- **`vercel-labs/agent-skills` re-evaluation** *(out of scope)*: Blocked by missing `LICENSE`; only revisit if Vercel adds an ADR-347-allowed SPDX license and unique value beyond `vercel/vercel-plugin` + `soleur:nextjs-react`.

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Product

**Summary:** Strong ICP fit for Segment B founders hosting Next.js MVPs on Vercel at zero prompt-budget cost, provided scope is curated to hosting/platform skills (excluding `vercel-agent`, `eve`, `build-agents`, `is-agentic`, `knowledge-update`, `verification`, `react-best-practices`, and `ai-gateway`/`bootstrap`/`create-a-backend` steering surfaces) and `soleur:nextjs-react` / `soleur:ai-elements` precedence is preserved.

### Legal

**Summary:** Conditional Pass with zero legal blockers: the 12-line Apache-2.0 `LICENSE` is admissible under ADR-347 Criterion 1 (`Apache-2.0`), with §4(a) discharged via `plugins/soleur/NOTICE` pointing to `licenses/Apache-2.0.txt`. Requires `Vercel, Inc.` non-endorsement notice, router guardrails (`VERCEL_TOKEN`, `vercel telemetry`, `mcp.vercel.com`, `npx skills add`), ADR-347 amendment, merge-conditioned `compliance-posture.md` row, auditing the 8 `HIGH-RISK` files, and spot-checking zero non-Vercel copyrights; no `docs/legal/*` edits or `soleur:gdpr-gate` trigger (`#14067` owns CLI GitHub-fetch disclosure).

### Engineering

**Summary:** Clean architectural fit under ADR-347 (`schema_version: 1`, zero `sync-providers.mjs` or Dockerfile changes) using `entry_skill: "vercel.md"` and `exclude_globs` for `**/upstream/**` plus meta/overlapping skills. Requires explicit Step 3 item 8 secret/installer/MCP guardrails, tightening `provider-skills/SKILL.md` (and Cursor mirror) description to ≤15 words to preserve ≥21-word headroom, and minimizing `scan_allowlist` entries given 82-commits/30d upstream velocity while `#14066`/`#14094` remain open.

### Marketing

**Summary:** High positioning value for Segment B founders ("works with your existing Vercel account — no migration") and technical CLI builders completing the core cloud matrix. Requires adding `Vercel, Inc.` to the non-endorsement notice, excluding or fencing competing/upsell surfaces (`vercel-agent`, `marketplace` upsells), and keeping messaging docs/changelog-only with no Vercel logos or "official integration" phrasing.

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.

## Next Steps

→ Use `/soleur:plan` for implementation details (full 31-skill `HIGH-RISK` audit, exact `providers.lock.json` pin, `provider-skills/SKILL.md` Step 3 item 8 drafting, `NOTICE`/ADR-347/`compliance-posture.md` updates, and `provider-skills.test.ts` coverage).
