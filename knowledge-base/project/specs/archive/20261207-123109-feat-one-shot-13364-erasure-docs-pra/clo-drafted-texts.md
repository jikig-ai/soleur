# CLO-drafted verbatim texts: docs PR-A (PR #13664, closing #13364)

These verbatim replacement and append blocks come from the `soleur:legal:clo` agent rulings of
2026-12-07 (`R-L2-DPD`, `R-L2-SEMANTIC`, `R-L2-DIALOG-TC`, `R-L2-AUDIT-CLOSE`, and the 2026-12-07
3-item punctuation/caveat confirmation), recorded in `decision-challenges.md` in this directory.

**Global Merge-Date Condition (1):** Fixed historical dates (`March 18, 2026`, `November 5, 2026`,
`December 4, 2026`, and the historical `**Amended:** December 3, 2026` headers) NEVER move. If PR
`#13664` does not merge on `2026-12-07` UTC, re-date ONLY the newly added publication/amendment
dates across all three formats (`December 7, 2026`, `2026-12-07`, `addendum_2026_12_07`) and the
PA-2 `Authority:` heading cross-reference (`Addendum — 2026-12-07`), then re-pin `LEGAL_DOC_SHAS`
and re-run all legal CI gates before merge.

---

## Block 1: DPD §10.3(b) Sentence 2 (`docs/legal/data-protection-disclosure.md` & mirror)

Keep Sentence 1 unchanged (`- **(b)** Encrypted API keys and workspace data are deleted from Hetzner infrastructure, except for the residue described in this item and subject to item (k) where the repository store does not confirm the removal (the record and the re-tries in item (k) are best effort).`).

**Replace:**
> `Since November 5, 2026, account deletion deletes the working copy of your workspace (Section 4.2) only on the web server that runs the deletion: a working copy on another web server stays on that server's system disk until the application on that server is next redeployed, and deleting it then does not overwrite that disk (Section 4.2) *(qualified December 2, 2026, ref #13173, #13364)*.`

**With (verbatim):**

```markdown
Since December 4, 2026, account deletion deletes the working copy of your workspace and the record the agent keeps to resume a conversation (Section 4.2) on the web server that runs the deletion and asks every other serving web server to delete its copy, which each server checks every 5 minutes and at startup — unless your workspace still has other members, as described below. Deleting those files does not overwrite a server's system disk (Section 4.2). Until every server confirms, we keep a pending-erasure record for the deletion and a confirmation record for each server that has confirmed (item (k)). From November 5, 2026 until December 4, 2026, account deletion deleted a workspace's working copy only on the web server that ran the deletion, and a working copy on another web server stayed on that server's system disk until the application on that server was next redeployed (without overwriting that disk). From March 18, 2026 until December 4, 2026, account deletion did not delete the record the agent keeps to resume a conversation on any web server; those records stayed on that server's system disk until the application on that server was next redeployed (without overwriting that disk). A check on December 4, 2026 of our web servers' workspace and working-copy directories found no workspace directory named with a standard workspace identifier and older than one hour left from a deleted account; the check did not inspect conversation-resume directories (earlier records were removed on each server when the application was redeployed on December 4, 2026, without overwriting that disk), renamed or temporary directories, directories modified in the preceding hour, non-directory entries, or unused disk space. *(Amended December 7, 2026, ref #13364: replaces the December 2, 2026 single-host working-copy qualification now that cross-host deletion is live on all serving web servers since December 4, 2026.)*
```

---

## Block 2: DPD §10.3(b) Sentence 3 — KB semantic search (`docs/legal/data-protection-disclosure.md` & mirror)

**Replace:**
> ``Where the dark-launched hosted knowledge-base semantic search index (`.soleur/cache/kb-semantic/index.sqlite`, Section 2.3(ak)) exists inside a working copy, deleting that working copy deletes that index on the same host and subject to the same single-host and non-overwrite qualifications.``

**With (verbatim):**

```markdown
Where the dark-launched hosted knowledge-base semantic search index (`.soleur/cache/kb-semantic/index.sqlite`, Section 2.3(ak)) exists inside a working copy, account deletion deletes that index together with the working copy across every serving web server as described above (unless your workspace still has other members, as described below), without overwriting a server's system disk; whole-workspace deletion outside account deletion removes the index with the working copy only on the web server that runs the deletion (a copy on another web server stays until its next redeploy, and deleting it does not overwrite that disk). *(Amended December 7, 2026, ref #13364: replaces the December 3, 2026 single-host account-deletion qualification for the semantic search index.)*
```

---

## Block 3: DPD §2.3(ak) (`docs/legal/data-protection-disclosure.md` & mirror)

**Replace:**
> ``whole-workspace and account deletion removes the index with the working copy on the web server running the deletion, subject to the single-host and non-overwrite qualifications in Section 10.3(b) (`#13364`).``

**With (verbatim):**

```markdown
account deletion removes the index with the working copy on the web server running the deletion and asks every other serving web server to delete its copy (unless your workspace still has other members), subject to the pending-erasure, co-member, and non-overwrite terms in Sections 10.3(b) and 10.3(k); whole-workspace deletion outside account deletion removes the index with the working copy only on the web server running the deletion, without overwriting that server's system disk (a copy on another web server stays until its next redeploy). *(Amended December 7, 2026, ref #13364: replaces the December 3, 2026 single-host account-deletion qualification.)*
```

---

## Block 4: Privacy Policy §4.7 (`docs/legal/privacy-policy.md` & mirror)

**Replace:**
> `, and whole-workspace or account deletion removes the index with the working copy subject to the single-host qualification in Section 7 and Data Protection Disclosure Section 10.3(b).`

**With (verbatim):**

```markdown
; account deletion removes the index with the working copy on the web server that runs the deletion and asks every other serving web server to delete its copy (unless your workspace still has other members), without overwriting any server's system disk (Sections 4.16 and 7; Data Protection Disclosure Sections 10.3(b) and 10.3(k)); and whole-workspace deletion outside account deletion removes the index with the working copy only on the web server that runs the deletion, without overwriting that disk (Section 7). *(Amended December 7, 2026, ref #13364: replaces the December 3, 2026 single-host account-deletion qualification.)*
```

---

## Block 5: Privacy Policy §7 (`docs/legal/privacy-policy.md` & mirror)

**Replace:**
> ``Whole-workspace or account deletion removes the index together with the working copy on the web server that runs the deletion; a copy on another web server stays on that server's system disk until its next redeploy (Data Protection Disclosure Section 10.3(b), ref `#13364`).``

**With (verbatim):**

```markdown
Account deletion removes the index together with the working copy on the web server that runs the deletion and asks every other serving web server to delete its copy (checked every 5 minutes and at startup), unless your workspace still has other members, without overwriting any server's system disk (Section 4.16; Data Protection Disclosure Sections 10.3(b) and 10.3(k)). Whole-workspace deletion outside account deletion removes the index together with the working copy only on the web server that runs the deletion; a copy on another web server stays on that server's system disk until its next redeploy, and deleting it does not overwrite that disk. *(Amended December 7, 2026, ref #13364: replaces the December 3, 2026 single-host account-deletion qualification.)*
```

---

## Block 6: GDPR Policy §3.7 (`docs/legal/gdpr-policy.md` & mirror)

**Replace:**
> ``whole-workspace and account erasure removes the index with the working copy on the deletion-executing web host, subject to the single-host and non-overwrite qualifications (Data Protection Disclosure Section 10.3(b), ref `#13364`).``

**With (verbatim):**

```markdown
account erasure removes the index with the working copy on the deletion-executing web host and asks every other serving web host to delete its copy (checked every 5 minutes and at startup), unless your workspace still has other members, subject to the pending-erasure, co-member, and non-overwrite terms in Section 3.18 and Data Protection Disclosure Sections 10.3(b) and 10.3(k); whole-workspace deletion outside account erasure removes the index with the working copy only on the web host that runs the deletion, without overwriting that host's system disk (a copy on another web host stays until its next redeploy). *(Amended December 7, 2026, ref #13364: replaces the December 3, 2026 single-host account-erasure qualification.)*
```

---

## Block 7: GDPR Policy §8.4 (`docs/legal/gdpr-policy.md` & mirror)

**Replace:**
> ``whole-workspace and account deletion removes the index with the working copy on the web server that runs the deletion, subject to the single-host qualification (Data Protection Disclosure Section 10.3(b), ref `#13364`).``

**With (verbatim):**

```markdown
account deletion removes the index with the working copy on the web server that runs the deletion and asks every other serving web server to delete its copy (checked every 5 minutes and at startup), unless your workspace still has other members, without overwriting any server's system disk (Section 3.18; Data Protection Disclosure Sections 10.3(b) and 10.3(k)); whole-workspace deletion outside account deletion removes the index with the working copy only on the web server that runs the deletion, without overwriting that disk (a copy on another web server stays until its next redeploy). *(Amended December 7, 2026, ref #13364: replaces the December 3, 2026 single-host account-deletion qualification.)*
```

---

## Block 8: `**Last Updated:**` Prepends & Mirror Hero Dates (all 3 docs, canonical & mirror)

Mirror hero line in `plugins/soleur/docs/pages/legal/{data-protection-disclosure,privacy-policy,gdpr-policy}.md`:

```html
    <p>Effective February 20, 2026 | Last Updated December 7, 2026</p>
```

Prepend to `**Last Updated:**` (replacing leading `**Last Updated:**` plus its single trailing space, while keeping `December 4, 2026 ...` verbatim after `Previous:` plus a single space; leave historical `**Amended:** December 3, 2026` headers untouched):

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

---

## Block 9: Article 30 Register PA-2 (`knowledge-base/legal/article-30-register.md`)

Leave the `[2026-12-03 AMENDMENT (#13311, PR #13450 ...)]` paragraph verbatim; insert immediately below it (before `---` above `## Processing Activity 3`):

```markdown
> **Superseded 2026-12-07 (#13364; fires on the merge of PR #13664 — void if unmerged), as to "Whole-workspace and account erasure inherits `deleteWorkspace` → `reapWorkspace` (`apps/web-platform/server/workspace.ts`), which removes both `WORKSPACES_ROOT` and `WORKTREE_ROOT` via `workspaceReapRoots` on the deletion-executing web host — subject to the 2026-12-02 D28 / `#13364` single-host qualification (a working copy and any `index.sqlite` inside it on another serving web host remains on that host's unencrypted system disk until that host is next redeployed, and deletion does not overwrite underlying disk blocks; interim cure: redeploy the other host)" in the 2026-12-03 amendment above (left verbatim per append-only discipline).** Since 2026-12-04 (PR #13387, deployed to `soleur-web-1` and `soleur-web-2` on build `8301f2a57f`; migrations 195–197), **account erasure** (`deleteAccount` → `recordWorkspaceTreeErasureRequestWithRetry` + `reapWorkspaceTenantArtifacts` + per-host `startWorkspaceTreeErasureReconciler` checking every `RECONCILER_INTERVAL_MS` = 5 minutes and at startup, calling `reapIfOwnerGone` → `reapWorkspaceTenantArtifacts` → `abortAndEvictWorkspaceSemanticIndex`) removes `<workspacePath>/.soleur/cache/kb-semantic/index.sqlite` together with the working copy across **every serving web host** (unless the workspace still has other members; PA-39 records the pending-erasure and confirmation ledger). Deleting those files still does **not** overwrite underlying system-disk blocks while `#13365` remains open. **Whole-workspace deletion outside account erasure** (`deleteWorkspace` with `tenantArtifacts: false`) remains host-local and does not write to the PA-39 cross-host erasure ledger; on that path, a copy of `index.sqlite` on another serving web host still stays on that host's unencrypted system disk until that host's next redeploy without overwriting disk blocks. Authority: `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` (`Addendum — 2026-12-07`).
```

---

## Block 10: Counsel Review Audit (`knowledge-base/legal/audits/2026-12-counsel-review-13173.md`)

**Zero edits** to any existing frontmatter value or any existing body line through `Merge-date addendum — 2026-12-04`.

1. **Additive frontmatter key** (insert immediately before closing `---`):

```yaml
addendum_2026_12_07: "PR #13664 (docs PR-A; conditioned on merge): Finding B (D28) / #13364 discharged; DPD §10.3(b) L2 + #13311 7-location claim sweep; CPO C3 dialog & T&C §14.1b confirmed; #13350, #13351, #13352, #13365, #13366, #13388, #13389, #13390, #13418, #13419, #13453 stay open."
```

2. **Bottom append** (append verbatim after the last line of `Merge-date addendum — 2026-12-04`):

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

---

## Block 11: Compliance Posture (`knowledge-base/legal/compliance-posture.md`)

1. **Frontmatter:** set `last_updated: 2026-12-07`.
2. **Top HTML audit comment** (prepend immediately above the `2026-12-02: #12983` comment):

```html
<!-- 2026-12-07: #13364 (Ref; PR #13664, docs PR-A — everything here is conditioned on the merge of PR #13664; void if unmerged) — Finding B (D28) discharged and #13364 closed. All five CLO L2 preconditions met after PR #13387 (8301f2a57f, migrations 195-197) deployed 2026-12-04 to soleur-web-1 and soleur-web-2: RECONCILER_OK open=0 failed=0 on both hosts, 5-minute + startup reconciler verified in code, D39 closed (web-2 swap 2026-11-18T16:07:28Z), and report-only orphan sweep recorded owner_gone=0, errors=0 across all four roots on 2026-12-04 (so #13364 does not wait on #13388); AC-P5 (#13559) closed via PR #13561. DPD §10.3(b) updated to L2 wording (canonical + mirror) with CTO B-3 pending/confirmation phrasing, co-member cross-reference, non-overwrite reality while #13365 stays open, anchored Nov 5–Dec 4 working-copy and Mar 18–Dec 4 conversation-resume windows, and Dec 4 check count. All seven sibling Dec 3 #13311/#13364 hosted KB semantic search single-host clauses updated in lockstep (DPD §10.3(b) & §2.3(ak), Privacy Policy §4.7 & §7, GDPR Policy §3.7 & §8.4, canonical + mirrors, plus append-only Superseded marker under Art. 30 PA-2), separating cross-host account deletion from host-local whole-workspace deletion outside account deletion. LEGAL_DOC_SHAS re-pinned x3; Last Updated + mirror hero dates updated; historical Amended Dec 3 notices untouched. Delete Account dialog (CPO C3 / CLO re-confirmation (4)) and T&C §14.1b confirmed accurate with no edit (TC_VERSION stays 2.6.1; co-member copy stays on #13419). Active Items #13364 moved to CLOSED (conditioned on merge); #13352 carries an in-cell Superseded marker for its #13364 limb and stays OPEN. Append-only addendum in knowledge-base/legal/audits/2026-12-counsel-review-13173.md (also records discharge of 2026-12-counsel-review-13311.md trigger 4). Open follow-ups unchanged: #13350, #13351, #13352, #13365, #13366, #13388, #13389, #13390, #13418, #13419, #13453. Brand-survival threshold: single-user incident. Draft material for counsel review, not legal advice. -->
```

3. **Active Compliance Items — `#13364` row (update IN-CELL; keep all existing Notes text verbatim):**
   - **Status cell:** `CLOSED — fires on the merge of PR #13664 (docs PR-A; Finding B discharged)`
   - **Notes cell append (verbatim, after existing final period):**

```markdown
 **[2026-12-07 CLOSED — fires on the merge of PR #13664 (docs PR-A); void if unmerged:** Finding B (D28) discharged. All five CLO L2 preconditions verified after PR #13387 (`8301f2a57f`, migrations 195–197) deployed 2026-12-04 to `soleur-web-1` and `soleur-web-2` (run `47359980662`): (1) merged & deployed; (2) `workspace-tree-erasure-status.sh` returned `RECONCILER_OK open=0 failed=0 oldest_open_age_s=0` on both hosts (`#13364` `issuecomment-7415848146`); (3) 5-minute (`RECONCILER_INTERVAL_MS`) + startup reconciler (`startWorkspaceTreeErasureReconciler` → `reapIfOwnerGone` → `reapWorkspaceTenantArtifacts`) verified in code; (4) D39 recorded (`issuecomment-7385909007`, `soleur-web-2` swap `2026-11-18T16:07:28Z`); (5) report-only orphan sweep recorded `owner_gone=0, errors=0` across all 4 roots on 2026-12-04 (`issuecomment-7415848146`), so `#13364` does not wait on `#13388`. AC-P5 (`#13559`) closed via PR `#13561`. DPD §10.3(b) L2 + all 7 sibling `#13311` KB semantic search clauses (DPD §10.3(b)/§2.3(ak), Privacy Policy §4.7/§7, GDPR Policy §3.7/§8.4, canonical + mirrors, `LEGAL_DOC_SHAS` x3, Art. 30 PA-2 `Superseded` marker) updated; Delete Account dialog (CPO C3) and T&C §14.1b confirmed accurate (`TC_VERSION` stays `2.6.1`). Remaining open follow-ups: `#13350`, `#13351`, `#13352`, `#13365`, `#13366`, `#13388`, `#13389`, `#13390`, `#13418`, `#13419`, `#13453`; roster-removal destruction-record condition stays in force. Record: `knowledge-base/legal/audits/2026-12-counsel-review-13173.md` (`Addendum — 2026-12-07`).**]**
```

4. **Active Compliance Items — `#13352` row (update IN-CELL; Status stays `OPEN` verbatim):**
   - **Notes cell append (verbatim, after existing final period):**

```markdown
 **[Superseded 2026-12-07 (#13364; fires on the merge of PR #13664 — void if unmerged), as to "plus the D28 redeploy cure (#13364) if that workspace is later deleted" and "a deletion on web-1 that does not remove it (#13364)":** since 2026-12-04 (PR #13387 deployed to `soleur-web-1` and `soleur-web-2`; `RECONCILER_OK` on both hosts), account deletion on `web-1` writes a durable cross-host erasure request that `web-2`'s reconciler reaps every 5 minutes and at startup (Finding B / `#13364` discharged by PR `#13664`). The `#13352` row stays **OPEN**: the alert/query instrument for weight-0 request-driven rows is still missing, D32 triggers remain armed, and the `#13365` (unencrypted root disk / non-overwrite) and `#13366` (self-serve export) exposures and deadlines remain unchanged.**]**
```
