# Decision challenges: feat-one-shot-14595-workflow-approval-commit-sha

Plan: `knowledge-base/project/plans/archive/20261225-151144-2026-12-25-feat-bind-workflow-approval-to-commit-plan.md`. Two CTO spawns (T1 to T30
for the plan and its reviews, T31 to T38 for the code review), and the CLO and CPO spawns behind the L and P rows, all on 2026-12-25.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| T1 how the ref is read from GitHub | technical | Ruled by CTO agent, 2026-12-25: one GraphQL query in `server/workflow-ref.ts`, exact prefix and name check, null repository or any errors is a failed read - one snapshot of both namespaces and no expected 404 logged at error level. Dissent: adds a second GraphQL caller; never forward GraphQL error text |
| T2 name of the new field | technical | Ruled by CTO agent, 2026-12-25: reuse `headSha` - the grant already forwards it. Dissent: for a push it means workspace HEAD, so the card label must say COMMIT |
| T3 which refs resolve | technical | Ruled by CTO agent, 2026-12-25: exactly one of branch or tag, both present is refused even at one commit, one annotated-tag level, `ref` validated before any network call - either name can move later and GitHub does not document the precedence. Dissent: a full `refs/` path is now refused, so the tool description must say short name |
| T4 time bound | technical | Ruled by CTO agent, 2026-12-25: 10 s at the gate and in the handler, signal plus race, session signal passed in, the start request is outside the bound - the backoff sleep ignores signals. Dissent: up to 10 s of silence before a card |
| T5 hash version | technical | Ruled by CTO agent, 2026-12-25: version stays 1, no backfill, old rows show COMMIT Not recorded - a bump breaks live rows of all eight tools. Dissent: two shapes share one version, record it in ADR-309 |
| T6 handler order and reasons | technical | Ruled by CTO agent, 2026-12-25: grant, limiter check, re-resolve, start; new reasons `ref_moved` and `ref_unverified`, the second also for a grant without a commit - the existing commit text speaks of a push. Dissent: two more members in a pinned closed set |
| T7 read-back after the start (amended by T19 and T22) | technical | Ruled by CTO agent, 2026-12-25: `return_run_details`, read that exact run in 10 s, report same, different or not confirmed, no cancel, never the first run of a list on this path - a cancel is a second write nobody approved. Dissent: the path without the approval flow can still report an unrelated run; file an issue |
| T8 re-sending the start request (amended by T16) | technical | Ruled by CTO agent, 2026-12-25: send once, on both paths, in this PR; an unknown outcome is reported as may or may not have started - one approval must not start two runs. Dissent: more transient failures reach the user |
| T9 a refusal after consume spends the approval | technical | Ruled by CTO agent, 2026-12-25: accept - a check before consume would still need the handler check. Dissent: the row reads consumed though nothing ran |
| T10 observability (amended by T17 and T26) | technical | Ruled by CTO agent, 2026-12-25: two ops, commit differs at error and run unconfirmed at warn with a closed cause; no alert rule in this PR, file an issue - without the second op the comparison could stop working unnoticed. Dissent: an alert on the first op is justified soon |
| T11 migration | technical | Ruled by CTO agent, 2026-12-25: none - the action column is jsonb and only checked to be an object, and the tool name is unchanged |
| T12 requests stored before the release (amended by T18) | technical | Ruled by CTO agent, 2026-12-25: a shared predicate after hash verification; a pending one shows no Approve button and gets no card on reconnect, the landing op does not fire for it - a button that cannot work misleads the Owner. Dissent: permanent code for a one-day window |
| T13 gate texts by cause (amended by T17) | technical | Ruled by CTO agent, 2026-12-25: a typed error with a closed code and one record of texts in gate-flow; missing and shared names warn, an unreachable GitHub is a bind failure, any other throw keeps the generic text. Dissent: a second error class beside the canonical one |
| T14 where the busy-branch sentence goes | technical | Ruled by CTO agent, 2026-12-25: in the server-built consequence text, not in the shared late-approval line - no component change. Dissent: the Owner reads it before approving, not on the late card (the CPO accepted this placement) |
| T15 race or abortable backoff | technical | Ruled by CTO agent, 2026-12-25: keep signal plus race, no change to the shared backoff - the race also bounds body reads and a transport that ignores the signal. Dissent: up to 2 s of idle timer after a deadline |
| T16 failure phase of the start request | technical | Ruled by CTO agent, 2026-12-25: with a single send, a thrown error carries not_sent, sent or accepted; only an unanswered or accepted send uses a session slot - may have started is untrue when the token mint failed. Dissent: a body-read failure after a 4xx reads as unknown |
| T17 error codes and their place | technical | Ruled by CTO agent, 2026-12-25: six codes, `github_failed` with a required closed stage, the class beside `ApprovalCanonicalError` - one agent text covers all GitHub failures. Dissent: mint failures fall under transport, and gate-flow must add stage and status itself |
| T18 approved requests from before the release | technical | Ruled by CTO agent, 2026-12-25: no card on reconnect for pending or approved ones, the predicate takes the action only, the arm and the page condition stay - an approved old card asks for a step that cannot work. Dissent: hidden pending rows cannot be declined and count toward the limits for up to 24 h |
| T19 one start shape on both paths | technical | Ruled by CTO agent, 2026-12-25: always ask for run details, delete the run lookup, no run read without a grant - less code, and it removes a wrong answer. Dissent: departs from the sentence that handlers behave exactly as before; amend it |
| T20 a grant without a commit | technical | Ruled by CTO agent, 2026-12-25: keep the explicit check, no mutation row - comparing with undefined would report a move that did not happen. Dissent: four lines for a state the schema prevents |
| T21 tries of the run read | technical | Ruled by CTO agent, 2026-12-25: up to three inside 10 s, on 404 only, count reported - one try could make not confirmed the normal answer. Dissent: each 404 adds an error log line; evidence of immediate readability would flip this |
| T22 result shape | technical | Ruled by CTO agent, 2026-12-25: keep `runCommit` and `note`, drop the boolean - two fields for one fact can disagree. Dissent: a code consumer would have to read the note; none exists |
| T23 deploy overlap and app-only rollback | technical | Ruled by CTO agent, 2026-12-25: accept and record in ADR-309, check after the deploy that both servers run the release - a hash that does not match denies. Dissent: the commit is not visible for requests an old process draws |
| T24 shared request limits | technical | Ruled by CTO agent, 2026-12-25: accept and record, no new test - the limit text is already pinned and is not tool-specific. Dissent: a busy branch can use all five places of a conversation; if that shows, replacing older requests needs a migration of its own |
| T25 mutation rows (amended by T30) | technical | Ruled by CTO agent, 2026-12-25: twenty rows: seventeen minus two plus five - the rows for the unused cache and the undefined grant proved nothing, five consumers had none |
| T26 a third op | technical | Ruled by CTO agent, 2026-12-25: `approval-workflow-not-started` for the limit, an unsent request, 3xx and 4xx, plus closed fields on the other two - a used approval with no start left no trace. Dissent: three ops for one tool |
| T27 a session that ends during the second read | technical | Ruled by CTO agent, 2026-12-25: pass the session signal to the handler and check it directly before the start - nothing should start for a stopped session. The aborted text moves to `grants.ts` and does not mention an approval when there was none |
| T28 parallel calls and the session limit | technical | Ruled by CTO agent, 2026-12-25: reserve with the check, release once in one finally on every uncharged exit - all parallel calls could pass the check otherwise |
| T29 scrubbed errors, redirects, name forms, answer checks | technical | Ruled by CTO agent, 2026-12-25: adopt all; the text for a refused form must not claim that no such branch exists. Dissent: a renamed repository is refused until it is connected again |
| T30 final mutation table | technical | Ruled by CTO agent, 2026-12-25: twenty-six rows, 466 in total, 460 must-kill, floors as in the plan. Dissent: T28 and the answer checks have plain tests only |
| L1 public documents and register | operator (legal-risk) | Ruled by CLO agent, 2026-12-25: no edit - PA-38 lists the exact fields by example and push approvals already store a commit id; messages to the agent must not repeat the stored action |
| L2 records that would become false | operator (legal-risk) | Ruled by CLO agent, 2026-12-25: one dated insert in the approval-queue row of the compliance posture file, wording in the plan - human review owed |
| L3 card text | operator (legal-risk) | Ruled by CLO agent, 2026-12-25: the text must say that the start is by name and that the commit is read back afterwards, with an outcome that can be not confirmed - human review owed |
| L4 last words of the card text and the posture note | operator (legal-risk) | Ruled by CLO agent, 2026-12-25: say the result, and the conversation where the request was made; the posture note gains a clause on requests of the earlier version - human review owed |
| T31 a run status that is not listed (amends T29) | technical | Ruled by CTO agent, 2026-12-25: keep the commit and show the status as dispatched - the status is only shown, and dropping a valid commit would hide a differing one. Dissent: an unlisted status reads as dispatched |
| T32 workspace on the handler reports (amends T10 and T26) | technical | Ruled by CTO agent, 2026-12-25: pass the workspace of the consumed grant, and the run id when the commit differs - a report without them cannot be followed. Dissent: a run id leads to a repository for anyone with access. The workflow id is left out, see L5 |
| T33 what kind of network fault (amends T10 and T26) | technical | Ruled by CTO agent, 2026-12-25: no new field; pass the innermost cause, of which the reporter keeps the code and the class name - the reporter already does this safely. Dissent: the codes are not a closed list, and the name read stays merged under transport |
| T34 rate limit on the name read (amends T17) | technical | Ruled by CTO agent, 2026-12-25: one more stage, `rate_limit`; everything else stays `graphql` - the type comes from a community report, and an unknown type stays as it was. Dissent: lost access and passing GitHub errors stay merged |
| T35 the last session check (amends the words of T4 and T27) | technical | Ruled by CTO agent, 2026-12-25: say checked just before the start is prepared, the token mint follows, and record the estimate of 88 s - no code change. Dissent: without an approval, a session that ends during an uncached mint still starts a run |
| T36 one grant place per tool and arguments (adds to T9) | technical | Ruled by CTO agent, 2026-12-25: accept and record in ADR-309 - at most one start, the rest is refused. Dissent: two approvals can be spent with nothing started |
| T37 scope sentence in ADR-309 | technical | Ruled by CTO agent, 2026-12-25: one sentence that the addendum covers `github_trigger_workflow` only. Dissent: without a list a later reader must search for the other paths |
| T38 a 404 on the first run read is logged as an error | technical | Ruled by CTO agent, 2026-12-25: no change, T21 stands - it makes no Sentry event. Dissent: a healthy start can log error lines; frequent ones in production would flip this |
| L5 fields of the reports and of the start log line | operator (legal-risk) | Ruled by CLO agent, 2026-12-25: workspace id and run id may be sent, the workflow id not, also not in the log line, because it is a field of the stored action - the public wording on raw workspace ids predates this change and is corrected in issue 14695; human review owed |
| L6 posture row on reading the run back (amends L2) | operator (legal-risk) | Ruled by CLO agent, 2026-12-25: say that Soleur tries to read it back and that this can fail - human review owed |
| L7 page line for an old approved workflow request | operator (legal-risk) | Ruled by CLO agent, 2026-12-25: "This approval does not cover a commit, so this version of Soleur does not accept it. To start the workflow, ask your agent again; that needs a new approval." - the CPO's wording said more than is certain after a rollback; human review owed |
| L8 posture row when the start itself is not confirmed (amends L6) | operator (legal-risk) | Ruled by CLO agent, 2026-12-25: say that nothing is read back when it is not known whether GitHub accepted the start, and that the result then says the workflow may or may not have started - condition C1 of `knowledge-base/legal/audits/2026-12-counsel-review-14595.md`. Second ruling the same day: that audit also answers the triggers of the 4672, 11637-pr3b2 and 11637-pr3c records before the merge; DISCHARGED stands; human review owed |
| P4 agent, page and inbox texts after the review | taste | CPO agent, 2026-12-25: wording for the refused workflow, the unknown outcome, both run notes, the name form, the ended session, the expired inbox line and the title of the old approved request, applied as given; the line of the last one follows L7 |
| P5 texts after the first fix round (amends P4) | taste | CPO agent, 2026-12-25: a found run can be older or started another way, so give its link; the missing-grant text uses the same sentences; the refused-name text names the three prefixes and the tag case; a refusal that a repeat would meet again points to the GitHub connection; no revoke hint on an approval that cannot be used; the limit is per turn. Applied as given |
| P1 final card wording and single-use line | taste |  |
| P2 show the workflow name beside its id | taste |  |
| P3 move issue 14595 to the Phase 4 milestone | operator (priority) | Decide whether to move it; the CPO recommends it because the queue is live |
| M1 merge of PR 14681 | operator (production-mutating) | Authorise merging PR 14681, which changes what a workflow approval covers for every workspace with the flag on (cites T1 to T38) |

## Taste items applied after CPO confirmation, 2026-12-25

- The shared ending of the refusal texts and the added sentence in the late-approval text use the CPO's wording.
- A separate landing text for old pending requests was proposed by the flow review and declined by the CPO: the state lasts
  about a day and the existing text gives the right next step.
- The design reviewer asked for one new frame and a correction of an existing one. Both are in Phase 6.

## Review findings not taken

- Delete the old-request arm, the deadline race, the explicit no-commit check and the design frame (simplicity review): each
  contradicts a ruling and was put to the CTO again (T15, T18, T20) or is a CPO condition.
- Raise the hash version (advisor): T5 stands. The advisor's reason was a check that each consumer must remember; the check is
  one predicate, and both places that use it have a mutation row.

Not taken in the code review of `68c7ccf57a`, with the reason:

- A second wrapper around the workflow handler (pattern seat): every failure it could catch already has its own answer.
- A list of grants per key (data-integrity seat): T36.
- Shorter abort helper and one status reader for both files (simplicity seat): the two files treat the same error differently.
- The session check of the push handler: it predates this change.
- The inbox line and badge of a pending request without a commit: they say that a decision is waiting while the page offers
  none. Only requests pending at the release, at most 24 h; recorded in ADR-309 (g).
- Coverage consult, reads of the name are not counted by a limit: true, and the same as the read tools that need no approval
  (`github_read_ci_status` and the others), so it is not a new exposure.
- Coverage consult, a differing commit reaches only the requesting conversation: the card says so (L4); now also in ADR-309 (e).

Not taken in the first fix round (`68c7ccf57a..6f1058ba1c`), with the reason:

- Start times in `github_read_ci_status`: the text now says that the list has none; a change of that tool is separate work.
- The reporting fields stay in `extra` and are not Sentry tags: no alert rule selects on them yet (issue 14689 owns the rule).
- The waiting text names the commit rule for a workflow start only: the push text predates this change.
- Simplifications without a change of behaviour (R2 two card props, R3 the flag in `denyAborted`, R5 the 5xx branch, R6 and S3
  the deny record, R7 and S6 the slot release, S2 the two deadline races): each reads clearly as it is, and mutation rows
  anchor on R3 and R7.
- Untyped test doubles (TS-5): the type check covers the code they stand for.
- The workspace on the refusal reports of the other three tools (PAT-11): those reports predate this change.
- The error wrapper around the workflow handler (GH-2): same answer as for the second wrapper above.
- Layer names in the plan's failure modes (rest of OBS-7): each row names its op and its Sentry route.
