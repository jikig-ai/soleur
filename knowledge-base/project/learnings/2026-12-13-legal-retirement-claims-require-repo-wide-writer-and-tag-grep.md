---
title: Legal retirement claims require a repo-wide writer and tag grep, and multi-command verification requires set -e
date: 2026-12-13
category: legal-compliance
module: docs/legal, knowledge-base/legal, plugins/soleur/test/segment-b-positioning-guard.test.ts
tags: [legal, gdpr, buttondown, guard-1, review, verification, bash]
issues: [14087, 14091, 14089, 14128]
---

# Learning: legal retirement claims require a repo-wide writer and tag grep, and multi-command verification requires `set -e`

## Problem

1. **Retired-tag prose contradicted a live production writer and omitted a live site-wide tag:** PR `#14128` initially declared both `pricing-waitlist` and `homepage-waitlist` "retired as of Wave 2b" and enumerated active Buttondown tags as `beta-updates`, `beta-applicant`, and `regulated-waitlist`. Two review seats (`security-sentinel` and `code-quality-analyst`) caught that `apps/web-platform/app/shared/[token]/page.tsx` mounts `<CtaBanner />` (`apps/web-platform/components/shared/cta-banner.tsx`), which still posts to `POST /api/waitlist` -> `WAITLIST_TAG = "pricing-waitlist"` (`apps/web-platform/app/api/waitlist/waitlist.ts`), and that `plugins/soleur/docs/_includes/newsletter-form.njk` (included site-wide in `base.njk`) still submits the active `newsletter` tag.
2. **A multi-command verification shell script omitted `-e` (`set -o pipefail` alone):** When `bun test plugins/soleur/test/segment-b-positioning-guard.test.ts` failed (`39 pass, 1 fail`) because the new `Jikigai` recurring-price fixture expected `soleur-price` instead of `soleur-recurring-price`, the script kept running and printed `ALL_FIX_CHECKS_OK` with exit code `0`. Only the fresh-eyes verification seat caught the failure before merge.
3. **Lexicographical sort order made a second-member guard fixture vacuous:** `walkSite` sorts directory entries with `readdirSync(dir).sort()`, so a two-page fixture with clean `legal/privacy-policy/index.html` (`p`) and violating `legal/disclaimer/index.html` (`d`) visited the violating page first, leaving a first-only short-circuit mutant unkilled.

## Solution

1. **CLO Binding Rulings R1–R3:** Rejected a silent `WAITLIST_TAG` swap (changing the tag without rewriting `cta-banner.tsx`'s waitlist consent copy would violate GDPR Art. 5(1)(b) / Art. 6(1)(a)). Truthfully qualified Privacy Policy, GDPR Policy, Data Protection Disclosure, Eleventy mirrors, Article 30 PA-6, `compliance-posture.md` (adding visible `Active Compliance Items` and `Completed Compliance Work` rows), and `2026-12-counsel-review-14087.md` to list all four active tags (`newsletter`, `beta-updates`, `beta-applicant`, `regulated-waitlist`) alongside retired `homepage-waitlist` and partially retired `pricing-waitlist`, and recorded the hard pre-purge cutover prerequisite on `#14089`.
2. **Guard 1 hardening:** Added `rel.startsWith("legal/")` to `caasFree` and `Jikigai` to `SOLEUR_OFFER_NOUN`/`SELF_REFERENCE`, derived expected legal pages from `docs/legal/*.md`, swapped the Mutation #4 fixture to `acceptable-use-policy` (clean) before `privacy-policy` (violating) with `expect(scanned).toEqual(...)`, fixed `soleur-recurring-price` expectations (`40/40` pass under `set -euo pipefail`), and iterated both `content` and `value` in `microdataPrices`.

## Key Insight

- Never claim a data collection surface or tag is "retired" or publish a closed active-tag list from one PR's scope alone — grep every live writer across both `plugins/soleur/docs/` and `apps/web-platform/` before drafting legal prose.
- Never run a multi-command verification script with `set -o pipefail` alone; always use `set -euo pipefail` (and avoid `| head` on multi-line commands under `pipefail`, which triggers SIGPIPE 141).
- Any second-member fixture over a sorted directory walk must place the clean member lexicographically before the violating member and assert the visited `scanned` array order.

## Session Errors

1. **Unqualified `pricing-waitlist` retirement claim and omitted `newsletter` tag in legal prose** — Recovery: Routed to CLO for binding Rulings R1–R3, updated Privacy Policy / GDPR Policy / DPD + mirrors + Article 30 + `compliance-posture.md` + `2026-12-counsel-review-14087.md`, repinned SHAs, and logged the pre-purge cutover requirement on `#14089`. **Prevention:** Before declaring any tag/surface retired or enumerating active tags in legal prose, run `git grep` across both `plugins/soleur/docs/` and `apps/web-platform/` for every submitter/endpoint and verify every hit against the prose.
2. **Verification command used `set -o pipefail` without `-e`, masking a failing `bun test` (`39/40`) behind `ALL_FIX_CHECKS_OK`** — Recovery: Caught by `fix-round-verifier`; fixed `soleur-recurring-price` expectations and re-ran under `set -euo pipefail` (`40/40` pass). **Prevention:** Always start multi-command verification shells with `set -euo pipefail` and inspect each test runner's pass/fail summary line directly.
3. **`technical-ruling-gate.sh` rejected `decision-challenges.md` (`technical (legal)` class and `(deepen-plan audit):` ruling format)** — Recovery: Normalized all rows to `technical` and `Ruled by CLO agent, 2026-12-13: <decision> - <rationale>`; re-ran gate (`[PASS] 13 rows examined`). **Prevention:** Run `technical-ruling-gate.sh --branch` immediately after writing or editing `decision-challenges.md`.
4. **Mutation #4 `scanSite` fixture placed violating `disclaimer` (`d`) lexicographically before clean `privacy-policy` (`p`)** — Recovery: Swapped to `acceptable-use-policy` (clean) then `privacy-policy` (violating) and asserted `expect(scanned).toEqual(...)`. **Prevention:** Whenever a second-member test walks a sorted directory, choose lexicographically ordered names and assert the exact `scanned` order.
5. **`npm --prefix apps/web-platform exec -- tsc --noEmit` ran from repo root without finding `tsconfig.json`** — Recovery: Ran `cd apps/web-platform && npx tsc --noEmit` (`TSC_OK`). **Prevention:** Invoke `tsc --noEmit` from inside `apps/web-platform/` or via `npm --prefix apps/web-platform run typecheck`.
6. **`set -euo pipefail` combined with `| head -n 3` exited `141` (SIGPIPE) on multi-line linter output** — Recovery: Re-ran linters with `>/dev/null` or `tail` instead of `head`. **Prevention:** Never pipe multi-line output into `head` under `set -o pipefail`.
