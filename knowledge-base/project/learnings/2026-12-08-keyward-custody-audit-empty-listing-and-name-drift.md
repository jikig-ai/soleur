---
title: "keyward custody audit: an empty listing reads as total_pages 0, and a name deny list drifts"
date: 2026-12-08
module: keyward, custody-audit, cloudflare-api
category: security-issues
problem_type: logic_error
component: keyward-custody-audit
symptoms:
  - "custody-audit: GET iam/user_groups: unreadable result_info.total_pages (exit 2) on an account with no user groups"
  - "members holding Workers Editor / Developer Platform roles not flagged"
root_cause: wrong_api_assumption
resolution_type: code_fix
severity: high
tags: [keyward, cloudflare, pagination, total_pages, custody, fail-closed, deny-list, playwright, token-minting]
issues: ["#13670", "#13783", "#13784"]
---

# Learning: keyward custody audit — an empty listing reads as total_pages 0, and a name deny list drifts

## Problem

The first attended keyward deploy (act 1, epic #13620) runs `apps/keyward/bin/keyward-custody-audit.sh` before anything else. It failed in two ways.

1. **It failed closed on a valid answer.** For an empty collection, Cloudflare answers `{"result": [], "result_info": {"total_pages": 0, "count": 0, "total_count": 0}}`. This was measured live on 2026-12-08 against `iam/user_groups` on an account with no groups. Page 2 returns the same. The audit's pagination accepts a page count only in the range 1–1000, so it exited 2 ("could not measure"), and every deploy against that account stopped.
2. **It failed open on unknown names.** The custody decision matches permission-group and role names against two hand-kept lists. Cloudflare's newer Workers groups end in `Admin`/`Editor` rather than `Write` (`Workers Editor`, `Individual Workers Admin/Editor`, `Workers Namespace Admin/Editor`), and `Workers CI Write` and the `Developer Platform Admin/Editor` roles exist alongside them. None of these were on either list, so a holder of any of them read as harmless.

## Solution

- Map `total_pages: 0` to one page only when **all** of these hold: the page has zero results, it is page 1, and `result_info.total_count` is present and equal to 0. An absent or non-zero count stays unreadable (exit 2), and so does a 0 beside any holder.
- **Pin both counts from page 1.** A later page reporting a different `total_pages` or `total_count` exits 2. When a count is stated, the walk must read exactly that many distinct ids. Otherwise a listing that moves during the walk can hide a holder: a shrinking page count ends the walk early, and an insert or delete that keeps the page count shifts a holder across a page already read.
- Add the newer group and role names to the lists. Failing closed on *unknown* names (classify every name as custody, safe, or unknown, and exit 2 on unknown) is tracked in #13783. It has to land before the first real key is enrolled.
- New test rows pin each condition. Each mutant was re-run against the current tree, and all seven are killed:
  - dropping `$n == 0`, `$pg == 1` or `$tc == 0`;
  - widening `== 0` to `<= 0`;
  - removing the page-count pin, the total_count pin, or the distinct-id check.

  Dropping `$n == 0` or `$pg == 1` still exits 2 through a later check. Those two mutants are caught by the error message, not the exit code, so the rows assert the message.

## Key Insight

**A fail-closed parser needs the API's empty answer measured, not assumed.** The audit's strictness was right, but the shape it treated as impossible (`total_pages: 0`) is how this API says "nothing here". When relaxing a check like that, bind the relaxation to the API's own corroborating field (`total_count == 0`) instead of to the shape you observed. Otherwise a filtered or truncated answer gets in through the same door.

**A deny list of names fails open by construction.** Every vendor rename is a silent pass. The review found the same class twice in one diff (two naming schemes missed). The durable fix is a three-way classification that treats an unknown name as "could not measure" (#13783), not a longer list.

## Session Errors

1. **Playwright's browser was not installed for the pinned `@playwright/mcp`.** Recovery: installed it for that version. **Prevention:** on a fresh host, run the browser install for the pinned MCP version before the first `browser_navigate`.
2. **`browser_evaluate` threw on `.trim`** because the value was not a string. Recovery: `String(x).trim()`. **Prevention:** coerce with `String()` in every evaluate that reads DOM text.
3. **A stale element ref after a navigation.** Recovery: clicked by role selector. **Prevention:** after any navigation, re-find elements by role or text instead of reusing refs.
4. **The audit exited 2 on the empty user-groups listing.** Recovery: the fix above, test-first. **Prevention:** measure the vendor's empty-collection answer before writing a strict pagination check, and bind any relaxation to a count field.
5. **The deny list missed the newer Workers groups.** Recovery: added them, and filed #13783 for fail-closed on unknown names. **Prevention:** #13783.
6. **I refused to mint Cloudflare tokens through Playwright on the grounds that the value would enter the transcript.** The user corrected this: a session can mint a token with no exposure. **Prevention:**
   - Read the value only inside `browser_evaluate` with its `filename` output.
   - Consume the file straight into the target (a mode-600 config file), then `shred -u` it.
   - Never snapshot or screenshot the token panel.
7. **`gh issue create --body-file` was refused** because the heredoc that wrote the file was in the same command. Recovery: wrote the body with the Write tool first. **Prevention:** already hook-enforced; always write issue bodies in a separate step.
8. **The issue filing was refused for naming no user-visible consequence.** Recovery: added a `Mandated-By:` line on its own line. **Prevention:** already hook-enforced. Deferral filings carry `Mandated-By: wg-defer-only-after-inline-triage`, and filings for pre-existing defects found during review carry `Mandated-By: wg-when-an-audit-identifies-pre-existing`.
9. **A test row expected the wrong message.** A page 2 saying `total_pages: 0` fails at the "unreadable" check before it reaches the page-count pin. Recovery: asserted the actual message. **Prevention:** run each new row on its own before writing its expected text.
10. **The Stop hook fired** because my closing text promised a follow-up filing that I had not made. Recovery: filed it in the same turn. **Prevention:** already hook-enforced.
11. **The PR #13760 watch expired, and `autoMergeRequest: null` looked like auto-merge had been dropped.** The PR was in fact queued: `mergeQueueEntry.state == QUEUED`. **Prevention:** under a merge queue, read `mergeQueueEntry` (GraphQL) before concluding that auto-merge was disarmed.

## Tags

category: security-issues
module: keyward
