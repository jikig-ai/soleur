---
title: "Counsel review audit — PR #14681 (#14595): an approval to start a GitHub workflow covers a commit; one posture insert"
type: counsel-review
date: 2026-12-25
issue: 14595
pr: 14681
related: [4672, 9601, 11534, 14596, 14689, 14695]
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1)"
signed_off_at: 2026-12-25
signed_off_by: "CLO agent function run via subagent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). Not outside counsel; no human legal review has taken place and it is still owed."
reviewed_head: "6f9501ffe798fe0e7adf394521708ddaa745cdff"
merge_base: "a80a0d4aba9ce08f078d63c6259262d0a0e6de30"
disposition: "DISCHARGED for the merge of PR #14681 only, on condition C1. No limb of the approval-queue gate closes and no non-canary ON is permitted."
pre_merge_conditions:
  - "C1: before the merge, the posture insert gets the replacement text of section 3."
re_evaluation_triggers: "1. A commit after the reviewed head, other than C1, that changes the workflow card text, workflow-ref.ts, trigger-workflow.ts, the workflow handler in github-tools.ts or server/approval/, if it adds a stored, logged or reported field, changes a text that a user or an agent reads, or starts a run where this version refuses. OR 2. An app-only rollback past this change while the queue is on. OR 3. The outcome of #14695. OR 4. Any edit to Privacy Policy 4.15, GDPR Policy 3.17, Data Protection Disclosure 2.3(ah) or register entry PA-38. OR 5. First arms-length account, EEA-out deployment or regulated-industry scope (external counsel). The triggers of the earlier records stay in force."
later_review: "knowledge-base/legal/audits/2026-12-counsel-review-11637-pr14924.md (2026-12-29, PR #14924 (#11637): trigger 1 above, on the merge of that PR, for two reported fields, a fixed cause and a number of rows, in the inbox report; answered there); knowledge-base/legal/audits/2027-01-counsel-review-14893-phase2.md (2027-01-01, PR #15098 (#14893): trigger 1 above fires on the merge of that PR, for new texts for the agent and the name of the flag in one report; the workflow card does not change; answered there)"
---

# Counsel review audit — PR #14681 (#14595): a workflow approval covers a commit

The CLO agent wrote this record. No outside counsel has read it. It is a v1 internal position and draft material, not legal advice. The operator keeps a veto. Everything here applies on the merge of PR #14681 and is void if it does not merge. Rows L1 to L7 are in `knowledge-base/project/specs/archive/20261225-151144-feat-one-shot-14595-workflow-approval-commit-sha/decision-challenges.md`.

## 1. Scope

Read at the reviewed head: the diff under `knowledge-base/legal/`, the changed non-test code of the approval flow and the workflow start, and the ADR-309 addendum. The diff has no file under `docs/legal/`, its site mirror, `apps/web-platform/lib/legal/` or `apps/web-platform/supabase/`. This seat ran no tests; CI is the gate.

## 2. Verdict per artifact

| Artifact | Verdict |
|---|---|
| `knowledge-base/legal/compliance-posture.md`, approval-queue row, insert of 2026-12-25 | **APPROVED on C1** |
| Public documents and register entry PA-38 (not changed) | **NO EDIT OWED** (L1 confirmed) |

## 3. The posture insert against the code

| Statement | Code | Finding |
|---|---|---|
| The card names "this workflow, branch or tag, and commit" | `PHRASES` in `render.ts` | Correct |
| The commit is the one the name pointed to when the approval was asked for; it is in the keyed fingerprint and on the card | `resolveServerDerived` in `gate.ts`, `SPECS` in `canonical.ts`, `computeActionHash`, `fieldRows` | Correct |
| A request of the earlier version names the workflow and ref only and shows no commit | `isSupersededWorkflowAction`, `WORKFLOW_WITHOUT_COMMIT` | Correct. This version shows "Not recorded" and accepts no such approval |
| The commit is checked just before the start | `startWorkflow` in `github-tools.ts` | Correct. A different commit or a failed read starts nothing |
| Soleur tries to read back the commit; if that fails, the result says it could not be confirmed | `readRun` and `NOTE` in `trigger-workflow.ts` | Correct once GitHub has accepted the start. **Incomplete** when that is not known: nothing is read back, and the agent is told that the workflow may or may not have started. See C1 |
| The card does not say "exact" | `singleUse` in `render.ts` | Correct, so the reopen condition on "exact" in the same row does not fire |
| No limb closes; no non-canary ON; human review owed | ADR-309 addendum, item (j) | Correct |

**C1.** Replace "After it, Soleur tries to read back which commit the run used; that can fail, and the result then says that the commit could not be confirmed." with:

> When GitHub accepts the start, Soleur tries to read back which commit the run used; that can fail, and the result then says that the commit could not be confirmed. When it is not known whether GitHub accepted the start, nothing is read back, and the result says that the workflow may or may not have started.

The card text (L3, L4) keeps its shorter form. In that case the agent is given the "may or may not have started" text to pass on, and ADR-309 (d) and (e) record both outcomes.

## 4. Data protection questions

| Question | Finding |
|---|---|
| Lawful basis | No new question. The commit id is one more field of the action text, which PA-38 records under Art. 6(1)(b) as to the requesting user. PA-38 lists the fields by example, and push approvals already store a commit id |
| Art. 6(1)(f) | Not raised. The record of who asked and who decided does not change. The standalone assessment that the row already names is still owed |
| Consent (Art. 6(1)(a), Art. 7) | Not raised. The Owner's approval authorises an action; it is not consent to processing |
| Retention and erasure | No new period. The commit id is stored in `canonical_action` and follows its rule: removed 30 days after the final state, or on the requester's erasure |
| Recipients and transfers | No new recipient. GitHub is asked about the connected repository. The agent gets the commit that GitHub reports for the run, not the stored one |
| Logs and reports | Matches L5: closed values, numbers, the code and class name of an underlying fault, the workspace id and, in the start log line and the report of a differing commit, the run id. No branch or tag name, commit or workflow id. The public wording on workspace ids is older than this change and stays with #14695 |

## 5. Earlier records and notes

- The merge fires the triggers below. Each is answered here for this change only. No disposition changes.
  - Trigger 1 of `2026-12-counsel-review-14596.md` and `2026-12-counsel-review-11534.md` (`server/approval/`): cleared in sections 3 and 4.
  - `2026-10-counsel-review-4672.md` (`canonical.ts`, `grants.ts`): cleared. The action text gains the commit id, and the workflow start gains a grant check. The fingerprint method, readers and retention do not change. Its triggers on people and workspaces were not measured again.
  - Trigger 1 of `2026-12-counsel-review-11637-pr3b2.md`: cleared. Refuses less: no. Injects more: no. Unlisted fields: yes, on workflow starts only, not on credential requests (section 4). The re-screen outcome does not change.
  - Trigger 1 of `2026-12-counsel-review-11637-pr3c.md`: fires for the approval-queue row of `compliance-posture.md` only. The insert widens no admission.
- **N1, not blocking.** PA-38 (d) lists the identifiers that reports carry and does not name the run id. Add it with the legal edit for #14695.

**Disposition: DISCHARGED for the merge of PR #14681, on condition C1.**
