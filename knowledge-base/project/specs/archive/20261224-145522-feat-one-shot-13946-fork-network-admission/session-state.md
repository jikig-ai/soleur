# Session State

## Plan Phase
- Plan file: knowledge-base/project/plans/2026-12-24-feat-fork-network-admission-scoped-mint-plan.md
- Status: complete
- run_health_dir: .soleur/runs/feat-one-shot-13946-fork-network-admission-20261224T100053Z

### Errors
- One of three dev fixture mint requests lost its connection before replying; any token minted there was not revoked (read-only, one public repository, expires within an hour).
- deepen-plan used one panel of seven for plan review and deepening.
- No committed copy of the CLO L9b result; the record cites the session.

### Decisions
- No fallback read; check runs last in the refuse chain. Policy refusal: stage repository-fork-network, no page. Missing or wrong-typed field: repository-fork-fields-missing under mint-failed, pages.
- One CPO-approved notice, State B only.
- CLO: github-app.ts outside the re-screen trigger paths; the actual diff still needs CLO confirmation before ready.
- New blocker before the prd flag: one brokered dev session on a private organization repository must be admitted.

### Components Invoked
- soleur:plan, soleur:deepen-plan; cto, cpo, clo, copywriter, spec-flow-analyzer and five review agents.

## Operator Constraints

- constraint: FLAG_CREDENTIAL_BROKER stays 0 in dev and prd, no org setting, App install or Doppler change.
- constraint: 13946 other flag-on blockers remain.
- constraint: Name no private repository in the PR, logs or issue, use counts.
- constraint: The root checkout has unrelated uncommitted files, leave them alone and work in a fresh worktree from origin main.

## Run Health

run_health_dir: .soleur/runs/feat-one-shot-13946-fork-network-admission-20261224T100053Z
cto_spawns=1

## Work Evidence

- Red before the code: 31 new rows failed, 375 passed. All 18 mutations (the plan's 1-10 with their sub-cases) turned their named row red; sources restored byte for byte.
- Fix round: 3 rows red before the dispatcher change. 5 further mutations killed (seam stage collapsed, only the first private repository judged, `forks_count === 1`, visibility line not swapped, merged catch without `scope-empty`).

## Review Ledger (panel at 4217fe13f1, 14 seats: P1 0)

| defect key | seats | disposition |
|---|---|---|
| "GitHub's reply changed" stated as the only cause of a missing field | architecture, simplicity, code-quality, data-integrity | fixed: ADR, runbook, code and test comments |
| Public repository with missing fields admitted, text says refused | git-history, security, typescript, data-integrity | fixed: text scoped to repositories not explicitly public |
| Refusal notice offers dead read tools, silent on unpushable work, no personal-account caveat | user-impact, agent-native | fixed: CPO REVIEW-5 |
| Environment mirror treated as the off switch | user-impact | fixed: plan, ADR, AC10 |
| Impact section omits known failure modes | user-impact | fixed: plan |
| ADR omits unscoped tokens outside the check | architecture, security, structural | fixed: residual 6, #13946 State C line |
| Runbook cannot get from the event to the repository | code-quality, user-impact | fixed: lookup added |
| Seam stage wire unpinned | test-design | fixed: b1-seam row |
| "Every repository" row proves less than its name | test-design | fixed: row added, old row renamed |
| Cited run has no committed record | git-history | fixed: run confirmed on GitHub, #13946 comment linked |
| Prompt keeps the retry promise when the forwarder also fails; visibility line contradicts the refusal | agent-native | fixed: dispatcher, with rows |
| Runbook lists, revoke wording, repeat count; stale comments; row names; fixture value; exact non-alerted set; duplicate rows and catch lines; ADR repetition and layer choice; requested-versus-returned residual | pattern, code-quality, performance, security, test-design, typescript, simplicity, architecture | fixed |
| Negative or fractional `forks_count` refuses under the non-paging reason | security | not changed: it still refuses, and GitHub returns a count |
| Sentry stage list written out in several comments | simplicity | not changed: predates this PR |
| No test ties the notice's three conditions, or the runbook's log line, to the code | pattern | not changed: the mint rows pin the conditions and the log text separately |

dedup: 57 raw (12 findings files) -> 15 rows; the "fixed" row before the last three groups the small wording and test items

### Fix round 1 seats at ae536f9c9b (13 seats: P1 0, P2 2)

| defect key | seats | disposition |
|---|---|---|
| Plan's discoverability command broken by the merged catch | pattern | fixed (P2) |
| Planner dispositions overwritten by the CTO rulings | git-history | fixed: restored beside them (P2) |
| Runbook lookup: creation-time repository, session not read-only, no route to the conversation id, unlogged reply | security, code-quality, data-integrity, performance, simplicity | fixed; query run read-only on prd with a non-existent id, rc 0 |
| Old wording left in the plan, two older runbook lines and one comment | pattern, architecture, simplicity, code-quality, data-integrity, user-impact, agent-native | fixed |
| ADR residual 6, item 1 and the alternatives row overstated | architecture, simplicity | fixed |
| Seam row generation unseeded, reset outside `beforeEach`, untyped stage and reason | test-design, typescript, simplicity | fixed; `brokerRow.chain` literals not changed: a renamed stage fails to compile in the server |
| CLO item 1 says the check covers every repository (GH-1) | git-history | not changed: the note under the list corrects it, and the CLO's own text is not edited |
| #13946 text must land before the merge (ARCH-4) | architecture | open: task 5.1 |
| Held-files line and fork notice give different reasons for a missing push (AN-6) | agent-native | not changed: both say the push fails now, and it needs held files, no push tool and this refusal together |
| Live section replaces only statements "in this prompt" (AN-3, second half) | agent-native | not changed: predates this PR, and replay of an old notice is unverified |

### Verification seat at c93dbb5dc4 (P1 0, P2 1, P3 3)

| defect key | disposition |
|---|---|
| V-1 runbook states an unmeasured cause for a `null` `allow_forking` | fixed (P2) |
| V-2 missing-field exception gives two opposite instructions for a prd page | fixed; regraded P1 by the lead (two instructions for one state) |
| V-3 lookup finds the newest refusal in prd only, unsaid | fixed |
| V-4 plan impact section still required a Flagsmith override | fixed |

A fix after the verification pass, so it escalates: `fix-round-cap: escalate escalations=0 cap=2`.

### Escalated panel at 8f300bb0e2 (9 of 9 seats: P1 0, P2 3)

| defect key | seats | disposition |
|---|---|---|
| Missing-field exception: "fix the check" when the reply did not change, rollback not excluded, public repository without `private` left out | security (P2), user-impact, agent-native, architecture, code-quality, pattern | fixed at the class: the branches are cut to one instruction for every state |
| Lookup: production only, unsaid; time mismatch, no row, empty URL and workspace switch without a next step; missing credential wrapper | git-history (P2), pattern, data-integrity, performance, security, agent-native, code-quality | fixed: labelled production, and the text says the lookup only explains a refusal that needs no step |
| Planner dispositions overwritten by `29d6db3538` | git-history (P2) | already repaired in `c93dbb5dc4`; this seat checked the three restored texts verbatim |
| Plan: one cause for a missing field; AC9 under "Post-merge" | pattern, architecture | fixed |
| `issue-13946-update.md` draft and `tasks.md` 5.1, 5.2 reworded | git-history | not changed: an unposted draft and an open task list, not dated records; the lead confirmed run 51468034918 on GitHub |

Production role check (data-integrity's open question): the role bypasses row-level security and the join returns rows, so no row
means no such conversation. Read-only, no row contents read.

### Second escalated panel at 945490be51 (9 of 9 seats: P1 0, P2 0, P3 16)

| defect key | seats | disposition |
|---|---|---|
| "The Action above does not apply" also drops "resolve the Sentry issue; never archive it" | 8 of 9 | filed on #13946 (PR 2 line); the runbook's opening section still states the rule for every issue |
| Exception no longer points to the lookup, says the field is unlogged, or names our own schema change as a cause | user-impact, architecture, code-quality | filed on #13946 (PR 2 line) |
| Lookup: newest event only, time match, `extra` path, `--redact` | git-history, security | filed on #13946 (PR 2 line) |
| Plan edited in place | git-history | not changed: the plan is new on this branch |

CLO confirmation at the same head: confirmed with conditions, recorded in `decision-challenges.md`.

### Affected gate at 945490be51: 2 unit failures, stopped after that

- `test/cc-github-read-prompt.test.ts` pins the shape of the block that appends the read-tools text. `ae536f9c9b` put a line inside it, and the lead's own test list did not include that file. Fixed by moving the logic, no behaviour change.
- `test/git-auth.test.ts` failed on this machine only: a review seat had left a file at `/tmp/x`, the path that test uses as a folder. File removed.

### Post-cap verification seat at 577a8e7812 (1 of 1 seat: P1 0, P2 1, P3 2)

| defect key | disposition |
|---|---|
| CAP1-1 the CLO record did not cover the later server change (P2) | fixed: the CLO confirmed it at `577a8e7812` and the record says so |
| CAP1-2 "check live" line did not say it blocks a dev flag-on | fixed: it completes a CLO condition |
| CAP1-3 two older lines still state the ruling the CLO corrected | fixed: the CLO asked for it before ready |

These are record edits the CLO ordered. No code changed after `577a8e7812`.
