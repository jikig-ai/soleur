---
title: "Counsel review audit - #14893 phase 1 (pushes the broker never makes): CLO Counsel Review Attestation"
type: counsel-review
date: 2026-12-29
issue: 14893
pr: 14940
related: [11637, 13946, 14908]
head_read: "b0fd47fc9dd126e598bc26f17ce8a04ceecdceeb"
status: "SIGNED-OFF WITH OPEN CONDITIONS (CLO-agent-attested, Soleur-as-tenant-zero v1): C1, C2 and C3 are met; C4 is open; C5 blocks any flag-on, not this merge"
disposition: "BLOCKED for the merge of PR #14940 until C4 is verified and its evidence is in the PR body; DISCHARGED for that merge from then on, with no new attestation (void if unmerged). It covers no flag-on. Internal CLO-agent attestation on draft material, not external legal advice."
brand_survival_threshold: single-user incident
in_pr_conditions:
  - "C1 - The marker under section 15 item 8 of the DPIA memo is in the PR."
  - "C2 - This file and the later_review pointers in the PR-3e, PR-3b2, PR-3c and #14892 PR 1 audits are in the PR."
  - "C3 - The PR body says what the report of a failed read holds, and that the shared GitHub client's own events can hold the repository's address."
  - "C4 - At the merge, CI and egress-chain-measure.yml are green on the final head, and FLAG_CREDENTIAL_BROKER reads 0 with no Flagsmith override."
  - "C5 - Recorded on #13946, blocking any flag-on: a new version of the notice after b11-v4, which does not have these points (sections 1.1 and 1.2), names the default branch, lists broker-default-branch-resolve with its four fields, and says that the event can link a conversation to a repository through a breadcrumb, or the address is scrubbed first, and corrects the statement in section 1.2 that these logs hold no repository name."
re_evaluation_triggers: "1. A commit after the head read that refuses fewer pushes, forwards or gives a credential to more, adds a field to a handshake, a log line or a report, or changes a legal statement. This file, the pointers and a mechanical merge of main are excepted. OR 2. FLAG_CREDENTIAL_BROKER set to anything but 0, or any Flagsmith override of credential-broker. OR 3. First arms-length account, EEA-out deployment or regulated-industry scope (external counsel)."
later_review: "knowledge-base/legal/audits/2026-12-counsel-review-11637-pr14924.md (2026-12-30, PR #14924 (#11637): trigger 1 above, on the merge of that PR, for two fields in the inbox report, the unreadable-flag rule and the changed legal statements; the push refusals and the default-branch read do not change; answered there); knowledge-base/legal/audits/2026-12-counsel-review-14436-repin.md (2026-12-30, PR #14883 (#14436): trigger 1 above fires on the merge of that PR, on 'changes a legal statement' only: memo markers and section 20 on the injector's new version; answered there); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3e.md (2026-12-30, PR #15033 (#14436): trigger 1 above, on the merge of that PR, for one more removed header, two log fields, one log line and the memo markers; answered in its addendum of that date); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr15032.md (2026-12-30, PR #15032 (#11637): trigger 1 above fires on the merge of that PR, on 'changes a legal statement' only, for two markers in the LIA; answered there); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr15038.md (2026-12-31, PR #15038 (#11637): trigger 1 above fires on the merge of that PR, on 'changes a legal statement' only; answered there); knowledge-base/legal/audits/2027-01-counsel-review-14893-phase2.md (2027-01-01, PR #15098 (#14893): trigger 1 above fires on the merge of that PR, by its letter only, for new log lines, reports and a token outside the broker; answered there)"
---

# Counsel review audit - #14893 phase 1 (PR #14940): CLO Counsel Review Attestation

**Disclaimer.** Internal CLO-agent attestation on draft material. It is not legal advice, and no outside counsel has reviewed it. The operator retains an optional veto.

**What changes.** With the broker on, it refuses some pushes whatever the Owner approves: to the default branch, `main` or `master`; to a ref outside `refs/heads/`; a delete; more than one ref; any push option; and every push of a session whose default branch is unknown. To know the default branch, the dispatcher reads its name from GitHub once, when it admits the session, and hands it to the hook. A push body with a ref name that git does not allow is refused too.

**In production today the broker flag is off, so none of this runs**, the read included.

## 1. Triggers of the earlier attestations

PR-3e trigger 2, PR-3b2 trigger 1 and PR-3c trigger 1 fire on the merge of PR #14940.

| Point | Checked against | Result |
|---|---|---|
| What the broker allows | `pushRefusal`, `parseReceivePackRequest` | It only refuses more. Nothing new gets the credential |
| Handshake | `ChannelSessionSchema` | One new field: the default branch's name, or null. The marker (C1) records it |
| Refusal line | `VEND_AUDIT_KEYS`, `VEND_INTERCEPT_SUBREASONS` | Four new `subreason` values, no new field. Never the ref's name |
| Report of a name that cannot be read or used | `readBrokerDefaultBranch` | `reason`, `errName`, `status` and `conversationId`; never the branch name, a repository, a user id or the error itself. A test pins the four fields |
| The conversation id | the refusal line's `session` | Pseudonymous personal data that already goes to the same places. No new category, recipient or retention period |
| The shared GitHub client | `handleErrorResponse` in `server/github-api.ts` | Its own log lines and events can hold the repository's address, as before; this read is a new caller. A breadcrumb can put that address on the new event, so the event can link a conversation to a repository |
| Notice `b11-v3`, sections 1.1 and 1.2 | the same code | Incomplete once the broker is on (C5) |

PR #14898's attestation, trigger 1, also fires, on "adds a log field" and "changes a legal statement"; the rows above answer it. Trigger 1 of the #14596 audit fires by its letter only, for a comment in `server/approval/canonical.ts`. Memo section 9: r3 is re-screened for the new event, with the conclusion unchanged; r9 does not fire, because the hook gains no key and the dispatcher accepts no new request. Trigger 1 of the #14892 PR 4 attestation (PR #14894) also fires, on "logs more" and "changes a legal statement"; the rows above answer it. The new alert group adds no field and no recipient. The row on notice `b11-v3` holds for `b11-v4` too.

**Not touched:** lawful basis, consent, retention periods, the LIA, register PA-43, `compliance-posture.md` and every published document.

## 2. Not verified

- The Flagsmith overrides and the final CI run (C4).
- Who has received notice `b11-v3`.
- A live event in Sentry.
- The changes to CI workflows and shell tests.

**Overall: signed on the head named in `head_read`. The merge stays blocked until C4 is verified and its evidence is in the PR body.**
