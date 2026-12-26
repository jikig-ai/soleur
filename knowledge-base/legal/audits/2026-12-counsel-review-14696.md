---
title: "Counsel review audit — PR #14705 (Closes #14696): session-end save kept when a sign-in token is replaced; Article 30 register PA-2 amended"
type: counsel-review
date: 2026-12-26
issue: 14696
pr: 14705
related: [13891, 13975, 13992, 14711, 14712, 14713]
status: SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)
signed_off_at: 2026-12-26
signed_off_by: "CLO agent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). Not outside counsel."
reviewed_head: "9bea176db009c3c95a990a3ddb0fd0342dea9454"
merge_base: "7ca8c0b3b93b75ff68b69200914ce6ab28dfdc64"
disposition: "DISCHARGED for the merge of PR #14705 (void if unmerged), provided the PR body states that the retries widen the race in every case that L1 leaves open. Two residuals stay open in #14711, due 2027-01-25."
brand_survival_threshold: single-user incident
re_evaluation_triggers: "1. #14711 passes 2027-01-25, or closes without its cure, OR 2. a marker gains content, or a new reader, OR 3. a later commit in PR #14705 changes the register entry, the 'What stays open' section, or the erasure checks in git-data-replication.ts, OR 4. an erasure request from a person whose marker or repository copy came back, OR 5. external counsel: the first arms-length user in a shared workspace, a data subject outside the EEA, or a customer in a regulated industry"
---

# Counsel review audit — PR #14705 (#14696)

Internal CLO-agent attestation. It is draft material, not legal advice, and no outside counsel has reviewed it.

**Scope.** The PR makes a session-end save survive a replaced sign-in token. The legal diff is one entry: the 2026-12-26 amendment of PA-2 in the Article 30 register. No public legal document changes. The review read the final text against the code and re-checked rulings L1, L2 and L3 (`knowledge-base/project/specs/archive/20261226-023925-feat-one-shot-14696-session-end-otp-expired/decision-challenges.md`).

## Artifact 1 — Article 30 register, PA-2, amendment of 2026-12-26

**File:** `knowledge-base/legal/article-30-register.md`

| Statement | Checked against | Result |
|---|---|---|
| Erasure and removal delete both kinds of marker on the host that runs them | `removeUserGitDataMarkers`, called by `deleteAccount` and by the member removal | True |
| Exception 1: the end of the process writes the marker for a save whose store check has not begun, or whose failure is being re-checked | `failWaitingSavesForShutdown`, `unpushedSaves`, `markBackupPending`; called on SIGTERM and by `installCrashHandlers` | True |
| Exception 2: a failed save writes it when a membership check gives no answer, or answers just before the removal; older than this PR | `failUnpushedSave`, `markBackupPending`; the same writes are on `main` | True |
| Exception 3: a session start writes `overlay-pending` before its membership check, and no tombstone stops it | the overlay block in `ensure-workspace-repo.ts`, `writeGitDataMarker` | True |
| A tombstone stops the write in a workspace erased on that host, except as #14711 records | `erasedDuringSave`, `writeWorkspaceErasureTombstone` | True |
| Empty file, keyed hash, no new category, recipient or transfer | `writeGitDataMarker`, `gitDataMarkerUserKey` | True. The 2026-12-11 amendment records the fallback without a key |

The entry is conditioned on the merge, cites code by name, and leaves the 2026-12-11 text as written.

**Verdict:** approved.

## Artifact 2 — PR body, section "What stays open"

Read from the copy of the live body supplied for this review. Both CLO bullets are true to the code and claim no complete erasure. Two small points are in N1 and N2.

**Verdict:** approved.

## Artifact 3 — Public legal documents

**Files:** Privacy Policy, GDPR Policy and Data Protection Disclosure in `docs/legal/`, and their mirrors in `plugins/soleur/docs/pages/legal/`. Unchanged by this PR.

- "If a session's last save ... failed and no later save succeeded, a redeploy keeps that workspace's working copy": still true. The new shutdown write is one more way to record such a save.
- Co-members keep a shared workspace after one member's account deletion (Privacy Policy Section 4.16): still true.
- The repository copy "is not treated as deleted until the repository store confirms its removal": still true. The texts do not say that a confirmed copy can come back in a rare race. That race is older than this PR. The PR narrows it on the server that runs the erasure, when the tombstone appears while the save runs. In the other cases (another server, or a tombstone that was already there when the save started) it widens it: a save whose first token mint failed used to stop, and can now go on, normally within about 5 s. The whole authorization takes at worst about 95 s, before any queue wait. #14711 covers the cure and any change to Data Protection Disclosure Section 2.3(ai).
- No reviewed passage says that the per-user markers are deleted, so none is made false.

**Verdict:** no change needed. `TC_VERSION` is unchanged.

## Legal assessment

- **Lawful basis.** Unchanged: PA-2 rests on Art. 6(1)(b). Saving a user's work, and keeping the only copy when a save fails, is part of the service.
- **Consent.** Not relied on, and not needed: nothing new is collected or stored on a user's device.
- **Art. 6(1)(f) balancing.** Not needed for the save or the marker. The new log lines and pages fall under PA-8 and its existing balancing: they carry at most a hashed user id, a hashed workspace id, a cause or stage, and counts, and no content.
- **Retention.** A returned `backup-pending` marker has no automatic end. A returned `overlay-pending` marker normally goes with the next redeploy, unless that redeploy keeps the workspace's marker directory. This review claims no lawful basis for keeping either after an erasure. Each is an accepted defect with a due date (Art. 5(1)(e), Art. 17), not a retention rule. The kept working copy belongs to the remaining members.
- **Security (Art. 32).** Improved: a token that belongs to another user is now refused (`mint.sub_mismatch`), and a user who no longer exists is refused as a non-member.

## Ship conditions

| Ruling | Condition | Result |
|---|---|---|
| L1 | Tombstone baseline read once, at the start | Met: `erasedAtStart` in `replicateToGitData` |
| L1 | Checked again immediately before provisioning | Met: `erasedDuringSave(save, "provision")` stands before `provisionGitDataRepo` |
| L1 | #14711 is P1, due 2027-01-25, and names both open cases | Met in the local issue text; see the limit below |
| L1 | No claim that the same server is fully covered | Met: the PR body names cases that stay open on the same server |
| L2 | Only an error other than "absent" counts, and it is reported | Met: `hasWorkspaceErasureTombstone` |
| L2 | A test covers it | Met: the two 16d tests in `git-data-session-end-mint-retry.test.ts` |
| L2 | #14711 and the PR body carry it | Met; same limit |
| L3 | #14711 names deletion and removal, and requires a cure | Met: its "Done when" deletes both kinds of marker; same limit |
| L3 | The PR body states it | Met |
| L3 | The register carries a dated qualifier | Met: Artifact 1 |

**Limit.** GitHub was not queried. #14711 was read from the run's local issue text, and its priority label was not checked. `git-data-session-end-mint-retry`, `tenant-jwt-overlap` and `crash-handlers` tests were run at the reviewed head: 81 passed.

**L1 after the correction of 2026-12-26.** L1 and the discharge stand, provided the PR body states that the retries widen the race in every case that L1 leaves open: another server, or a tombstone that was already there when the save started. The ruling accepted those cases and did not rest on the race getting narrower. The retries let more saves reach them but add no new case, a save whose user is already gone when it asks for authorization is refused on every server, and the cure that #14711 requires covers all hosts.

## Notes, not blocking

- **N1 — PR body, second CLO bullet.** "The same happened before this change, without a shutdown, when" can read as cured. Better: "The same still happens without a shutdown, as before this change, when". Applied after the review; checked in the local copy of the PR body.
- **N2 — #14711.** By code reading, one more narrow case exists on the same server: a repository creation already in flight when the tombstone is written can land after the store removal. The cure it requires covers it. Reported as added to #14711 after the review; not checked here, because the local issue text does not show it.

## Sign-off

| Reviewer | Date | Channel | Sign-off | Comment |
|---|---|---|---|---|
| CLO agent (Soleur-as-tenant-zero v1; not outside counsel) | 2026-12-26 | ship counsel-review gate, PR #14705 | Yes | DISCHARGED for the merge of PR #14705 |
