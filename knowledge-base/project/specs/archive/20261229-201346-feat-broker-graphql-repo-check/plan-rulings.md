# Plan rulings for #14892 (2026-12-28)

Written by the CTO, CPO and CLO agents at plan review, unchanged. Where they differ from the plan, the plan's `Review decisions` section says which one holds. The CPO's texts are drafts: the final ones go back to the CPO and then to the copywriter.

## CTO

### Ruling: broker GraphQL plan (#14892)

I changed no files. I ran read-only GitHub queries, which settled question 5 and changed question 4.

#### Rulings

##### 1. `followRenames: false`

**Decision:** Always add it.

**Reason:**
- A session that starts with an old name gets no chain at all. The mint compares the name GitHub returns with the session's list and refuses with `repository-outside-allowlist` (`mintScopedInstallationToken` in `server/github-app.ts`).
- So the difference between GraphQL and REST only appears when a repository is renamed during a session. Failing closed is right there, and the next session needs the stored name corrected anyway.

**Rejected:** following renames and checking the returned name, because the hook decides before GitHub answers.

**Plan edit:** Say in Risks that this affects mid-session renames only. Add no agent text for it.

##### 2. Spelling of the address in `resource(url:)`

**Decision:** Keep the plan's rule, but match ASCII only.
- The whole string must be `https://github.com/<owner>/<repo>/(issues|pull)/<number>`, with scheme and host in exactly that lower-case form.
- The number has no leading zero, and no query, fragment or trailing slash is allowed.
- Check the characters before changing case. Compare only owner and repository without regard to case.
- Apply the same ASCII check to `repository(owner:, name:)`.

**Reason:**
- `"\u212a".toLowerCase()` (the Kelvin sign) is `"k"` in JavaScript, and GitHub's `repository()` accepted that character as a "k" too. I found no exploit, but ASCII-only means the two sides never have to agree on Unicode.
- gh sends back the address GitHub returned, so its later pages keep the right spelling. Only a hand-typed address in the wrong case returns null.

**Plan edit:** Add the pattern to step 5 of the check. Add test cases for the Kelvin sign, a leading zero, `#fragment` and an upper-case host.

##### 3. Limits

**Decision:** Tighten them to a 16 KiB body, 2,000 tokens, depth 24, and 2,000 fields after fragments are expanded.

**Reason:**
- The chain peak in three recent CI runs was 173,832 to 180,288 kB, so about 82,000 kB is left.
- The plan's own table lists 90 MB for repeated 15 KB queries, which would exceed the budget. The proposed limits admit that load.
- gh needs at most 1,695 bytes and 350 tokens, so the new limits still leave more than five times the room.

**Plan edit:**
- `rss-budget` must run after a burst of at least 50 queries at the limit, not only after gh's queries.
- If that burst exceeds the budget, lower the limits, not the budget.
- If a captured gh query needs more than 1,000 tokens, raise the token limit to twice that query and rerun the burst.

##### 4. The private target in PR 3

**Decision:** No dispatch input. Write `jikig-ai/operator-digest` into the script as a constant.

**Reason:**
- That private repository's name is already public: it appears in 26 files on `main`, ADR-057 and ADR-340 among them. A constant is repeatable and needs no masking.
- The input approach rests on nobody ever printing the value, in a public log.

**Plan edit:**
- Remove the input, the event-file read and the masking.
- Keep the fixed output of check names with `pass`, `fail` or `inconclusive`. Never print response bodies, titles or counts.
- Correct TR5 and acceptance criterion 10 to "no private repository's content, and no private name that is not already public".
- Add two controls: the token reads its own repository, and it reads an unrelated public one. Otherwise a broken token passes check 2.
- Run the job only on `workflow_dispatch`, from PR 3's branch before it merges.

##### 5. The transferred issue

**Decision:** Do not create, transfer or delete an issue for this. The question is answered: neither form follows a transfer.

**Evidence:** I measured this today with the developer's login. REST redirects all four issues below, while `repository.issue(number:)` and `resource(url:)` both return null.

| Old issue | Now at |
|---|---|
| `microsoft/vscode-copilot-release#9023` | `microsoft/vscode#282823` |
| `microsoft/vscode-copilot-release#8427` | `microsoft/vscode#253549` |
| `microsoft/vscode-python#15083` | `microsoft/vscode-jupyter#4289` |
| `microsoft/vscode-python#16245` | `microsoft/pylance-release#1287` |

As a control, `microsoft/vscode#282823` resolves at its new address in both forms.

**Plan edit:**
- Record the table and close the open question. PR 3 repeats `vscode-python#15083` with the workflow token.
- The condition in decision 11 does not fire. The CLO confirms that in PR 4's attestation.

**A gap this exposed:** TR5 check 2 also needs an own issue linked to a private one. I found no parent, sub-issue or blocking link between `operator-digest` and any other repository. As written, the check would be `inconclusive`, which the plan counts as a failure, so PR 4 would stop.
- File one synthetic issue in each repository, link them as parent and sub-issue, run the check, then close both.
- The titles must contain no real content.

##### 6. gh from the release `.deb`

**Decision:** Accept a failed build during a github.com outage. Add no fallback.

**Reason:**
- The 17-hour block described in the Dockerfile came from a version ageing out of the apt repository. A release file does not age out.
- The image already needs a github.com release file for OpenCode, and the build itself runs on GitHub Actions.
- A fallback would break the guarantee that the image holds the named bytes.
- GitHub's own digest for the `.deb` matches the plan's sha256.

**Plan edit:**
- Use `curl --proto '=https' --retry 5 --retry-all-errors` with a time limit, and an error line that names gh.
- Correct "the daily image scan reports a stale gh". That scan is Grype: it reports known vulnerabilities, not age. Whether it recognises this gh package is `unverified`; check it once after PR 1 deploys.

##### 7. Draft PR #14894

**Decision:** Keep it open for PR 4, with the brainstorm, spec and plan. PRs 1 to 3 branch from `main`.

**Reason:** The plan can still change with PR 3's result, and archiving it earlier would split the record.

**Plan edit:**
- PRs 1 to 3 link the plan by commit permalink, because the path does not exist on `main`.
- Move the learning (`d2c56e4be4`) and the `plan-sharp-edges.md` line (`6a189bf398`) into PR 1. They are finished and do not depend on the gate.
- PRs 1, 3 and 4 all edit `egress-chain-measure.yml`. Merge PR 1 before PR 3.

#### Findings, by importance

1. **PR 4's file list misses two files that will fail CI.**
   - `test/credential-broker/conformance/verdict-freeze.test.ts` freezes rows 5, 17 and 54f as `graphql-refused` with no subreason. Each new subreason needs an entry in its change list, which the CLO also reads.
   - `.github/workflows/egress-chain-measure.yml`: `session-rows` has only `contents: read`. `pc-graphql-reads` also needs `issues`, `pull-requests`, `checks` and `actions`, all read. Update the comment there that calls `contents: read` the whole grant.

2. **A gh update will cost more than the plan says.** gh has had 11 releases since 1 September.
   - Update only for a security fix or a needed feature, and write that rule beside `ARG GH_VERSION`.
   - Each update means two constants, new captures and perhaps new table entries. Make the capture script one command, and have the version test print that command when it fails.

3. **The expected queries should live in one place.** The plan has the session-row stub compare each request with the full rewritten query, so any printer or gh change breaks both unit tests and rows.
   - Keep exact comparison in `graphql-read.test.ts`.
   - In the stub, check only the properties: no real node id, `followRenames: false` present, own repository only.

4. **Keep the field table small.** Start it from the captured queries, not from GitHub's documentation. Add a test that fails when a table entry is used by no fixture, unless a comment gives the reason. Without that, the table only grows, and each extra field is extra reach.

5. **CI time is acceptable, but new flakiness is the risk.**
   - The workflow ran about 195 times in the past week. Recent runs took 6 to 8 minutes for `runner-build` and about 4 for `session-rows`.
   - Keep the case with more than 100 checks on the stub. On real GitHub, run each command once in its default form.
   - Choose the pull request at run time, because a hard-coded one can lose its checks.

6. **Five refusal subreasons are justified**, because each gives the agent a different next step. Do not add more for individual limits; `graphql-form` covers them.

7. **What I would cut:** PR 3's private-target input and masking, its issue transfer, and its run on every pull request. That makes PR 3 clearly smaller than its 400-line estimate. The Cloudflare refusal is worth keeping, because without it that adapter would send the client's own bytes.

**Still unverified:**
- What the workflow token and the App token can reach. PR 3 and #13946 measure these.
- Whether the 90 MB figure was taken under the hook's 128 MB heap limit. The burst row settles it.

## CPO

#### 1. Decision: sign-off with conditions

Work may start on PRs 1, 2 and 3 now. PR 4's policy code waits for the PR 3 gate, as planned. I do not reopen the owner's choice to build all four.

**Why I sign off:**
- The broker is off everywhere, so no user is exposed at merge.
- PR 2 closes the biggest founder gap.
- The refusal design follows my earlier rulings (Key Decisions 4, 7 and 8).

| Area | Status |
|---|---|
| Product stage | Building. `business-validation.md` verdict is still "Hypothesis, validate with 3 to 5 Segment B design partners" |
| Issue #14892 | Open, Phase 4 |
| #13618 | Open. Its copywriter box is ticked, but these new texts need a new sign-off |

**Conditions**

| # | Condition | Blocks | Risk |
|---|---|---|---|
| C1 | Pass the pull request description from a file: `-F body=@<file>`. The plan's `-f body="<text>"` is unsafe. I ran it against a local stub: the shell executed the text between backticks and replaced it in the description. Markdown descriptions often contain backticks. | PR 2 | High |
| C2 | PR 3 records whether GitHub adds an `errors` entry for a hidden linked item, or only a null. gh 2.108.0 turns any `errors` entry into a command failure, except in a few cases such as project cards. That would break "a private linked item never blocks the own issue". Add a stub row for it. If an entry does appear, the design comes back to me and the CTO. | PR 4 code | High |
| C3 | The gate needs an outcome for check 1 and for the `statuses` check; it has neither today. **Check 1 fails:** that command leaves the promised list, and the acceptance criteria and texts change. **Commit statuses are missing:** the checks bullet in section 4 ships. | PR 4 code | High |
| C4 | Correct the search trigger list. In gh 2.108.0, `gh pr list` also uses search for `--author` and `--assignee`, and `gh issue list` also does for `--type`. The brainstorm and plan omit these. | PR 4 texts | Medium |
| C5 | Add a sixth text: `graphql-refused` with no subreason, or an unknown one. Reuse the `graphql-form` text. Today's text ("can't be used, for reads or for writes") becomes false. | PR 4 | Medium |
| C6 | PR 2 step 3 must not edit prompts that broker-off sessions share. `routine-authoring-directive.ts` says to use `gh pr create`, which is still right with the broker off. Override it in the live prompt only. | PR 2 | Medium |
| C7 | Replace the User-Brand Impact bullets (section 2). | Before PR 2 ships | Medium |
| C8 | The final texts come back to me, then go to the copywriter. | PRs 2 and 4 | Low |

#### 2. User-Brand Impact

The threshold is right. The section names the two main harms, but not fully:
- It dropped the consequence that the brainstorm had: the owner approves a change based on incomplete data.
- It does not say who the wrong reader is.
- It does not cover a false "pull request opened".

Proposed replacement:

- **If this lands broken, the user experiences:**
  - The agent reports a cut-off list, missing links or missing check results as complete, and the owner merges or approves a change on it.
  - The agent says a pull request is open when it is not.
  - The pull request text differs from what the agent meant.
  - `gh pr view` or `gh issue view` fails on the dashboard chat page.
- **If this leaks, the user's private repository content is exposed via:** a GraphQL answer from a repository outside the session. The agent puts it in the chat, where workspace members without access to that repository can read it, or in a pull request or comment on a public repository, where anyone can.

#### 3. PR 2 wording

Use one shared constant for the command, so that the refusal text, the prompt and the row cannot differ.

**`OPEN_PR`**

```text
To open a pull request, push the branch first. Then write the description to a file and run `gh api -X POST repos/{owner}/{repo}/pulls -f title='<title>' -f head=<branch> -f base=<base> -F body=@<file> --jq .html_url`. The workspace Owner must approve it. If the Owner does not approve it, the user can open it on GitHub for the pushed branch.
```

**Live-prompt bullet**

```text
- To open a pull request, push the branch first. Then write the description to a file, do not commit that file, and run `gh api -X POST repos/{owner}/{repo}/pulls -f title='<title>' -f head=<branch> -f base=<base> -F body=@<file> --jq .html_url`. Add `-F draft=true` for a draft. Keep the single quotes around the title. The push and the pull request each need their own approval from the workspace Owner. The first run opens no pull request: it shows the Owner a card. Tell the user the card is waiting, and stop. After the Owner approves, run the exact same command once more, and do not change the file before that. The pull request is open only if the command prints its address: give that address to the user. If you get an error or no answer, read the open pull requests before you try again. If the Owner denies it, do not ask again: the user can open it on GitHub for the pushed branch.
```

**Two more edits in the same prompt:**
- Delete the last sentence of the present GraphQL bullet ("To open a pull request, tell the user to open it on GitHub...").
- In the first paragraph, change "any earlier example that uses `gh issue view`" to "any earlier example that uses `gh issue view` or `gh pr create`".

#### 4. PR 4 wording

`{NOT_USED}` is the existing sentence "The Owner's GitHub access was not used for this request." `{OPEN_PR}` is the text above. `{COMMENT}` and `{OTHER}` are new shared constants. All four are code constants, not request data.

**`{COMMENT}`**
```text
To comment on an issue or a pull request, write the comment to a file and run `gh api -X POST repos/{owner}/{repo}/issues/<number>/comments -F body=@<file> --jq .html_url`. The Owner must approve that too.
```

**`{OTHER}`**
```text
For any other change, use a platform tool if one is in your tool list. Otherwise tell the user it can't be made from here.
```

**`graphql-write`**
```text
Changes through GitHub's GraphQL API are refused here. Commands such as `gh pr create`, `gh pr comment` and `gh issue create` use it. {NOT_USED} Do not retry it. {OPEN_PR} {COMMENT} {OTHER}
```

**`graphql-search`**
```text
This list uses GitHub's search through GraphQL, which is refused here. `gh pr list` does so with `--search`, `--label`, `--draft`, `--author` or `--assignee`. `gh issue list` does so with `--search`, `--label`, `--milestone` or `--type`. {NOT_USED} Do not retry it with these options. To filter by label, run `gh api --paginate -X GET repos/{owner}/{repo}/issues -f state=open -f labels=<label> -f per_page=100 --jq '.[] | [.number, (if .pull_request then "PR" else "issue" end), .title] | @tsv'`. For another filter, replace `-f labels=<label>` with `-f creator=<login>`, `-f assignee=<login>` or `-f milestone=<number>`. For draft pull requests, run `gh api --paginate -X GET repos/{owner}/{repo}/pulls -f state=open -f per_page=100 --jq '.[] | select(.draft) | [.number, .title] | @tsv'`. For words, list the open items without a filter and read the titles. Words in descriptions and comments are not found that way. A filtered list can leave items out. Tell the user which filter you used, and do not say the list shows everything.
```

**`graphql-repository`**
```text
This query names a GitHub repository that is not one of this conversation's own, or asks for too much about a linked item. For a linked item, only its number, title, address, state and repository can be read this way. {NOT_USED} Do not retry it through GraphQL. To read another repository, use `gh api repos/<owner>/<repo>/...` or `git clone`. They read public repositories without a credential. If the answer is 401 or 404, tell the user the repository can't be reached from this conversation; do not say it does not exist.
```

**`graphql-field`** also needs the way out for a change, because a write command may read a refused field before it sends its mutation.
```text
This query asks for something Soleur does not allow through GraphQL. {NOT_USED} Do not retry it unchanged. If you chose fields with `--json`, keep only the fields you need and retry once. Otherwise read the item with `gh api repos/{owner}/{repo}/pulls/<number>` or `gh api repos/{owner}/{repo}/issues/<number>`. For other information, use its `gh api repos/{owner}/{repo}/...` address. If you meant to make a change, do not retry it. {OPEN_PR} {COMMENT} {OTHER}
```

**`graphql-form`** (also the fallback of C5)
```text
Soleur could not check this GraphQL request: it is too large, or not in a form Soleur accepts. {NOT_USED} Do not retry it unchanged. To read this conversation's repositories, use `gh api repos/{owner}/{repo}/...` instead. If that does not give what you need, tell the user it can't be read from here.
```

**Prompt bullets that replace the GraphQL bullet**

```text
- These commands also read this conversation's repositories, without an approval: `gh pr list`, `gh pr view`, `gh pr checks`, `gh issue list`, `gh issue view`, `gh repo view` and `gh repo clone`. Outside a checkout, name the repository: add `-R <owner>/<repo>`, or for `gh repo` write `<owner>/<repo>` after the command. For any other repository these commands are refused: use `gh api` and `git clone` there.
- `gh pr list` and `gh issue list` show only open items, and at most 30. They do not say when they leave items out. Add `-L <count>` for more items and `--state all` for closed ones. If you get as many items as the limit, there can be more: raise the limit, or tell the user the list can be incomplete. `gh pr view --json files` gives at most 100 files.
- Some list filters are refused: `--search`, `--label`, `--draft`, `--author` and `--assignee` on `gh pr list`, and `--search`, `--label`, `--milestone` and `--type` on `gh issue list`. Use the `gh api` list of open issues and pull requests above, and add a filter such as `-f labels=<label>`. A filtered list can leave items out. Tell the user which filter you used, and do not say the list shows everything.
- An issue or a pull request can link to items in other repositories, such as a parent issue or a sub-issue. You see only the number, title, address, state and repository of such an item. Some links can be missing, and the output does not show that. When you report links, tell the user some can be missing. If you see none, say you see none, not that there are none.
- `--json id` on an issue or a pull request gives its address, not a GitHub node ID.
- Changes through commands such as `gh pr create`, `gh pr comment`, `gh pr merge` and `gh issue create` are refused. To open a pull request, use the command above. To comment, write the comment to a file and run `gh api -X POST repos/{owner}/{repo}/issues/<number>/comments -F body=@<file> --jq .html_url`: it needs the Owner's approval in the same way.
```

**Checks bullet**, only if PR 3 shows that commit statuses are missing or cannot be confirmed:
```text
- `gh pr checks` and `gh pr view` can leave out results that another service reports to GitHub as a commit status. Do not tell the user that all checks passed. Say which checks you see, and that the pull request page on GitHub shows the rest.
```

**First paragraph of the prompt, PR 4.** Replace its last sentence, because `gh issue view` then works:
```text
It also replaces any earlier instruction to use `gh pr create`, and any rule to pass `-R` to every `gh` command: `gh api` has no `-R`, and `gh repo` takes the name after the command.
```

**Text checks**

| Check | Result |
|---|---|
| No text calls a filtered or link list complete | Pass, read sentence by sentence. The search text and the filter, limit and link bullets each say that items can be missing |
| Printable ASCII, no braces outside backticks, no outcome words, no blocked commands | Pass in a script that copies the repository's own rules. The first-paragraph edits were not in that run |
| Nothing taken from the request | Pass. Only fixed constants |
| Commands | The pull request command's fields built the right JSON body against a local stub. The label list and the draft list ran on a public repository (the draft one with an extra output column). None ran in the session sandbox; the rows must prove that |

One existing test must change in PR 4: "a `gh` command that needs GraphQL is named only as refused or replaced". Invert it for the seven allowed commands, but keep it for the write commands.

#### 5. Product gaps in the plan

| # | Gap | Proposed fix | Size |
|---|---|---|---|
| G1 | Lists stop at 30 items without a message. I confirmed this with `gh pr list` on a public repository. The plan does not mention it. | The limit bullet above, plus a stub row with more than 30 items | Small |
| G2 | FR4 (linked items) has a test scenario but no acceptance criterion or named row. | Add both, with a hidden link in the fixture | Small |
| G3 | `gh pr create` is the likeliest refused command, but no row runs it. It sends read queries before its mutation, so its subreason is not certain. | Make it the `graphql-write` case in `sdk-graphql-refusals`, and assert that the pull request command is in the output | Small |
| G4 | The refusal table does not say which subreason covers directives, a second operation, or a wrong method or address. | Assign them to `graphql-form` | Small |
| G5 | One pull request now costs the Owner two cards, one for the push and one for the request. | Record it on #13618 for the cards-per-task figure, before flag-on | Small |
| G6 | If the PR 3 gate stops PR 4, only #14892 records it. | PR 2's texts must read correctly without PR 4. The wording above does | None |

**Not verified:** what GitHub returns for a hidden linked item with a Soleur App token, and whether commit statuses appear without the `statuses` permission. C2 and C3 depend on these.

I changed no file in the worktree.

## CLO, part 1

### CLO design ruling (TR9), plan of 2026-12-28 for #14892

**Overall: approved with required edits.** PRs 1, 2 and 3 may go ahead. PR 4 may start after PR 3's result, once the edits below are in the plan. This covers no flag-on. It is internal CLO-agent sign-off on draft material, not legal advice. I read the records, plan, spec, code and issues. I ran no tests and changed no file.

#### 1. Gate B-6 and triggers r3, r4, r8, r9, r10

**Ruling.** The design meets B-6 for reads, if PR 3 passes and conditions a to e hold. None of the five triggers fires. B-6 stays open for mutations: they are refused, and its approval-card limb is not built.

**Reason**

| Point | Finding |
|---|---|
| B-6, `followRenames: false` | Strengthens the check. Without it, a listed old name could lead to another repository. |
| B-6, own address in the client's spelling | Acceptable. Another letter case is the same repository or nothing. |
| r3 | No new field. The five new `subreason` values must join the B-4 list by name in section 19 (precedent: section 17 item 5). |
| r4 | An allowed read writes no line and no row. |
| r8 | Read literally, "vended without an approval" would cover every read. Section 19 must say that the approval limb concerns writes, and that only an operation of type `query` can pass. |
| r9 | No new key, no new dispatcher request, same process. |
| r10 and section 6 | Rewriting is part of the vend decision, as spec TR9 says. It is still the sender's own software forming the sender's own request. |

**Plan edits**

- **a. ASCII first.** Check owner and name against an ASCII-only pattern before comparing case. In Node, U+212A (Kelvin sign) lower-cases to `k`, and `/i` with `u` matches it too. Add a mutation row.
- **b. Rebuild the address** from the matched parts. Do not pass the string through.
- **c. Fix the facts table.** It says the hook "forwards the spelling that GitHub returned". The hook keeps nothing from a response; if it did, r3 would fire. Write "the client's spelling" there and in spec TR4.
- **d. Close the list of rewrites in section 19:** `followRenames: false`, `id: url`, `resource(url:)`, `pullRequestNumber`, checked values as literals, unused variables dropped. Any other added field comes back to me.
- **e. Test an old repository name through `resource(url:)`** in PR 3 and in `pc-graphql-reads`. That form has no `followRenames` argument, so the control rests on observed GitHub behaviour.

Property 6 ("only query text that the hook wrote") is true of the query text only. Client variable values still pass, so no legal text may claim more.

#### 2. Linked items

**Ruling.** Still acceptable with exactly these fields: id, number, title, address, state, and owner or repository name.

**Reason.** They are references that the own item already shows. A private item outside the token's reach must show nothing, which PR 3 check 2 proves.

**Plan edits**

- Say that the linked kind applies even when the linked item is in an own repository. It has no body, comments, author, assignees, labels or further links.
- "People give id, login and name" applies to own items only.
- Add the exception from Key Decision 3 that the plan dropped: a repository's `parent` may give the settings `gh repo clone` requests. List those fields by name.
- **Resolve a conflict on `totalCount`.** Spec TR5 item 2 stops PR 4 if a count reveals a private item; Guard 1 accepts it. My ruling:
  - A name, title, address or content of a private item stops PR 4.
  - A bare count does not. That field leaves the table, or comes back to me if gh needs it. The CTO must agree, because the gate is his.

#### 3. PR 3

**Private name as a dispatch input: approved, on conditions**

- Use a Jikigai-owned repository that holds no customer data and whose name is already public. One of the organization's private repositories is already named in this public repository; use that one.
- Give the input a neutral description and no default. Never use it in `run-name`, `concurrency`, `env:`, an `if:` or a `${{ }}` expression.
- Mask the full name, the bare name and their lower-case forms. GitHub's error text can repeat the name, so catch every exception and print only the fixed list.
- Do not run it with step or runner debug logging. The mask starts only when the job's script runs. I found no debug secret or variable set today.
- The other jobs of a dispatched run receive the same event file. Skip them when the input is set.
- Request only `id` from the private target, so a failed check brings back no content.
- I did not verify whether GitHub shows dispatch inputs anywhere else. The already-public name covers that risk.

**Test issue: approved, on conditions**

- Use synthetic text with no person, customer or private name. Treat it as permanently public: deletion does not recall notifications or third-party copies.
- Run the check before deleting, and record both issue numbers in the PR.
- Choose a label that starts no automation. Four workflows here run on issue events.
- Check 2 also needs a link from a public issue to a private one, and the plan does not say how. Put it on this test issue only.

**Gate**

- **Checks 3 and 4 conflict.** Check 3 fails on private organization data; check 4 accepts `projectItems` returning data. If it returns private project data, `projectItems` leaves the table and PR 4 does not stop.
- The CTO must then say how default `gh issue view` still works without that field.
- If check 2 or 3 fails, #14892 says only "gate failed". The detail may be an unfixed GitHub weakness, so report it to GitHub privately first.
- If an issue form follows a transfer, pull request pages can stay, provided the hook accepts only `/pull/` addresses there. Bring me the issue form with the result.

#### 4. Records

**PR 3: ADR-325 only.** Add the dated "Measured outcome" and a marker at "inferred from GitHub's token model, not measured" in Consequences. The App token's reach stays "inferred". No DPIA, notice, register or posture change.

**PR 4** ("missed" means not in the plan's PR 4 files or steps, or in TR9)

| Record | Change | In plan? |
|---|---|---|
| DPIA memo | Section 19 and a frontmatter key `addendum_<date>_14892` | Section yes, key missed |
| Memo section 2, injector and hook rows | Marker: the hook returns a rewritten GraphQL body, and the injector sends it | **Missed** |
| Memo section 6, Q-1 | Marker: the re-derived question must say that the proxy rewrites the query | **Missed** |
| B-6 | Marker: met for queries; mutations stay refused | Yes |
| B-10 | Marker on the PR-3e marker's "paths of the session's own repositories only" | Yes |
| R2 | Marker on "the GraphQL refusal (B-6)" | Yes |
| Section 15 item 10 | Marker on the PR-3e marker: the paths, and "the repository bound is...". Two controls on `/graphql`, not three | Yes |
| Section 16 item 4, section 17 item 8, section 18 item 11 | Version markers to `b11-v4` | **Missed** |
| Section 18 items 1 and 3 | Markers: GraphQL refused; what gets the credential | Yes |
| Section 18 item 2 | **No marker.** Its sentences stay true | Remove from TR9 |
| Notice 1.1 "Send with the token" | Rewriting, and an address shown as `id` | Yes |
| Notice 1.1 "Refuse" and "Which repositories get the token" | "including GraphQL" and "once Gate B-6 is satisfied" become wrong | **Missed** |
| Notice 1.2 | Heading, item 1 (rewritten query in memory), item 2 ("refused until Gate B-6 repository resolution is implemented") | **Missed** |
| Notice, rest | Title, every current-version token, revision history. Section 1.3 stays byte-identical | Partly |
| Register PA-43 | Four version markers: scope note, (b), (g), Register Maintenance item 20. PA-2, PA-8, PA-37 and PA-38 wait for B-8 | Yes |
| LIA | New section 10, re-read note | In TR9, **missing from the plan's files** |
| `compliance-posture.md` | Dated comment, and a marker in the PA-43 row | **Missed** |
| Attestations PR-3b1, PR-3b2, PR-3c, PR-3e | `later_review` pointers; their triggers fire on this merge | **Missed** |
| ADR-325 | Markers at the R38 bullet, "Reads vend without a row", "GraphQL stays refused" (PR-3b2), PR-3e items 1, 3 and 12 | Partly |

- **Section 19 "Owed" item:**
  - Section 12's draft wording and Q-1 are re-derived before use.
  - B-8 covers this change.
  - B-2 measures the versions deployed after PR 4.
  - The App-token measurement is done before any flag-on, dev included.
- **Comments at merge:**
  - #13946: the owed items, and `b11-v4` in place of `b11-v3`.
  - #9853: the counsel pack `2026-12-26-d7-02b-french-counsel-retention-pack.md` says all GraphQL is refused. Correct that before it is sent.
- **No change (gate A-4):** `docs/legal/`, its mirror, the SHA pins, `TC_VERSION`, the toggle copy, and DPA item 18.

**The attestation on the final head must check**

1. Each sentence of section 19 and `b11-v4` against `rewriteGraphqlRead`, the field table, `secretsPathRules` and `handler.ts`, cited by symbol.
2. The linked kind's fields equal the list in question 2, and the rewrites equal the list in 1d.
3. The five subreasons match in code, memo and agent text. No parser error, name or address reaches a log.
4. PR 3's result is in ADR-325, dated before the policy code.
5. All three mutation matrices were run, and `egress-chain-measure.yml` is green on that head, with the iron-proxy version named.
6. The flag reads 0 in dev and prd, there is no Flagsmith override, and the PA-43 tables are empty.
7. Every marker stands under the sentence it supersedes, and the A-4 paths have no diff.
8. The MIT notice of `graphql` is kept, since the hook inlines it.

The attestation names the head it read. The commit that adds it and the four pointers needs no new attestation.

#### 5. PR 2

**Ruling.** No record change.

**Reason.** Memo section 17 and notice section 1.2 already cover this endpoint, its stored text, its readers and its 30 days. The PR refuses nothing less and logs nothing more, so no earlier attestation re-opens.

**Plan edit.** None. If PR 2 adds an endpoint, a body member or a card field, it comes back to me.

#### Further findings, by importance

1. **gh sends usage data to GitHub.** Pseudonymous telemetry started in 2.91.0, so the current pin (2.96.0) already includes it. `agent-env.ts` sets only `DISABLE_TELEMETRY`; gh reads `GH_TELEMETRY` or `DO_NOT_TRACK`, and neither appears under `apps/`, `plugins/` or `.github/`. Set `GH_TELEMETRY=false` in the agent environment, in PR 1 or a separate small PR. I did not check whether the sandbox lets the data out.
2. **Subreason count.** The Observability section says three subreasons; the refusal table has five. Section 19 must match the code.
3. **Dates.** The notice and its history entry carry the UTC day of the merge.

## CLO, part 2

### Changes to the CLO ruling on the plan as amended

My ruling above stands except for what follows. **Overall: still approved with required edits.** I changed no file.

#### Answers to the six points

**1. Transferred issues: Key Decision 11 is met, subject to PR 3's repeat.**
- I repeated the read for vscode-python 15083. `issue`, `issueOrPullRequest` and `resource(url:)` all return null.
- PR 3 repeats all three forms with the workflow token, with the new address as control. If one follows, that form is refused and comes back to me.
- **Withdrawn:** my conditions on transferring and deleting a test issue, and the `/pull/`-only fallback.

**2. Private target as a constant: approved.** The name is already in 26 files on main.
- **Withdrawn:** my conditions on the dispatch input, masking, debug logging and the other jobs.
- **Kept:** the confirmation just before the run that the target exists, catching every exception, and fixed output.
- **Kept, now mandatory:** ask that repository directly only for `id`. It is a real private repository, and I did not check its content.
- **New:** for `owner{repositories}`, ask only for a count of private repositories. A list of names could return private names that are not public.

**3. Synthetic linked issues: acceptable, on conditions.**
- Titles and bodies hold only a fixed synthetic marker, with no person, customer or digest content, and no label that starts automation.
- One pair tests one direction only. Use one public issue with a private parent and a private sub-issue, so that `parent`, the `subIssues` nodes and `totalCount` are all measured. Test `blockedBy` and `blocking` on the same issue.
- For these links the script may request the reference fields, because their content is synthetic.
- After the run, remove the links, then close the issues. Treat the public one as permanently public.
- Before the run, view the public issue signed out. If it shows anything of the private one beyond the repository's name, remove the link and tell me.

**4. Extra fields**

| Field | Ruling |
|---|---|
| Fork `parent`: databaseId, sshUrl, description, hasIssuesEnabled, hasWikiEnabled, viewerPermission, defaultBranchRef name | Accepted, only under an own repository's `parent`, one level deep. These are repository settings. Private repositories in a fork network already get no token. |
| People: databaseId | Accepted on own items only. It is a public account number, and `id` already identifies the same account. |
| Requested team: name, slug, organization login | Accepted on own pull requests only. No members, description or other team field. It does not count as a failure of check 3. |
| `autoMergeRequest.authorEmail` | **Not accepted. The hook removes the field from the forwarded query.** |

- **Why the email goes:** `gh pr view` requests it by default, but its output code uses only the login and merge method, so the command does not need it (Art. 5(1)(c) GDPR).
- This removal joins the closed list of rewrites in 1d. The hook must not put another value in its place.
- With `--json autoMergeRequest` the email will be missing or empty. ADR-325 and the agent text must say that Soleur leaves it out.
- No `email` field is allowed anywhere in the table. `--json commits` asks for author emails, so it is refused as `graphql-field` with its REST replacement.

**5. Reused repository name: recording it is enough for state B.** Record it in ADR-325 and as a named residual in section 19, with these facts:
- The hook checks the name. The token is bound to the repository's id.
- The exposure is limited to public content that anyone can read without a credential.
- It ends with the chain, which is disposed before the token expires (at most 60 minutes after the mint).
- State C's DPIA looks at it again.

Two plan texts become false and must change:
- The test scenario "a session repository was renamed and its old name reused → GitHub answers 'not found', never the other repository".
- Guard 1's property, which must say "by name".

`followRenames: false` still covers a rename without reuse.

**6. Project cards: the proposal is accepted, on conditions.** It replaces my earlier "the field leaves the table".
- **The measurement needs a real target:** an own issue that is on a private organization project, confirmed beforehand. Otherwise the result is `inconclusive`. I could not check the board's visibility, because the login here lacks `read:project`.
- **If GitHub returns an error that gh ignores:** the field stays. The App token is measured again before any flag-on.
- **If it returns private project data:** the hook refuses it, and PR 4 goes on.
  - gh ignores an error that contains "Resource not accessible by". The text may contain those words, but it must be true and must say that it comes from Soleur, not GitHub.
  - The CTO confirms that gh ignores it as a hook refusal, with a session row.
  - The agent text says that project cards are not shown, so the agent never reports that there are none.
  - Each ordinary view would then write a refusal line, kept 90 days in Better Stack. This does not fire r4, but section 19 and notice section 1.2 item 3 must say it. Dropping the line instead needs a new ruling from me (PR-3e attestation, trigger 5).

#### What this changes in the records (question 4)

- **Section 19 also lists** the fields accepted in point 4, the removal of `authorEmail`, the reused-name residual and the `projectItems` result.
- **Notice 1.1 "Send with the token"** also says that Soleur can leave out a field, such as an email address.
- **The attestation also checks** that no `email` field is in the table, that `authorEmail` never reaches GitHub, and that the `parent`, people and team fields equal the lists above.
- **PR 3** still changes ADR-325 only. Its measured outcome adds the transfer result, the link results and the `projectItems` result.

Questions 2 (linked items, `totalCount` included) and 5 (PR 2) are unchanged, and so are the further findings.

## CLO, part 3 (2026-12-29): the closed list of rewrites is confirmed

Asked before the code of PR 4, as part 1 item 1d requires. The list below replaces 1d and is closed again. Internal CLO-agent sign-off on draft
material, not external legal advice.

#### The list

| Item | Ruling |
|---|---|
| 1. `followRenames: false` | **Confirmed** on the root `repository`. The literals keep the client's spelling. |
| 2. `id: url` | **Amended:** only `id` directly on an own issue or pull request. Ids of comments, reviews, labels, people and linked items stay GitHub's own. No record may say that no GitHub id passes. |
| 3. `resource(url:)` | **Amended:** the response name is the client's alias, or `node` if there is none. The address is a literal. |
| 4. `pullRequestNumber` | **Amended:** the enclosing `node` must be a `/pull/` address. The number is a literal from that checked address. Without such a `node`, or if the two differ, refuse as `graphql-field`. |
| 5. `authorEmail` | **Confirmed**, only under `autoMergeRequest`. An `email` field anywhere else is refused, not left out. |
| 6. Sub-issue counts | **Amended:** leave out `totalCount` directly under `subIssues`, and the whole field `subIssuesSummary`, on own issues, under any alias or fragment. The agent text becomes: "In these commands Soleur leaves out sub-issue counts; a 0 or blank does not mean there are none." |
| 7. Unused variables | **Amended:** drop both the definition and the value. A variable that is still used keeps its type and its default. |
| 8. New document | **Amended**, below. |

The text of item 6 changes because GitHub's REST answer for an issue also has `sub_issues_summary` and `issue_dependencies_summary`, and the
`graphql-field` text sends the agent there.

Item 8, exact wording:

- Fragments are expanded in place, and no fragment definition is sent.
- Written as literals: `owner`, `name`, the address, the pull request number and the type name in `__type(name:)`. If a checked value comes from a
  variable's default, the default is what gets checked.
- The envelope holds `query` and `variables`, and nothing else. `variables` may be empty or absent.
- `operationName` is accepted if it is absent, null or equal to the name of the one operation. Otherwise refuse as `graphql-form`. It is never
  forwarded.
- If leaving out a field empties any selection set, inline fragments included, refuse the whole request as `graphql-field`. Never add a field to
  fill it.
- The operation name, aliases, variable names, and unchecked arguments and variable values may stay the client's.

#### Points a to d

- **a. Confirmed.** The counts of `blockedBy` and `blocking` stay. If the App run in #13946 shows a count above 0 for a hidden item, both are left
  out in the same way as item 6, before any flag-on. That is approved now. The agent text and section 19 then name them too.
- **b. Confirmed, with an addition.** `projectItems` is refused wherever it appears, so it is not on this list. The refusal also raises a Sentry
  warning, at most one per reason and subreason in 10 minutes; section 19 and the notice count it too. A session row must show that the injector
  logs a refusal at warn before section 19 says so. If its text gets its own subreason, section 19 names that value under B-4.
- **c. Confirmed.** `closingIssuesReferences`, `closedByPullRequestsReferences` and `templateRepository` are out of the table. A query that asks for
  one is refused as `graphql-field`, not trimmed. The CPO's confirmation is due before the merge.
- **d. Amended.** `headRepository` gives `id`, `name`, `nameWithOwner` and owner. **`headRepositoryOwner` was missing** from the plan, ADR-325 and
  #13946: gh asks for it by default in `gh pr list`, `view`, `checks` and `checkout`. It may stay with `id`, `login` and `name` only, as "not
  measured". #13946 measures it with the other three, or it leaves the table before any flag-on, dev included.

#### Conditions on the code

1. Only items 5 and 6 are left out silently. Everything else outside the table is refused.
2. Tests must fail when: a field from item 5 or 6 is forwarded, also under an alias or in a fragment; an emptied selection set is sent; a different
   `operationName` passes; a variable's default is lost, or is used unchecked; `isRequired` takes a number from another address.
3. `headRepositoryOwner` goes into the plan, the ADR-325 amendment and #13946 in PR 4.
4. The attestation on the final head compares `rewriteGraphqlRead` and the field table with this list. Any further rewrite, omission or added field
   comes back to the CLO first.

#### Section 19 of the DPIA memo, the sentence on the list

> Before a GraphQL read is sent with the credential, the hook writes a new query and changes only this: it adds `followRenames: false`; writes checked
> names, addresses, pull request numbers and type names as literals; replaces `id` on an own issue or pull request by its address, `node(id:)` by
> `resource(url:)` and `pullRequestId` by `pullRequestNumber`; leaves out `autoMergeRequest.authorEmail`, `subIssues.totalCount` and
> `subIssuesSummary`; expands fragments; and drops unused variables and `operationName`. Client-chosen names and other argument and variable values can
> still pass, the omissions apply to GraphQL only (GitHub's REST answer for an issue still holds a sub-issue count), and a request that an omission
> would leave with an empty selection is refused.

## CTO, 2026-12-29: project cards get their own subreason

**1. A sixth subreason, `graphql-projects`.** Its next step differs (leave out `projectItems`; gh goes on by itself), so finding 6 holds. The text and
the Sentry fingerprint both depend on the subreason. The rewriter notes `projectItems`, skips what is below it and goes on, so any other refusal
wins and a real one is never masked. This changes "five" to six in the plan, the DPIA memo (B-4), the copy deck and the runbook.

**2. The log line and the Sentry warning stay as they are.** The `credential-vend-refused` alert admits only `approval-unavailable`, `internal` and some
`consume-failed` and `flag-off` pairs, never `graphql-refused`, so this refusal does not alert. `reportVendRefusal` sends at most one event per
reason and subreason in 10 minutes. Pin it: add `graphql-projects` and `graphql-field` to `NOT_ALERTED` in
`sentry-credential-vend-refused-alert-op-contract.test.ts`.

## CPO, 2026-12-29: the texts of PR 4

**Not approved as a set at first; every change below is in the code.** Approved as written: `graphql-write`, `graphql-repository`, the opening sentence,
percent codes, the seven commands, limits, `--json id`, the auto-merge email, refused changes, and the quoted `lfs-get`.

1. **Blocker, fixed:** before each filtered list gh asks `__type(name: "SearchType")`, and `--milestone <number>` asks for `repository.milestone`. Both
   were `graphql-field`; they are `graphql-search` now, still refused. The fixture's `refused` part holds these queries as gh sends them.
2. `graphql-search` names `-f state=all`. `graphql-field` names `commits`, `closingIssuesReferences` and
   `closedByPullRequestsReferences` as fields to leave out, and says what to do about `@me`. `graphql-projects` allows
   one retry without `projectItems`. `graphql-form` ends like `graphql-field`, because a change over 16 KiB gets it.
3. The prompt: "names the Owner or Soleur"; `@me`; an empty `projectItems`; a comment's file and a second look before a second comment; the refused
   linked fields.
4. **The three `--json` fields** `closingIssuesReferences`, `closedByPullRequestsReferences` and `templateRepository` stay refused (`graphql-field`):
   confirmed, on condition that the sentence on linked items ships. `one-shot`, `plan`, `brainstorm`, `ship` and `review` read one of the first
   two, and `feature-orchestrator` names one (use not checked). #14942, to adapt these skills, blocks turning the flag on, not this merge.

**After the ruling (session row `sdk-graphql-refusals`):** gh prints the refusal of a filtered list as a quoted string, with a backslash before each `"`.
The label command therefore prints an item's address and title and has no double quote; the address says whether it is a pull request.

**Approved as a set at `b4ea444ada`,** on condition that these rows pass in CI: `sdk-graphql-stub`, `sdk-graphql-refusals`, `sdk-read-commands`,
`sdk-open-pull-request` and `pc-graphql-reads`. The prompt's bullet on checks stays out, because PR 3 measured commit statuses as present.

The copywriter's edits, the comment sentence in the two write texts (`unclassified` and `method-override`) and `-f type='<type>'` were approved after
that commit, on the same condition. GitHub's REST list has the `type` filter, and refuses an unknown type with HTTP 422.

## Rulings on the review findings, 2026-12-29

**CPO.** The review found that `gh search issues` and `gh search prs` use GraphQL first, and that some GraphQL data has no REST address.
`graphql-field` now says "If that address fails or does not give what you need, tell the user it can't be read from here, not that there is none."
`graphql-search` and the prompt name both `gh search` commands, a command for public search and one for a milestone's number. No change for
`autoMergeRequest`. Approved as a set, with the copywriter's three edits, on condition that both new commands pass in `sdk-graphql-refusals`.

**CLO.** The closed list of rewrites does not change. On the records:

1. `commitBody`, `commitHeadline` and `authorAssociation` are allowed and recorded (memo section 19 item 3, notice 1.1, ADR-325).
2. Notice 1.1 says what an answer can hold about other repositories.
3. `__type(name:)` for three types is recorded as the one query that names no repository.
4. The #13946 comment is posted when PR #14894 lands. Without it the record is void. The CLO sees its draft with the final head.
5. Project cards were not measured. Any of the four unmeasured fields that the App run does not cover leaves the table.
6. A repository's `databaseId` is called its "repository number".
7. No archive of earlier notices is needed. The notice says where the full text of each version is.
8. Section 19 also names the host journal, the request id in a refusal line, and "no new field" in place of "nothing" stored.
