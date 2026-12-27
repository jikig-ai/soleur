---
title: "docs: revert DPD §10.3(b) per-host erasure qualification and close #13364"
type: fix
date: 2026-12-07
slug: docs-revert-dpd-erasure-qualification
branch: feat-one-shot-13364-erasure-docs-pra
issue: 13364
closes: 13364
priority: p1-high
domain: legal
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# docs: revert DPD §10.3(b) per-host erasure qualification and close #13364

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

## Enhancement Summary

**Deepened on:** 2026-12-07
**Sections enhanced:** 6 (Proposed Solution, Technical Considerations, Observability, Implementation Phases, Acceptance Criteria, Dependencies & Risks)
**Research & review agents used:** Repo Research Analyst, Learnings Researcher, Chief Legal Officer (`soleur:legal:clo`), Chief Product Officer (`soleur:product:cpo`), 5-agent Plan Review panel (DHH Rails Reviewer, Kieran Rails Reviewer, Code Simplicity Reviewer, Architecture Strategist, Spec Flow Analyzer), plus Round-1 Implementation-Realism verification pass.

### Key Improvements

1. **All 11 CLO-drafted blocks persisted verbatim** in both `## Proposed Solution` and `knowledge-base/project/specs/feat-one-shot-13364-erasure-docs-pra/clo-drafted-texts.md` (with CLO-confirmed terminal periods on Blocks 1–7, semicolon fix on Privacy Policy §4.7 Block 4, and conjunctive `FINDING_ISSUES` note in Addendum §3).
2. **Observability & Check 10 alignment:** Added `## Observability` (`discoverability_test.command: bash scripts/probe-legal-corpus-truth.sh`, `expected_output: "CORPUS-OK"`, verified <1s with `probe-verb-gate.sh` and zero credentials) because `apps/web-platform/lib/legal/legal-doc-shas.ts` matches `SENSITIVE_PATH_RE` (`deepen-plan` §4.7 & `preflight` Check 10).
3. **CI, Eleventy, markdownlint, and post-merge release blast radius grounded empirically:** Fixed `npm run build` → `npm run docs:build`, added `bash scripts/markdown-lint.sh --repo-sweep` to Phase 3 & AC-6, documented the 3 post-merge workflows triggered by merge (`web-platform-release.yml` prod swap via `legal-doc-shas.ts`, `version-bump-and-release.yml` requiring `semver:patch`, and `deploy-docs.yml`), and encoded the `soleur:ship` Phase 5.5 `counsel-review-clo-attestation.md` override (append inside `2026-12-counsel-review-13173.md`, no new audit file, no edit to existing `status:` line).
4. **Verification precision:** Fixed `TS-6` claim-absence / non-overclaim predicates (`does not overwrite|without overwriting`, clause-scoped `"only on the web (server|host)"`, and paren-depth-aware italic stripping), enumerated all 3 date formats + PA-2 `Authority:` cross-ref for Merge-Date Condition (1), and collapsed AC-4 into an exact diff-file-list check.

### New Considerations Discovered

- **Conjunctive `FINDING_ISSUES=(13364 13365)` gate (`scripts/cf-lb-predispatch-audit-check.sh`):** While `#13365` remains `OPEN`, `cf-lb-overlay.yml mode=serve` still requires `finding_b: "accepted-for-dispatch; interim_cure: D28"` and `d39_read:` in pre-dispatch audit frontmatter or it refuses and spends the single-use audit path — now documented in Addendum §3 under `#13351` and `## Dependencies & Risks`.
- **Production container deploy on merge:** Touching `apps/web-platform/lib/legal/legal-doc-shas.ts` triggers `web-platform-release.yml` after CI on `main`; post-merge verification must monitor all three workflows (`web-platform-release.yml`, `version-bump-and-release.yml`, `deploy-docs.yml`) to green.

## Overview

Revert the Data Protection Disclosure §10.3(b) per-host workspace erasure qualification (canonical and Eleventy mirror, with SHA re-pin), update the seven sibling live December 3, 2026 `#13311` / `#13364` hosted knowledge-base semantic search single-host erasure clauses across DPD, Privacy Policy, GDPR Policy, and Article 30 Register PA-2, record the CLO/CPO confirmation that the Delete Account dialog and T&C §14.1b need no edit, and append the merge-conditioned Finding B (`#13364`) discharge record to `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` and `knowledge-base/legal/compliance-posture.md` so PR `#13664` closes `#13364` cleanly.

## Research Insights

### Premise Validation (Phase 0.6)

- **GitHub issues / PRs verified live:**
  - `#13364` is `OPEN` (target issue, P1, blocks `#12986`).
  - `PR #13387` is `MERGED` (`2026-12-04T14:57:05Z`, merge commit `8301f2a57f364ca0f2d6193f0532bffe673a146c`, deployed to both `soleur-web-1` and `soleur-web-2` on `2026-12-04`, release run `47359980662`; migrations `195`, `196`, `197` applied; `/health` serving `8301f2a57f`).
  - All five CLO L2 preconditions are verified on `#13364`:
    1. PR `#13387` merged and deployed to both hosts on December 4, 2026;
    2. `workspace-tree-erasure-status.sh --since 20m --build 8301f2a57f364ca0f2d6193f0532bffe673a146c` returned `RECONCILER_OK open=0 failed=0 oldest_open_age_s=0` on both `soleur-web-1` and `soleur-web-2` (`#13364` `issuecomment-7415848146`);
    3. Reconciler (`startWorkspaceTreeErasureReconciler` in `apps/web-platform/server/workspace-tree-erasure-reconciler.ts`, `RECONCILER_INTERVAL_MS = 5 * 60_000` = 5 minutes + immediate tick at boot) calls `reapIfOwnerGone` → `reapWorkspaceTenantArtifacts` (`apps/web-platform/server/workspace.ts`), deleting `WORKSPACES_ROOT` + `WORKTREE_ROOT` working copies (evicting any in-memory semantic index via `abortAndEvictWorkspaceSemanticIndex`), tenant-scoped `<id>.orphaned-<digits>` / `<slug>.orphaned-<digits>` siblings (`isOrphanOf`), CLI session transcripts (`transcriptTargets` / `sessionTranscriptDirs` / `claudeProjectSlug`), and `.dsar-export-<id>-<uuid>` temp dirs;
    4. D39 read recorded on `#13364` (`issuecomment-7385909007`: first completed production swap on `soleur-web-2` at `2026-11-18T16:07:28Z`, closing the `2026-11-18T12:44:04Z–14:08:06Z` window);
    5. Report-only orphan-sweep counts recorded on `#13364` (`issuecomment-7415848146`, December 4, 2026): `owner_gone=0`, `errors=0` across all four roots (`web-1 workspaces=10`, `web-1 worktree=0`, `web-2 workspaces=0`, `web-2 worktree=0`). Because `owner_gone=0`, `#13364` does not wait on `#13388`.
  - `#13559` (AC-P5 Sentry alert rule `dsar_workspace_source_unavailable`) is `CLOSED` via `PR #13561` (`MERGED` `2026-12-06T04:40:49Z`).
  - `#13388` (orphan-sweep live reap arm) is `OPEN` (non-blocking for `#13364` because `owner_gone=0`).
  - `#13419` (Delete Account dialog / tool / login copy for shared workspaces with remaining co-members) is `OPEN` (separate follow-up; `FLAG_TEAM_WORKSPACE_INVITE` is OFF in production).
- **Collision pre-check:** `collision-precheck.sh 13364` returned only our own draft PR `#13664` on `feat-one-shot-13364-erasure-docs-pra` and two unrelated `test-all.sh` processes in `.worktrees/feat-one-shot-ledger-renewal-doc-nits`. No duplicate PR or work collision.
- **ADR check:** `ADR-338-per-host-workspace-tree-erasure-ledger.md` and `ADR-068` align with the cross-host reconciler architecture; no ADR reversal or new mechanism is proposed.

### Mechanism Minimality Gate (Phase 0.6b)

**Property List:**

1. Published DPD §10.3(b) (canonical + Eleventy mirror, SHA-pinned) replaces the December 2, 2026 single-host working-copy deletion qualification with the CLO-ruled L2 cross-host erasure text (5 minutes + startup, CTO B-3 pending/confirmation wording matching §10.3(k), co-member cross-reference, present-tense non-overwrite reality while `#13365` is open, anchored November 5–December 4 working-copy window and March 18–December 4 conversation-resume-record window, and December 4 count=0 directory check).
2. All seven sibling live December 3, 2026 `#13311` / `#13364` hosted KB semantic search single-host erasure clauses (DPD §10.3(b) & §2.3(ak), Privacy Policy §4.7 & §7, GDPR Policy §3.7 & §8.4 — canonical + mirrors + `**Last Updated:**` + mirror hero dates + `LEGAL_DOC_SHAS` re-pins — plus Art. 30 PA-2 append-only `Superseded` blockquote) are updated in lockstep, explicitly separating cross-host account deletion (`deleteAccount`) from host-local whole-workspace deletion outside account deletion (`deleteWorkspace`, `tenantArtifacts: false`).
3. Delete Account dialog (`delete-account-dialog.tsx` / `account-deletion-copy.ts`) and T&C §14.1b are verified by formal CLO + CPO rulings as accurate with no edit required (`TC_VERSION` stays `2.6.1`, `TC_DOCUMENT_SHA` untouched).
4. `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` records the `#13364` Finding B discharge strictly append-only (conditioned on PR `#13664` merge, also recording discharge of `2026-12-counsel-review-13311.md` trigger 4 without editing that signed file), and `knowledge-base/legal/compliance-posture.md` updates `#13364` in-cell to `CLOSED` on merge and adds an in-cell `Superseded` marker on `#13352`'s `#13364` limb while `#13352` stays `OPEN`.
5. All legal CI gates, Eleventy docs build (`npm run docs:build`), and markdownlint (`scripts/markdown-lint.sh --repo-sweep`) pass, and Phase 5.5 Counsel-Review CLO-Attestation discharges PR `#13664` so `Closes #13364` in the PR body closes Finding B cleanly.

**Cut List:**

- No new lint script, test guard, migration, or workflow → existing legal CI gates already enforce SHA pinning, mirror lockstep, scope placement, heading/Last-Updated parity, register indexing, and corpus truth.
- No edit to `scripts/cf-lb-predispatch-audit-check.sh` → `FINDING_ISSUES=(13364 13365)` dynamically reads GitHub issue state (conjunctive caveat while `#13365` stays open is documented in Addendum §3 and `## Dependencies & Risks`).
- No edit to `scripts/encryption-posture-ledger.json` → `web_host.container_writable_layer` tracks `#13365` and already cites PR `#13387` / `#13364` per-host reconciler.
- No edit to `apps/web-platform/components/settings/delete-account-dialog.tsx`, `apps/web-platform/lib/legal/account-deletion-copy.ts`, `docs/legal/terms-and-conditions.md`, `apps/web-platform/lib/legal/tc-version.ts`, or `knowledge-base/legal/audits/2026-12-counsel-review-13311.md` → ruled accurate / untouched by CLO `R-L2-DIALOG-TC`, `R-L2-AUDIT-CLOSE`, and CPO C3 discharge.

### Key Codebase & Legal Surface Findings

- **Reconciler & deletion code anchors verified in worktree:**
  - `RECONCILER_INTERVAL_MS = 5 * 60_000` (5 minutes) and `startWorkspaceTreeErasureReconciler` (immediate `void tick()` at boot + `setInterval`) in `apps/web-platform/server/workspace-tree-erasure-reconciler.ts`.
  - `reapIfOwnerGone` → `reapWorkspaceTenantArtifacts` (`reapWorkspace(id, { tenantArtifacts: true })`) in `apps/web-platform/server/workspace.ts` — calls `abortAndEvictWorkspaceSemanticIndex` (`apps/web-platform/server/kb-semantic-service.ts`), deletes `WORKSPACES_ROOT` + `WORKTREE_ROOT` working copies and tenant-scoped `<id>.orphaned-<digits>` / `<slug>.orphaned-<digits>` siblings (`isOrphanOf`), CLI session transcripts (`transcriptTargets` / `sessionTranscriptDirs` / `claudeProjectSlug`), and `.dsar-export-<id>-<uuid>` temp dirs.
  - `deleteWorkspace` in `apps/web-platform/server/workspace.ts` calls `reapWorkspace(id, { tenantArtifacts: false })` and does NOT write to `workspace_tree_erasure_requests` — so whole-workspace deletion outside account deletion remains host-local.
  - `deleteAccount` in `apps/web-platform/server/account-delete.ts` writes the request row via `recordWorkspaceTreeErasureRequestWithRetry` (`apps/web-platform/server/workspace-tree-erasure-ledger.ts`).
  - `runOrphanSweep` and `ORPHAN_MIN_AGE_MS = 60 * 60_000` in `apps/web-platform/server/workspace-tree-orphan-sweep.ts` — scans UUID-named directories older than 1 hour across `WORKSPACES_ROOT` and `WORKTREE_ROOT`, skipping non-directory entries and not reading unused disk space.
- **Full legal-doc claim sweep (`docs/legal/`, `plugins/soleur/docs/pages/legal/`, `knowledge-base/legal/`):**
  - `acceptable-use-policy.md`, `cookie-policy.md`, `corporate-cla.md`, `disclaimer.md`, `individual-cla.md`, `terms-and-conditions.md` (canonical + mirrors): zero live `#13364` single-host qualifications.
  - `data-protection-disclosure.md` (+ mirror): `§10.3(b)` Sentence 2 (Dec 2 `#13173`/`#13364`) AND `§10.3(b)` Sentence 3 + `§2.3(ak)` (Dec 3 `#13311`/`#13364`).
  - `privacy-policy.md` (+ mirror): `§4.7` and `§7` (Dec 3 `#13311`/`#13364`).
  - `gdpr-policy.md` (+ mirror): `§3.7` and `§8.4` (Dec 3 `#13311`/`#13364`).
  - `knowledge-base/legal/article-30-register.md`: `PA-2` Dec 3 `#13311` amendment limb `(f)` carries D28/`#13364` single-host language. `PA-1` has no `#13364` single-host marker; `PA-39` already carries the Dec 2 `#13364`/`#13387` ledger extension.
- **Baseline verification run (2026-12-07):** `technical-ruling-gate.sh --branch` (`7 rows examined` PASS), `check-tc-document-sha.sh` (PASS), `lint-legal-scope-block-placement.sh --base origin/main` (PASS), `lint-legal-mirror-drift-baseline.sh --base origin/main` (PASS), `lint-legal-registers.sh` (`11/11` PASS), `probe-legal-corpus-truth.sh` (`CORPUS-OK`), and `vitest run test/legal-doc-consistency.test.ts test/legal-doc-shas-guard.test.ts` (`43/43` PASS). All 8 legal-doc `Replace:` targets verified `count=1` byte-for-byte in canonical and mirror; PA-2 quoted string verified `count=1` byte-for-byte on L99.

### Applicable Institutional Learnings & Gate Constraints

- **Three-way lockstep (`2026-05-29`, `2026-06-15`, `2026-11-02`):** Every edited `docs/legal/<doc>.md` updates in lockstep: (1) byte-identical body edits in `plugins/soleur/docs/pages/legal/<doc>.md`, (2) `**Last Updated:**` entry AND mirror hero `<p>Effective February 20, 2026 | Last Updated <Month D, YYYY></p>`, and (3) `LEGAL_DOC_SHAS` in `apps/web-platform/lib/legal/legal-doc-shas.ts`. Non-T&C edits never bump `TC_VERSION`.
- **Mirror drift ratchet (`scripts/lint-legal-mirror-drift-baseline.sh --base origin/main`):** Newly edited lines must be byte-identical (after `scripts/lib/legal-normalise.sh` link normalisation) between canonical and mirror; never touch pre-existing `#7465` drifting lines or the historical Dec 3 `**Amended:**` notices.
- **Append-only + merge-conditioned addenda (`2026-09-03`, `2026-09-14`, `2026-09-15`, `2026-10-04`):** Never overwrite signed audit sections; condition in-PR addenda and status flips on PR `#13664` merge; apply status updates in-cell; escape `|` as `\|` inside GFM table cells; avoid MD028 adjacent blockquotes; use `grep -F` / Python `split('\n')` on `article-30-register.md` (40+ kB lines with U+2028/U+2029).
- **Merge-Date Condition (1) (`2026-12-counsel-review-13173.md` Merge-date addendum):** Fixed historical dates (`March 18, 2026`, `November 5, 2026`, `December 4, 2026`, `**Amended:** December 3, 2026`) NEVER move. If merge slips past `2026-12-07` UTC, re-date ONLY the new publication/amendment dates across all three formats (`<Month D, YYYY>`, `<YYYY-MM-DD>`, `addendum_<YYYY_MM_DD>`) plus PA-2's `Authority:` heading cross-ref, re-pin `LEGAL_DOC_SHAS`, and re-run all AC-6 gates before merge.
- **PR body path hygiene (`register-update-pr-pattern.md`):** Backtick-quote ALL non-diff file paths (both implementation files and confirmed-untouched legal/UI files) in PR `#13664` body so `.github/scripts/check-pr-body-vs-diff.sh` stays green.

### Research Decision (Phase 1.6)

Strong local context (archived CLO L2 text, live reconciler code, legal docs, mirrors, registers, and CI gates are all in the worktree). External web research skipped.

## Problem Statement / Motivation

Finding B (`#13364`, CLO ruling D28) required qualifying DPD §10.3(b) on December 2, 2026 because account deletion reaped workspace working copies only on the web host that ran the deletion, leaving copies on other serving hosts until redeploy. On December 3, 2026, PR `#13450` (`#13311`, dark-launched hosted KB semantic search index) inherited that single-host `#13364` qualification across DPD (§2.3(ak), §10.3(b)), Privacy Policy (§4.7, §7), GDPR Policy (§3.7, §8.4), and Article 30 Register PA-2.

On December 4, 2026, PR `#13387` (`8301f2a57f`) deployed the per-host workspace-tree erasure ledger, 5-minute + startup reconciler, transcript erasure, and report-only orphan sweep to both `soleur-web-1` and `soleur-web-2`. All five CLO L2 preconditions on `#13364` (`RECONCILER_OK` on both hosts, transcript reaping, D39 web-2 swap read, and `owner_gone=0, errors=0` orphan-sweep count across all four roots) and AC-P5 (`#13559` via PR `#13561`) are now verified in production. Published legal disclosures, Article 30 PA-2, `2026-12-counsel-review-13173.md`, and `compliance-posture.md` must now be brought into lockstep with live behavior so Finding B is discharged and `#13364` closes (unblocking its limb of `#12986`).

## Proposed Solution

Apply the formal CLO rulings (`R-L2-DPD`, `R-L2-SEMANTIC`, `R-L2-DIALOG-TC`, `R-L2-AUDIT-CLOSE`, 3-item review-panel confirmation, and Merge-Date Condition (1)) and CPO sign-off conditions (`C1`–`C3`) recorded in `knowledge-base/project/specs/feat-one-shot-13364-erasure-docs-pra/decision-challenges.md`. All 11 verbatim blocks are mirrored in `knowledge-base/project/specs/feat-one-shot-13364-erasure-docs-pra/clo-drafted-texts.md` and inlined below so `soleur:work` executes without ambiguity:

### Exact Verbatim Text Blocks (CLO-Ruled, Ready for Implementation)

#### 1. DPD §10.3(b) Sentence 2 — Canonical (`docs/legal/data-protection-disclosure.md`) & Mirror (`plugins/soleur/docs/pages/legal/data-protection-disclosure.md`)

- **Keep Sentence 1 unchanged** (`- **(b)** Encrypted API keys and workspace data are deleted from Hetzner infrastructure, except for the residue described in this item and subject to item (k) where the repository store does not confirm the removal (the record and the re-tries in item (k) are best effort).`).
- **Replace Sentence 2:**
  `Since November 5, 2026, account deletion deletes the working copy of your workspace (Section 4.2) only on the web server that runs the deletion: a working copy on another web server stays on that server's system disk until the application on that server is next redeployed, and deleting it then does not overwrite that disk (Section 4.2) *(qualified December 2, 2026, ref #13173, #13364)*.`
- **With (verbatim):**

```markdown
Since December 4, 2026, account deletion deletes the working copy of your workspace and the record the agent keeps to resume a conversation (Section 4.2) on the web server that runs the deletion and asks every other serving web server to delete its copy, which each server checks every 5 minutes and at startup — unless your workspace still has other members, as described below. Deleting those files does not overwrite a server's system disk (Section 4.2). Until every server confirms, we keep a pending-erasure record for the deletion and a confirmation record for each server that has confirmed (item (k)). From November 5, 2026 until December 4, 2026, account deletion deleted a workspace's working copy only on the web server that ran the deletion, and a working copy on another web server stayed on that server's system disk until the application on that server was next redeployed (without overwriting that disk). From March 18, 2026 until December 4, 2026, account deletion did not delete the record the agent keeps to resume a conversation on any web server; those records stayed on that server's system disk until the application on that server was next redeployed (without overwriting that disk). A check on December 4, 2026 of our web servers' workspace and working-copy directories found no workspace directory named with a standard workspace identifier and older than one hour left from a deleted account; the check did not inspect conversation-resume directories (earlier records were removed on each server when the application was redeployed on December 4, 2026, without overwriting that disk), renamed or temporary directories, directories modified in the preceding hour, non-directory entries, or unused disk space. *(Amended December 7, 2026, ref #13364: replaces the December 2, 2026 single-host working-copy qualification now that cross-host deletion is live on all serving web servers since December 4, 2026.)*
```

#### 2. DPD §10.3(b) Sentence 3 (KB semantic search) — Canonical & Mirror

- **Replace:** ``Where the dark-launched hosted knowledge-base semantic search index (`.soleur/cache/kb-semantic/index.sqlite`, Section 2.3(ak)) exists inside a working copy, deleting that working copy deletes that index on the same host and subject to the same single-host and non-overwrite qualifications.``
- **With (verbatim):**

```markdown
Where the dark-launched hosted knowledge-base semantic search index (`.soleur/cache/kb-semantic/index.sqlite`, Section 2.3(ak)) exists inside a working copy, account deletion deletes that index together with the working copy across every serving web server as described above (unless your workspace still has other members, as described below), without overwriting a server's system disk; whole-workspace deletion outside account deletion removes the index with the working copy only on the web server that runs the deletion (a copy on another web server stays until its next redeploy, and deleting it does not overwrite that disk). *(Amended December 7, 2026, ref #13364: replaces the December 3, 2026 single-host account-deletion qualification for the semantic search index.)*
```

#### 3. DPD §2.3(ak) (`**Retention & Article 17 erasure:**` tail) — Canonical & Mirror

- **Replace:** ``whole-workspace and account deletion removes the index with the working copy on the web server running the deletion, subject to the single-host and non-overwrite qualifications in Section 10.3(b) (`#13364`).``
- **With (verbatim):**

```markdown
account deletion removes the index with the working copy on the web server running the deletion and asks every other serving web server to delete its copy (unless your workspace still has other members), subject to the pending-erasure, co-member, and non-overwrite terms in Sections 10.3(b) and 10.3(k); whole-workspace deletion outside account deletion removes the index with the working copy only on the web server running the deletion, without overwriting that server's system disk (a copy on another web server stays until its next redeploy). *(Amended December 7, 2026, ref #13364: replaces the December 3, 2026 single-host account-deletion qualification.)*
```

#### 4. Privacy Policy §4.7 (`**Export and erasure:**` tail) — Canonical (`docs/legal/privacy-policy.md`) & Mirror (`plugins/soleur/docs/pages/legal/privacy-policy.md`)

- **Replace:** `, and whole-workspace or account deletion removes the index with the working copy subject to the single-host qualification in Section 7 and Data Protection Disclosure Section 10.3(b).`
- **With (verbatim):**

```markdown
; account deletion removes the index with the working copy on the web server that runs the deletion and asks every other serving web server to delete its copy (unless your workspace still has other members), without overwriting any server's system disk (Sections 4.16 and 7; Data Protection Disclosure Sections 10.3(b) and 10.3(k)); and whole-workspace deletion outside account deletion removes the index with the working copy only on the web server that runs the deletion, without overwriting that disk (Section 7). *(Amended December 7, 2026, ref #13364: replaces the December 3, 2026 single-host account-deletion qualification.)*
```

#### 5. Privacy Policy §7 (`Hosted knowledge-base semantic search index (Section 4.7)` tail) — Canonical & Mirror

- **Replace:** ``Whole-workspace or account deletion removes the index together with the working copy on the web server that runs the deletion; a copy on another web server stays on that server's system disk until its next redeploy (Data Protection Disclosure Section 10.3(b), ref `#13364`).``
- **With (verbatim):**

```markdown
Account deletion removes the index together with the working copy on the web server that runs the deletion and asks every other serving web server to delete its copy (checked every 5 minutes and at startup), unless your workspace still has other members, without overwriting any server's system disk (Section 4.16; Data Protection Disclosure Sections 10.3(b) and 10.3(k)). Whole-workspace deletion outside account deletion removes the index together with the working copy only on the web server that runs the deletion; a copy on another web server stays on that server's system disk until its next redeploy, and deleting it does not overwrite that disk. *(Amended December 7, 2026, ref #13364: replaces the December 3, 2026 single-host account-deletion qualification.)*
```

#### 6. GDPR Policy §3.7 (`**Art. 17 erasure:**` tail) — Canonical (`docs/legal/gdpr-policy.md`) & Mirror (`plugins/soleur/docs/pages/legal/gdpr-policy.md`)

- **Replace:** ``whole-workspace and account erasure removes the index with the working copy on the deletion-executing web host, subject to the single-host and non-overwrite qualifications (Data Protection Disclosure Section 10.3(b), ref `#13364`).``
- **With (verbatim):**

```markdown
account erasure removes the index with the working copy on the deletion-executing web host and asks every other serving web host to delete its copy (checked every 5 minutes and at startup), unless your workspace still has other members, subject to the pending-erasure, co-member, and non-overwrite terms in Section 3.18 and Data Protection Disclosure Sections 10.3(b) and 10.3(k); whole-workspace deletion outside account erasure removes the index with the working copy only on the web host that runs the deletion, without overwriting that host's system disk (a copy on another web host stays until its next redeploy). *(Amended December 7, 2026, ref #13364: replaces the December 3, 2026 single-host account-erasure qualification.)*
```

#### 7. GDPR Policy §8.4 (`Hosted knowledge-base semantic search index (Section 3.7):` deletion clause) — Canonical & Mirror

- **Replace:** ``whole-workspace and account deletion removes the index with the working copy on the web server that runs the deletion, subject to the single-host qualification (Data Protection Disclosure Section 10.3(b), ref `#13364`).``
- **With (verbatim):**

```markdown
account deletion removes the index with the working copy on the web server that runs the deletion and asks every other serving web server to delete its copy (checked every 5 minutes and at startup), unless your workspace still has other members, without overwriting any server's system disk (Section 3.18; Data Protection Disclosure Sections 10.3(b) and 10.3(k)); whole-workspace deletion outside account deletion removes the index with the working copy only on the web server that runs the deletion, without overwriting that disk (a copy on another web server stays until its next redeploy). *(Amended December 7, 2026, ref #13364: replaces the December 3, 2026 single-host account-deletion qualification.)*
```

#### 8. `**Last Updated:**` Prepends (byte-identical in canonical & mirror) and Mirror Hero Dates

- Update all 3 mirror hero lines (`plugins/soleur/docs/pages/legal/{data-protection-disclosure,privacy-policy,gdpr-policy}.md`) to:
  `<p>Effective February 20, 2026 | Last Updated December 7, 2026</p>`
- Leave historical `**Amended:** December 3, 2026` headers and existing `Previous:` chains untouched.
- Prepend verbatim to `**Last Updated:**` (replacing leading `**Last Updated:**` plus its single trailing space, while keeping `December 4, 2026 ...` verbatim after `Previous:` plus a single space):
  - **DPD:**

    ```markdown
    **Last Updated:** December 7, 2026 *(Section 10.3(b) now states that, since December 4, 2026, account deletion deletes a workspace's working copy and the record the agent keeps to resume a conversation on the web server that runs the deletion and asks every other serving web server to delete its copy (checked every 5 minutes and at startup), unless the workspace still has other members, without overwriting a server's system disk; it keeps the November 5, 2026 to December 4, 2026 working-copy window and the March 18, 2026 to December 4, 2026 conversation-resume record window as historical statements and records the December 4, 2026 workspace-directory check (no workspace directory named with a standard workspace identifier and older than one hour left from a deleted account; conversation-resume, renamed or temporary, and under-one-hour directories, non-directory entries, and unused disk space not inspected). Sections 2.3(ak) and 10.3(b) also update the hosted knowledge-base semantic search index erasure wording so account deletion follows the same cross-host mechanism while whole-workspace deletion outside account deletion remains single-host and non-overwriting. **This brings the description up to date with a measured change in how we operate; there is no new purpose, sub-processor, recipient, location or international transfer.** Ref #13364.)* Previous: 
    ```

  - **Privacy Policy:**

    ```markdown
    **Last Updated:** December 7, 2026 *(Sections 4.7 and 7 now update the hosted knowledge-base semantic search index deletion wording to match Data Protection Disclosure Section 10.3(b): since December 4, 2026, account deletion removes the index with the working copy across every serving web server (checked every 5 minutes and at startup), unless the workspace still has other members, without overwriting any server's system disk, while whole-workspace deletion outside account deletion remains single-host and non-overwriting. **This brings the description up to date with a measured change in how we operate; there is no new purpose, sub-processor, recipient, location or international transfer.** Ref #13364.)* Previous: 
    ```

  - **GDPR Policy:**

    ```markdown
    **Last Updated:** December 7, 2026 *(Sections 3.7 and 8.4 now update the hosted knowledge-base semantic search index erasure wording to match Data Protection Disclosure Section 10.3(b): since December 4, 2026, account erasure removes the index with the working copy across every serving web server (checked every 5 minutes and at startup), unless the workspace still has other members, without overwriting any server's system disk, while whole-workspace deletion outside account erasure remains single-host and non-overwriting. **This brings the description up to date with a measured change in how we operate; there is no new purpose, sub-processor, recipient, location or international transfer.** Ref #13364.)* Previous: 
    ```

#### 9. Article 30 Register PA-2 (`knowledge-base/legal/article-30-register.md`)

Leave the `[2026-12-03 AMENDMENT (#13311, PR #13450 ...)]` paragraph verbatim and insert immediately below it (before `---` above `## Processing Activity 3`):

```markdown
> **Superseded 2026-12-07 (#13364; fires on the merge of PR #13664 — void if unmerged), as to "Whole-workspace and account erasure inherits `deleteWorkspace` → `reapWorkspace` (`apps/web-platform/server/workspace.ts`), which removes both `WORKSPACES_ROOT` and `WORKTREE_ROOT` via `workspaceReapRoots` on the deletion-executing web host — subject to the 2026-12-02 D28 / `#13364` single-host qualification (a working copy and any `index.sqlite` inside it on another serving web host remains on that host's unencrypted system disk until that host is next redeployed, and deletion does not overwrite underlying disk blocks; interim cure: redeploy the other host)" in the 2026-12-03 amendment above (left verbatim per append-only discipline).** Since 2026-12-04 (PR #13387, deployed to `soleur-web-1` and `soleur-web-2` on build `8301f2a57f`; migrations 195–197), **account erasure** (`deleteAccount` → `recordWorkspaceTreeErasureRequestWithRetry` + `reapWorkspaceTenantArtifacts` + per-host `startWorkspaceTreeErasureReconciler` checking every `RECONCILER_INTERVAL_MS` = 5 minutes and at startup, calling `reapIfOwnerGone` → `reapWorkspaceTenantArtifacts` → `abortAndEvictWorkspaceSemanticIndex`) removes `<workspacePath>/.soleur/cache/kb-semantic/index.sqlite` together with the working copy across **every serving web host** (unless the workspace still has other members; PA-39 records the pending-erasure and confirmation ledger). Deleting those files still does **not** overwrite underlying system-disk blocks while `#13365` remains open. **Whole-workspace deletion outside account erasure** (`deleteWorkspace` with `tenantArtifacts: false`) remains host-local and does not write to the PA-39 cross-host erasure ledger; on that path, a copy of `index.sqlite` on another serving web host still stays on that host's unencrypted system disk until that host's next redeploy without overwriting disk blocks. Authority: `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` (`Addendum — 2026-12-07`).
```

#### 10. Counsel Review Audit (`knowledge-base/legal/audits/2026-12-counsel-review-13173.md`)

**Zero edits** to any existing frontmatter value or any existing body line through `Merge-date addendum — 2026-12-04`.

- **Additive frontmatter key** (immediately before closing `---`):

```yaml
addendum_2026_12_07: "PR #13664 (docs PR-A; conditioned on merge): Finding B (D28) / #13364 discharged; DPD §10.3(b) L2 + #13311 7-location claim sweep; CPO C3 dialog & T&C §14.1b confirmed; #13350, #13351, #13352, #13365, #13366, #13388, #13389, #13390, #13418, #13419, #13453 stay open."
```

- **Append verbatim at the bottom of `2026-12-counsel-review-13173.md`:**

```markdown

---

## Addendum — 2026-12-07 (PR #13664; docs PR-A — Finding B / #13364 discharge)

**Conditioned on the merge of PR #13664.** Every discharge, status change, and publication record in this addendum fires on the merge of PR #13664 (closing #13364). If PR #13664 closes unmerged, this addendum is void. Existing frontmatter keys and all sections above remain verbatim as the signed historical record.

### 1. Preconditions verified for Finding B (D28) / #13364 discharge

1. **PR #13387 merged and deployed:** `8301f2a57f364ca0f2d6193f0532bffe673a146c` merged `2026-12-04T14:57:05Z` and deployed to both `soleur-web-1` and `soleur-web-2` on **December 4, 2026** (release run `47359980662`; migrations 195, 196, 197 applied; `/health` serving `8301f2a57f`).
2. **Live reconciler healthy on both hosts:** `workspace-tree-erasure-status.sh --since 20m --build 8301f2a57f364ca0f2d6193f0532bffe673a146c` returned `RECONCILER_OK open=0 failed=0 oldest_open_age_s=0` on both `soleur-web-1` and `soleur-web-2` (`#13364` `issuecomment-7415848146`, 2026-12-04).
3. **Reconciler cadence & reap scope verified in code:** `startWorkspaceTreeErasureReconciler` (`apps/web-platform/server/workspace-tree-erasure-reconciler.ts`) runs an immediate tick at startup and every `RECONCILER_INTERVAL_MS` (5 minutes), calling `reapIfOwnerGone` → `reapWorkspaceTenantArtifacts` (`apps/web-platform/server/workspace.ts`), removing `WORKSPACES_ROOT` and `WORKTREE_ROOT` working copies (evicting any in-memory semantic index via `abortAndEvictWorkspaceSemanticIndex`), tenant-scoped `<id>.orphaned-<digits>` siblings (matched strictly via `isOrphanOf`), CLI session transcripts (`transcriptTargets` / `sessionTranscriptDirs` / `claudeProjectSlug`, including `<slug>-*` and `<slug>.orphaned-<digits>` siblings via `isOrphanOf`), and `.dsar-export-<id>-<uuid>` temp directories.
4. **D39 read recorded:** `#13364` `issuecomment-7385909007` — first completed production swap on `soleur-web-2` at `2026-11-18T16:07:28Z`, closing the `2026-11-18T12:44:04Z`–`14:08:06Z` window.
5. **Report-only orphan-sweep count recorded (`owner_gone=0`):** `#13364` `issuecomment-7415848146` (December 4, 2026) — `owner_gone=0, errors=0` across all four roots (`web-1 workspaces: scanned=10`, `web-1 worktree: 0`, `web-2 workspaces: 0`, `web-2 worktree: 0`). Because `owner_gone=0`, `#13364` does not wait on `#13388`.
6. **AC-P5 Sentry rule closed:** `#13559` (`dsar_workspace_source_unavailable`) closed via PR `#13561` (merged 2026-12-06).

### 2. Scope discharged on merge of PR #13664

- **Finding B (D28) and `#13364`:** discharged and closed (`Closes #13364` in PR `#13664` body). Also satisfies the `#13364` limb of `FINDING_ISSUES` in `scripts/cf-lb-predispatch-audit-check.sh` (conjunctive with `#13365`; see §3 under `#13351`).
- **D39 window (`2026-11-18T12:44:04Z`–`14:08:06Z`):** closed by the recorded `2026-11-18T16:07:28Z` swap.
- **Published legal disclosures & register (canonical + Eleventy mirrors + `LEGAL_DOC_SHAS` re-pin):**
  - DPD §10.3(b) L2 replacement (cross-host deletion since December 4, 2026, 5-minute + startup cadence, CTO B-3 pending/confirmation wording matching §10.3(k), co-member cross-reference, non-overwrite reality while `#13365` is open, anchored November 5–December 4 working-copy window and March 18–December 4 conversation-resume-record window, December 4 count=0 directory check).
  - Claim sweep across all 7 sibling December 3, 2026 `#13311` / `#13364` hosted KB semantic search single-host clauses (DPD §10.3(b) & §2.3(ak), Privacy Policy §4.7 & §7, GDPR Policy §3.7 & §8.4, canonical + mirrors, plus append-only `Superseded` marker under Art. 30 PA-2), distinguishing cross-host account deletion from host-local whole-workspace deletion outside account deletion (`deleteWorkspace`). Discharges trigger 4 of `knowledge-base/legal/audits/2026-12-counsel-review-13311.md` without modifying that signed record.
- **Delete Account dialog (CPO C3 / CLO re-confirmation (4)) and T&C §14.1b:** re-read and confirmed accurate with no edit required (`TC_VERSION` remains `2.6.1`, `TC_DOCUMENT_SHA` untouched; co-member dialog/tool/login copy stays tracked on `#13419`).

### 3. Scope that stays OPEN (NOT discharged by PR #13664)

- `#13350` (PA-36 `(f)` retention, class (ii) LIA, `(g)`/`(h)` re-run, Q1–Q4)
- `#13351` (web-2 pool / weight-gate / operational follow-up — operational note: `scripts/cf-lb-predispatch-audit-check.sh` evaluates `FINDING_ISSUES=(13364 13365)` conjunctively, so while `#13365` stays OPEN, any `cf-lb-overlay.yml mode=serve` pre-dispatch audit must still carry `finding_b: "accepted-for-dispatch; interim_cure: D28"` and a non-empty `d39_read:` as a mechanical form requirement to avoid refusing and spending the single-use audit path, even though Finding B itself is discharged on merge of PR `#13664`)
- `#13352` (web-2 weight-0 request-driven row alert instrument and D32 triggers — `#13364` limb superseded in `compliance-posture.md`, row remains OPEN)
- `#13365` (working copies and agent conversation-resume records on each web server's unencrypted system disk; non-overwrite on delete)
- `#13366` (DSAR export working-copy/completeness follow-up and docs PR-B when preconditions are met)
- `#13388` (orphan-sweep live reap arm, once enabled/needed)
- `#13389` (follow-up from PR `#13387`)
- `#13390` (follow-up from PR `#13387`)
- `#13418` (erasure when the last remaining member of a shared workspace leaves)
- `#13419` (shared-workspace / co-member copy in Delete Account dialog, `account_delete_initiate`, and login notice — invitations OFF in production)
- `#13453` (`accept_workspace_invitation` RPC intended-invitee check when invitee email is NULL + revocation at anonymisation)
- **Permanent CLO condition (unchanged):** removing a serving web host from `SOLEUR_HOST_ROSTER` / the serving fleet requires an Art. 5(2) destruction/decommission record before retirement.

### 4. Ship-time attestation

*(Populated by `soleur:legal:clo` at Phase 5.5 Counsel-Review CLO-Attestation Gate on the final PR `#13664` head, before marking PR ready for merge.)*
```

#### 11. Compliance Posture (`knowledge-base/legal/compliance-posture.md`)

- **Frontmatter:** set `last_updated: 2026-12-07`.
- **Top HTML audit comment** (prepend immediately above the `2026-12-02: #12983` comment):

```html
<!-- 2026-12-07: #13364 (Ref; PR #13664, docs PR-A — everything here is conditioned on the merge of PR #13664; void if unmerged) — Finding B (D28) discharged and #13364 closed. All five CLO L2 preconditions met after PR #13387 (8301f2a57f, migrations 195-197) deployed 2026-12-04 to soleur-web-1 and soleur-web-2: RECONCILER_OK open=0 failed=0 on both hosts, 5-minute + startup reconciler verified in code, D39 closed (web-2 swap 2026-11-18T16:07:28Z), and report-only orphan sweep recorded owner_gone=0, errors=0 across all four roots on 2026-12-04 (so #13364 does not wait on #13388); AC-P5 (#13559) closed via PR #13561. DPD §10.3(b) updated to L2 wording (canonical + mirror) with CTO B-3 pending/confirmation phrasing, co-member cross-reference, non-overwrite reality while #13365 stays open, anchored Nov 5–Dec 4 working-copy and Mar 18–Dec 4 conversation-resume windows, and Dec 4 check count. All seven sibling Dec 3 #13311/#13364 hosted KB semantic search single-host clauses updated in lockstep (DPD §10.3(b) & §2.3(ak), Privacy Policy §4.7 & §7, GDPR Policy §3.7 & §8.4, canonical + mirrors, plus append-only Superseded marker under Art. 30 PA-2), separating cross-host account deletion from host-local whole-workspace deletion outside account deletion. LEGAL_DOC_SHAS re-pinned x3; Last Updated + mirror hero dates updated; historical Amended Dec 3 notices untouched. Delete Account dialog (CPO C3 / CLO re-confirmation (4)) and T&C §14.1b confirmed accurate with no edit (TC_VERSION stays 2.6.1; co-member copy stays on #13419). Active Items #13364 moved to CLOSED (conditioned on merge); #13352 carries an in-cell Superseded marker for its #13364 limb and stays OPEN. Append-only addendum in knowledge-base/legal/audits/2026-12-counsel-review-13173.md (also records discharge of 2026-12-counsel-review-13311.md trigger 4). Open follow-ups unchanged: #13350, #13351, #13352, #13365, #13366, #13388, #13389, #13390, #13418, #13419, #13453. Brand-survival threshold: single-user incident. Draft material for counsel review, not legal advice. -->
```

- **Active Compliance Items — `#13364` row (update IN-CELL; keep all existing Notes text verbatim):**
  - Status cell: `CLOSED — fires on the merge of PR #13664 (docs PR-A; Finding B discharged)`
  - Notes cell append verbatim after existing final period:

```markdown
 **[2026-12-07 CLOSED — fires on the merge of PR #13664 (docs PR-A); void if unmerged:** Finding B (D28) discharged. All five CLO L2 preconditions verified after PR #13387 (`8301f2a57f`, migrations 195–197) deployed 2026-12-04 to `soleur-web-1` and `soleur-web-2` (run `47359980662`): (1) merged & deployed; (2) `workspace-tree-erasure-status.sh` returned `RECONCILER_OK open=0 failed=0 oldest_open_age_s=0` on both hosts (`#13364` `issuecomment-7415848146`); (3) 5-minute (`RECONCILER_INTERVAL_MS`) + startup reconciler (`startWorkspaceTreeErasureReconciler` → `reapIfOwnerGone` → `reapWorkspaceTenantArtifacts`) verified in code; (4) D39 recorded (`issuecomment-7385909007`, `soleur-web-2` swap `2026-11-18T16:07:28Z`); (5) report-only orphan sweep recorded `owner_gone=0, errors=0` across all 4 roots on 2026-12-04 (`issuecomment-7415848146`), so `#13364` does not wait on `#13388`. AC-P5 (`#13559`) closed via PR `#13561`. DPD §10.3(b) L2 + all 7 sibling `#13311` KB semantic search clauses (DPD §10.3(b)/§2.3(ak), Privacy Policy §4.7/§7, GDPR Policy §3.7/§8.4, canonical + mirrors, `LEGAL_DOC_SHAS` x3, Art. 30 PA-2 `Superseded` marker) updated; Delete Account dialog (CPO C3) and T&C §14.1b confirmed accurate (`TC_VERSION` stays `2.6.1`). Remaining open follow-ups: `#13350`, `#13351`, `#13352`, `#13365`, `#13366`, `#13388`, `#13389`, `#13390`, `#13418`, `#13419`, `#13453`; roster-removal destruction-record condition stays in force. Record: `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` (`Addendum — 2026-12-07`).**]**
```

- **Active Compliance Items — `#13352` row (update IN-CELL; Status stays `OPEN` verbatim):**
  - Notes cell append verbatim after existing final period:

```markdown
 **[Superseded 2026-12-07 (#13364; fires on the merge of PR #13664 — void if unmerged), as to "plus the D28 redeploy cure (#13364) if that workspace is later deleted" and "a deletion on web-1 that does not remove it (#13364)":** since 2026-12-04 (PR #13387 deployed to `soleur-web-1` and `soleur-web-2`; `RECONCILER_OK` on both hosts), account deletion on `web-1` writes a durable cross-host erasure request that `web-2`'s reconciler reaps every 5 minutes and at startup (Finding B / `#13364` discharged by PR `#13664`). The `#13352` row stays **OPEN**: the alert/query instrument for weight-0 request-driven rows is still missing, D32 triggers remain armed, and the `#13365` (unencrypted root disk / non-overwrite) and `#13366` (self-serve export) exposures and deadlines remain unchanged.**]**
```

## Files to Edit

1. `docs/legal/data-protection-disclosure.md` — DPD §10.3(b) L2 replacement, §10.3(b) Sentence 3 & §2.3(ak) `#13311` update, `**Last Updated:**` prepend.
2. `plugins/soleur/docs/pages/legal/data-protection-disclosure.md` — byte-identical mirror edits + hero `Last Updated December 7, 2026`.
3. `docs/legal/privacy-policy.md` — §4.7 & §7 `#13311` update, `**Last Updated:**` prepend.
4. `plugins/soleur/docs/pages/legal/privacy-policy.md` — byte-identical mirror edits + hero `Last Updated December 7, 2026`.
5. `docs/legal/gdpr-policy.md` — §3.7 & §8.4 `#13311` update, `**Last Updated:**` prepend.
6. `plugins/soleur/docs/pages/legal/gdpr-policy.md` — byte-identical mirror edits + hero `Last Updated December 7, 2026`.
7. `apps/web-platform/lib/legal/legal-doc-shas.ts` — re-pin SHA-256 hashes for `data-protection-disclosure`, `privacy-policy`, and `gdpr-policy` (`sha256sum docs/legal/<doc>.md`); `TC_VERSION` / `TC_DOCUMENT_SHA` untouched.
8. `knowledge-base/legal/article-30-register.md` — append-only `Superseded 2026-12-07` blockquote immediately below PA-2's Dec 3 `#13311` amendment.
9. `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` — additive frontmatter key `addendum_2026_12_07` + append-only bottom `## Addendum — 2026-12-07` (conditioned on merge of PR `#13664`).
10. `knowledge-base/legal/compliance-posture.md` — `last_updated`, top HTML audit comment, `#13364` in-cell CLOSED on merge, `#13352` in-cell Superseded note for `#13364` limb (row stays OPEN).

## Files to Create

None (outside planning artifacts under `knowledge-base/project/(plans|specs)/`).

## Open Code-Review Overlap

None (verified via Phase 1.7.5 two-stage `gh issue list --label code-review --state open` + `jq` scan across all 10 planned files).

## Technical Considerations

- **Architecture / NFR impacts:** Zero runtime code, database, infrastructure, or UI changes. `apps/web-platform/lib/legal/legal-doc-shas.ts` updates three constant SHA-256 strings only.
- **Post-merge CI & production release blast radius (verified against `.github/workflows/*.yml`):**
  - Merging PR `#13664` touches `apps/web-platform/lib/legal/legal-doc-shas.ts` (`apps/web-platform/**`) AND `plugins/soleur/docs/pages/legal/*.md` (`plugins/soleur/**`), which triggers **three** post-merge workflows on `main`:
    1. `.github/workflows/web-platform-release.yml` — cuts a `web-v*` release and executes a production container swap on `soleur-web-1` and `soleur-web-2` after `CI` finishes on `main` (standard release path; zero behavioral change).
    2. `.github/workflows/version-bump-and-release.yml` — cuts a `v*` plugin release (PR `#13664` MUST carry the `semver:patch` label per `constitution.md`).
    3. `.github/workflows/deploy-docs.yml` — rebuilds Eleventy and deploys `soleur.ai/legal/` to Cloudflare Pages.
  - All three workflows must be monitored to green post-merge per `wg-after-a-pr-merges-to-main-verify-all`.
- **GDPR / Compliance Gate (Phase 2.7):** Triggered by `brand_survival_threshold: single-user incident`. Advisory check across the 5 mandatory v1 checks (`GDPR-Art-6`, `GDPR-Art-5e`, `GDPR-Art-17`, `GDPR-Art-17-caller`, `GDPR-Chapter-V`, `GDPR-Art-9`): zero schema migrations, auth flows, API routes, SQL files, or new processors are touched; zero findings. Formal legal review and verbatim prose drafting were performed by `soleur:legal:clo`.
- **Gates skipped (non-applicable):** Phase 2.8 IaC (no infra), Phase 2.10 ADR/C4 (no architectural change; `ADR-338` already documents the reconciler), Phase 2.11 Encryption Posture (no new persistent store or connection), Phase 2.12 Guard Contract (no new guard authored).

## User-Brand Impact

- **If this lands broken, the user experiences:** A user reading `soleur.ai/legal/` (Data Protection Disclosure, Privacy Policy, or GDPR Policy) before or after deleting their account sees stale single-host deletion claims contradicting live cross-host erasure, or overclaimed deletion promises (claiming cross-host deletion for non-account workspace deletion or claiming disk overwrite while `#13365` is open), or a failed legal-doc build / SHA mismatch.
- **If this leaks, the user's data / trust is exposed via:** Inaccurate Article 17 / Article 13 public erasure representations on `soleur.ai/legal/` or an unrecorded compliance disposition in `2026-12-counsel-review-13173.md` / `article-30-register.md`.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** Carries forward the `#13173` and `#13387` `single-user incident` tier because a single misstated Article 17 account-deletion guarantee in published legal notices directly harms user trust and GDPR transparency compliance, requiring CPO plan sign-off (`requires_cpo_signoff: true`), review-time `soleur:engineering:review:user-impact-reviewer`, and ship-time Phase 5.5 Counsel-Review CLO-Attestation Gate.

## Observability

Required because `apps/web-platform/lib/legal/legal-doc-shas.ts` matches `SENSITIVE_PATH_RE` (`deepen-plan` §4.7 and `preflight` Check 10). No new runtime process is added; observability covers the existing CI/corpus verification gates over the edited legal corpus and SHA pins.

```yaml
liveness_signal:
  what: "Legal corpus truth, SHA-pin, mirror-drift, scope-block, and register CI gates"
  cadence: "per-PR and per-merge to main"
  alert_target: "GitHub PR required checks and workflow failure notifications"
  configured_in: ".github/workflows/ci.yml"

error_reporting:
  destination: "GitHub Actions CI check annotations and exit codes"
  fail_loud: "check-tc-document-sha.sh, lint-legal-mirror-drift-baseline.sh, lint-legal-registers.sh, and probe-legal-corpus-truth.sh exit non-zero naming the failing document or assertion"

failure_modes:
  - mode: "Canonical legal doc edited without mirror lockstep or SHA re-pin"
    detection: "check-tc-document-sha.sh, lint-legal-mirror-drift-baseline.sh, and legal-doc-consistency.test.ts fail in CI"
    alert_route: "PR merge blocked by required CI checks"
  - mode: "Forbidden phrase or stale register index introduced in legal corpus"
    detection: "probe-legal-corpus-truth.sh and lint-legal-registers.sh exit non-zero"
    alert_route: "PR merge blocked by required CI checks"

logs:
  where: "GitHub Actions run logs (ci.yml, deploy-docs.yml, web-platform-release.yml)"
  retention: "GitHub Actions default 90 days"

discoverability_test:
  command: bash scripts/probe-legal-corpus-truth.sh
  expected_output: "CORPUS-OK"
```

## Implementation Phases

### Phase 1: Legal Disclosures, Eleventy Mirrors & SHA Re-Pins

1. Apply exact CLO-ruled edits (Blocks 1–3 & 8) to `docs/legal/data-protection-disclosure.md` and `plugins/soleur/docs/pages/legal/data-protection-disclosure.md` (including mirror hero date).
2. Apply exact CLO-ruled edits (Blocks 4–5 & 8) to `docs/legal/privacy-policy.md` and `plugins/soleur/docs/pages/legal/privacy-policy.md` (including mirror hero date).
3. Apply exact CLO-ruled edits (Blocks 6–7 & 8) to `docs/legal/gdpr-policy.md` and `plugins/soleur/docs/pages/legal/gdpr-policy.md` (including mirror hero date).
4. Compute `sha256sum docs/legal/{data-protection-disclosure,privacy-policy,gdpr-policy}.md` and update the three pins in `apps/web-platform/lib/legal/legal-doc-shas.ts` (confirm `tc-version.ts` is untouched).

### Phase 2: Article 30 Register, Counsel Review Addendum & Compliance Posture

1. Insert the append-only `Superseded 2026-12-07` blockquote (Block 9) below PA-2's Dec 3 `#13311` amendment in `knowledge-base/legal/article-30-register.md` (leaving the Dec 3 paragraph byte-identical; verify even `**` parity and no MD028 adjacent blockquotes).
2. Add `addendum_2026_12_07:` to frontmatter and append `## Addendum — 2026-12-07` (Block 10) at the bottom of `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` (zero edits to any existing signed line).
3. Update `knowledge-base/legal/compliance-posture.md` (Block 11): `last_updated`, top HTML audit comment, `#13364` in-cell Status + Notes append, and `#13352` in-cell Notes append (keeping `#13352` `OPEN` and preserving 5-column GFM table pipe counts).

### Phase 3: Verification, Legal CI Gates & Ship-Time CLO Attestation

1. Run the complete verification suite:
   - `bash apps/web-platform/scripts/check-tc-document-sha.sh`
   - `bash scripts/lint-legal-scope-block-placement.sh --base origin/main`
   - `bash scripts/lint-legal-mirror-drift-baseline.sh --base origin/main`
   - `bash scripts/lint-legal-registers.sh`
   - `bash scripts/probe-legal-corpus-truth.sh`
   - `(cd apps/web-platform && ./node_modules/.bin/vitest run test/legal-doc-consistency.test.ts test/legal-doc-shas-guard.test.ts)`
   - `npm run docs:build`
   - `bash scripts/markdown-lint.sh --repo-sweep`
2. Run an ad-hoc (uncommitted) claim-absence & non-overclaim verification command over `docs/legal/` and `plugins/soleur/docs/pages/legal/` per `TS-6` (stripping paren-depth-aware `*(...)*` spans and skipping `^(\*\*Amended:\*\*|\*\*Corrected )` lines) to prove zero stale live single-host account-deletion claims remain and all six `#13311` surfaces preserve non-overwrite + host-local non-account distinction.
3. Verify diff scope and strict additivity (run against `$(git merge-base origin/main HEAD)` before commit AND against `origin/main...HEAD` after commit):
   - Changed paths outside `knowledge-base/project/(plans|specs)/` and `knowledge-base/INDEX.md` equal the exact 10 files in `## Files to Edit` (proving `delete-account-dialog.tsx`, `account-deletion-copy.ts`, `terms-and-conditions.md` + mirror, `tc-version.ts`, and `2026-12-counsel-review-13311.md` have zero diff).
   - `git diff -U0 <base> -- knowledge-base/legal/audits/2026-12-counsel-review-13173.md | grep -E '^-' | grep -vE '^--- (a/|/dev/null)'` prints nothing.
4. At `soleur:ship` Phase 5.5 Counsel-Review CLO-Attestation Gate (**explicit override of `counsel-review-clo-attestation.md` Steps 1 & 2 bullet 3**):
   - Do **NOT** create a new `2026-12-counsel-review-13364.md` file and do **NOT** edit the existing signed `status:` frontmatter line of `2026-12-counsel-review-13173.md`.
   - Invoke `soleur:legal:clo` to attest the final PR `#13664` diff and append `### Ship-time attestation — <merge_date>` under `## Addendum — <merge_date>` in `2026-12-counsel-review-13173.md`.
   - Check `date -u +%F` before arming auto-merge: if UTC date moved past `2026-12-07`, apply Merge-Date Condition (1) across all three date formats (`<Month D, YYYY>`, `<YYYY-MM-DD>`, `addendum_<YYYY_MM_DD>`) plus PA-2's `Authority:` heading cross-ref (leaving fixed historical dates untouched), re-pin `LEGAL_DOC_SHAS`, and re-run the FULL AC-6 gate set after the final commit.
   - Ensure PR `#13664` carries label `semver:patch`, has `Closes #13364` in the PR body (never in PR title), notes the post-merge release workflows (`web-platform-release.yml`, `version-bump-and-release.yml`, `deploy-docs.yml`), and backtick-quotes **all** non-diff file paths (both implementation files and confirmed-untouched legal/UI files) for `.github/scripts/check-pr-body-vs-diff.sh`.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "[issue #13364 comment 7344871207] When the cross-host reap merges, revert the data-protection disclosure §10.3(b) per-host deletion qualification under a dated note (canonical and mirror, SHA re-pin)." | Phase 1 items 1 & 4; Files to Edit #1, #2, #7 | mapped |
| 2 | "[brief] plus check Privacy Policy and GDPR Policy for any remaining per-host deletion qualification, and re-pin apps/web-platform/lib/legal/legal-doc-shas.ts" | Phase 1 items 2–4; Files to Edit #3–#7 (CLO Ruling R-L2-SEMANTIC) | mapped |
| 3 | "[brief] Apply CLO L2 text with the CLO re-confirmation fix (\"until every server confirms … (item (k))\"), exact reconciler interval verified from code, exact deploy date (December 4, 2026), and count=0 check date (December 4, 2026)." | Proposed Solution Block 1; Phase 1 item 1 (CLO Ruling R-L2-DPD) | mapped |
| 4 | "[brief / issue #13364 comment 7385909007] Re-read the Delete Account dialog sentence (CPO C3 and CLO re-confirmation (4)) and T&C §14.1b against the new cross-host behavior; confirm whether any UI/T&C edit is needed or whether existing text is now accurate." | CLO Ruling R-L2-DIALOG-TC & CPO C3 Discharge (verified accurate; no UI/T&C edit required; Phase 3 item 3) | mapped |
| 5 | "[issue #13364 body] The disposition is recorded in knowledge-base/legal/audits/2026-12-counsel-review-13173.md re-evaluation triggers (append-only), or in the #12986 pre-dispatch file." | Phase 2 item 2; Files to Edit #9 (CLO Ruling R-L2-AUDIT-CLOSE) | mapped |
| 6 | "[brief] check whether any Art. 30 register (PA-1 / PA-2 / PA-39) markers for #13364 also need updating." | Phase 2 item 1; Files to Edit #8 (PA-2 updated; PA-1 & PA-39 verified clean) | mapped |
| 7 | "[brief] Verify all legal CI gates (lint-legal-scope-block-placement.sh, lint-legal-mirror-drift-baseline.sh, check-tc-document-sha.sh, lint-legal-registers.sh, legal-doc-consistency.test.ts, legal-doc-shas-guard.test.ts) and plan the CLO counsel-review attestation for closing #13364." | Phase 3 items 1 & 4; `Closes #13364` in PR body | mapped |
| 8 | "[issue #13364 comment 7344871207] If the reap has not merged before the first arms-length account, correct T&C §14.1b and the Delete Account dialog first (their own SHA and consent-ledger path)." | — | descoped — justification: Conditional premise did not occur; PR #13387 merged & deployed on 2026-12-04 before any arms-length account, and CLO Ruling R-L2-DIALOG-TC confirmed both T&C §14.1b and Delete Account dialog accurate as written. |
| 9 | "[issue #13364 comment 7344871207] Close web-2's 2026-11-18T12:44:04Z–14:08:06Z window with a read, without SSH or a volume probe, of the first completed production container swap on web-2 after 14:08:06Z... Record it on this issue." | — | descoped — justification: Already completed and recorded on #13364 (issuecomment-7385909007: `soleur-web-2` swap at `2026-11-18T16:07:28Z`); cited in the `2026-12-counsel-review-13173.md` addendum. |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| Files to Edit #1–#2 (`data-protection-disclosure.md` canonical + mirror) | asks 1 & 3 | asked |
| Files to Edit #3–#6 (`privacy-policy.md` & `gdpr-policy.md` canonical + mirrors) | ask 2 ("plus check Privacy Policy and GDPR Policy for any remaining per-host deletion qualification") | asked |
| Files to Edit #7 (`apps/web-platform/lib/legal/legal-doc-shas.ts`) | asks 1 & 2 ("and re-pin apps/web-platform/lib/legal/legal-doc-shas.ts") | asked |
| Files to Edit #8 (`knowledge-base/legal/article-30-register.md`) | ask 6 ("check whether any Art. 30 register (PA-1 / PA-2 / PA-39) markers for #13364 also need updating") | asked |
| Files to Edit #9 (`knowledge-base/legal/audits/2026-12-counsel-review-13173.md`) | ask 5 ("The disposition is recorded in knowledge-base/legal/audits/2026-12-counsel-review-13173.md") | asked |
| Files to Edit #10 (`knowledge-base/legal/compliance-posture.md`) | — | inferred — justification: `compliance-posture.md` holds an `OPEN` Active Items row for `#13364` ("The row stays OPEN until both hosts report RECONCILER_OK on the merged build") plus a `#13352` reference to `#13364`'s D28 cure; leaving `#13364` marked `OPEN` in the living posture register when PR `#13664` closes `#13364` creates register drift (CLO Ruling `R-L2-AUDIT-CLOSE`). |
| Phase 1 (legal docs, mirrors, SHA re-pins) | asks 1–3 | asked |
| Phase 2 (Art. 30 PA-2, counsel review addendum, compliance posture) | asks 5–6 (+ inferred `#10` justification above) | asked |
| Phase 3 (legal CI gates, claim-absence verification, Phase 5.5 CLO attestation) | asks 4 & 7 | asked |

### Split Assessment

- Subsystems touched: 4 — `docs`, `plugins/soleur`, `apps/web-platform`, `knowledge-base`
- Planned files: 10 | Estimated changed lines: ~140
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — theoretical boundary between published legal docs (`docs` + `plugins/soleur` + `apps/web-platform`) and internal legal records (`knowledge-base`); **kept as single PR (justified):** `docs/legal/`, `plugins/soleur/docs/pages/legal/`, and `apps/web-platform/lib/legal/legal-doc-shas.ts` are mechanically coupled by `check-tc-document-sha.sh`, `lint-legal-mirror-drift-baseline.sh`, and `legal-doc-consistency.test.ts` (splitting breaks CI), and `#13364` Done When requires the `2026-12-counsel-review-13173.md` disposition to land with the closure PR (`Closes #13364`). Total diff is ~140 lines across 10 docs/pin files with zero runtime code.

## Acceptance Criteria

- [ ] **AC-1 (DPD §10.3(b) L2 revert, canonical & mirror):** `docs/legal/data-protection-disclosure.md` and `plugins/soleur/docs/pages/legal/data-protection-disclosure.md` keep §10.3(b) Sentence 1 unchanged and replace Sentence 2 verbatim with Block 1 (`Since December 4, 2026`, `every 5 minutes and at startup`, co-member carve-out, present-tense non-overwrite, CTO B-3 pending/confirmation phrasing matching item (k), anchored Nov 5–Dec 4 & Mar 18–Dec 4 windows, Dec 4 count=0 directory check, terminal `.` before `*(Amended <merge_date>, ref #13364: ... .)*`).
- [ ] **AC-2 (`#13311` 7-location claim sweep, canonical & mirror + Art. 30 PA-2):** All six published `#13311` KB semantic search clauses (DPD §10.3(b) S3 & §2.3(ak), Privacy Policy §4.7 with semicolon join & §7, GDPR Policy §3.7 & §8.4) in both canonical and Eleventy mirror match Blocks 2–7 verbatim, distinguishing cross-host account deletion from host-local non-account `deleteWorkspace` (`tenantArtifacts: false`) while keeping `#13365` non-overwrite intact; `knowledge-base/legal/article-30-register.md` carries Block 9 immediately below PA-2's untouched Dec 3 `#13311` amendment.
- [ ] **AC-3 (`**Last Updated:**`, mirror hero dates, historical headers, and SHA re-pins):** DPD, Privacy Policy, and GDPR Policy each prepend Block 8's `**Last Updated:** <merge_date>` identically in canonical and mirror (preserving `Previous:` chains and leaving historical `**Amended:** December 3, 2026` headers untouched), update all three mirror hero lines to `<p>Effective February 20, 2026 | Last Updated <merge_date></p>`, and re-pin all three entries in `apps/web-platform/lib/legal/legal-doc-shas.ts`.
- [ ] **AC-4 (Exact diff-file-list scope):** `git diff --name-only origin/main...HEAD` outside `knowledge-base/project/(plans|specs)/` and `knowledge-base/INDEX.md` equals the exact 10 files in `## Files to Edit` (proving `delete-account-dialog.tsx`, `account-deletion-copy.ts`, `terms-and-conditions.md` + mirror, `tc-version.ts` at `TC_VERSION = "2.6.1"`, and `2026-12-counsel-review-13311.md` have zero diff).
- [ ] **AC-5 (Counsel review addendum & compliance posture):** `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` is strictly additive (`git diff -U0 origin/main...HEAD -- knowledge-base/legal/audits/2026-12-counsel-review-13173.md | grep -E '^-' | grep -vE '^--- (a/|/dev/null)'` prints nothing), carries `addendum_<YYYY_MM_DD>:` in frontmatter and Block 10 at bottom (including the `#13351` conjunctive `FINDING_ISSUES` operational note and `2026-12-counsel-review-13311.md` trigger 4 cross-ref). `knowledge-base/legal/compliance-posture.md` applies Block 11 (`last_updated`, top HTML audit comment, `#13364` in-cell `CLOSED — fires on the merge of PR #13664`, `#13352` in-cell `Superseded` note while remaining `OPEN`).
- [ ] **AC-6 (All legal CI gates, Eleventy build, markdownlint & claim-absence sweep):** `bash apps/web-platform/scripts/check-tc-document-sha.sh`, `bash scripts/lint-legal-scope-block-placement.sh --base origin/main`, `bash scripts/lint-legal-mirror-drift-baseline.sh --base origin/main`, `bash scripts/lint-legal-registers.sh`, `bash scripts/probe-legal-corpus-truth.sh`, `(cd apps/web-platform && ./node_modules/.bin/vitest run test/legal-doc-consistency.test.ts test/legal-doc-shas-guard.test.ts)`, `npm run docs:build`, `bash scripts/markdown-lint.sh --repo-sweep`, and the ad-hoc `TS-6` claim-absence/non-overclaim check all exit 0.
- [ ] **AC-7 (Ship-time CLO attestation, merge-date parity, and PR closure):** `### Ship-time attestation — <merge_date>` is appended by `soleur:legal:clo` under `## Addendum — <merge_date>` in `2026-12-counsel-review-13173.md` (no new audit file, no edit to existing `status:` frontmatter); all newly added publication/amendment dates across all 3 formats (`<Month D, YYYY>`, `<YYYY-MM-DD>`, `addendum_<YYYY_MM_DD>`) plus PA-2's `Authority:` heading ref match the actual UTC merge date while fixed historical dates (`March 18, 2026`, `November 5, 2026`, `December 4, 2026`, `**Amended:** December 3, 2026`) stay unchanged; all AC-6 gates are green on the final commit; PR `#13664` carries `semver:patch`, has `Closes #13364` in its body (never title), and passes `.github/scripts/check-pr-body-vs-diff.sh`.

## Domain Review

**Domains relevant:** legal, product

### Legal

**Status:** reviewed
**Assessment:** APPROVED WITH BINDING RULINGS by `soleur:legal:clo` (2026-12-07; v1 internal sign-off; draft material requiring professional legal review, not legal advice; operator retains optional veto). Confirmed `brand_survival_threshold: single-user incident`. Issued four binding rulings plus the 3-item review-panel confirmation persisted in `decision-challenges.md` and `clo-drafted-texts.md`: `R-L2-DPD`, `R-L2-SEMANTIC` (7-location `#13311` claim sweep distinguishing account deletion vs host-local `deleteWorkspace`), `R-L2-DIALOG-TC` (no edit to Delete Account dialog or T&C §14.1b; `TC_VERSION` stays `2.6.1`), and `R-L2-AUDIT-CLOSE` (all 5 L2 preconditions + AC-P5 met; Finding B discharged and `Closes #13364` approved conditioned on PR `#13664` merge; strictly append-only addendum with `#13351` conjunctive `FINDING_ISSUES` note; in-cell updates in `compliance-posture.md`; `2026-12-counsel-review-13311.md` untouched). Enforces Merge-Date Condition (1) and Phase 5.5 Counsel-Review CLO-Attestation Gate.

### Product

**Status:** reviewed
**Assessment:** `CONDITIONAL` CPO plan sign-off (`requires_cpo_signoff: true`) by `soleur:product:cpo` (2026-12-07) — cleared to execute immediately without re-planning; merge gated on C1 (distinguish cross-host account deletion + co-member retention from host-local non-account workspace deletion; preserve `#13365` non-overwrite), C2 (Dec 4 behaviour-start date, UTC merge-date lockstep across canonical/mirror/hero, `LEGAL_DOC_SHAS` re-pin, green legal CI + `npm run docs:build`), and C3 (Phase 5.5 CLO-attestation + review-time `user-impact-reviewer`; keep `#13419` open while `FLAG_TEAM_WORKSPACE_INVITE` is OFF). PR `#13387` CPO condition C3 DISCHARGED with zero UI edits. Product/UX Gate tier confirmed `NONE` (0 UI files, 0 `.tsx` files, 0 in-app user flows modified; no `.pen` wireframe required).

## Test Scenarios

| ID | Layer | Given / When | Expected |
|---|---|---|---|
| **TS-1** | `unit` | 3 edited canonical docs + re-pinned `legal-doc-shas.ts`; run `bash apps/web-platform/scripts/check-tc-document-sha.sh` & `(cd apps/web-platform && ./node_modules/.bin/vitest run test/legal-doc-shas-guard.test.ts)` | Exit 0; all 9 SHA pins & `EXPECTED_COUNT=9` pass; `TC_VERSION` stays `2.6.1` |
| **TS-2** | `unit` | Updated canonical + mirror pairs (body, `**Last Updated:**`, hero `<p>`); run `(cd apps/web-platform && ./node_modules/.bin/vitest run test/legal-doc-consistency.test.ts)` | Exit 0; heading-sequence, `**Last Updated:**`, hero date, and `#7624` sentinels pass |
| **TS-3** | `integration` | Lockstep canonical + mirror edits (pre-existing `#7465` lines & Dec 3 `**Amended:**` headers untouched); run `bash scripts/lint-legal-mirror-drift-baseline.sh --base origin/main` & `npm run docs:build` | Both exit 0; zero drift growth; Eleventy builds cleanly |
| **TS-4** | `unit` | Added DPD/PP/GDPR lines; run `bash scripts/lint-legal-scope-block-placement.sh --base origin/main` & `bash scripts/probe-legal-corpus-truth.sh` (`#7624` regression guard) | Both exit 0 (`CORPUS-OK`); zero scope-block violations |
| **TS-5** | `integration` | Append-only PA-2 blockquote, `2026-12-counsel-review-13173.md` addendum, and `compliance-posture.md` updates; run `bash scripts/lint-legal-registers.sh` & `bash scripts/markdown-lint.sh --repo-sweep` | Both exit 0; 11/11 register assertions green; zero MD028/MD037/MD056 errors |
| **TS-6** | `unit` | Ad-hoc (uncommitted) claim-absence & non-overclaim check over `docs/legal/` and `plugins/soleur/docs/pages/legal/` after stripping paren-depth-aware `*(...)*` spans and skipping `^(\*\*Amended:\*\*|\*\*Corrected )` lines | Zero live matches for `single-host`, `whole-workspace (and\|or) account (deletion\|erasure)`, or `Since November 5, 2026, account deletion deletes the working copy`; every live `only on the web (server\|host)` match sits in a `whole-workspace deletion outside account` or `From November 5, 2026 until December 4, 2026` clause; all 6 `#13311` surfaces (canonical + mirror) contain `does not overwrite\|without overwriting`, case-insensitive `whole-workspace deletion outside account`, and `asks every other serving web (server\|host) to delete its copy\|across every serving web server` |

## Dependencies & Risks

- **Conjunctive `FINDING_ISSUES=(13364 13365)` gate (`scripts/cf-lb-predispatch-audit-check.sh`):** While `#13365` remains `OPEN`, `cf-lb-overlay.yml mode=serve` still requires `finding_b: "accepted-for-dispatch; interim_cure: D28"` and a non-empty `d39_read:` in pre-dispatch audit frontmatter, or it refuses and burns the single-use audit filename. Recorded explicitly in Addendum §3 under `#13351`.
- **Post-merge release & deploy blast radius:** Merging PR `#13664` fires `web-platform-release.yml` (via `apps/web-platform/lib/legal/legal-doc-shas.ts`, triggering a prod container swap on `soleur-web-1` and `soleur-web-2` after `CI` on `main`), `version-bump-and-release.yml` (via `plugins/soleur/docs/pages/legal/*.md`, requiring `semver:patch` label), and `deploy-docs.yml`. Monitor all three runs to green post-merge (`wg-after-a-pr-merges-to-main-verify-all`).
- **Merge-Date Condition (1) date-slip risk:** If PR `#13664` does not merge on `2026-12-07` UTC, re-date ONLY the newly added publication/amendment dates across all 3 formats (`<Month D, YYYY>`, `<YYYY-MM-DD>`, `addendum_<YYYY_MM_DD>`) plus PA-2's `Authority:` heading cross-ref (never fixed historical dates `March 18, 2026`, `November 5, 2026`, `December 4, 2026`, `**Amended:** December 3, 2026`), re-pin `LEGAL_DOC_SHAS`, and re-run all AC-6 gates immediately before merge.
- **Main-branch legal-doc churn risk:** Sync against `origin/main` before final SHA re-pin and verify `gh pr view 13664 --json mergeStateStatus` is `CLEAN` after push.
- **Large-line & markdown hygiene in `article-30-register.md` / `compliance-posture.md`:** `article-30-register.md` contains 40+ kB table lines and U+2028/U+2029; use fixed-string `grep -F` or Python `split('\n')`, preserve even `**` parity, escape `|` as `\|` inside GFM table cells, and verify via `bash scripts/markdown-lint.sh --repo-sweep`.
- **PR body path-overlap gate:** Backtick-quote ALL non-diff file paths (both implementation files and confirmed-untouched legal/UI files) in PR `#13664` body so `.github/scripts/check-pr-body-vs-diff.sh` passes.
- **Remaining open follow-ups (explicitly NOT closed by this PR):** `#13350`, `#13351`, `#13352`, `#13365`, `#13366`, `#13388`, `#13389`, `#13390`, `#13418`, `#13419`, `#13453`.

## References & Research

- Target issue: `#13364` (blocks `#12986`; comments `7344871207`, `7385909007`, `7415848146`)
- Upstream code PRs: PR `#13387` (merged `2026-12-04`, commit `8301f2a57f`), PR `#13561` (closed `#13559`, merged `2026-12-06`), PR `#13450` (`#13311`, Dec 3 hosted KB semantic search)
- Archived CLO rulings & L2 source: `knowledge-base/project/specs/archive/20261203-180622-feat-one-shot-web2-followups-erasure-export-ship-guards/{clo-drafted-texts.md,decision-challenges.md}`
- Current decision record & verbatim texts: `knowledge-base/project/specs/feat-one-shot-13364-erasure-docs-pra/{decision-challenges.md,clo-drafted-texts.md,tasks.md}`
- ADR: `knowledge-base/engineering/architecture/decisions/ADR-338-per-host-workspace-tree-erasure-ledger.md`
- Counsel review audit: `knowledge-base/legal/audits/2026-12-counsel-review-13173.md`
