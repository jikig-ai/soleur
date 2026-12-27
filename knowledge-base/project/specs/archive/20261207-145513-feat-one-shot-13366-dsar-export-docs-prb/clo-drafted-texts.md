# Binding CLO Legal Rulings & Verbatim Texts — Docs PR-B (`#13366` / `#13390`)

**Authority:** `soleur:legal:clo` (Soleur-as-tenant-zero v1 internal counsel posture; operator retains optional veto; external counsel per `2026-12-counsel-review-13173.md` §7 triggers). Draft material for counsel review, not legal advice.
**Base tree audited (read-only):** `/data/git-repositories/jikig-ai/soleur/.worktrees/feat-one-shot-13364-erasure-docs-pra` (PR `#13664` docs PR-A applied).
**Code verified by symbol:** `apps/web-platform/server/dsar-workspace-source.ts` (`resolveDsarWorkspaceSource`, `withDsarWorkspaceSource`, `storeDisabledVerdict`, `materializeExportTrees`, `WorkspaceSourceUnavailableError`, `UNAVAILABLE_OP`, `DSAR_EXPORT_TEMP_MAX_AGE_MS`, `DSAR_EXPORT_TEMP_REAPER_INTERVAL_MS`), `apps/web-platform/server/dsar-export.ts` (`resolveDsarWorkspacePath`, `ManifestRoot` fields `workspace_source`, `uncommitted_changes_not_included`, `workspace_aliases`, `workspace_source_reason`, `co_member_worktrees_excluded`, `renderDsarExportReadme`, `dsarFailureReasonFor`, `sendJobEmailBounded`, `runExport`), `apps/web-platform/server/notifications.ts` (`DSAR_FAILURE_COPY.workspace_source_unavailable`, `sendDsarExportFailedEmail`), `apps/web-platform/supabase/migrations/041_dsar_export_jobs.sql` (non-deleting job rows + WORM 24-month `dsar_export_audit_pii`), `apps/web-platform/components/settings/dsar-export-dialog.tsx`, `apps/web-platform/components/settings/dsar-export-job-list.tsx`, `apps/web-platform/app/(dashboard)/dashboard/settings/privacy/page.tsx`, `docs/legal/terms-and-conditions.md`, `apps/web-platform/lib/legal/tc-version.ts`.

---

## Binding CLO Rulings Summary

### `R-L4-EXPORT` — Replacement of transitional export qualification across DPD §5.3(a), Privacy Policy §8.1, and GDPR Policy §5.3
1. **Effective behavior date (`<D_E>`):** **December 4, 2026** (PR `#13387`, `8301f2a57f`, migrations 195–197, deployed to both `soleur-web-platform` and `soleur-web-2` via release run `47359980662`).
2. **Structure:** Collapse the transitional two-bullet PR `#13387` structure (where the November 5 present-tense defect came first and the December 4 fix was framed conditionally as `"Under that change..."`) into two clean sub-bullets in reverse priority:
   - **Sub-bullet 1 (present tense, `Since December 4, 2026`):** Live behavior verified against `dsar-workspace-source.ts` and `dsar-export.ts` — personal-workspace own-session scoping and Art. 15(4) co-member exclusion; live working copy vs. repository store; `manifest.json` (`workspace_source`, `uncommitted_changes_not_included`, `co_member_worktrees_excluded`) and `README.txt` transparency across all five empty-workspace verdicts; store-disabled shared-workspace skip; fail-closed `workspace_source_unavailable` (CTO R-retry: no archive produced + email to retry) **with the verbatim CLO 2026-12-06 Art. 12(3) sentence appended on all six copies**: `"We will still answer your original request within one month of receiving it."`; plus manual `<legal@jikigai.com>` fallback (including files saved in joined workspaces).
   - **Sub-bullet 2 (historical defect window + measured Dec 7 check):** Preserves the `November 5, 2026` to `December 4, 2026` defect window verbatim in past tense (exports whose `manifest.json` has no `workspace_source` field).
3. **Decision on `"If you exported in that period, ..."`:** **Replace the bare `"If you exported in that period, ..."` sentence with the measured December 7, 2026 count-only check paired with a standing Art. 15/20 contact fallback** (mirroring DPD §10.3(b) L2 honesty):
   > `A count-only check on December 7, 2026 of our export job and export audit tables found no self-serve export recorded in that period; if you believe you received an incomplete export, you can request a new export or ask us at <legal@jikigai.com> for the repository-store copy`
   - **Legal basis for certainty:** `public.dsar_export_jobs` rows are not deleted on account deletion (`041_dsar_export_jobs.sql`), and `public.dsar_export_audit_pii` is append-only WORM with 24-month retention (`anonymise_dsar_export_audit_pii` never deletes rows). The `2026-12-07T11:36Z` post-deploy count-only read (`#13366` `issuecomment-7480822635`: `dsar_export_jobs = 0`, `dsar_export_audit_pii = 0`, positive control `users = 23`) is therefore conclusive across active and deleted accounts alike. Keeping the standing `"if you believe..."` fallback ensures no data subject's Art. 15/20 route is narrowed.
4. **CTO Sentry mirror & runbook lockstep:** Because PR-B lands the CTO engineering note from `#13366` `issuecomment-7447920494` (mirroring failed `sendDsarExportFailedEmail` — missing email address or Resend error — and thrown errors in `sendJobEmailBounded` to Sentry without interpolating any email address), `"we email you"` becomes operationally observable in Sentry. **Binding lockstep condition:** update `knowledge-base/engineering/operations/runbooks/dsar-export-failed-job.md` (`workspace_source_unavailable` row and Sentry ops table) in PR-B so it no longer states `"a failed send is only logged (not mirrored to Sentry)"` (keep `"do not assume the user was told"`, as Resend delivery remains asynchronous with no delivery-receipt column).
5. **Merge-Date Condition (1):** If PR-B merges on `2026-12-07` UTC, use the exact dates below (`December 7, 2026` / `2026-12-07`). If merge slips past `2026-12-07` UTC, re-date **only** the newly added publication/amendment dates (`**Last Updated:**`, Eleventy mirror hero `<p>`, `amended December 7, 2026` inline tags, `2026-12-07` marker/addendum dates, and `addendum_2026_12_07_pr_b` key) to the actual UTC merge date, re-pin `LEGAL_DOC_SHAS`, and re-run all five legal CI gates. **Fixed historical/measurement dates NEVER move:** `November 5, 2026`, `December 2, 2026`, `December 4, 2026`, `December 6, 2026`, `December 7, 2026` inside `"A count-only check on December 7, 2026..."` (measurement date `2026-12-07T11:36Z`), and all `**Amended:** December 3, 2026` / `Previous:` entries.

### `R-L4-SIBLING-SWEEP` — Complete sweep of stale `"qualified"` / `"working-copy export qualification"` references
All sibling present-tense pointers to the November 5 qualification across canonical and Eleventy mirrors (all verified byte-identical between canonical and mirror) MUST be updated in lockstep:
1. **DPD §2.3(l)** (canonical L209, mirror L218) — `"workspace files — since November 5, 2026 as qualified in Section 5.3(a)"` → `"workspace files — as described in Section 5.3(a)"`.
2. **DPD §5.3(a) parent bullet** (canonical L384, mirror L393) — update parenthetical from `"(since November 5, 2026, the working copy described in Section 4.2 — see the sub-bullet below)"` to reflect both post-Dec-4 and historical Nov 5–Dec 4 scope (verbatim below).
3. **Privacy Policy §4.7 "Right of access / portability"** (canonical L222, mirror L231) — `"(since November 5, 2026, workspace files only as qualified in Section 8.1; the repository-store copy is provided on request)"` → `"(workspace files as described in Section 8.1)"`.
4. **GDPR Policy §3.7 "Data-subject-rights fulfilment"** (canonical L174, mirror L182) — `"workspace files — since November 5, 2026 as qualified in Section 5.3"` → `"workspace files — as described in Section 5.3"`.
5. **GDPR Policy §5.3 "Self-serve (Articles 15 and 20)" parent bullet** (canonical L559, mirror L557) — `"and workspace files (see the qualification below)"` → `"and workspace files (as described below)"`. (Keep the December 2 correction sentence at the end of L559 verbatim.)
6. **Four sibling `#13311` hosted KB semantic search `"working-copy export qualification"` phrases** (canonical + mirrors):
   - **DPD §2.3(ak)** (canonical L256, mirror L265)
   - **DPD §5.3(a) Excluded-from-the-export paragraph** (canonical L390, mirror L399)
   - **Privacy Policy §4.7 Hosted KB semantic search bullet** (canonical L207, mirror L216)
   - **GDPR Policy §3.7 Hosted KB semantic search bullet** (canonical L180, mirror L187)
   - Plus append-only `Superseded` blockquote in `knowledge-base/legal/article-30-register.md` under PA-2 (`#13311` amendment).
7. **DO NOT TOUCH the five L7 export-temp-copy sentences** (`DPD §4.2 L319`, `DPD §6.4 L425`, `PP §5.7 L457`, `PP §11 L736`, `GP §2.2 L102`, each tagged `*(added December 4, 2026, ref #13366)*`). They remain 100% present-tense TRUE until `#13365` (docs PR-C) moves `WORKTREE_ROOT` onto LUKS.
8. **No other files in `docs/legal/`** (`terms-and-conditions.md`, `acceptable-use-policy.md`, `cookie-policy.md`, `disclaimer.md`, `individual-cla.md`, `corporate-cla.md`) reference the export qualification or `#13366`.

### `R-L4-13390` — PR-B MUST close `#13390` alongside `#13366`
- **Ruling:** PR-B MUST carry standalone closing lines for BOTH issues in the PR body:
  ```text
  Closes #13366
  Closes #13390
  ```
- **Rationale:**
  1. `#13390` is strictly scoped to re-offering a complete export to accounts affected during the closed `2026-11-05`–`2026-12-04` defect window (unlike `#13388`, which is a future code capability).
  2. Both serving web hosts deployed PR `#13387` (`8301f2a57f`) on `2026-12-04`, permanently closing the defect window.
  3. The post-deploy count-only read (`2026-12-07T11:36Z`, `#13366` `issuecomment-7480822635`) proved `0` rows in `public.dsar_export_jobs` and `0` rows in WORM 24-month `public.dsar_export_audit_pii` (positive control `public.users = 23`), establishing a **0-account affected population** across both active and deleted accounts. Additionally, `#13601` closed on `2026-12-06` (`issuecomment-7451720641`) confirming `0` `workspace_source_unavailable` failed jobs and `0` Sentry events during the `#13559` unpaged window.
  4. Zero emails are owed and zero external communications are sent, so no operator-reserved communication act remains. Closing `#13390` on merge of PR-B satisfies close condition (2) of `compliance-posture.md` row `#13366` cleanly without leaving a phantom P1 `action-required` issue open.
  5. **Hook check verified:** `#13390` carries labels `action-required`, `domain/legal`, `priority/p1-high`, `type/chore` (NO `follow-through` label), so `.claude/hooks/pre-merge-auto-close-scan.sh` permits standalone `Closes #13390`. Post a brief closing-evidence comment on `#13390` pointing to `#13366` `issuecomment-7480822635` and PR-B.

### `R-L4-AUDIT-CLOSE` — Append-only register, posture, and counsel-review discharge + T&C / UI confirmation
1. **Register & posture updates:** Append-only markers in `article-30-register.md` (PA-36 `(h)` + PA-2 `#13311` blockquote), `compliance-posture.md` (top HTML comment + `#13366` row moved to `CLOSED` conditioned on merge + `#13352` row `#13366`-limb `Superseded` marker while keeping `#13352` OPEN), and `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` (new frontmatter key `addendum_2026_12_07_pr_b:` + appended bottom addendum; 0 existing lines edited or deleted).
2. **Signed historical audits left untouched:** Do NOT edit `knowledge-base/legal/audits/2026-12-counsel-review-13311.md` or `knowledge-base/legal/audits/2026-12-counsel-review-13559.md`; record the `#13311` sibling cross-reference updates and `#13601` closure (`2026-12-06`) inside the `2026-12-counsel-review-13173.md` addendum.
3. **T&C / UI / `TC_VERSION` confirmation (Deliverable 4):**
   - `docs/legal/terms-and-conditions.md`: **NO edit needed.** No clause describes self-serve DSAR export working-copy mechanics.
   - `apps/web-platform/lib/legal/tc-version.ts`: **`TC_VERSION` stays `2.6.1`** and **`TC_DOCUMENT_SHA` untouched**.
   - Privacy Settings UI (`apps/web-platform/app/(dashboard)/dashboard/settings/privacy/page.tsx`, `components/settings/dsar-export-dialog.tsx`, `components/settings/dsar-export-job-list.tsx`): **NO edit needed.** `dsar-export-dialog.tsx` line 92 already accurately states `"Workspace files saved by your own sessions in your personal workspace (files saved by other members are not included)"`, and `privacy/page.tsx` already states both the self-serve and `<legal@jikigai.com>` email routes accurately.
   - `apps/web-platform/lib/legal/legal-doc-shas.ts`: **Re-pin all 3 modified canonical docs** (`data-protection-disclosure`, `privacy-policy`, `gdpr-policy`). Zero new `[DRAFT — pending CLO/counsel review` markers anywhere in the diff.

---

## Deliverable 1 — Exact Verbatim Replacement Blocks (Canonical + Eleventy Mirrors)

> **Lockstep rule:** Every body edit below MUST be applied identically (byte-for-byte) to both `docs/legal/<file>` and `plugins/soleur/docs/pages/legal/<file>`. Every `<legal@jikigai.com>` in body text MUST keep angle brackets (`MD034`). All prior `Previous:` entries and `**Amended:** December 3, 2026` notices remain untouched.

### 1A. `docs/legal/data-protection-disclosure.md` & `plugins/soleur/docs/pages/legal/data-protection-disclosure.md`

**1. Eleventy mirror hero (`plugins/soleur/docs/pages/legal/data-protection-disclosure.md` L11):**
- Already `<p>Effective February 20, 2026 | Last Updated December 7, 2026</p>` — keep as-is on `2026-12-07` UTC (update only if Merge-Date Condition (1) triggers).

**2. `**Last Updated:**` prefix (canonical L21, mirror L30):**
Prepend immediately after `**Last Updated:** ` (before the existing `December 7, 2026 *(Section 10.3(b) ... Ref #13364.)*`):
```markdown
December 7, 2026 *(Section 5.3(a) now states that, since December 4, 2026, the self-serve data export runs across every serving web server, includes only the workspace files saved by your own sessions in your personal workspace (read from the live working copy only when that server runs your sessions alone, otherwise from our repository store), states in the manifest which source was used and whether changes not yet saved are omitted, fails closed with an email notice if workspace files cannot be read, and adds that we will still answer your original request within one month of receiving it; it moves the November 5, 2026 to December 4, 2026 working-copy defect into a historical statement and records the December 7, 2026 count-only check of our export job and export audit tables (no self-serve export recorded in that period). Sections 2.3(l), 2.3(ak), and 5.3(a) also update their workspace-file export cross-references to match. **This brings the description up to date with a measured change in how we operate; there is no new purpose, sub-processor, recipient, location or international transfer.** Ref #13366.)* Previous: 
```

**3. Section 2.3(l) (canonical L209, mirror L218):**
- Target substring:
  `workspace files — since November 5, 2026 as qualified in Section 5.3(a)`
- Replacement substring:
  `workspace files — as described in Section 5.3(a)`

**4. Section 2.3(ak) (canonical L256, mirror L265):**
- Target substring:
  `(subject to the Section 5.3(a) working-copy export qualification)`
- Replacement substring:
  `(exported as described in Section 5.3(a))`

**5. Section 5.3(a) Workspace files parent bullet + two sub-bullets (canonical L384–386, mirror L393–395):**
Replace all three lines verbatim with:
```markdown
  - Workspace files (as described in the sub-bullets below: since December 4, 2026, your own sessions' files in your personal workspace, read from the working copy or our repository store; from November 5, 2026 until December 4, 2026, the working copy described in Section 4.2) *(amended December 2, 2026, ref #13173: this item previously read "the `/workspaces/<your-id>/` tree on Jikigai infrastructure"; amended December 7, 2026, ref #13366)*.
    - Since December 4, 2026, the self-serve export includes only the workspace files saved by your own sessions in your personal workspace, including your copy of its default branch; files saved by other members of that workspace are not included (Article 15(4)). The files are read from the working copy on the web server preparing the export (Section 4.2) only when that server is currently running your own sessions in the workspace and no other member belongs to it or has worked in it, and then include changes not yet saved; otherwise they are read from the copy of your repository in our repository store, at the latest state saved there, and changes not saved there are not included. The manifest (`manifest.json`) says which source was used and whether changes not yet saved are omitted, and when the export contains no workspace files, the manifest or the export's README says why. For an export read from the repository store, the manifest records how many other members' copies were left out; where that number could not be read, it is left empty and the README says that other members' files may not be included. Where the repository store is not in use on the web server preparing the export, workspace files are read from its working copy only if your workspace has no other member; if it has one, your files cannot be separated from theirs and the export contains no workspace files. If the workspace files cannot be read, no export is produced and we email you so that you can request it again. We will still answer your original request within one month of receiving it. In each case where your files are not included, ask us at <legal@jikigai.com> and we will provide them. Files you saved in a workspace you joined as a member are not included in the self-serve export; ask by email and we will provide them too *(since December 4, 2026, ref #13366, #13387)*.
    - From November 5, 2026 until December 4, 2026 (any export whose `manifest.json` has no `workspace_source` field), the export read workspace files only from the working copy described in Section 4.2 on the web server that prepared it: that copy was removed when the application was redeployed, so if it was not present the export contained no workspace files and did not say so, and an export prepared on a different web server from the one that ran your latest session could contain an older copy, also without saying so. A count-only check on December 7, 2026 of our export job and export audit tables found no self-serve export recorded in that period; if you believe you received an incomplete export, you can request a new export or ask us at <legal@jikigai.com> for the repository-store copy *(amended December 7, 2026, ref #13366: this item previously described the November 5, 2026 working-copy behaviour in the present tense and stated that it would be replaced with the effective date once the December 4, 2026 change ran on every serving web server)*.
```

**6. Section 5.3(a) Excluded-from-the-export paragraph (canonical L390, mirror L399):**
- Target substring:
  `the canonical Markdown files are the primary source, subject to the working-copy export qualification above)`
- Replacement substring:
  `the canonical Markdown files are the primary source, exported as described above)`

---

### 1B. `docs/legal/privacy-policy.md` & `plugins/soleur/docs/pages/legal/privacy-policy.md`

**1. Eleventy mirror hero (`plugins/soleur/docs/pages/legal/privacy-policy.md` L11):**
- Already `<p>Effective February 20, 2026 | Last Updated December 7, 2026</p>` — keep as-is on `2026-12-07` UTC (update only if Merge-Date Condition (1) triggers).

**2. `**Last Updated:**` prefix (canonical L20, mirror L29):**
Prepend immediately after `**Last Updated:** ` (before the existing `December 7, 2026 *(Sections 4.7 and 7 ... Ref #13364.)*`):
```markdown
December 7, 2026 *(Section 8.1 now states that, since December 4, 2026, the self-serve data export runs across every serving web server, includes only the workspace files saved by your own sessions in your personal workspace (read from the live working copy only when that server runs your sessions alone, otherwise from our repository store), states in the manifest which source was used and whether changes not yet saved are omitted, fails closed with an email notice if workspace files cannot be read, and adds that we will still answer your original request within one month of receiving it; it moves the November 5, 2026 to December 4, 2026 working-copy defect into a historical statement and records the December 7, 2026 count-only check of our export job and export audit tables (no self-serve export recorded in that period). Section 4.7 also updates its workspace-file export cross-references to match. **This brings the description up to date with a measured change in how we operate; there is no new purpose, sub-processor, recipient, location or international transfer.** Ref #13366.)* Previous: 
```

**3. Section 4.7 Hosted KB semantic search bullet (canonical L207, mirror L216):**
- Target substring:
  `(see Data Protection Disclosure Section 5.3(a) and Section 8.1 below for the working-copy export qualification)`
- Replacement substring:
  `(see Data Protection Disclosure Section 5.3(a) and Section 8.1 below for how workspace files are exported)`

**4. Section 4.7 Right of access / portability paragraph (canonical L222, mirror L231):**
- Target substring:
  `(since November 5, 2026, workspace files only as qualified in Section 8.1; the repository-store copy is provided on request)`
- Replacement substring:
  `(workspace files as described in Section 8.1)`

**5. Section 8.1 Self-serve sub-bullets (canonical L630–631, mirror L638–639):**
Replace both sub-bullet lines verbatim with:
```markdown
  - Since December 4, 2026, the self-serve export includes only the workspace files saved by your own sessions in your personal workspace, including your copy of its default branch; files saved by other members of that workspace are not included (Article 15(4)). The files are read from the working copy on the web server preparing the export (Section 5.7) only when that server is currently running your own sessions in the workspace and no other member belongs to it or has worked in it, and then include changes not yet saved; otherwise they are read from the copy of your repository in our repository store, at the latest state saved there, and changes not saved there are not included. The manifest (`manifest.json`) says which source was used and whether changes not yet saved are omitted, and when the export contains no workspace files, the manifest or the export's README says why. For an export read from the repository store, the manifest records how many other members' copies were left out; where that number could not be read, it is left empty and the README says that other members' files may not be included. Where the repository store is not in use on the web server preparing the export, workspace files are read from its working copy only if your workspace has no other member; if it has one, your files cannot be separated from theirs and the export contains no workspace files. If the workspace files cannot be read, no export is produced and we email you so that you can request it again. We will still answer your original request within one month of receiving it. In each case where your files are not included, ask us at <legal@jikigai.com> and we will provide them. Files you saved in a workspace you joined as a member are not included in the self-serve export; ask by email and we will provide them too *(since December 4, 2026, ref #13366, #13387)*.
  - From November 5, 2026 until December 4, 2026 (any export whose `manifest.json` has no `workspace_source` field), the export read workspace files only from the working copy described in Section 5.7 on the web server that prepared it: that copy was removed when the application was redeployed, so if it was not present the export contained no workspace files and did not say so, and an export prepared on a different web server from the one that ran your latest session could contain an older copy, also without saying so. A count-only check on December 7, 2026 of our export job and export audit tables found no self-serve export recorded in that period; if you believe you received an incomplete export, you can request a new export or ask us at <legal@jikigai.com> for the repository-store copy *(amended December 7, 2026, ref #13366: this item previously described the November 5, 2026 working-copy behaviour in the present tense and stated that it would be replaced with the effective date once the December 4, 2026 change ran on every serving web server)*.
```

---

### 1C. `docs/legal/gdpr-policy.md` & `plugins/soleur/docs/pages/legal/gdpr-policy.md`

**1. Eleventy mirror hero (`plugins/soleur/docs/pages/legal/gdpr-policy.md` L11):**
- Already `<p>Effective February 20, 2026 | Last Updated December 7, 2026</p>` — keep as-is on `2026-12-07` UTC (update only if Merge-Date Condition (1) triggers).

**2. `**Last Updated:**` prefix (canonical L22, mirror L30):**
Prepend immediately after `**Last Updated:** ` (before the existing `December 7, 2026 *(Sections 3.7 and 8.4 ... Ref #13364.)*`):
```markdown
December 7, 2026 *(Section 5.3 now states that, since December 4, 2026, the self-serve data export runs across every serving web server, includes only the workspace files saved by your own sessions in your personal workspace (read from the live working copy only when that server runs your sessions alone, otherwise from our repository store), states in the manifest which source was used and whether changes not yet saved are omitted, fails closed with an email notice if workspace files cannot be read, and adds that we will still answer your original request within one month of receiving it; it moves the November 5, 2026 to December 4, 2026 working-copy defect into a historical statement and records the December 7, 2026 count-only check of our export job and export audit tables (no self-serve export recorded in that period). Sections 3.7 and 5.3 also update their workspace-file export cross-references to match. **This brings the description up to date with a measured change in how we operate; there is no new purpose, sub-processor, recipient, location or international transfer.** Ref #13366.)* Previous: 
```

**3. Section 3.7 Data-subject-rights fulfilment bullet (canonical L174, mirror L182):**
- Target substring:
  `workspace files — since November 5, 2026 as qualified in Section 5.3`
- Replacement substring:
  `workspace files — as described in Section 5.3`

**4. Section 3.7 Hosted KB semantic search bullet (canonical L180, mirror L187):**
- Target substring:
  `(excluded under Data Protection Disclosure Section 5.3(a); working-copy export qualification in Section 5.3 of this GDPR Policy and Data Protection Disclosure Section 5.3(a))`
- Replacement substring:
  `(excluded under Data Protection Disclosure Section 5.3(a); workspace-file export rules in Section 5.3 of this GDPR Policy and Data Protection Disclosure Section 5.3(a))`

**5. Section 5.3 Self-serve parent bullet (canonical L559, mirror L557):**
- Target substring:
  `and workspace files (see the qualification below) into a ZIP archive`
- Replacement substring:
  `and workspace files (as described below) into a ZIP archive`

**6. Section 5.3 Self-serve sub-bullets (canonical L560–561, mirror L558–559):**
Replace both sub-bullet lines verbatim with:
```markdown
  - Since December 4, 2026, the self-serve export includes only the workspace files saved by your own sessions in your personal workspace, including your copy of its default branch; files saved by other members of that workspace are not included (Article 15(4)). The files are read from the working copy on the web server preparing the export (Section 2.2, Hetzner entry) only when that server is currently running your own sessions in the workspace and no other member belongs to it or has worked in it, and then include changes not yet saved; otherwise they are read from the copy of your repository in our repository store, at the latest state saved there, and changes not saved there are not included. The manifest (`manifest.json`) says which source was used and whether changes not yet saved are omitted, and when the export contains no workspace files, the manifest or the export's README says why. For an export read from the repository store, the manifest records how many other members' copies were left out; where that number could not be read, it is left empty and the README says that other members' files may not be included. Where the repository store is not in use on the web server preparing the export, workspace files are read from its working copy only if your workspace has no other member; if it has one, your files cannot be separated from theirs and the export contains no workspace files. If the workspace files cannot be read, no export is produced and we email you so that you can request it again. We will still answer your original request within one month of receiving it. In each case where your files are not included, ask us at <legal@jikigai.com> and we will provide them. Files you saved in a workspace you joined as a member are not included in the self-serve export; ask by email and we will provide them too *(since December 4, 2026, ref #13366, #13387)*.
  - From November 5, 2026 until December 4, 2026 (any export whose `manifest.json` has no `workspace_source` field), the export read workspace files only from the working copy described in Section 2.2 (Hetzner entry) on the web server that prepared it: that copy was removed when the application was redeployed, so if it was not present the export contained no workspace files and did not say so, and an export prepared on a different web server from the one that ran your latest session could contain an older copy, also without saying so. A count-only check on December 7, 2026 of our export job and export audit tables found no self-serve export recorded in that period; if you believe you received an incomplete export, you can request a new export or ask us at <legal@jikigai.com> for the repository-store copy *(amended December 7, 2026, ref #13366: this item previously described the November 5, 2026 working-copy behaviour in the present tense and stated that it would be replaced with the effective date once the December 4, 2026 change ran on every serving web server)*.
```

---

## Deliverable 3 — Exact Verbatim Append-Only Updates (Register, Posture, Audit)

> Replace `13678` with the actual PR-B pull request number when the PR is opened. Never edit or delete existing signed lines.

### 3A. `knowledge-base/legal/article-30-register.md`

**1. PA-2 — append directly after the `2026-12-07 (#13364)` blockquote at L101 (leaving L99 and L101 verbatim):**
```markdown

> **Superseded 2026-12-07 (#13366; fires on the merge of PR #13678 — void if unmerged), as to "(subject to the 2026-12-02 D37 / `#13366` working-copy export qualification recorded at PA-1 / Privacy Policy Section 8.1)" in the 2026-12-03 amendment above (left verbatim per append-only discipline).** Since 2026-12-04 (PR #13387, `8301f2a57f`, deployed to `soleur-web-platform` and `soleur-web-2`), the self-serve DSAR export reads workspace files via `withDsarWorkspaceSource` (`apps/web-platform/server/dsar-workspace-source.ts`) from the live working copy only when the exporting host holds every live lease for the subject's solo workspace with no other member, and otherwise fetches the subject's own namespace from the PA-36 git-data store (failing closed with `workspace_source_unavailable` when neither source can be read; see PA-36 `(h)`). The derived `.soleur/cache/kb-semantic/index.sqlite` remains excluded from the self-serve export because canonical `knowledge-base/` Markdown files are the primary source (exported as described in DPD §5.3(a), Privacy Policy §8.1, and GDPR Policy §5.3). Authority: `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` (`Addendum — 2026-12-07 (PR #13678)`).
```

**2. PA-36 `(h) DSAR (Art. 15 / 20)` (L794) — append inside the `(h)` cell directly before the trailing ` |` (leaving all existing cell text verbatim):**
```markdown
 [**Superseded 2026-12-07 (#13366; fires on the merge of PR #13678 — void if unmerged), as to "the export reads the working copy at `<WORKTREE_ROOT>/<id>` on the web host that runs the export ... when the folder is missing, `enumerateWorkspaceFiles` returns no files and records no skip; the export does not read the store", "Whether any export ran in that state is not measured", and "Disclosing the gap does not close it; #13366 still binds" in the 2026-12-02 markers above:** since 2026-12-04 (PR #13387, `8301f2a57f`, deployed to both `soleur-web-platform` and `soleur-web-2`), `withDsarWorkspaceSource` (`apps/web-platform/server/dsar-workspace-source.ts`) reads the local working copy only when the exporting host holds every live lease for the subject's solo workspace and no other member exists, and otherwise fetches only the subject's own namespace (`refs/soleur/worktrees/<subject id>/heads/*`) from this store into a mode-`0700` temp dir (`manifest.json` records `workspace_source`, `uncommitted_changes_not_included`, `workspace_source_reason`, and `co_member_worktrees_excluded` with no co-member UUIDs). When neither source can be read, the job fails closed (`failure_reason = 'workspace_source_unavailable'`, no partial archive, Sentry op `dsar-workspace-source-unavailable` with live paging rule `dsar_workspace_source_unavailable` since `2026-12-06T04:41:53Z` per PR `#13561`, and `sendDsarExportFailedEmail` whose send failures are mirrored to Sentry in PR `#13678` without email interpolation). A post-deploy count-only read on `2026-12-07T11:36Z` (`#13366` `issuecomment-7480822635`) found `0` rows in `public.dsar_export_jobs` and `0` rows in WORM 24-month `public.dsar_export_audit_pii` (positive control `public.users = 23` rows), and `#13601` closed `2026-12-06` with `0` failed jobs / `0` Sentry events during the `#13559` unpaged window; zero accounts were affected and `#13390` closes alongside `#13366`. DPD §5.3(a) / §2.3(l) / §2.3(ak), Privacy Policy §8.1 / §4.7, and GDPR Policy §5.3 / §3.7 (canonical + mirrors; `LEGAL_DOC_SHAS` re-pinned) now state the December 4, 2026 effective date, the Art. 12(3) one-month obligation, and the November 5–December 4 historical window with the December 7 count-only check. `#13366` is discharged; `#13350` (PA-36 full re-run, class (ii) LIA, Q1–Q4) stays OPEN, and class (ii) third-party repository-author DSAR requests remain manual under Art. 15(4).]
```

---

### 3B. `knowledge-base/legal/compliance-posture.md`

**1. Top HTML changelog comment — prepend directly above L5 (leaving L5 and all prior comments verbatim):**
```markdown
<!-- 2026-12-07: #13366 & #13390 (Ref; PR #13678, docs PR-B — everything here is conditioned on the merge of PR #13678; void if unmerged) — DSAR self-serve export working-copy/completeness gap (#13366) and re-offer tracker (#13390) discharged and closed. All three close conditions verified: (1) PR #13387 (8301f2a57f, migrations 195-197) deployed 2026-12-04 to both soleur-web-platform and soleur-web-2 (release run 47359980662); (2) post-deploy count-only read on 2026-12-07T11:36Z (#13366 issuecomment-7480822635) verified 0 rows in public.dsar_export_jobs and 0 rows in WORM 24-month public.dsar_export_audit_pii (positive control public.users = 23 rows) — population is conclusively 0 across active and deleted accounts, so #13390 closes alongside #13366 with 0 emails owed; additionally #13559 closed via PR #13561 (dsar_workspace_source_unavailable live since 2026-12-06T04:41:53Z) and #13601 closed 2026-12-06 with 0 failed jobs / 0 Sentry events in the unpaged window; (3) DPD §5.3(a) / §2.3(l) / §2.3(ak), Privacy Policy §8.1 / §4.7, and GDPR Policy §5.3 / §3.7 (canonical + mirrors, LEGAL_DOC_SHAS re-pinned x3, Last Updated prepended) updated with CLO L4 text anchored at December 4, 2026, mandatory CLO 2026-12-06 Art. 12(3) one-month sentence, historical November 5–December 4 window + December 7 count-only check, and sibling sweep across all four #13311 KB semantic search export-qualification clauses (plus Art. 30 PA-36 (h) and PA-2 append-only Superseded markers). PR #13678 also lands the CTO Sentry mirror for failed sendDsarExportFailedEmail / sendJobEmailBounded (no email interpolation) + runbook dsar-export-failed-job.md lockstep update. T&C §14.1b, TC_VERSION (2.6.1), TC_DOCUMENT_SHA, and /dashboard/settings/privacy UI confirmed accurate with no edit. Active Items #13366 moved to CLOSED (conditioned on merge); #13352 carries an in-cell Superseded marker for its #13366 limb and stays OPEN. Append-only addendum in knowledge-base/legal/audits/2026-12-counsel-review-13173.md. Remaining open follow-ups: #13350, #13351, #13352, #13365, #13388, #13389, #13418, #13419, #13453. Brand-survival threshold: single-user incident. Draft material for counsel review, not legal advice. -->
```

**2. Active Items row `#13366` (L256):**
- Column 3 (`Status`): change `OPEN` → `CLOSED — fires on the merge of PR #13678 (docs PR-B; #13366 & #13390 discharged)`
- Column 5 (`Notes`): preserve every existing word verbatim and **append** immediately before the trailing ` |`:
```markdown
 **[2026-12-07 CLOSED — fires on the merge of PR #13678 (docs PR-B); void if unmerged:** All three close conditions verified. (1) PR `#13387` (`8301f2a57f`, migrations 195–197) merged and deployed `2026-12-04` to both `soleur-web-platform` and `soleur-web-2` (release run `47359980662`). (2) Re-offer on `#13390` decided and discharged with `0` affected accounts: refreshed post-deploy count-only read on `2026-12-07T11:36Z` (`#13366` `issuecomment-7480822635`) verified `0` rows in `public.dsar_export_jobs` and `0` rows in WORM 24-month `public.dsar_export_audit_pii` (positive control `public.users = 23` rows), proving zero self-serve exports ran during `2026-11-05`–`2026-12-04` or post-deploy across active and deleted accounts (`#13390` closes alongside `#13366` per CLO `R-L4-13390`). Separately, `#13559` closed via PR `#13561` (`dsar_workspace_source_unavailable` live `2026-12-06T04:41:53Z`) and `#13601` closed `2026-12-06` (`issuecomment-7451720641`: `0` `workspace_source_unavailable` job rows, `0` Sentry events, `0` `pin_fault` events in the unpaged window). (3) Public export text updated across all 6 copies (DPD §5.3(a), §2.3(l), §2.3(ak); Privacy Policy §8.1, §4.7; GDPR Policy §5.3, §3.7; canonical + mirrors; `LEGAL_DOC_SHAS` re-pinned x3; Art. 30 PA-36 `(h)` and PA-2 `Superseded` markers) with `December 4, 2026` effective date, verbatim CLO 2026-12-06 Art. 12(3) sentence (`"We will still answer your original request within one month of receiving it."`), and historical Nov 5–Dec 4 window + Dec 7 count-only check; PR `#13678` also mirrors failed `sendDsarExportFailedEmail` / `sendJobEmailBounded` throws to Sentry without email interpolation (and updates `dsar-export-failed-job.md`). T&C / `TC_VERSION` (`2.6.1`) and `/dashboard/settings/privacy` UI confirmed accurate with no edit. Remaining open follow-ups: `#13350`, `#13351`, `#13352`, `#13365`, `#13388`, `#13389`, `#13418`, `#13419`, `#13453`. Record: `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` (`Addendum — 2026-12-07 (PR #13678)`).**]**
```

**3. Active Items row `#13352` (L258):**
- Column 3 (`Status`): stays `OPEN (trigger armed since 2026-12-02T15:42:35Z, run 46917580092; no instrument)`.
- Column 5 (`Notes`): preserve every existing word verbatim (including the PR `#13664` `Superseded` marker) and **append** immediately before the trailing ` |`:
```markdown
 **[Superseded 2026-12-07 (#13366; fires on the merge of PR #13678 — void if unmerged), as to "and a self-serve export on web-1 that misses or carries an older copy (#13366)" and "and `#13366` (self-serve export) exposures and deadlines remain unchanged":** since `2026-12-04` (PR `#13387` deployed to `soleur-web-platform` and `soleur-web-2`), `withDsarWorkspaceSource` reads the local working copy only when the exporting host holds every live lease for the subject's solo workspace and otherwise builds the export from the PA-36 repository store, failing closed with `workspace_source_unavailable` when neither source can be read (`#13366` & `#13390` discharged by PR `#13678`). The `#13352` row stays **OPEN**: the alert/query instrument for weight-0 request-driven rows is still missing, D32 triggers remain armed, and the `#13365` (unencrypted root disk / non-overwrite) exposure and deadline remain unchanged.**]**
```

---

### 3C. `knowledge-base/legal/audits/2026-12-counsel-review-13173.md`

**1. Frontmatter — add ONE new key directly after `addendum_2026_12_07:` (L50), modifying 0 existing lines:**
```yaml
addendum_2026_12_07_pr_b: "PR #13678 (docs PR-B; conditioned on merge): #13366 (PA-36 (h) / D33 / D37 DSAR export completeness) & #13390 (0-population re-offer) discharged; CLO L4 + 2026-12-06 Art. 12(3) sentence across all 6 copies + sibling sweep; CTO failed-email Sentry mirror; #13350, #13351, #13352, #13365, #13388, #13389, #13418, #13419, #13453 stay open."
```

**2. Body — append strictly at the end of the file (after L585; 0 existing lines modified or deleted):**
```markdown

---

## Addendum — 2026-12-07 (PR #13678; docs PR-B — #13366 & #13390 discharge)

**Conditioned on the merge of PR #13678.** Every discharge, status change, and publication record in this addendum fires on the merge of PR #13678 (closing `#13366` and `#13390`). If PR #13678 closes unmerged, this addendum is void. Existing frontmatter keys and all sections above remain verbatim as the signed historical record.

### 1. Preconditions verified for `#13366` (PA-36 `(h)` / D33 / D37) & `#13390` discharge

1. **PR `#13387` merged and deployed to both serving web hosts:** `8301f2a57f364ca0f2d6193f0532bffe673a146c` merged `2026-12-04T14:57:05Z` and deployed to both `soleur-web-platform` and `soleur-web-2` on **December 4, 2026** (release run `47359980662`; migrations 195–197 applied; `/health` serving `8301f2a57f`).
2. **Export code behavior verified by symbol:** `resolveDsarWorkspaceSource`, `withDsarWorkspaceSource`, `storeDisabledVerdict`, `materializeExportTrees`, and `WorkspaceSourceUnavailableError` in `apps/web-platform/server/dsar-workspace-source.ts`; `resolveDsarWorkspacePath`, `ManifestRoot` (`workspace_source`, `uncommitted_changes_not_included`, `workspace_aliases`, `workspace_source_reason`, `co_member_worktrees_excluded`), `renderDsarExportReadme`, `dsarFailureReasonFor`, `sendJobEmailBounded`, and `runExport` in `apps/web-platform/server/dsar-export.ts`; and `DSAR_FAILURE_COPY.workspace_source_unavailable` / `sendDsarExportFailedEmail` in `apps/web-platform/server/notifications.ts`.
3. **Post-deploy count-only export read recorded (`0` rows):** `#13366` `issuecomment-7480822635` (`2026-12-07T11:36Z`, count-only PostgREST `Prefer: count=exact`, `Range: 0-0`, no row content, no SSH): `public.dsar_export_jobs` = **0 rows** total; WORM 24-month `public.dsar_export_audit_pii` = **0 rows** total (neither table deletes rows on account erasure per migration `041_dsar_export_jobs.sql`); positive control `public.users` = **23 rows**. Conclusive `0`-account affected population during `2026-11-05`–`2026-12-04` and post-deploy through `2026-12-07`.
4. **AC-P5 Sentry rule and gap count closed:** `#13559` (`dsar_workspace_source_unavailable`) closed via PR `#13561` (rule live `2026-12-06T04:41:53Z`, `apply-sentry-infra` run `47609392036`); `#13601` closed `2026-12-06` (`issuecomment-7451720641`: `0` `workspace_source_unavailable` job rows, `0` `op:dsar-workspace-source-unavailable` Sentry events, `0` `pin_fault` events in the `2026-12-04T14:57Z`–`2026-12-06T04:41:53Z` unpaged window; discharges `2026-12-counsel-review-13559.md` trigger 2 without firing triggers 1 or 3 and without editing that signed record).
5. **CTO failed-email Sentry mirror landed in PR `#13678`:** failed `sendDsarExportFailedEmail` (missing email address or Resend error) and thrown errors in `sendJobEmailBounded` are mirrored to Sentry via `reportSilentFallback` / `warnSilentFallback` with zero email-address interpolation and unit-test coverage, making the `"we email you"` failure statement operationally observable (with `knowledge-base/engineering/operations/runbooks/dsar-export-failed-job.md` updated in lockstep).

### 2. Scope discharged on merge of PR `#13678`

- **PA-36 `(h)` / D33 / D37 and `#13366`:** discharged and closed (`Closes #13366`).
- **`#13390` (re-offer tracker):** discharged and closed (`Closes #13390` per CLO ruling `R-L4-13390`) because the `2026-11-05`–`2026-12-04` defect window is permanently closed and the post-deploy count-only read across `dsar_export_jobs` and WORM `dsar_export_audit_pii` proves `0` affected accounts (`0` emails owed).
- **Published legal disclosures & register (canonical + Eleventy mirrors + `LEGAL_DOC_SHAS` re-pin x3):**
  - CLO `R-L4-EXPORT` replacement in DPD §5.3(a), Privacy Policy §8.1, and GDPR Policy §5.3 (present-tense behavior anchored at `December 4, 2026`, verbatim CLO `2026-12-06` Art. 12(3) sentence `"We will still answer your original request within one month of receiving it."`, historical `November 5, 2026`–`December 4, 2026` defect window, and `December 7, 2026` count-only check + standing `<legal@jikigai.com>` contact fallback).
  - CLO `R-L4-SIBLING-SWEEP` across DPD §2.3(l), §2.3(ak), §5.3(a) parent bullet & exclusion list; Privacy Policy §4.7 (both hosted KB semantic search and Right of access / portability); GDPR Policy §3.7 (both Data-subject-rights fulfilment and hosted KB semantic search) & §5.3 parent bullet (canonical + mirrors), plus append-only `Superseded` markers in Art. 30 PA-36 `(h)` and PA-2 (`#13311` amendment). Updates the `#13311` export-qualification cross-references without modifying `knowledge-base/legal/audits/2026-12-counsel-review-13311.md`.
  - Five L7 export-temp-copy sentences (`DPD §4.2/§6.4`, `PP §5.7/§11`, `GP §2.2`) intentionally kept untouched while `#13365` stays OPEN.
- **T&C, `TC_VERSION`, and Privacy Settings UI (`R-L4-AUDIT-CLOSE`):** `docs/legal/terms-and-conditions.md`, `TC_VERSION` (`2.6.1`), `TC_DOCUMENT_SHA`, `apps/web-platform/app/(dashboard)/dashboard/settings/privacy/page.tsx`, `apps/web-platform/components/settings/dsar-export-dialog.tsx`, and `apps/web-platform/components/settings/dsar-export-job-list.tsx` verified accurate with no edit required.

### 3. Scope that stays OPEN (NOT discharged by PR `#13678`)

- `#13350` (PA-36 `(f)` retention, class (ii) LIA, `(g)`/`(h)` re-run, external counsel Q1–Q4)
- `#13351` (web-2 pool / weight-gate / operational follow-up)
- `#13352` (web-2 weight-0 request-driven row alert instrument and D32 triggers — `#13366` limb superseded in `compliance-posture.md`, row remains OPEN)
- `#13365` (working copies, agent conversation-resume records, and export temp copies on each web server's unencrypted system disk; non-overwrite on delete; docs PR-C)
- `#13388` (orphan-sweep live reap arm)
- `#13389` (follow-up from PR `#13387`)
- `#13418` (erasure when the last remaining member of a shared workspace leaves)
- `#13419` (shared-workspace / co-member copy in Delete Account dialog, `account_delete_initiate`, and login notice)
- `#13453` (`accept_workspace_invitation` RPC intended-invitee check when invitee email is NULL + revocation at anonymisation)
- **Permanent CLO condition (unchanged):** removing a serving web host from `SOLEUR_HOST_ROSTER` / the serving fleet requires an Art. 5(2) destruction/decommission record before retirement.

### 4. Pre-merge condition — Merge-Date Condition (1)

PR `#13678` is drafted for merge on `2026-12-07` UTC. If merge slips past `2026-12-07` UTC, re-date **only** the newly added publication and amendment dates (`**Last Updated:**`, Eleventy mirror hero lines, inline `amended December 7, 2026` tags, `2026-12-07` register/posture/addendum headers, and the `addendum_2026_12_07_pr_b` frontmatter key) to the actual UTC merge date, re-pin `LEGAL_DOC_SHAS`, and re-run all five legal CI gates before merge. Fixed historical and measurement dates (`November 5, 2026`, `December 2, 2026`, `December 4, 2026`, `December 6, 2026`, `"A count-only check on December 7, 2026"`, and all `**Amended:** December 3, 2026` / `Previous:` entries) never move. Ship-time CLO attestation runs on the final PR `#13678` diff at Phase 5.5.

*Drafted 2026-12-07 by `soleur:legal:clo` as the binding pre-work ruling record for PR `#13678` (Soleur-as-tenant-zero v1 posture; operator veto retained). External counsel re-review follows this audit's frontmatter re-evaluation triggers. Draft material for counsel review, not legal advice.*
```
