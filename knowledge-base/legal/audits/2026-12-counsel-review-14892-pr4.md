---
title: "Counsel review audit - #14892 PR 4 (GraphQL reads are checked, rewritten and sent with the credential, dark): CLO Counsel Review Attestation"
type: counsel-review
date: 2026-12-29
issue: 14892
pr: 14894
related: [11637, 13946, 14436, 14745, 14898, 14903, 14942, 9853]
head_read: "f712f3840693ba75e3d2af726adca7f6272f505b"
merge_base: "e4d0d790a68fef2f451419944a780c4c27070696 (main at the time of the read)"
status: "SIGNED-OFF WITH OPEN CONDITIONS (CLO-agent-attested, Soleur-as-tenant-zero v1): C1 to C4 are open"
disposition: "BLOCKED for the merge of PR #14894 until C1, C2, C4 and C5 are met, the text of C3 is ready, and the evidence for C1 and C2 is in the PR body; DISCHARGED for that merge from then on, with no new attestation (void if unmerged). It covers no flag-on, in dev or in production. Internal CLO-agent attestation on draft material, not external legal advice."
brand_survival_threshold: single-user incident
in_pr_conditions:
  - "C1 - CI is green on the final head, egress-chain-measure.yml included, with every row run and passed on iron-proxy v0.56.0. The run is cited in the PR body."
  - "C2 - At the merge, FLAG_CREDENTIAL_BROKER reads 0 in dev and prd, there is no Flagsmith override of credential-broker, and the PA-43 tables are empty."
  - "C3 - The comment that memo section 19 item 9 names is posted on #13946 at the merge, with the sentence of section 5 of this file added to its item on the refusal log line."
  - "C4 - The notice's `date` and the date of its b11-v4 history entry are the UTC day of the merge. Changing those two dates and nothing else needs no new attestation."
  - "C5 - 2026-12-counsel-review-14892-pr1.md gains a later_review key that points to this file, for its trigger 1."
re_evaluation_triggers: "1. A commit after the head read that changes `rewriteGraphqlRead`, the field table, `readGraphql`, `mayBeGraphql`, `secretsPathRules`, `guardRequestReply` or an adapter's inject arm so that it refuses less, attaches the credential to more, adds a rewrite, an omission or a field, or sends the client's own text; or that logs more or changes a legal statement. This file, the five pointers, the two dates of C4, the words of N1 and a mechanical merge of main are excepted. OR 2. FLAG_CREDENTIAL_BROKER set to anything but 0, any Flagsmith override of credential-broker, or a first row in a PA-43 table. OR 3. The App-token measurement on #13946 shows a name, title, address, content or count of a hidden item. OR 4. A cap, merge or sample of the refusal line, or its removal for ordinary views (memo section 19 item 6; trigger 5 of the PR-3e attestation). OR 5. GraphQL mutations, searches or project cards are allowed. OR 6. First arms-length account, EEA-out deployment or regulated-industry scope (external counsel)."
later_review: "knowledge-base/legal/audits/2026-12-counsel-review-11637-pr14924.md (2026-12-29, PR #14924 (#11637): trigger 1 above, on the merge of that PR, for the unreadable-flag rule and the changed legal statements; the GraphQL check and its rewrites do not change; answered there); knowledge-base/legal/audits/2026-12-counsel-review-14893-phase1.md (2026-12-29, PR #14940 (#14893): trigger 1 above fires on the merge of that PR, for four more refusal subreasons, one more report and the marker in memo section 15 item 8, and is answered there); knowledge-base/legal/audits/2026-12-counsel-review-14436-repin.md (2026-12-30, PR #14883 (#14436): trigger 1 above fires on the merge of that PR, on 'changes a legal statement' only: memo markers and section 20 on the injector's new version; the rules of `secretsPathRules` do not change, and each also requires TLS; answered there); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr3e.md (2026-12-30, PR #15033 (#14436): trigger 1 above, on the merge of that PR, for one more removed header, two log fields, one log line, a second start of a chain and the memo markers; `guardRequestReply` changes too, but only refuses more (the body must be the one that came, and at most 3 MiB), and at most two sessions per server hold a chain at once, so neither fires it; answered in its addendum of that date); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr15032.md (2026-12-30, PR #15032 (#11637): trigger 1 above fires on the merge of that PR, on 'changes a legal statement' only, for two markers in the LIA; answered there); knowledge-base/legal/audits/2026-12-counsel-review-11637-pr15038.md (2026-12-31, PR #15038 (#11637): trigger 1 above fires on the merge of that PR, on 'changes a legal statement' only; answered there); knowledge-base/legal/audits/2027-01-counsel-review-14893-phase2.md (2027-01-01, PR #15098 (#14893): trigger 1 above fires on the merge of that PR, by its letter only, on 'logs more'; answered there)"
---

# Counsel review audit - #14892 PR 4 (PR #14894): CLO Counsel Review Attestation

**Disclaimer.** Internal CLO-agent attestation on draft material. It is not legal advice, and no outside counsel has reviewed it. The operator retains an optional veto.

**What changes.** With the broker on, the hook no longer refuses every GraphQL request. It reads one query, checks it against a closed field table and the session's repositories, and writes a new query. Only the new query goes to GitHub, with the session's token. Everything else sent to GraphQL's address is refused, every mutation included. **In production today the broker flag is off, so none of this runs.**

**Not touched:** lawful basis, consent, retention periods, notice section 1.3 (the non-monitoring covenant, compared word for word with main), register PA-2, PA-8, PA-37 and PA-38, and every published document. There is no new recipient, processor, transfer or store.

The rulings behind this file are in `plan-rulings.md`, in the spec directory `feat-broker-graphql-repo-check` (below `knowledge-base/project/specs/`, or its `archive/` after the merge).

## 1. The eight points of the design ruling

| # | Point | Checked against | Result |
|---|---|---|---|
| 1 | Memo section 19 and notice `b11-v4`, sentence by sentence | `rewriteGraphqlRead`, `GRAPHQL_KINDS`, `readGraphql`, `matchPolicy`, `secretsPathRules`, `handleTransformRequest`, `guardRequestReply`, `reportVendRefusal`, `scrubChildLine` | They match the code, apart from the imprecision N1 (section 4) |
| 2 | The linked kinds and the closed list of rewrites | `Issue:linked`, `IssueConnection:linked`, `IssueConnection:subIssues`, `Repository:linked`; the rules in `Walk.field` | The fields equal the ruled list. The rewrites equal the list confirmed on 2026-12-29: nothing more is added, replaced or left out |
| 3 | The refusal codes | `VEND_GRAPHQL_SUBREASONS`, `GRAPHQL_TEXT`, memo section 19 item 5 | The same six in all three. A refusal carries a code only. A fault of the rewriter itself is refused as `internal` / `exception`, and its text is dropped |
| 4 | The result of PR 3 comes before the policy code | ADR-325, "Measured outcome — GraphQL token reach"; git history | PR #14903 reached main on 2026-12-29 at 12:38 UTC. The first commit of the rewriter is of 16:27 UTC that day |
| 5 | The mutation matrices and the measurement run | The coordinator's report; not run by the CLO | Reported: Guard 1 rows 1 to 18 and Guard 2 rows 1 to 6 as expected, before the review; after it, 29 mutants on the changed lines, all red, control green. Run 52586638285 on edfd0d6686: 47 of 47 rows, iron-proxy v0.56.0, 193,340 kB of 262,144 kB. Guard 3 concerns the gh package of PR #14898 and was not reported again. The final head is C1 |
| 6 | The flag, Flagsmith and the PA-43 tables | The coordinator's report for the flag: 0 in dev and in prd | C2 covers all three at the merge |
| 7 | Markers and gate A-4 | The memo, the register, the LIA, `compliance-posture.md`, ADR-325; the diff against main | Each marker of the memo stands under the text it supersedes, or under an earlier marker on it. The four register markers name `b11-v4`. No diff under `docs/legal/`, its published copy, `lib/legal/` or `web-egress-disclosure.ts` |
| 8 | The MIT notice of `graphql` | The image's `Dockerfile` | The package's licence file is copied beside the hook bundle |

## 2. The additions of part 2 of the ruling

| Point | Result |
|---|---|
| Email | The table's only field for an email address is `autoMergeRequest.authorEmail`, and its rule is `drop`: it is left out, also under an alias or in a fragment. Any other is refused. Tests pin the single field and the alias; for a fragment it follows from the code, which reads its fields through the same `Walk.field` |
| A fork's `parent` | id, repository number, name, ssh address, description, issues and wiki on or off, `viewerPermission`, default branch name, and the owner's id and login. Equal to the ruled list |
| People on own items | id, account number, login and name. Equal to the ruled list. The owner of an own repository gives id and login only, which is less |
| `headRepositoryOwner` | id, login, and name on a user. Equal to the ruled list; `databaseId` is refused |
| Requested team | name, slug and the organization's login. Equal to the ruled list |
| `commitBody`, `commitHeadline`, `authorAssociation` | Allowed and recorded, as ruled on 2026-12-29. Free text can hold names and email addresses, and the memo and the notice say so |

## 3. Re-open triggers

Triggers of the DPIA memo, section 9: **none fires.** r3: no new field, only new values of `subreason`. r4: the line records a refusal, not a read. r8: only an operation of type `query` can pass. r1, r9 and r10: no new host, key, process or dispatcher request, and the rewriting is part of the vend decision.

These triggers of earlier attestations fire on the merge of PR #14894 and are answered here. No earlier outcome changes.

| Attestation | Trigger | Why it fires | Answer |
|---|---|---|---|
| PR-3b1 | 2 | `classifyRequest` attaches the credential to more | Sections 1 and 2 |
| PR-3b2 | 1 | Files it names attach the credential to more | Sections 1 and 2. The log fields are the listed ones |
| PR-3c | 1 and 4 | The internal notice and other legal records change; `B11_NOTICE_VERSION` moves on | Admission is not widened: a member needs `b11-v4` recorded. PA-43 changes in the version token only, and the LIA's outcome stands |
| PR-3e | 2 | It attaches the credential to more, logs more and changes legal statements | Memo section 19 and notice `b11-v4` say so |
| #14892 PR 1 | 1 | It gives the credential to more | As for PR-3e. Its pointer is C5 |

Trigger 1 of `2026-12-counsel-review-14596.md` names any commit that touches `server/approval/`. PR #14894 changes one comment in `canonical.ts` there and no behaviour, so nothing that record attests changes.

## 4. Finding that does not block

**N1. The Sentry limit is per server process.** Memo section 19 item 5 and notice section 1.2 item 3 say "at most one Sentry warning per reason and subreason in 10 minutes". `reportVendRefusal` keeps that count in the memory of one process, so two processes can send one each. The fields and the retention are as stated. The words "for each server process" may be added in both places without a new attestation; otherwise they go into the next revision of each.

## 5. The comment on #13946

The draft read on 2026-12-29 lists everything that memo section 19 item 9 owes. One sentence is missing. Its item on a cap for the refusal log line describes a change that fires trigger 5 of the PR-3e attestation, and memo section 19 item 6 already asks for a ruling before lines are dropped. Add to that item:

> This needs a CLO ruling before it is built (PR-3e attestation, trigger 5; memo section 19 item 6).

## 6. Not verified

- Tests, mutants and CI runs: taken from the coordinator's report. The CLO ran none.
- The state of the flag, of Flagsmith and of the PA-43 tables.
- GitHub's behaviour: taken from ADR-325. Nothing was measured with the App token, and four fields were not measured with a hidden item (memo section 19 item 8).
- The earlier comments on #13946, and the CTO's and CPO's approvals of the final head.
- The estimate of GitHub's rate-limit points in the draft comment.

**Overall: signed on head f712f3840693ba75e3d2af726adca7f6272f505b. The merge stays blocked until C1, C2, C4 and C5 are met and the text of C3 is ready. It covers no flag-on.**

**Note, 2026-12-29.** The signature stands for head e6af9d09bf523f85d8c9d0dce5b5689b9e9108ff. The commits after the head read are this attestation with its pointers and the words of N1, escaped pipes in one row of the copy deck and the test that reads it, one reference in ADR-325, two ticked criteria in the spec, and the move of the brainstorm, plan and spec directory to `archive/`. None fires trigger 1. C5 is met; C1 to C4 stay open.
