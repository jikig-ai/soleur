---
title: "Hosted-tier parked drafts can bypass sentence-local #9579 regex and drift from Privacy Policy erasure bounds"
date: 2026-12-09
category: workflow-patterns
tags:
  - marketing
  - legal-compliance
  - privacy-overclaim
  - distribution-content
  - review-panel
pr_reference: "#13806"
---

# Hosted-tier parked drafts can bypass sentence-local `#9579` regex and drift from Privacy Policy erasure bounds

## Problem

While publishing the Beat 2 hosted-memory announcement (`2026-12-08-kb-semantic-stage3-hosted-ga.md`, staged as `status: parked` in PR `#13750`) and refreshing Beat 1 (`2026-12-07-company-notes-disappear-when-you-rephrase.md`), two pre-existing compliance gaps survived initial planning and local CI checks:

1. **Sentence-local `#9579 Guard 1` blind spot:** `plugins/soleur/test/seo-aeo-drift-guard.test.ts` checks `HOSTED_RE && PRIVACY_OVERCLAIM_RE` per sentence on built blog HTML only. Splitting a colon-joined sentence (`: your` -> `. Your`) satisfied the sentence regex mechanically while leaving hosted-tier `"private"` / `"privately"` / `"encrypted server storage"` claims across the blog title, slug, prose, AND three auto-scheduled social lines in `distribution-content/` (which the blog HTML guard does not scan). That directly tripped `knowledge-base/legal/audits/2026-10-counsel-review-9579.md` trigger `(4)` (`2026-10-06-clo-9580` §6 Item 2) and omitted the `#8624` host-held-passphrase LUKS2 qualification and Anthropic AI-model processor disclosure (`2026-12-counsel-review-13311.md`).
2. **Erasure overclaim vs. `docs/legal/privacy-policy.md` §4.7 / §7:** Unqualified marketing lines ("close a workspace, and its search data disappears automatically with the source file", "automatic cleanup when you delete anything") contradicted `deleteWorkspace` (single-host only outside account deletion), `deleteAccount` (async cross-server reconciler, solo workspaces only — shared workspaces stay intact), and `pruneDeletedKbSemanticDocs` (sync-time pruning).
3. **External-counsel phrasing on Beat 1:** Calling the three closed engineering/data-handling checks `"legal and data-handling checks ... complete"` risked reading as external counsel sign-off while External-counsel Trigger `#1` remained OPEN under founder risk-acceptance.

## Root Cause

- A parked draft authored in an earlier PR was treated as pre-cleared prose rather than re-audited against `#9579` trigger `(4)` and `docs/legal/privacy-policy.md` when promoted from `status: parked` to `status: scheduled` + published blog post.
- A mechanical regex pass (`seo-aeo-drift-guard.test.ts`) was treated as sufficient evidence of compliance even though it only inspects single sentences on built blog pages and skips `knowledge-base/marketing/distribution-content/*.md`.

## Solution

- Routed `security-sentinel`'s findings and `D2` dissent to `soleur:legal:clo` (`L1`, `D2-r`, `L3`), which amended `D2` and supplied General-register replacement wording:
  - Renamed Beat 2 pre-publication from `...-privately` to `...-by-meaning` across blog post, OG PNG, `seo-bulk-redirects.tf`, `distribution-content/`, `campaign-calendar.md`, and `content-strategy.md`.
  - Replaced all hosted-tier `"private"` / `"privately"` / unqualified `"encrypted server storage"` phrasing with bounded factual claims (`"without sending your notes to a third-party search vendor"`, `"on Soleur's EU servers"`) and added a plain-English disclosure that active AI conversations using matched note details still run through Anthropic under the standard privacy policy.
  - Narrowed all five Beat 2 deletion statements to match `docs/legal/privacy-policy.md` §4.7 / §7 and removed `"legal and"` from Beat 1's blog refresh.
  - Removed the duplicate `## Founder Blog` body from Beat 2's distribution file so `plugins/soleur/docs/blog/` is the single source of truth.

## Prevention

- Whenever promoting a `status: parked` hosted-tier announcement to `status: scheduled` + a published blog post, check BOTH the blog post AND `distribution-content/*.md` against `#9579` trigger `(4)` (zero hosted `"private"` / `"privately"` / unqualified `"encrypted"` claims anywhere in the piece, not just sentence-local regex splits) and cross-check every deletion/retention promise against `docs/legal/privacy-policy.md` §4.7 / §7.
- Remove staging `## Founder Blog` sections from `distribution-content/*.md` in the same PR that publishes the canonical post under `plugins/soleur/docs/blog/`.

## Session Errors

1. System `python3` lacked `PIL`/`Pillow` (`ModuleNotFoundError`); resolved empirically via `/usr/bin/rsvg-convert -w 1200 -h 630`.
2. Initial `decision-challenges.md` row `D6` tripped `scripts/lint-infra-no-human-steps.py` via negative-phrase co-occurrence of "Terraform apply" and "manual"; reworded to CI-only framing.
3. Initial `decision-challenges.md` used multi-category `operator (scope / schedule / brand)` on `D8` and `pending - assumed` on `taste` row `D4`; fixed to single-category rows and blank `taste` ruling cell.
4. Initial full-regeneration of `campaign-calendar.md` dropped unrelated historical `stale`/`parked` rows previously listed under `## Published`; caught via `git diff` and replaced with a surgical update matching `7e4e97d854`.
5. `seat-liveness.sh sweep` rejected `--status completed` (unknown flag); advisory sweep logged without blocking.
6. Mechanical `: your` -> `. Your` split (`D2`) cleared sentence-local `#9579 Guard 1` while leaving substantive hosted-tier privacy and erasure overclaims across Beat 2 blog and unguarded `distribution-content/`; caught by `security-sentinel` and amended by `soleur:legal:clo` (`D2-r`, `L1`, `L3`) pre-publication.
