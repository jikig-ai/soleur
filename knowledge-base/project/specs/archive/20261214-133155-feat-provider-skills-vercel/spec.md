---
date: 2026-12-14
lane: cross-domain
brand_survival_threshold: single-user incident
issue: "#14167"
pr: "#14166"
brainstorm: knowledge-base/project/brainstorms/2026-12-14-provider-skills-vercel-brainstorm.md
---

# Feature: Vercel Provider Skill Pack (`vercel/vercel-plugin`)

## Problem Statement

Soleur ships read-only, SHA-pinned external provider skill packs for Cloudflare, AWS Core, Google Cloud, Azure, and Terraform under `soleur:provider-skills` (ADR-347), but lacks an equivalent pack for Vercel — one of the primary hosting platforms for Segment B founders' Next.js/web MVPs. Upstream candidates `vercel-labs/skills` (`npx skills` remote installer) and `vercel-labs/agent-skills` (unlicensed) do not satisfy ADR-347's security and licensing boundaries, whereas `vercel/vercel-plugin` ships 41 platform skills plus a root ecosystem graph (`vercel.md`) under Apache-2.0.

## Goals

- Onboard `vercel/vercel-plugin` as provider ID `vercel` in `plugins/soleur/providers.lock.json` (`schema_version: 1`) with zero `sync-providers.mjs` or Concierge `Dockerfile` architecture changes.
- Deliver a curated subset of **31 core Vercel hosting/platform and SDK skills** plus `vercel.md` (`entry_skill`) across all local CLI harnesses and Hosted Concierge (`app.soleur.ai`) under ADR-347's read-only, zero-egress trust boundary.
- Preserve `SKILL_DESCRIPTION_WORD_BUDGET` headroom (≥21 words for `compound-promote` dry-render) without bumping the cap.
- Satisfy CLO Conditional Pass requirements (Apache-2.0 §4(a) via `plugins/soleur/NOTICE`, `Vercel, Inc.` non-endorsement notice, router guardrails, ADR-347 amendment, merge-conditioned `compliance-posture.md` row, `HIGH-RISK` audit, and non-Vercel copyright spot-check).

## Non-Goals

- Onboarding `vercel-labs/skills` (`npx skills` CLI / `find-skills` unpinned remote installer) or `vercel-labs/agent-skills` (no `LICENSE` file).
- Including the 10 excluded upstream skills (`vercel-agent`, `eve`, `build-agents`, `is-agentic`, `knowledge-update`, `verification`, `react-best-practices`, `ai-gateway`, `bootstrap`, `create-a-backend`) or `**/upstream/**` duplicate mirror directories.
- Shipping upstream hooks, executable scripts, agents, commands, or `.mcp.json` (`mcp.vercel.com` OAuth wiring).
- Modifying `docs/legal/*`, legal mirrors, `LEGAL_DOC_SHAS`, or `TC_VERSION` (`#14067` owns local CLI GitHub-fetch disclosure).
- Resolving `#14066` or `#14094` (weekly sync noise reduction; tracked independently under `#14151`).
- Changing Segment B homepage or onboarding marketing copy (docs/changelog-only messaging for this feature).

## Functional Requirements

### FR1: Curated Vercel Pack Lockfile Pin

Pin `vercel` (`vercel/vercel-plugin`) in `plugins/soleur/providers.lock.json` with `license: "Apache-2.0"`, 40-char `commit_sha`, 64-char `archive_sha256` and `license_sha256`, `notice_sha256: null`, `entry_skill: "vercel.md"`, `include_globs: ["vercel.md", "skills/**/*.md"]`, `exclude_globs` excluding `**/upstream/**` and the 10 excluded skill directories (`skills/vercel-agent/**`, `skills/eve/**`, `skills/build-agents/**`, `skills/is-agentic/**`, `skills/knowledge-update/**`, `skills/verification/**`, `skills/react-best-practices/**`, `skills/ai-gateway/**`, `skills/bootstrap/**`, `skills/create-a-backend/**`, plus any true-positive `HIGH-RISK` paths discovered during plan/work audit), `strip_rules: []`, and hash-pinned `scan_allowlist` entries strictly for audited false positives.

### FR2: Router Integration & Description Budget Preservation

Update `plugins/soleur/skills/provider-skills/SKILL.md` (and exact `description:` mirror in `plugins/soleur/cursor/skills/soleur-provider-skills/SKILL.md`) to:

- Tighten `description:` to ≤15 words (e.g., `"Load read-only reference skills for cloud providers (Cloudflare, AWS, Google Cloud, Azure, Vercel) and Terraform."`), raising model-visible headroom from 21 to 24 words (2581/2605).
- Add `Vercel, Inc.` to the Non-endorsement notice.
- Add `vercel` to the Supported Providers table and Step 1 ID list + project config markers (`vercel.json`, `vercel.ts`).

### FR3: Vercel Trust, Precedence & Secret Guardrails (Step 3 Item 8)

Add Step 3 item 8 in `plugins/soleur/skills/provider-skills/SKILL.md` specifying:

- Read `<pack-dir>/vercel.md` first as the umbrella ecosystem graph to pick the relevant skill(s), then read only matched `skills/<topic>/SKILL.md` and referenced `.md` files; never fetch excluded skills linked from `vercel.md` from any remote.
- Never read, grep, or print `.env.local` or Vercel CLI `auth.json` (`~/.local/share/com.vercel.cli/auth.json`, `~/Library/Application Support/com.vercel.cli/auth.json`, `%APPDATA%/com.vercel.cli/auth.json`); verify `.env.local` is gitignored before `vercel env pull`; consume `VERCEL_TOKEN` / `VERCEL_OIDC_TOKEN` inline within one command only.
- Never run `npx skills add`, `vercel install` / `vercel integration add` (which auto-installs unpinned `skills.sh` skills), `pnpm i -g vercel`, or `vercel telemetry` mutations without explicit user approval; use `mcp.vercel.com` only if already connected (never register `.mcp.json`).
- Enforce Soleur skill precedence: `soleur:nextjs-react` and `soleur:ai-elements` (including its no-AI-Gateway/no-new-key hard rule) override overlapping Vercel skill guidance; keep stack advice neutral and never surface Marketplace upsells unprompted.

### FR4: Legal Attribution, ADR Amendment & Compliance Ledger

- Update `plugins/soleur/NOTICE` with a `vercel/vercel-plugin` entry (`Pinned in: plugins/soleur/providers.lock.json (id: vercel)`), reproducing the 12-line Apache-2.0 `LICENSE` grant verbatim, pointing to `Full licence text: licenses/Apache-2.0.txt`, and adding the Vercel non-endorsement notice (omitting skill counts per `#14067` `LCA-2`).
- Record ADR-347 Amendment (4) in `knowledge-base/engineering/architecture/decisions/ADR-347-multi-provider-external-skill-packs.md` covering the 12-line Apache-2.0 grant, `**/upstream/**` + curated exclusions, and router guardrails.
- Add the `vercel` row and merge-conditioned CLO HTML comment (referencing `#14067` and the zero-GDPR-impact basis) to `knowledge-base/legal/compliance-posture.md`.
- Update `plugins/soleur/README.md` (`provider-skills` row) and `scripts/probe-provider-skills.sh` (`vercel` ID check).

### FR5: Dual-Surface Read-Only Delivery

Hydrate cleanly via `node plugins/soleur/scripts/sync-providers.mjs hydrate --provider vercel --scan` on local CLI harnesses (`~/.soleur/providers/vercel@<sha>/`) and bake automatically in Hosted Concierge Docker builds (`/usr/local/share/soleur/providers/vercel@<sha>/`) with zero runtime egress and zero `Dockerfile`/`provider-path.ts` edits.

## Technical Requirements

### TR1: Offline Security Scan & True-Positive Exclusion

Run `SKILL_SECURITY_SCAN_OFFLINE=1` full-corpus `scanHydratedPack` over the hydrated 31-skill + `vercel.md` pack. Audit every `HIGH-RISK` hit line-by-line: exclude any true positive via `exclude_globs` and allowlist only audited false positives pinned by `content_sha256` + `rule_ids`. Minimize `scan_allowlist` count to limit weekly sync friction while `#14094` remains open.

### TR2: Provenance & License-Marker Verification

Verify `verifyHydratedPack` passes with `0` `foreign_license_marker` errors, `0` forbidden feedback directives, and `0` non-UTF8/traversal errors, and spot-check retained skills in the 31-skill subset for zero non-Vercel third-party copyright notices before pinning (CLO Condition 4).

### TR3: Router Scan & Test Suite Coverage

Run `plugins/soleur/skills/skill-security-scan/scripts/run-scan.sh` on the edited `provider-skills/SKILL.md` (avoiding `<placeholder>` tokens before `.env` paths and bare `references/...` tokens). Update `plugins/soleur/test/provider-skills.test.ts` (`REQUIRED_IDS`, `PROBE_EXPECTED_MSG`, `STEP1_ID_LIST`, `STEP3_SHAPE`, Vercel guardrail assertions) and verify `components.test.ts`, `cursor-name-map.test.ts`, `compound-promote-create-dry-render.test.ts`, and `provider-skills.test.ts` all pass.

### TR4: No Regression on Provider-Agnostic Infrastructure

Confirm `apps/web-platform/Dockerfile`, `apps/web-platform/server/provider-path.ts`, `plugins/soleur/scripts/install-opencode-adapter.ts`, `.github/workflows/scheduled-provider-skills-sync.yml`, and `docs/legal/*` require zero edits.
