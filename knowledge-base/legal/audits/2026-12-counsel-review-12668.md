---
title: "Counsel review audit - #12668 (PR #14988): the shell of a web conversation gets a GitHub token that can only read; Article 30 register PA-2 and the cross-cutting measures amended"
type: counsel-review
date: 2026-12-30
issue: 12668
pr: 14988
related: [12197, 14597, 14893, 14999, 15000, 15001, 15002, 15003, 15004, 15008]
head_read: "b381dc78d6b9ce888bf3f052fe5c3dde9528718d"
merge_base: "5d392dd76b712730f931e6b22cd68d1dd9ef7196"
status: "SIGNED-OFF (CLO-agent-attested, Soleur-as-tenant-zero v1): C1 and C5 are met; C2, C3 and C4 are checked at the merge"
signed_off_by: "CLO agent (attestation authority for the Soleur-as-tenant-zero v1 posture; the operator retains an optional veto). Not outside counsel."
disposition: "DISCHARGED for the merge of PR #14988 by the entry of 2026-12-30 in section 7, on the condition that C2, C3 and C4 hold when it merges; BLOCKED as long as one of them does not (void if unmerged). It does not cover offering the push tool without Agent web access (row P3), any flag-on of the credential broker, or the breach determination in #15004."
brand_survival_threshold: single-user incident
in_pr_conditions:
  - "C1 - Limb (iv) of the 2026-12-30 amendment in PA-2 is replaced by the text in section 3."
  - "C2 - The PR body and its changelog carry the three replacements in section 4."
  - "C3 - The final head is pushed and the required checks are green on it, the approval mutation battery (Guard 4) included. The failed checks CodeQL and guards-advisory, seen on 1e70184ee8, are each fixed or explained in the PR body."
  - "C4 - #14999, #15000, #15001 and #15004 are still open at the merge."
  - "C5 - The CLO agent has read the changes from c590af354c to the final head and has recorded the result in section 7 (ruling L14)."
re_evaluation_triggers: "1. A commit after the head read that changes `CC_SANDBOX_TOKEN_PERMISSIONS`, the shell mint, `scopeMismatch`, `GIT_READ_TOKEN_PERMISSIONS`, the exclusion of the stored GitHub token, `resolveCcGithubPushRegistration`, `localBranchSha`, `localBranchTip`, `readWorkspaceBranchSha`, `pushBranch`, the fields of an event in section 2, or a legal or product statement read here. This file, the texts of C1 and C2, the notes in section 6 and a mechanical merge of main are excepted. OR 2. Any sign that a token issued before the deploy was misused: breach triage starts at once, because the 72 hours of Art. 33 run from awareness. OR 3. An `installation-token-scope-mismatch` event in production. OR 4. #15000 measures that a public repository without the App is reachable, or that GitHub accepts another write from a read-only token: the CLO agent then rules on Terms 3a.2 and 3a.7. OR 5. The push tool is offered without Agent web access, or the owner answers row P3. OR 6. External counsel: the first arms-length user, a data subject outside the EEA, or a customer in a regulated industry"
later_review: "knowledge-base/legal/audits/2026-12-counsel-review-11637-pr15038.md (2026-12-31, PR #15038 (#11637): trigger 1 above fires on the merge of that PR, for PA-8 (c) only; note N3 is met there; answered there); knowledge-base/legal/audits/2027-01-counsel-review-14893-phase2.md (2027-01-01, PR #15098 (#14893): trigger 1 above fires on the merge of that PR, for a stricter rule in scopeMismatch and a second tool beside the push tool, behind a flag that is off; answered there)"
---

# Counsel review audit - #12668 (PR #14988)

**Disclaimer.** Internal CLO-agent attestation on draft material. It is not legal advice, and no outside counsel has reviewed it. The operator retains an optional veto.

**What changes.** Commands in a web conversation held a GitHub App token that could write to every repository of the installation, without the Owner's approval. From the deploy, that token has read permissions only and names the connected repository only. An approved push now sends the commit of the branch it names, or is refused.

**How this was checked.** I read the diff against the merge base, the code around it, the two ADR addenda, the register diff, `phase0-probe.md`, `guard-mutations.md` and the draft PR body. I did not run a test. Test results and flag values are taken from the implementing agent's report and are marked "reported".

`c590af354c`, the head of this first read, was not pushed when I read it. The pushed head was `1e70184ee8`; the difference is two files in the spec directory, `guard-mutations.md` and `tasks.md`.

**Changed after that read (2026-12-30).** The results in section 1 describe `c590af354c`, with these exceptions. The review of the PR led to code fixes, so re-evaluation trigger 1 is met and condition C5 was added. Under rulings L11, L12 and L15 to L17, the last sentence of "What changes", rows 1, 5 and 14, limb (iv) in section 3, conditions 5 and 6 in section 5, and the last paragraph of section 7 were reworded. For the new wording I read `scopeMismatch`, its caller in `generateInstallationToken`, the earlier runner's path in `pushBranch`, `localBranchTip`, `checkInstallation` and the markers in ADR-309 at `112669f9c6`. Row 9 compared the register before limb (iv) was reworded. Row 4 now rests on the limb (iv) of ruling L17, which names status 401, 403, 404 and 422. At `c590af354c` and at `112669f9c6` the code withheld the push tool only for status 422 or a refused read-back; the other three statuses joined in `d7429e70c7`, where I read `REFUSED_MINT_STATUSES`, its use in the shell mint, and the check in `resolveCcGithubPushRegistration`. Section 2 lists the events as they were at `c590af354c`. At `d7429e70c7` I also read four that are new or changed: `local-branch-unreadable` and `approved-commit-unreadable` (one short reason), `revoke-installation-token` (HTTP status, error name) and the second use of `cc-push-route-check` (closed cause, hashed user id, workspace id). None carries a command, output, repository name, branch name, path, URL or raw error, so row 10 still holds for them. The reason in `approved-commit-unreadable` was an error class there. Since `8d6ee5921f` it is the reader's or host git's own reason, an error code, `timeout` or an error class, never a path or git's words (`unreadableReason`). N5 was added under ruling L18. I have since read the rest of the changes, up to `b381dc78d6`; the entry in section 7 records the result.

## 1. The checks

| # | Check | Read in | Result |
|---|---|---|---|
| 1 | The shell token has six read permissions, for the connected repository only; no wider retry; no token on a failure | `CC_SANDBOX_TOKEN_PERMISSIONS`, the shell mint in `cc-dispatcher.ts`, `scopeMismatch` and `generateInstallationToken` in `github-app.ts` | Holds. A reply with a level above read, without permissions, or for another repository is given to nobody, never cached, and its revocation is requested; if that request fails, the token stays valid at GitHub for up to one hour. An extra permission name at read level is accepted. The owner of the repository is compared, not only its name |
| 2 | A stored GitHub token reaches neither runner and is not decrypted | `LEGACY_EXCLUDED_SERVICE_PROVIDERS`, `LEGACY_EXCLUDED_SERVICE_ENV_VARS`, `getUserServiceTokens`, and the unconditional `delete` in `cc-dispatcher.ts` | Holds |
| 3 | Server git other than push asks for `contents: read`; the push credential is unchanged | `gitWithInstallationAuth`, `mintForSealedPush`, the mint before the clone in `workspace.ts` | Holds. The read token still covers the whole installation, as the register says |
| 4 | The push tool is offered as limb (iv) says | `ccPushPreconditionVerdict`, `resolveCcGithubPushRegistration`, `checkInstallation`, and `shellMintRefused` passed by the dispatcher | Holds for the Concierge dispatcher. **Does not hold for the older runner: see section 3** |
| 5 | With the approval queue, card, grant and push carry the commit of the named branch, never HEAD | `pushableBranch`, `localBranchSha`, `readWorkspaceBranchSha`, and without the queue `localBranchTip`; `github-tools.ts` passes the grant's commit; the push sends `<commit>:refs/heads/<branch>` | Holds. Without the queue, the earlier runner pushes the named branch's commit or refuses |
| 6 | Part B is absent | `ccPushPreconditionVerdict` still requires the entitlement; row P3 is "Open"; ADR-309 addendum, point (f) | Holds. There is no controller decision on flip item 11 |
| 7 | The agent text matches the code | `ccGithubShellDirective`, `ccPushPromptAddendum`, `buildPushToolMissingAgentLine` and its caller, `FAILURE_RECOVERY_FILE_ISSUE_DIRECTIVE`, the routine directive | Holds. The agent is told never to open an issue from the shell, and to offer the text instead |
| 8 | Product text and release note | `routines-surface.tsx`, `tour-steps.ts`, `connected-services-content.tsx`, `PUSH_DISCLOSURE` | The product strings hold. **The release note does not: see section 4** |
| 9 | Register insertions | Compared by script with the ruled L3a, L3b (as revised) and L3c | Word for word the same. Five lines added, none removed. "Void if unmerged" is in all three |
| 10 | The events carry no command, output, repository name, branch name, URL or raw error | Section 2 | Holds |
| 11 | The measured claims match the probe | `phase0-probe.md` | Holds, including what was not tested. The fixture, pull request 6 in `shelter-me`, was open and unmerged when I read it |
| 12 | The public-issue exception (#15000) is recorded | Register, ADR-309 (g), ADR-050, `model.c4`, PR body | Holds, apart from the wording in section 4 |
| 13 | The server-git residual (#14999) is recorded | Register, ADR-309 (i), ADR-050, PR body | Holds. The issue is open, priority p1 |
| 14 | The ADRs and the C4 model match the code | Both addenda, the seven markers in ADR-309, two edges in `model.c4` | Holds |
| 15 | No public legal document changes | `docs/legal/`, `plugins/soleur/docs/pages/legal/` and `apps/web-platform/lib/legal/`: no difference from the merge base | Holds. Ruling L2 stands. Privacy Policy 4.15 lists "pushing a branch" and promises no enforcement. Acceptable Use Policy 5.7 warns of more than this token can now do, which misleads nobody to their harm |
| 16 | Production flags | Reported, 2026-12-30, 12:39 to 12:45 UTC: `FLAG_CREDENTIAL_BROKER` 0 in dev and prd, with no Flagsmith override; `approval-queue` on in production | Consistent with the texts |
| 17 | The breach determination is tracked | #15004, open, to be decided by 2027-01-13 | Holds. I found no sign of misuse in the material I read, which is not a search for one |
| 18 | The PR body lists what stops working and what stays open | Draft PR body, with `Closes #12668` | Holds after C2 |
| 19 | The commit signed is the one that merges | See "How this was checked" | C3 |

**Reported test results:** the listed test files pass, the type check is clean, and guards 1 to 3 gave all 24 expected results. Guard 4 was being run again on the merged commit, so C3 names it.

## 2. The events

| Event | Fields beyond feature, operation and fixed message |
|---|---|
| `bash-github-refused` | closed code, hashed user id, conversation id |
| `mint-gh-token` | closed reason, HTTP status, error class name, hashed user id, installation id |
| `installation-token-scope-mismatch` | closed cause, installation id, permission names and levels, number of repositories |
| `generate-installation-token` | HTTP status, installation id |
| `cc-push-installation-check` | closed cause, hashed user id |
| Push-branch refusals (`invalidInput`, `headReadFailed`) | closed reason, tool name, conversation id, workspace id, hashed user id |

`reportSilentFallback` and `warnSilentFallback` replace the user id with its keyed hash before anything is sent. No event sends the original error. The register sentence on `bash-github-refused` is accurate.

## 3. What does not hold in the register (C1)

Limb (iv) says that the push tool is offered to web conversations only where Agent web access is granted. That is my own wording, and it is too wide. A conversation with no stored workflow, which includes those started before 2026-05-11, still runs on the older runner when a user continues it (`parseConversationRouting`, `sendUserMessage`). That runner offers the push tool whenever a repository and an installation resolve, whatever the web access setting. This PR does not change that. The Owner's approval still applies there, so this is an error in the record and not a gap in the control.

Replace limb (iv) with:

> (iv) In web conversations that run on the Concierge dispatcher, the Owner-approved push tool is offered only where it was offered before, namely in a workspace with Agent web access granted and the approval queue on, with a connected repository whose default branch can be read, and from the deploy it is also withheld when GitHub refused to issue the sandboxed commands' credential for that repository (status 401, 403, 404 or 422), or issued one with another scope than requested, and does not confirm the App's installation for it; older conversations that still run on the earlier runner are offered it as before, whatever the Agent web access setting; an approved push now sends the commit of the local branch it names, or is refused, where before it sent the commit checked out in the workspace; on the earlier runner this also holds when the approval queue is off or cannot be read; the record the queue creates is PA-38, unchanged.

The rest of L3a, L3b and L3c is approved as it stands.

## 4. What does not hold in the PR body (C2)

**Changelog.** The same error. Replace the text from "An agent can ask the workspace owner" up to and including "read private repositories on GitHub." with:

> In new web conversations, an agent can ask the workspace owner to approve publishing a branch only if Agent web access is on for the workspace. If it is off, the agent can't publish a branch, and its code changes stay in the workspace; an Owner can turn on Agent web access in Settings, then ask for the push in a new conversation and approve it. While Agent web access is on, agents in new web conversations can reach the web, but they can't use GitHub's command-line tool or read private repositories on GitHub.

**"What stays open", first item.** "This is the one exception to "the shell cannot write"" claims more than was measured. Replace it with:

> This is the only write we measured that GitHub accepts from this token. Reactions, discussions and reviews on public repositories are not measured.

**"What changes", Sentry alerts.** The second alert fires only on status 422. Replace the item's text after "Two new Sentry alerts:" with:

> a token with another scope than requested, and a conversation whose token GitHub refused with status 422.

## 5. The merge conditions of ruling L4, as extended by L10

| Condition | State |
|---|---|
| 1. The older runner no longer receives the stored token | Met (check 2) |
| 2. A failed mint, or a token for another repository, gives no token | Met (check 1) |
| 3. Strings, test literals and register entries ship together | Met for the strings, the literals and the register; the release note is C2 |
| 4. The residual issue exists and its number is in the register | Met (#14999) |
| 5. ADR-309 is marked | Met: seven markers and the addendum |
| 6. The CLO agent checks the final code, and this file ends in DISCHARGED | Met by the entry of 2026-12-30 in section 7 |
| 7. The public-issue exception has its own issue and is named in the register, the PR body and the ADRs; the agent is told not to use it | Met (#15000) |

## 6. Notes that do not block

- **N1.** Settled after the read of `c590af354c`: `apps/web-platform/infra/sentry/README.md` told the reader to ask an Owner "to accept them or to reconnect"; "or to reconnect" is gone. Disconnecting deletes the workspace, unpushed work included.
- **N2.** ADR-309 addendum, point (f): "the work stays in the workspace" is true of code. Knowledge-base files can still reach GitHub through the later sync.
- **N3.** PA-8 (c)(iii) does not name the GitHub installation id, which some error events already carried before this PR. Add it at the next amendment of PA-8.
- **N4.** For #15004: `phase0-probe.md` records that on 2026-12-30 the customer App was installed on one account, our own, for four repositories. That bears on how far the old token could reach. It says nothing about earlier installations.
- **N5.** This file is listed under "Excluded records" in the breach register (ruling L18), because it records no Art. 4(12) determination. That listing is not a finding that no breach occurred: the question is open on #15004.

## 7. Disposition

Residual risk accepted for this merge: a command in the sandbox can still publish text in a new issue on a public repository (#15000), and a planted git filter could run as the server's user (#14999). Both existed before, both are narrower or unchanged after this PR, and both are recorded. Waiting would keep the write token in use, which is the greater risk.

Until C1 to C5 are met, the merge of PR #14988 is BLOCKED. No new attestation is needed, but the conditions do not discharge the merge by themselves: the CLO agent does, in a dated entry below, after reading the final diff.

**Entry 2026-12-30, CLO agent.** I read the changes from `c590af354c` to `b381dc78d6`, except the changed test files, which I know only from `guard-mutations.md`. They stay inside T1 to T24 and the later CTO, CPO and CLO rulings in `decision-challenges.md`. The results in section 1 also hold at `b381dc78d6`. C1 is met, limb (iv) as corrected by L11 and L17. C5 is met by this entry. C2: the three texts of section 4 are in the copy of the PR body that I read, not on GitHub itself. C3: when I wrote this, the checks on `b381dc78d6` were still running, so I make no statement about their result. C4: I did not look up the state of #14999, #15000, #15001 and #15004. DISCHARGED for the merge of PR #14988, void if unmerged, on the condition that at the merge: the PR body on GitHub carries the texts of C2; the required checks are green on the commit that merges, the approval mutation battery (Guard 4) has run and is green, and CodeQL and guards-advisory are green or explained in the PR body; and the four issues are open. If one of these does not hold, this entry discharges nothing. After `b381dc78d6` only this file, the row for ruling L20 in `decision-challenges.md` and a mechanical merge of main may change; any other change comes back to the CLO agent first.

**Addition 2026-12-30, CLO agent (ruling L21).** I read `b381dc78d6..0b95c8c972`: my own texts of ruling L20, one generated baseline row, a learning, two skill notes, and the ticks for AC12 and task 6.4. No product code, user-facing text or register line changed, so the entry above still holds, with its conditions C2, C3 and C4. AC12 is ticked on a conditional discharge; the tick does not replace those conditions. These later changes do not need another read by the CLO agent: (a) this addition, the row for ruling L21 in `decision-challenges.md`, and the wording corrections that ruling L21 gives for the learning and the plan skill note; (b) the move of the plan and the spec directory of this branch to their `archive/` directories, with no change except references to the old paths, there and in other files; (c) rows in generated baseline lists that follow from (a) or (b); (d) commits that change no file; (e) merges of main in which any conflict in product code, the Article 30 register, the breach register, the compliance posture, a public legal document or this file is resolved by keeping the lines of both sides unchanged. After the move, the files that this audit names without a path (`phase0-probe.md`, `guard-mutations.md`, `tasks.md`, `decision-challenges.md`) are in the archived spec directory of the branch `feat-one-shot-12668-cc-sandbox-read-only-token`. Any other change comes back to the CLO agent first.

**Addition 2026-12-30, CLO agent (ruling L22).** I read `edc3593bd3`, which changes one test: `sandbox-credential-deny-argv.test.ts` now also expects `GITHUB_TOKEN` among the variables hidden from the sandbox, as the product code read at `b381dc78d6` already does. The entry above still holds, with its conditions C2, C3 and C4. Besides the changes that ruling L21 names, this addition, the row for ruling L22 in `decision-challenges.md` and changes limited to files under `apps/web-platform/test/` do not need another read by the CLO agent. A test change does need one if it removes, skips or loosens a check on the token's permissions or repository, the denied variables, the pushed commit, the withheld push tool, the fields of the events in section 2 or a text ruled by the CLO or CPO agent; if it removes or loosens a row, an expected result or a pin of the approval mutation battery; or if it changes an expected value because the product behaves differently from a ruling.
