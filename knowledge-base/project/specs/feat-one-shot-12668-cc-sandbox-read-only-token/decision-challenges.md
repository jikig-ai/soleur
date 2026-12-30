# Decisions for #12668: read-only GitHub token in the web conversation's shell

The owner decided the direction on 2026-12-28 (read-only token, merges included, not withheld from members only). The rows below settle what that left open.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1. How to mint the read-only token | technical | Ruled by CTO agent, 2026-12-30: `generateInstallationToken` with a read-back inside it, before the cache write - derived from the request, so no caller can forget it; the scoped mint would remove `gh` from private repositories that allow forking |
| T2. Permission set, and a refused mint | technical | Ruled by CTO agent, 2026-12-30: contents, issues, pull_requests, actions, checks, metadata at read; a refusal gives no token and no retry - a fallback would be untested code; subject to T14 |
| T3. Limit to the connected repository | technical | Ruled by CTO agent, 2026-12-30: yes, in this change - the shell can otherwise read repositories the member may not have access to |
| T4. The user's stored GitHub token | technical | Ruled by CTO agent, 2026-12-30: dropped for both runners through the existing exclusion sets, and the cc delete made unconditional - a model that meets a 403 would find it |
| T5. Server-side git reads | technical | Ruled by CTO agent, 2026-12-30: `contents: read` for every verb except push, in this change - a planted `insteadOf` would otherwise receive a write token |
| T6. Sessions without web access | technical | Ruled by CTO agent, 2026-12-30: remove the web-access condition from the push tool and its Settings check - its reason was that those sessions kept a working `gh` |
| T7. Rollout | technical | Ruled by CTO agent, 2026-12-30: straight ship, revert as rollback, no flag - a flag that restores the write token is the hole |
| T8. Signal when GitHub refuses a shell command | technical | Ruled by CTO agent, 2026-12-30: one debounced warning, codes `gh_permission_refused` and `git_push_refused`, no paging - the mint event cannot show that users hit the limit |
| T9. Records and number of PRs | technical | Ruled by CTO agent, 2026-12-30: addenda to ADR-309 and ADR-050, one PR - splitting ships a bypass or a lost push route |
| T10. Mint failure event | technical | Ruled by CTO agent, 2026-12-30: null first, with error class, status and closed reason; the error message stays byte-identical - it must arrive tagged |
| T11. Broker prompt text | technical | Ruled by CTO agent, 2026-12-30: add the two new statements to the list it replaces; flag untouched - future broker sessions would get contradictory text |
| T12. Which commit the approved push binds | technical | Ruled by CTO agent, 2026-12-30: the tip of the named local branch, refusing when it is missing or unreadable - skills commit in worktrees, and HEAD would send the wrong commit and report success |
| T13. A session on an installation that does not own the repository | technical | Ruled by CTO agent, 2026-12-30: accept that it gets no token; never mint without the repository limit - such a token would read every repository of that installation |
| T14. Evidence on accepted permissions | technical | Ruled by CTO agent, 2026-12-30: withdraw the general claim and count installations in Phase 0; any gap returns to the CTO before coding - five sampled mints from one installation prove nothing about the others |
| T15. Alerts | technical | Ruled by CTO agent, 2026-12-30: two rules, any scope mismatch and mint failures with status 422 - nobody should have to remember to read T2's tripwire |
| T16. Package downloads when the narrow token is refused | technical | Ruled by CTO agent, 2026-12-30: accept that they stop too, and say so - keeping them would add a new session state for a population nobody has measured |
| T17. The server's read token covers the whole installation | technical | Ruled by CTO agent, 2026-12-30: record it in the residual issue - naming the repository on server pulls would break renamed repositories and leave the filter route open |
| T18. Push tool on an installation that does not own the repository | technical | Ruled by CTO agent, 2026-12-30: do not register it, after one installation lookup triggered by the refused mint - the Owner would approve a push GitHub then refuses |
| T19. Showing the commits and files on the push card | technical | Ruled by CTO agent, 2026-12-30: separate high-priority issue - it needs a safe object read, a card change and new stored personal data, which would hold up a P1 fix |
| T20. Shipping without T6 | technical | Ruled by CTO agent, 2026-12-30: allowed, T6 becomes a separate commit that needs row P3 - the write token is the P1 hole |
| T21. The read-only token can open an issue on a public repository | technical | Ruled by CTO agent, 2026-12-30: Phase 0 passes, named residual, no code against it in this PR - every write in the settled scope is refused and no permission choice changes this one |
| T22. Controls for the pull-request rows | technical | Ruled by CTO agent, 2026-12-30: run them against one open fixture pull request in `shelter-me` before the PR is marked ready - merging is the owner's explicit ask; done the same day, #6 there stays open |
| T23. Opening issues from the shell | technical | Ruled by CTO agent, 2026-12-30: the directives tell the agent never to do it, and the texts stop saying plain "read-only" - an instruction, not a control |
| T24. Where the residual is tracked | technical | Ruled by CTO agent, 2026-12-30: its own issue, `type/security`, p2 - another cause and another fix than the git-filter residual |
| L1. In-product text | technical | Ruled by CLO agent, 2026-12-30: exact strings for `PUSH_DISCLOSURE`, its header comment and the Connected Services intro, in plan Phase 4; `GH_DISCLOSURE` unchanged |
| L2. Public legal documents | technical | Ruled by CLO agent, 2026-12-30: no edit, no terms version bump, no email - the existing statements stay accurate |
| L3. Article 30 register | technical | Ruled by CLO agent, 2026-12-30: three insertions, L3a to L3c below |
| L4. Merge conditions | technical | Ruled by CLO agent, 2026-12-30: six conditions, in the plan's "GDPR and legal" section; the attestation must end in DISCHARGED |
| L5. Breach-register determination for the past exposure | technical | Ruled by CLO agent, 2026-12-30: the CLO agent makes the breach-register determination for the pre-#12668 shell token (write access, every repository of the installation, and new issues on public repositories, including whether that reaches repositories where the App is not installed) in its own issue, opened before the merge and decided by 2027-01-13; it does not block the merge - the merge ends the exposure except for new issues on public repositories, so waiting would prolong it, and no unauthorised access is shown so far; evidence of actual access is escalated at once, because the Art. 33 72-hour clock runs from awareness of a breach. |
| L6. Repository the token names | technical | Ruled by CLO agent, 2026-12-30: compare the `full_name` GitHub returns with the connected repository, and give no token on a mismatch - reading an unconnected repository is a confidentiality defect that disclosure does not cure |
| L7. The server's read token (T17) | technical | Ruled by CLO agent, 2026-12-30: acceptable for this PR - it narrows an existing write route to read and opens no new one; the residual issue is high priority and the breach determination covers it |
| L8. ADR-309 item 11 | technical | Ruled by CLO agent, 2026-12-30: item 11 does not hold the read-only credential, but it holds offering github_push_branch to more sessions until the card shows the content or the owner accepts the gap in writing - that acceptance is the controller's legal risk, so neither the CLO nor the CTO can give it |
| L9. Wording after the public-issue finding | technical | Ruled by CLO agent, 2026-12-30: L3a to L3c, `PUSH_DISCLOSURE`, its header comment and the release note change; the Connected Services intro, `GH_DISCLOSURE` and P3 do not - "read-only" and "can't change it" are false on public repositories |
| L10. Effect on L2, L4 and L5 | technical | Ruled by CLO agent, 2026-12-30: L2 stands; L4 gains condition 7; L5 keeps its date and also covers this exception - the merge does not end that part of the exposure |
| P1. What stops working until #14893 | taste | CPO agent, 2026-12-30: signed off with conditions C1 to C3 (correct the false texts, warn when no push tool exists, skills stop honestly) |
| P2. Priority of #14893 | operator (priority) | Open, does not block this PR. #14893 is labelled p3-low. The CPO agent recommends raising it and building its pull-request tool first, because web conversations cannot open a pull request until then. Default if nothing is decided: the label stays |
| P3. Offer the push tool to sessions without Agent web access before the approval card shows the commits and files | operator (legal-risk) | Open. The CLO agent recommends accepting, until the card ships and no later than 2027-02-28: today the shell can push with no approval at all. Risk: the Owner approves without seeing the content, and a push can start automated jobs before review. Default without an answer: #12668 ships, and only workspaces with Agent web access on can push from a conversation |

## Register text (CLO agent)

Fill in `#NNNN` with the git-filter residual issue and `#PUB` with the public-issue residual issue. Insert only; edit no existing text.

Filed 2026-12-30: `#NNNN` is #14999, `#PUB` is #15000 and `#CARD` is #15001. The CLO agent replaced two passages of L3b on 2026-12-30 (limb (iii), last clause, and limb (iv)), because the push tool
is also withheld when GitHub refused the shell's token and an approved push now sends the named branch's commit. The register holds the final text; the L3b below is the draft it came from.

**L3a.** PA-2, directly under the 2026-11-10 (#12197) marker:

> **Superseded 2026-12-30 (#12668; fires on the merge of the PR that closes #12668, void if unmerged), as to "Its sandboxed commands then keep the credentials a toggle-off session has, which can include a GitHub token that can push" in the marker above:** from the deploy of that merge, the GitHub credential given to those commands carries read permissions only, for the connected repository only, and can no longer push. It can still open a new issue on a public repository. See the 2026-12-30 amendment at the end of this Activity.

**L3b.** PA-2, after the last 2026-12-26 amendment (#14597):

> **[2026-12-30 AMENDMENT (#12668; fires on the merge of the PR that closes #12668, void if unmerged; unmerged at the date of writing): GitHub credential with read permissions only in web conversations.** **(g)** From the deploy of that merge: (i) the GitHub App installation token given to sandboxed commands carries read permissions only, for the connected repository only (exception under Residuals); before, it carried the App's write permissions on every repository the installation covers. (ii) A GitHub token the user stored under Connected Services is no longer given to web conversations. (iii) The server's own clone, pull and fetch use a credential with read permission on contents only, not limited to one repository; pushes made by the server are separate and unchanged. (iv) The Owner-approved push tool is offered in every connected workspace with the approval queue on, whatever the Agent web access setting; the record it creates is PA-38, unchanged. **(c), (d), (e), (f):** no new category, recipient, transfer or retention period. Recorded here for the first time, although possible before: text a sandboxed command posts in a public GitHub issue goes to GitHub Inc (US) and can be read by anyone. When GitHub refuses a command for lack of permission, one Sentry event carries a feature and operation name, a closed error code, the keyed hash of the user id and the conversation id, and no command text or output; it falls under PA-8 (c)(iii). **Residuals, named:** write tokens issued before the deploy stay valid for up to one hour; the server runs git inside the agent-writable workspace, so a planted git filter could run as the server's user (#NNNN); and GitHub accepts a new issue on a public repository from any installation token of the App tested, whatever its permissions and even when it was issued for another repository (measured 2026-12-30), so a sandboxed command can still publish text, possibly personal data, under the App's name (#PUB). Not tested: public repositories where the App is not installed. Private repositories refused it. This entry does not state that a sandboxed command can never obtain write access. A v1 CLO-agent position, human review owed.]

**L3c.** Cross-cutting measures, directly under the "Anthropic API key withheld from sandboxed Bash" entry:

> **Updated 2026-12-30 (#12668; fires on the merge of the PR that closes #12668, void if unmerged), as to "connected-service tokens …, `GH_TOKEN` and the git installation token remain readable by sandboxed commands":** they remain readable, except that a stored GitHub token is no longer given to web conversations, and `GH_TOKEN` and the git installation token carry read permissions only, for the connected repository only, but can still open a new issue on a public repository. Residuals: PA-2, 2026-12-30 amendment.

## ADR-309 text for row P3 (CLO agent)

Only after the owner's own message, quoting it. `#CARD` is the approval-card issue.

> Controller decision <date> (#12668), item 11: until #CARD ships, and no later than 2027-02-28, the owner accepts that the push card shows repository, branch and commit id, but not the commits, authors or files published. Reason: before #12668 the shell could push with no approval. Risk accepted: the Owner approves without seeing the content, and a push can start automated jobs before review. Source: "<owner's words>".
