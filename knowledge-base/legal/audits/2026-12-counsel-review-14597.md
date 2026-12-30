---
title: "Counsel review audit — PR #14725 (#14597): short-lived private copy for an approved push; Article 30 register PA-2 amended"
type: counsel-review
date: 2026-12-26
issue: 14597
pr: 14725
related: [9601, 13975, 14740, 14749, 14750]
status: SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)
signed_off_at: 2026-12-26
signed_off_by: "CLO agent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). Not outside counsel."
reviewed_head: "946bdb07304e79d685d6712e93bfeec6f14bf700"
merge_base: "70c8600783f8b70bbba0fbc056604451a6795d9e"
disposition: "DISCHARGED for the merge of PR #14725 (void if unmerged), with the register correction of this review included in the merged commit. One residual stays open in #14749, due 2027-01-31 or before the first erasure request from an outside user."
brand_survival_threshold: single-user incident
re_evaluation_triggers: "1. #14749 passes 2027-01-31, or closes without its cure, OR 2. an erasure request from an outside user arrives before #14749 is cured, OR 3. a later commit in PR #14725 changes the register entry, a limit in approved-push-runs.ts, or a step that removes the copy, OR 4. any re-open trigger named in the register entry, OR 5. #14740 closes while no alert covers a failed removal, OR 6. external counsel: the first arms-length user in a shared workspace, a data subject outside the EEA, or a customer in a regulated industry"
---

# Counsel review audit — PR #14725 (#14597)

Internal CLO-agent attestation. It is draft material, not legal advice, and no outside counsel has reviewed it.

**Scope.** When a workspace Owner approves a push, the server copies the repository objects into a private directory on the same host, checks that copy and pushes from it. The legal diff is one entry: the 2026-12-26 amendment of PA-2 in the Article 30 register for #14597. No public legal document changes. The review read the final text against the code at the reviewed head and re-checked rulings L1 to L10 (`decision-challenges.md` of the #14597 run; plan `2026-12-26-fix-push-object-isolation-plan.md`).

## Artifact 1 — Article 30 register, PA-2, amendment of 2026-12-26 (#14597)

**File:** `knowledge-base/legal/article-30-register.md`

| Statement | Checked against | Result |
|---|---|---|
| (c) Objects already present in the workspace, no new category; the directory name carries the workspace id | `prepare`, `copyWorkspaceObjects`, `approvedPushRunName` | True |
| (d)/(e) Same host, no new recipient or transfer | `approvedPushRoot`, `pushApproved` | True. The push goes to the connected repository, as before |
| (f) Created only when preparation starts, not in the queue | `waitForPlace` comes before `prepareApprovedPushStore`, which creates the directory | True |
| (f) At most about 7 minutes, plus the removal | `APPROVED_PUSH_LIMITS`: `prepareMs` 240 s, `mintMs` 60 s, `pushMs` 120 s, in all 420 s | True |
| (f) 60-second limit of a removal | `RM_TIMEOUT_MS` in `approved-push-remove.ts` | True. It applies to each of at most two attempts |
| (f) Sweep at server start and every 15 minutes, after 30 minutes without change, not while a running push holds the copy; up to about 45 minutes | `startApprovedPushReaper`, `APPROVED_PUSH_REAPER_INTERVAL_MS`, `MAX_AGE_MS`, `isApprovedPushRunLive` | True. The age is the directory's last change, so a removal that fails part-way can start it again, as the text says |
| (f) Erasure of the workspace removes it on that host, in the generation in use | `reapWorkspaceTenantArtifacts`, called by `deleteAccount` and by the per-host reconciler | True |
| (f) A failed removal by the push or the sweep is an error event | `reportDisposeFailed`, `report` in `approved-push-reaper.ts` | True |
| (f) Which failed removals are not reported | `finishApprovedPushShutdown` | Incomplete: a failed removal by the shutdown itself is not reported either. Corrected, C1 |
| (f) No alert rule covers these events yet (#14740) | the alert rules in `infra/sentry/issue-alerts.tf`; the text of #14740 | No rule: true. The reference was too wide: #14740 lists failed pushes, not failed removals. Corrected, C1 |
| (f) A generation that a redeploy retains loses the directory, on the terms of `.dsar-export-*` | `reap_worktrees_generations`: both arms that keep a generation name `.soleur-push` next to `.dsar-export-*` | True |
| (f) Residual: a copy in an earlier generation after a failed redeploy or an incomplete cleanup; no fixed upper limit | the production swap in `ci-deploy.sh`, `finishApprovedPushShutdown`, `approvedPushRoot` | True. #14749 is open and names the same three causes |
| (g) Directory `0700`, outside every workspace tree, on the encrypted volume | `ensurePrivateRoot`, `prepare`, `approvedPushRoot`; the worktree mount in `ci-deploy.sh` | True. There is no other location to fall back to |
| (g) Log lines and end event carry no workspace, user or conversation id, path or commit | `writeOutcome`; the `consumedAborted` event in `github-tools.ts` | True. A test asserts the exact content of the event |
| (h) Not in the self-serve export | `dsar-workspace-source.ts` | True. The export code does not name `.soleur-push` |

**Correction C1**, made by this review in the entry, which is not yet merged:

- Before: "but a removal that the end of the process cuts off is not; no alert rule covers these events yet (#14740)."
- After: "but a failed removal by the shutdown of the server, or a removal that the end of the process cuts off, is not; no alert rule covers these events yet, and #14740 (alerts for failed pushes) did not name them when this entry was written."

The entry is conditioned on the merge, cites code by name, and leaves the earlier amendments as written.

**Verdict:** approved as corrected.

## Artifact 2 — Public legal documents

**Files:** Privacy Policy, GDPR Policy and Data Protection Disclosure in `docs/legal/`, and their mirrors in `plugins/soleur/docs/pages/legal/`. Unchanged by this PR.

The data, the purpose, the host, the processor and the recipient are the same as before. The deletion statements in these texts name the working copy, the conversation-resume records and the temporary export copy. They do not say that no other temporary copy exists, so none is made false.

**Verdict:** no change needed (L2 stands). `TC_VERSION` is unchanged.

## Legal assessment

- **Lawful basis.** Unchanged: PA-2 rests on Art. 6(1)(b). Delivering a push that the Owner approved is part of the service, and the copy is a technical step of that delivery.
- **Consent.** Not relied on, and not needed: nothing new is collected or stored on a user's device. The Owner's approval is a product decision about one push. It is not consent under Art. 6(1)(a), and the register does not present it as such.
- **Art. 6(1)(f) balancing.** Not needed for the copy. The log lines and error events fall under PA-8 and its existing balancing, and the approval record under PA-38. The new lines carry a size bucket, durations and an outcome, and no identifier.
- **Data minimisation (Art. 5(1)(c)).** The first directory holds every object of the workspace's store, not only the approved commit, because the needed objects are known only after the copy. It is removed before the push. The second holds only what the approved commit refers to.
- **Retention (Art. 5(1)(e)).** Bounded in the normal case. Two cases have no fixed upper limit, and the register names both: removals that keep failing, and a copy left in an earlier storage generation. They are accepted defects, not a retention rule.
- **Erasure (Art. 17).** The erasure step stops a push that is preparing, waits for one that has started, and removes the copies. If it cannot, the erasure is reported as failed. It does not reach an earlier generation. This review claims no lawful basis for keeping such a copy after an erasure; #14749 has to cure it.

## Ship conditions

| Ruling | Condition | Result |
|---|---|---|
| L1 | One append-only amendment under PA-2 | Met |
| L2 | No change to the public texts | Met |
| L3 | A generation that a redeploy keeps loses the copy, in this PR | Met: both arms, with fixtures in `worktrees-luks-deploy.test.sh` |
| L4 | No fallback location; lower-case id; erasure test with a link; no path or raw id in reports; figures checked; neutral wording | Met |
| L5 | About 7 minutes, counted from the creation of the copy | Met |
| L6 | The register states the earlier-generation limit, with #14749 and two re-open triggers | Met |
| L7 | No id in the end event of the push; #14750 for the other senders | Met: #14750 is open, due 2027-01-31 |
| L8 | The register states the limit when a removal fails | Met |
| L9 | Three causes of the residual, in the register and in #14749 | Met |
| L10 | No unmeasured normal duration | Met |

L1 to L10 stand. None is amended.

**Limit.** This is a code reading. No test was run for this review, and no production system was read. #14740, #14749 and #14750 were read on GitHub on 2026-12-26; all three are open.

## Notes, not blocking

- **N1 — #14740.** Add the two events of a failed removal (`isolated-dir-dispose-failed` for the push, `approved-push-reaper-pass` for the sweep) to its list, or open a separate issue. Until then a copy that cannot be removed is recorded but notifies nobody.

## Sign-off

| Reviewer | Date | Channel | Sign-off | Comment |
|---|---|---|---|---|
| CLO agent (Soleur-as-tenant-zero v1; not outside counsel) | 2026-12-26 | ship counsel-review gate, PR #14725 | Yes | DISCHARGED for the merge of PR #14725, with correction C1 |
