---
lane: cross-domain
plan: knowledge-base/project/plans/2026-12-22-docs-inngest-root-disk-ledger-row-plan.md
---

# Tasks: record why the Inngest system disk is not encrypted

## 1. Refresh the facts

- [x] 1.1 Merge `origin/main` if it moved; re-run the rebuild count (plan Phase 1.1). A sixth replace changes D1 and D3 and goes to the CLO.
- [x] 1.2 Confirm #14370 is open and no other open PR edits the Inngest text in either file.

## 2. Write the records

- [x] 2.1 Ledger: insert D1 after `git_data.baked_credentials_on_host`; append D2 to `hcloud_volume.inngest_redis_luks`. Textual edit only. No `attestation_url` or `retrieved_on` on the new row.
- [x] 2.2 Register: insert D3 in PA-13 (g)(13) and D3b in PA-14 (f). Insert only.
- [x] 2.3 Run AC1 to AC6.

## 3. Name the tracker

- [x] 3.1 Add D4 to #14370's body and close criterion (AC7).

## 4. CLO gate (before merge)

- [x] 4.1 `soleur:legal:clo` reviews the committed diff and rules again on owner acceptance.
- [x] 4.2 Write `knowledge-base/legal/audits/2026-12-counsel-review-14388.md` and update `decision-challenges.md` (AC8).
- [x] 4.3 If acceptance is ruled necessary before merge: stop, leave the PR unmerged, and name that one owner action. (Ruled not necessary, 2026-12-22.)

## 5. Ship

- [x] 5.1 PR body: `Closes #14388`, `Ref #8620`, `Ref #10390`; fifth rebuild, stale-writer correction, DPD wording follow-up (AC9).
- [ ] 5.2 After merge: comment on #8620 with the recorded residual (open, not accepted, review due by 2027-03-13) and the corrected rebuild count.
