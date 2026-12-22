# Decision Challenges: #12158 D2-3 PR 2, flip-read token cutover to Tier B (Ref #12158)

Branch `feat-one-shot-12158-flip-read-cutover-pr2`. Written during planning, 2026-12-22.
Plan: `knowledge-base/project/plans/2026-12-22-feat-flip-read-token-tier-b-cutover-pr2-plan.md`.

## Decision Classes

| Item | Class | Ruling |
|---|---|---|
| C1 P3 findings SEC-9R, PERF-3, TDR2-3, DI-6, AN-3, AN-4, A6 | technical | Ruled by CTO agent, 2026-12-22: FIX in this PR (undeclared-input check, two test cases, rewritten relay sentences, one record) - each is touched or made real by the cutover. |
| C2 P3 findings SEC-4, SE-4, A5 | technical | Ruled by CTO agent, 2026-12-22: DEFER, SEC-4 and SE-4 to #14335, A5 to #14331 - those open issues already own the work. |
| C3 The other 20 P3 findings | technical | Ruled by CTO agent, 2026-12-22: REJECT, one reason each in the plan's P3 table - #14331 may remove the Terraform output the relay reads, so hardening the relay now would likely be discarded. |
| C4 A6 confirmation method | technical | Ruled by CTO agent, 2026-12-22: code readers and GitHub secret names are recorded in the PR; a names-only Doppler listing of the tokens on every config of the project is offered before the merge; an unexpected token stops the merge, an unexpected config without a token is a finding, a declined or unreadable listing does not block - holding the PR keeps the branch-reachable secret alive longer. Dissent recorded: a strict view makes the listing, or any unknown config, a merge blocker. |
| C5 Verify gate freshness | technical | Ruled by CTO agent, 2026-12-22: exit 0 with `equal` and `confirmed`, at most 24 hours old at landing, run from the seed worktree; void after a token change, a Tier-B write, a loader change, a new project token or a pre-PR-1 run - equality is a point-in-time fact. |
| C6 ADR form and #13118 sequencing | technical | Ruled by CTO agent, 2026-12-22: append to ADR-241 and ADR-282 with no status change, ADR-228 untouched; whichever of this PR and #13118 merges second appends below the other - no dependency exists. |
| C7 Proof of delivery | technical | Ruled by CTO agent, 2026-12-22: include the plan-only rehearsal after the merge apply, not as a merge blocker - otherwise the first test of delivery is a real replace. |
| C8 Follow-up PR | technical | Ruled by CTO agent, 2026-12-22: drops only the secret's `-target` line and its `INTENDED_DESTROYS` entry, after the destroy is logged and the rehearsal passed or was declined - this keeps a revert simple. |
| C9 No executable loader change | technical | Ruled by CTO agent, 2026-12-22: PR 2 changes only the input description in the loader - PR 1 already supports delivery. |
| C10 Guard 1 scope | technical | Ruled by CTO agent, 2026-12-22: the token resource may be referenced exactly once, by the output, and only the inherited-done step may name the token in the job - otherwise a second secret name or a `$GITHUB_ENV` write passes the suite. |
| C11 SEC-9R mechanism | technical | Ruled by CTO agent, 2026-12-22: G8b rejects loader inputs the loader does not declare; `ci_key()` is unchanged - this supersedes the same-day fold ruling because it assumes nothing about the runner. |
| C12 Replace during an outage | technical | Ruled by CTO agent, 2026-12-22: a re-seeded copy with `equal` and evidence `pending` may be used - the loader and preflight stop before any destroy if it is wrong. |
| C13 Merge command | technical | Ruled by CTO agent, 2026-12-22: pin `--match-head-commit` - it also pins the commit that carries the ack. Whether the pin holds inside the merge queue is unverified, so nothing is pushed after the go. |
| C14 Reads of the token through Terraform remote state | technical | Ruled by CTO agent, 2026-12-22: C14 amended - every `.tf` and `.tf.json` file under `apps/` and `infra/` is matched on the bare name `inngest_flip_read_token` after stripping comments, allowed only once, as the output declaration in `inngest-flip-read-token.tf`, because a dotted pattern misses the bracket spelling; the bracket spelling is a second RED case beside 9g. Residual: a root that passes the whole `outputs` object on, or builds the name at run time, still escapes a name match. |
| O1 `--stage verify` | operator (production-mutating) | Run on the owner's go and recorded on #12158, 2026-12-22T21:25:10Z (`equal`, `confirmed`). A re-run after expiry (2026-12-23T21:24:45Z) or a void needs a new typed go (plan G2). |
| O2 Doppler token-name listing | operator (production-mutating) | Waits for the owner's typed go (plan G3). |
| O3 Merge of PR #14562 | operator (production-mutating) | Waits for the owner's typed go with the exact command (plan G5). The merge deletes a live secret. |
| O4 Rehearsal dispatch | operator (production-mutating) | Waits for the owner's typed go (plan G7). |
| O6 Any revert, re-seed or key delete after the merge | operator (production-mutating) | Each needs its own typed go (plan Rollback). |
| O5 Priority and date of #14331 | operator (priority) | Not decided here; the plan asks the owner alongside the merge go. That issue says it lands before the next Inngest host replace. The CPO recommends p1, dated near the arm-token work. |
