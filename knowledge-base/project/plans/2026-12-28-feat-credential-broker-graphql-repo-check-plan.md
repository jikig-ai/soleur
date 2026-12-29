---
title: "feat(credential-broker): allow gh commands that use GraphQL by checking which repositories a query targets"
type: feat
date: 2026-12-28
slug: feat-credential-broker-graphql-repo-check
branch: feat-broker-graphql-repo-check
issue: 14892
closes: 14892
draft_pr: 14894
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
brainstorm: knowledge-base/project/brainstorms/2026-12-28-broker-graphql-repo-check-brainstorm.md
spec: knowledge-base/project/specs/feat-broker-graphql-repo-check/spec.md
---

# Credential broker: gh commands that use GraphQL

## Overview

With the credential broker on, the egress hook refuses every GitHub GraphQL request, so everyday `gh` read commands and `gh pr create`
fail. This plan delivers four pull requests: a pinned and current gh, pull requests over REST through the existing approval card, a
measurement of what a repository-limited token reads over GraphQL, and GraphQL reads that the hook checks and rewrites. The broker stays
off in every environment.

| PR | Content | Branch | Depends on |
|---|---|---|---|
| 1 | gh 2.108.0 from its release `.deb`, checked by sha256, with the changes 2.108.0 needs | new, from main | nothing |
| 2 | Agent text and a real-proxy row for opening a pull request over REST | new, from main | merges after PR 1 (same files) |
| 3 | Token-reach measurement, recorded in ADR-325 | new, from main | nothing |
| 4 | Checked and rewritten GraphQL reads, with the ADR, C4 and legal records | this branch, draft PR #14894 | starts after PR 3's result, merges after PRs 1 and 2 |

PRs 1 to 3 say `Ref #14892` and link this plan by commit permalink. Only PR 4 closes the issue. The brainstorm, spec and plan live on PR 4's
branch and are archived there. PR 1 also takes the finished learning (`d2c56e4be4`) and the planning-checklist line (`6a189bf398`).

## Research Insights

### Premise Validation

#14892, #11637, #14778, #11625, #9601, #13946 and #13618 are open, and no merged pull request closed them. Every broker, test and Dockerfile
path below exists on origin/main. ADR-325 does not reject this mechanism: R38 asks for it. No community skill or agent overlaps.

### Measured for this plan (2026-12-28)

Read-only, with the developer's own login on public repositories, or locally.

| Fact | Consequence |
|---|---|
| `repository(owner:, name:)` follows a rename by default. `followRenames: false` makes an old name fail | The hook always adds it |
| `resource(url:)` is case-sensitive (`CLI/CLI` returns null) and does not follow an old repository name | Compare without regard to case, forward the client's spelling |
| Three public issues that were transferred: `issue(number:)`, `issueOrPullRequest(number:)` and `resource(url:)` all return null. The new address resolves | Brainstorm decision 11 is met; PR 3 repeats it with the workflow token |
| `"\u212a".toLowerCase()` is `"k"` in JavaScript | ASCII check before any change of case |
| iron-proxy v0.56.0 and v0.65.0 set the content length from the changed body, and keep the client's body when the changed one is empty (`applyModifiedRequest`) | An empty rewritten body is refused |
| esbuild takes the CommonJS build of `graphql/language`: 152 KB, 24 inputs. vitest takes the ESM build | The session rows are the proof for the shipped build |
| 17 captured gh queries: at most 350 tokens and 1,695 bytes, 0.4 ms each | The limits can be tight |
| Extra peak memory, 128 MB heap: 2,000 tokens, 400 times: 80 to 83 MB. 1,000 tokens: 49 MB after 400, 78 MB after 3,000. 1,000 tokens with `--max-semi-space-size=2`: 30 MB after 3,000 (Node 26; the image has Node 24) | About 82 MB is left in the 256 MiB budget. Limit: 1,000 tokens. The burst row decides |
| A 64 KiB query with fragments spread in fragments prints as 195 MB (security review) | The output is bounded while the query is walked, before anything is printed |
| Nesting of 5,000 levels throws `RangeError` in the parser | Any throw is a refusal, never `internal` |
| gh 2.108.0: `.deb` sha256 `76a64c047e63e296c7dc193ec56918dd852b6da8f1dbeeab5e60eb1faed01b7f` | PR 1's constant |
| gh 2.108.0 refuses output with terminal escapes unless `--allow-escape-sequences` is given; 2.96.0 has no such flag | The log command in the live prompt changes in PR 1 |
| gh sends usage data unless `GH_TELEMETRY=false` | Set it in PR 1 |
| gh 2.108.0 asks for `GET /event-subscriptions` after some commands. It caches a 403 or 404, not a 401 | PR 1 refuses it in the hook |
| `gh pr list` and `gh issue list` stop at 30 items without a message | The live prompt says so |

`BROKER_TOKEN_PERMISSIONS` has no `statuses` and no organization projects permission. PR 3 checks what `statusCheckRollup` and
`projectItems` answer without them.

### Code anchors (under `apps/web-platform/`)

- `server/credential-broker/egress-policy.ts`: `matchPolicy` returns `{ route: "graphql" }` for every spelling of the path.
- `server/credential-broker/classify.ts`: `classifyRequest` refuses that route with `graphql-refused`. Reuse `isJsonContentType`,
  `contentEncoding`, `onAllowlist`. `isLfsDownloadBatch` is the precedent for a strict JSON body.
- `server/credential-broker/intercept.ts`: `run()` scans `c.decoded` for the stand-in after `classifyRequest`, then injects.
- `server/credential-broker/intercept-contract.ts`: the `inject` verdict has no body. Its header and adapter obligations 2 and 3 say so.
- `server/egress-adapters/iron-proxy/handler.ts`: the `inject` arm already sends `modified_request` with body bytes.
- `server/egress-chain.ts`: `secretsPathRules`. `test/infra/egress-chain/path-rules.json` is its pinned copy.
- `server/egress-chain/protocol.ts`: `CHANNEL_SUBREASONS` is pinned equal to `VEND_SUBREASONS`.
- `server/approval/canonical.ts` (`VEND_REST_ENDPOINTS`) and `server/approval/vend-rest-body.ts` already admit `POST /repos/{repo}/pulls`.
- `test/infra/egress-chain/measure.test.sh` reads `ARG GH_VERSION=` from the Dockerfile and downloads that gh for the session rows.

### Learnings applied

- `knowledge-base/project/learnings/security-issues/2026-12-28-github-ignores-the-repository-id-inside-a-node-id.md`: no check on a node id.
- `knowledge-base/project/learnings/2026-12-26-the-parser-accepted-what-the-card-was-never-checked-to-show.md`: forward what was checked.
- `knowledge-base/project/learnings/2026-10-06-a-permission-table-is-not-the-endpoint-and-the-first-real-run-found-it.md`: a row on real GitHub.
- `knowledge-base/project/learnings/2026-11-03-fixture-fields-must-match-the-wire-shape-and-jq-coalesce-swallows-false.md`: captured fixtures.
- `knowledge-base/project/learnings/2026-07-20-the-lint-i-wrote-to-catch-a-fail-open-shipped-the-same-fail-open.md`: refuse by default.
- `knowledge-base/project/learnings/2026-04-18-server-bundle-transitive-next-headers-leak.md`: run the bundle, do not only build it.

### Property List

1. The gh in the image is exactly the version and the bytes the repository names.
2. The agent can open one pull request with the Owner's approval.
3. ADR-325 states a repository-limited token's GraphQL reach as measured.
4. The promised `gh` reads work for the session's own repositories.
5. No GraphQL request gets the credential unless the hook resolved every repository it names to the session's list.
6. GitHub receives only query text that the hook wrote.
7. A refused command tells the agent what to run instead.
8. With the broker off, only two things change: the image's gh is 2.108.0, and hosted sessions get `GH_TELEMETRY=false`. No broker code runs.

### Cut List

- Vendored GitHub schema → property 5 → the closed table already refuses unknown fields.
- Allowlist of gh's exact query texts → property 4 → breaks at each gh update, and the table covers it.
- GraphQL writes and a new approval card → property 2 → the REST card exists.
- A repository id check on node ids → property 5 → GitHub ignores that id, so it proves nothing.
- A new workflow, a secret or a dispatch input for PR 3 → property 3 → the target's name is already public, and one run is enough.
- Transferring an issue for the measurement → property 3 → public transferred issues exist.
- A premise row for the body length → property 6 → the session rows send longer and shorter bodies through the pinned injector.
- A separate `runner-gh` CI check → property 1 → the image build itself fails on a wrong version.
- An audit line for allowed reads → no property → REST reads write none.

### Open Questions

PR 3 answers these with the workflow token. #13946 repeats them with the App token before any flag-on, dev included.

- Does a linked item that the token cannot see come back as null alone, or with an `errors` entry? gh fails the whole command on most errors.
- What do `statusCheckRollup` and `projectItems` answer without their permissions?
- What does a reused repository name return?

## Research Reconciliation — Spec vs. Codebase

The spec is updated in the same commit as this plan.

| Spec claim | Reality | Plan response |
|---|---|---|
| TR4: an exact own-repository URL is forwarded | `resource(url:)` is case-sensitive, and the session's list is lower case | Match a fixed ASCII pattern, rebuild the address from its parts in the client's spelling |
| TR2: `repository` with owner and name on the list | GitHub follows renames | Always add `followRenames: false` |
| TR1: inside the 3 MiB cap | Memory grows with tokens and with fragments | Own limits, below |
| FR4: links show six fields | `gh repo clone` always asks for more about `parent`; `gh pr view` asks for a requested team and an author's email | A `parent` kind, a team kind, and the email removed from the query |
| TR5 check 5 names two issue forms | gh reads an issue through `issueOrPullRequest(number:)` | All three forms are measured |
| TR5 check 2 stops PR 4 on a count | The CLO: a bare count does not; a name, title, address or content does | The counted field leaves the table instead |
| FR1: install from the `.deb` | The session rows download the `.tar.gz` | They use the same `.deb` and sha256 |

## Stack Skills

- `soleur:typescript-node` (tsconfig present): all hook, adapter and test code.
- `soleur:nextjs-react` (detected): applies only as the host app; no component changes.

## Proposed Solution

### Review decisions

The rulings are in `knowledge-base/project/specs/feat-broker-graphql-repo-check/plan-rulings.md`. Where reviewers differed:

| Question | Decision |
|---|---|
| Token limit: 2,000 (CTO) or lower | 1,000, under the CTO's own rule: lower the limits when a burst exceeds the budget |
| Private target: input (CLO, first part) or constant (CTO) | Constant. The CLO agreed in the second part |
| Cloudflare adapter: refuse or forward the rewritten body | Forward it. The client's bytes still never leave, and the conformance rows then prove it on both adapters |
| Reads on the stub, on real GitHub, or both | Real GitHub for each command once; the stub only for what real data cannot give reliably |
| PR 1 before PR 3, because both edit the workflow (CTO) | Not needed: PR 3 removes its job before the merge, so it changes no workflow |
| Number of subreasons: three, five or six | Six: five (CTO), and `graphql-projects` since 2026-12-29 (CTO). The advice for `@me` and bare names goes into the `graphql-field` text |

### PR 1: gh from its release package

1. In the `runner` stage, replace the apt repository, its key and the version fallback with a download of `gh_${GH_VERSION}_linux_amd64.deb`
   (`curl --proto '=https' --retry 5 --retry-all-errors` with a time limit), `sha256sum -c` against `ARG GH_DEB_SHA256`, and `apt-get install`
   of the local file. A failure prints a line that names gh and fails the build. Keep the layer above `ARG BUILD_VERSION`.
2. End the layer with a check that `gh --version` names `${GH_VERSION}`; keep the `SOLEUR_GH_INSTALLED` line.
3. Rewrite the comment: why there is no fallback, and that gh is updated only for a security fix or a needed feature.
4. `measure.test.sh` takes gh from the same `.deb` and sha256 (`dpkg-deb -x`).
5. The live prompt's commands for a job log, a diff and a file get `--allow-escape-sequences`. CPO approval for this text.
6. The agent environment gets `GH_TELEMETRY=false`.
7. The hook refuses `GET /event-subscriptions` (`neverForwards` in `classify.ts`), so nothing goes upstream and gh asks once a day at most. A row
   proves it. Each refusal writes one audit line, so the CLO rules on trigger 2 of the PR-3e attestation before PR 1 merges.

After the deploy, check once whether the daily image scan recognises this gh package.

### PR 2: open a pull request over REST

1. One constant holds the command, so the refusal text, the prompt and the row cannot differ:
   `gh api -X POST repos/{owner}/{repo}/pulls -f title='<title>' -f head=<branch> -f base=<base> -F body=@<file> --jq .html_url`.
   The description comes from a file, because a shell runs text between backticks inside `-f body="..."`. Texts: the CPO's drafts.
2. The live prompt first has the agent check that the branch is pushed (`git ls-remote --heads origin <branch>`) and that no open pull request
   exists for it. GitHub rejects both cases after the Owner has already approved. The `no-approval` text says that a branch that was not pushed
   needs a push and then a new approval.
3. Correct the contradicting texts: the last sentence of the GraphQL bullet and the opening paragraph of the live prompt,
   `kb-sync-held-agent-line.ts` and `egress-chain-notice-hook.ts` where an API is reachable. `routine-authoring-directive.ts` stays: sessions
   with the broker off share it, so the live prompt overrides it.
4. Row `sdk-open-pull-request`: refused with one card and nothing upstream; after approval one credentialed POST and the address printed; a
   repeat shows the already-used text and a new card, no second POST. Cases: a description of several lines with backticks, a draft, a file
   changed after approval, a denied request, an expired one, GitHub's 422. The row's store must report a used approval.
5. Copy deck, CPO approval, copywriter sign-off (#13618). Record on #13618 that one pull request costs the Owner two cards.

### PR 3: token reach

`test/infra/egress-chain/graphql-reach.mjs` asks GitHub with the workflow token and prints a fixed list of check names with `pass`, `fail` or
`inconclusive`. It catches every exception and never prints an answer, a title or a count. A `graphql-reach` job runs it by dispatch from PR 3's
branch, with `contents`, `issues`, `pull-requests`, `checks` and `actions` read. The job is removed before the merge; the script stays for
#13946. ADR-325 links the run.
The script takes its token from the environment, so #13946 can repeat it with a token from the real mint.

PR 3 also brings `capture-gh-queries.sh` and the captures of gh 2.108.0. Check 1 sends those queries in their rewritten form, not hand-written ones.
Until the App-token run, ADR-325 says that the reach of linked items is unproven for the broker's own token.

- **Private target:** the constant `jikig-ai/operator-digest`. Its name is already in 26 files on main. It is asked only for `id`.
  For `owner{repositories}` the script asks only for a count of private repositories, never names.
- **Linked items:** one public issue in this repository with a private parent and a private sub-issue there, and `blockedBy` and `blocking`.
  Synthetic titles and bodies, no label that starts automation. Look at the public issue signed out first; if it shows more than the private
  repository's name, remove the link. After the run, remove the links and close the issues. The pull request
  records the issue numbers.
- **Project card:** an own issue on a private organization project, confirmed beforehand.
- **Controls:** the token reads its own repository and an unrelated public one, and the developer's login confirms that each target exists.

| Check | On failure |
|---|---|
| 1. Each promised query shape works on the own repository | That command leaves the promised list; texts and criteria change |
| 2. Nothing of the private repository: `repository`, `resource`, `node`, linked items, `owner{repositories}` | PR 4 stops. #14892 says only "gate failed", and GitHub is told privately first. A bare count: that field leaves the table |
| 3. No private organization data | PR 4 stops. Project data alone: check 4 |
| 4. `projectItems` | An error gh ignores: the field stays. Private data: the hook refuses it with a true text that contains `Resource not accessible by`, so gh goes on |
| 5. No issue form follows a transfer (`microsoft/vscode-python#15083`) | That form is refused, and the CLO rules again |
| 6. A hidden linked item gives null without an `errors` entry | The CPO and CTO decide before PR 4's code |
| 7. `statusCheckRollup` without `statuses` | The CPO's checks bullet ships; if the field fails, as check 1 |
| 8. An old repository name through `resource(url:)` gives null | That form is refused |

`inconclusive` is not a pass: fix the cause and run again. A pass on this public repository is recorded as "public only".

### PR 4: checked and rewritten reads

**New files in `server/credential-broker/`.**

- `graphql-fields.ts`: the table, as `ReadonlyMap`s. Each kind has a GitHub type name, its fields, and the type conditions it accepts with the
  kind each one leads to. Plain arguments come from one closed set; `owner`, `name`, `id`, `pullRequestId` and `__type(name:)` have their own
  rules. It starts from the captured queries, not from GitHub's documentation.
- `graphql-read.ts`: `rewriteGraphqlRead(bytes, repositories)`, pure and synchronous. It returns the new body, or one refusal subreason. It never
  imports `classify.ts`; `onAllowlist` and `isPlainObject` move to `request-checks.ts`, which both import.

**Which kinds exist.**

- **Own kinds** are reachable only through `repository`, the rewritten `node`, and `issue`, `issues`, `pullRequest`, `pullRequests` and
  `issueOrPullRequest` of an own repository.
- **Linked kinds**, also when the target is an own repository: `headRepository`, `templateRepository`, `closingIssuesReferences`,
  `closedByPullRequestsReferences`, `parent` of an issue, `subIssues`, `blockedBy`, `blocking`, and `repository` under any item. They give id,
  number, title, address, state, and owner or repository name. Nothing leads on from them.
- **`parent` of a repository** also gives `databaseId`, `sshUrl`, `description`, `hasIssuesEnabled`, `hasWikiEnabled`, `viewerPermission` and
  the name of `defaultBranchRef`. `gh repo clone` always asks for these.
- **People** on own items give id, `databaseId`, login and name. A **requested team** gives name, slug and its organization's login.
- **Absent:** `object`, `headRef`, `compare`, `history`, `associatedPullRequests`, `forks`, `timelineItems`, and every `email` field.

**Order of the check.**

1. `classifyRequest`: POST, raw target exactly `/graphql`, JSON content type, no content encoding.
2. `rewriteGraphqlRead`: at most 16 KiB. A strict UTF-8 JSON object with only `query`, `variables` and `operationName`. Variables are read with
   `Object.hasOwn`.
3. `parse` with `maxTokens: 1000` and `noLocation`. Exactly one operation, of type `query`. No directives. Duplicate arguments, variables or
   fragment names are refused.
4. Walk from the root with the table. Fragments are expanded in place, in the kind they are used in; an unlisted type condition is refused. The
   walk stops at depth 24, at 2,000 selections, or at 64 KiB of output, each counted after expansion and before printing. `first` and `last` are at
   most 100.
5. Every `repository` resolves owner and name from literals or variables, checks them against an ASCII pattern, then against the session's list.
   A client-sent `followRenames` is refused.
6. The walk builds a new document; no node of the client's tree is reused, and it has no fragment definitions. `print` writes it. Variables are
   rebuilt with `Object.fromEntries` from the ones still used.

**The closed list of rewrites.** Anything else goes back to the CLO.

- `followRenames: false` on `repository`, and checked owner and name as literals.
- `id` under an own pull request or issue becomes `id: url`. An alias is kept as the response name.
- `node(id:)` becomes `node: resource(url:)`. The value must match `https://github.com/<owner>/<repo>/(issues|pull)/<number>` as a whole: lower-case
  scheme and host, no leading zero, query, fragment or final slash. The address is rebuilt from its parts.
- `isRequired(pullRequestId:)` becomes `isRequired(pullRequestNumber:)`, if the address equals the one of the enclosing `node`.
- `autoMergeRequest.authorEmail` is left out. gh does not print it.
- Unused variables are dropped.

**Verdict.** `inject` becomes a union: class `graphql` always has a `body`, every other class never has one. The classifier's result carries the
same `body`, and the stand-in scan covers it. `handler.ts` branches on the class and refuses an empty body. `handleTransformRequest`
returns the reply and, for class `graphql`, the verdict's body; `guardRequestReply` in `hook-service.ts` takes that body. For the API host and exactly
`/graphql` it requires one and compares it byte for byte with the forwarded body; anywhere else it refuses one. The Cloudflare adapter drops the
client's `Content-Length` when it replaces the body. On `/graphql`, any value of the client header `GraphQL-Features` other than gh's own,
`merge_queue`, is refused as `graphql-form`.

**Path rule.** `secretsPathRules` gains `POST /graphql` on the API host. It cannot name a repository, so the hook and the token's scope are the
only two controls there. ADR-325 says so.

**Refusals.** Reason `graphql-refused`, class `graphql`, six subreasons in a type that forces a text for each. A refusal without a subreason uses
the `graphql-form` text. Wording: the CPO's drafts.

| Subreason | When | The text names |
|---|---|---|
| `graphql-write` | a mutation or subscription | the REST commands for a pull request and a comment; any other change can't be made from here |
| `graphql-search` | `search` | the REST list with the same filter; says that a filtered list can be incomplete |
| `graphql-repository` | another repository, or a link followed too far | `gh api repos/<owner>/<repo>/...` and `git clone`, without a credential |
| `graphql-field` | a field, argument, id, type condition or root the table does not have | fewer `--json` fields, the REST address of the item, `<owner>/<repo>` in full, a login instead of `@me` |
| `graphql-form` | anything that does not parse or exceeds a limit; a directive, a second operation; another method, address, content type or encoding | the REST address, and not to retry it unchanged |

`gh pr list` uses `search` for `--search`, `--label`, `--draft`, `--author` and `--assignee`; `gh issue list` for `--search`, `--label`,
`--milestone` and `--type`. The live prompt names the seven commands, the refused filters, the 30-item limit, missing links, project cards when
they are refused, that `--json id` prints an address, and that Soleur leaves out the email of the person who set auto-merge.

**Fixtures** (script and captures come from PR 3). `capture-gh-queries.sh` is one command: it runs the pinned gh with `GH_DEBUG=api` on a public repository and stores request bodies
only. The unit test compares the version and sha256 inside the file with the Dockerfile; when they differ it fails and names that script. Captured: the seven
commands, `gh pr diff`, `gh pr checkout`, and the reads that `gh pr create` sends before its mutation (if the table refuses one of them, its row
expects `graphql-field`), each by number, branch and address, with `-R`, with `--comments`, and past 100 checks and 100
comments. A second test takes every `--json` field name of gh and pins it as allowed or refused. A third fails on a table entry that no fixture
uses, unless a comment gives the reason. A fourth requires every capture to stay under half the token limit, so a later cut fails there first. If a
capture needs more, the CTO's rule applies: twice that query, then the burst row again.

**Rows.**

- `pc-graphql-reads`: in the sandbox, through the chain, to real GitHub on `jikig-ai/soleur`: the seven commands and `gh pr diff`, once each in
  their default form, on a pull request chosen at run time. It also sends `resource(url:)` with an old repository name and expects null. The `session-rows` job gets `issues`, `pull-requests`, `checks` and `actions` read.
- `sdk-graphql-stub`: in the sandbox against the stub, with synthetic answers: more than 100 checks, more than 100 comments, more than 30 items, a
  hidden linked item, a clone of a fork, and refused project cards. The stub checks properties, not texts: no real node id,
  `followRenames: false`, own repository only.
- `sdk-graphql-refusals`: one command per subreason, `gh pr create` for `graphql-write`. The exact text, nothing upstream, and the command that the
  text names then works.
- `rss-budget`: first sends 400 queries at the limits and the fragment bomb of the security review through its own chain, then reads the peaks.
  If the peak exceeds the budget, start the hook with a smaller `--max-semi-space-size`; if that is not enough, lower the limits.

#### Changes to PR 4 after the token test and the reviews (2026-12-29)

Where this list and the text above differ, this list holds. Source: ADR-325 "Measured outcome" (PR 3) and the rulings of the CTO, CLO and CPO.

1. **Sub-issue counts leave.** GitHub counts private sub-issues in `subIssues.totalCount` and `subIssuesSummary`. The rewriter drops both fields and
   puts them on the closed list of rewrites, which the CLO confirms before that code is written. The agent text says "Soleur leaves out sub-issue
   counts; a 0 or blank does not mean there are none." A mutation row fails when either field is forwarded.
2. **Project cards.** The hook refuses every query that has the field `projectItems`, by field and not by operation name, with a true text that
   contains `Resource not accessible by` and names Soleur as its source. gh ignores that error and prints `[]`, so the prompt says that cards are not
   shown, never that there are none. Show this with gh 2.108.0.
3. **Out of the table:** `closingIssuesReferences`, `closedByPullRequestsReferences` and `templateRepository`. The CPO confirms the loss of these
   three `--json` fields before PR 4 merges.
4. **Kept but not measured:** `headRepository` (only id, name and nameWithOwner), `headRepositoryOwner` (id, login, name), `parent` of a repository, and the requested team. The App run in #13946
   measures them with an installation that covers the private repository and only the token narrowed, or they leave the table before the flag is on
   anywhere, dev included.
5. **Property 8 has a third change:** with the broker off, PR 1 also redacts command output, job output and run-log errors with their terminal codes
   taken into account. Acceptance criterion 9 counts these three changes.
6. **One copy of the rewriter:** `graphql-reach.mjs` uses the real one and its own copy is deleted. The queries then hold no sub-issue counts,
   so change the script in the same commit: `link-subissues` checks the entries only (without a count it says `inconclusive` today) and
   `subissues-summary` goes. Otherwise the App run cannot pass.
7. **Audit lines:** a refused `projectItems` query writes a refusal line and an injector line. Section 19 of the DPIA memo and the notice count both.
8. **Order inside PR 4:** `gh pr checks` works end to end, memory row included, before the whole table is written.

## Implementation Phases

Each phase starts with its failing tests.

1. **PR 1.** `dockerfile-gh-install.test.ts` red, Dockerfile, `measure.test.sh`, prompt flag, telemetry, event request, CPO, ship.
2. **PR 3**, at the same time: script, job, synthetic issues, dispatch, ADR-325, gate decision on #14892, job removed, ship.
3. **PR 2**, built next to PR 1 and merged after it: texts and row red, texts, copy deck, CPO and copywriter, ship.
4. **PR 4a, one command end to end**, after the gate and with PR 1 merged. `gh pr checks` uses all three id rewrites. Build the rewriter for it, the
   verdict union, the adapters, `guardRequestReply`, the path rule, bundle admission, Guard 8's package list and the subreasons (both lists in one
   commit). Then run it against real GitHub, and run the memory row with the fragment bomb. Fix the limits here, before the table grows. Ship the
   MIT notice of `graphql` in the image beside `infra/egress-hook.mjs`, with a test that it is there.
5. **PR 4b, the whole table.** The other commands, tests per construct and per refusal, conformance rows with their freeze entries.
6. **PR 4c, texts and rows.** Refusal texts, prompt, copy deck, stub, the other rows, memory again.
7. **PR 4d, records.** Every row of the CLO's table in `plan-rulings.md`, C4, attestation on the final head, ship. Then the comments on #13946 and
   #9853.

## Alternative Approaches Considered

| Alternative | Why not |
|---|---|
| Rely on the token's scope alone | Gate B-6 requires a repository check |
| Check the query, forward the client's bytes | Duplicate JSON keys and escapes can be read in two ways |
| Send `gh` through a wrapper that calls REST | A second gh to maintain, and its output would differ |
| Keep the apt repository and pin the newest | It drops old versions, which already broke every deploy once |

## Files to Edit

**PR 1** (under `apps/web-platform/`): `Dockerfile`, `test/infra/egress-chain/{measure.test.sh,session-rows.ts}`, `server/agent-env.ts`,
`test/agent-env.test.ts`, `test/cc-dispatcher-real-factory.test.ts` (`FLAG0_ENV_BASE`, by hand),
`server/credential-broker/{classify,vend-agent-text}.ts`, `test/credential-broker/{classify,vend-agent-text}.test.ts`. Also the copy deck,
`plugins/soleur/skills/plan/references/plan-sharp-edges.md`, and the learning
`knowledge-base/project/learnings/security-issues/2026-12-28-github-ignores-the-repository-id-inside-a-node-id.md`

**PR 2** (under `apps/web-platform/`): `server/credential-broker/vend-agent-text.ts`, `server/kb-sync-held-agent-line.ts`,
`server/egress-chain-notice-hook.ts`, their tests, `test/infra/egress-chain/session-rows.ts`. Also
`knowledge-base/product/design/approvals/credential-vend-copy-deck.md`, and `.github/workflows/egress-chain-measure.yml` (path
`server/approval/vend-rest-body.ts`)

**PR 3:** `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md`, and
`.github/workflows/egress-chain-measure.yml` (temporary job `graphql-reach`, `if: github.event_name == 'workflow_dispatch'`, removed before the merge)

**PR 4, code** (under `apps/web-platform/`):
`server/credential-broker/{egress-policy,classify,intercept,intercept-contract,vend-limits,vend-audit-keys,vend-agent-text,b1-notice-version}.ts`,
`server/egress-chain.ts`, `server/egress-chain/protocol.ts`, `server/egress-adapters/iron-proxy/{handler,hook-service}.ts`,
`server/egress-adapters/cloudflare/handler.ts`, `infra/cf-sandbox-trial/worker/src/egress-adapter.mjs` (refuses class `graphql`), `Dockerfile` (the MIT notice). `package.json`
does not change: the hook inlines `graphql`, and no other server code imports it

**PR 4, tests** (under `apps/web-platform/test/`):
`credential-broker/{classify,egress-policy,intercept,intercept-contract,vend-agent-text,vend-audit,b11-notice-version,transport-boundary,b1-seam}.test.ts`
(Guard 8: add exactly `graphql/language`, named in the CLO attestation),
`credential-broker/conformance/{cases,harness-core,world}.ts`, `credential-broker/conformance/{run,verdict-freeze,row-ids}.test.ts` (rows 5, 17 and
54f get subreasons), `egress-chain.test.ts`, `egress-adapters/iron-proxy/{handler,hook-service,hook-closure}.test.ts` (three files more, 32 in all, package
`graphql`), `infra/cf-sandbox-trial/worker/test/trial.test.mjs` (under `apps/web-platform/`),
`egress-adapters/cloudflare/handler.test.ts`, `infra/egress-chain/{session-rows.ts,sdk-sandbox-driver.mts,path-rules.json,clients.sh}`. Also
`.github/workflows/egress-chain-measure.yml` (permissions of `session-rows`, and the comments that call `contents: read` the whole grant)

**PR 4, records:** ADR-325, `knowledge-base/engineering/architecture/diagrams/{model.c4,views.c4,model.likec4.json}`, the copy deck, the
`graphql-refused` row of `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md`, and under `knowledge-base/legal/`:
`audits/2026-11-18-dpia-rescreen-egress-credential-injector.md`, `notices/credential-broker-b11-internal-notice.md`, `article-30-register.md`,
`compliance-posture.md`, `legitimate-interest-assessments/2026-12-credential-broker-b1-b11-stores-lia.md`,
`audits/2026-12-counsel-review-11637-{pr3b1,pr3b2,pr3c,pr3e}.md` (pointers), `audits/2026-12-26-d7-02b-french-counsel-retention-pack.md`

## Files to Create

- **PR 1:** `apps/web-platform/test/dockerfile-gh-install.test.ts`
- **PR 3:** `apps/web-platform/test/infra/egress-chain/graphql-reach.mjs`, `apps/web-platform/test/infra/egress-chain/capture-gh-queries.sh`,
  `apps/web-platform/test/credential-broker/fixtures/gh-queries.json`
- **PR 4:** `apps/web-platform/server/credential-broker/graphql-fields.ts`, `apps/web-platform/server/credential-broker/graphql-read.ts`,
  `apps/web-platform/server/credential-broker/request-checks.ts`, `apps/web-platform/test/credential-broker/graphql-read.test.ts`, the MIT notice
  of `graphql` beside the hook bundle, a CLO attestation in `knowledge-base/legal/audits/`

## Open Code-Review Overlap

- #13887 (one import-graph walker for tests): **acknowledge.** It is a test refactor with its own scope.
- #14828 (iron-proxy runbook gaps): **acknowledge.** It concerns publishing the injector image, not requests.

## User-Brand Impact

- **If this lands broken, the user experiences:** on the dashboard chat page, the agent reports a cut-off list, missing links or missing check
  results as complete, and the owner merges or approves a change on it. Or the agent says a pull request is open when it is not, its text differs
  from what the agent meant, or `gh pr view` fails. With PR 2 also: a second pull request for one change, a pull request into the wrong branch or
  without the latest commits, or an approval of the Owner spent on a request that GitHub refuses.
- **If this leaks, the user's private repository content is exposed via:** a GraphQL answer from a repository outside the session. The agent puts it
  in the chat, where workspace members without access to that repository read it, or in a public pull request or comment, where anyone can.
- **Brand-survival threshold:** `single-user incident`
- **Threshold decision (challengeable):** one private repository shown to the wrong reader is enough to lose a customer.

`soleur:engineering:review:user-impact-reviewer` runs at review. The broker is off everywhere, so no user is exposed at merge.

## Observability

```yaml
liveness_signal:
  what: "egress-chain-measure.yml session rows: each promised gh command through the production chain"
  cadence: "every pull request that touches the broker, the chain or the Dockerfile"
  alert_target: "failed check on the pull request"
  configured_in: ".github/workflows/egress-chain-measure.yml"
error_reporting:
  destination: "Sentry web-platform project (SENTRY_DSN), through the hook's fault notice on the channel"
  fail_loud: "fault op reply-guard or handler-catch; the agent sees the internal refusal text"
failure_modes:
  - mode: "a new gh sends a query shape the table refuses"
    detection: "hook audit line with class graphql and a subreason; before merge, the fixture version test and the session rows"
    alert_route: "Better Stack query in credential-broker-alerts.md, counts by subreason"
  - mode: "the adapter would send client bytes to /graphql"
    detection: "hook fault op reply-guard, emitted from the hook itself"
    alert_route: "Sentry issue"
  - mode: "GitHub answers 401 on /graphql because the stand-in was not swapped"
    detection: "the injector's audit line, logged at warn once per host and method in 5 minutes"
    alert_route: "Better Stack query, section GitHub answered 401"
logs:
  where: "Better Stack, from the webapp container's audit lines"
  retention: "as for the existing vend audit lines"
discoverability_test:
  command: grep -o graphql-field apps/web-platform/server/credential-broker/vend-audit-keys.ts
  expected_output: "graphql-field"
```

The six subreasons and two fault ops tell the causes apart in one event. No line holds query text, variables, names, ids or addresses.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-325; no new ADR. PR 3 adds the measured token reach. PR 4 adds an amendment and dated markers at the sentences it changes:

- the hook reads GraphQL, and `inject` of class `graphql` carries a rewritten body; the closed list of rewrites;
- `/graphql` has two controls and not three; R38 is met for reads, writes stay refused;
- `--json id` prints an address, and the merge author's email is left out;
- accepted residual: the hook checks a repository's name, while the token is bound to its id. If a repository is renamed during a session and its
  name is reused, a new public repository of that name can be read, as anyone can without a credential. It ends with the chain.

Its alternatives table gets the four rows of the brainstorm. Status stays `adopting`.

### C4 views

All three model files were read. No new person, system, store or edge: GitHub, the sandboxed client, the forwarder, injector, hook, gateway and
dispatcher are modelled, and who may approve does not change. These texts become wrong and change in PR 4:

- `model.c4`: `egressHook` (it now parses and rewrites GraphQL reads) and `egressInjector` ("only on the path rules of the session's
  repositories" plus `/graphql`).
- `views.c4`, `egressChainFlagOn`: the verdict step, the token step ("on the session's own paths") and the notice version.
- `model.likec4.json` is regenerated. Run `c4-code-syntax.test.ts`, `c4-render.test.ts` and `plugins/soleur/test/c4-count-parity.test.sh`.

### Sequencing

The ADR describes the code at merge. Production holds it only from the first flag-on.

## Guard Contract

### Guard 1 — GraphQL gets the credential only when checked

**Property.** No request to `/graphql` leaves with the credential unless every repository, id and field in it was resolved by the table to the
session's own repositories, by name.

**Assembly.** `matchPolicy` returns the `graphql` route for every spelling; `classifyRequest` is the only caller of `rewriteGraphqlRead`; the walk has
one lookup for all fields. The table decides reach: its links into own kinds, its type conditions, and the session's repository list. The path rule
in `secretsPathRules` must agree. The token's scope is the only control for a reused name.

**Threat model.** Deliberate evasion by a prompt-injected agent. Accepted: the reference fields of linked items, the settings of a fork's `parent`,
the reused name above, and the use of the shared rate limit by large pages.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | The field lookup returns "allowed" for an unknown field | RED |
| 2 | `classifyRequest` skips the call and injects the client's body | RED |
| 3 | Only the first of two aliased `repository` fields is checked | RED |
| 4 | `followRenames: false` is not added | RED |
| 5 | A fragment is checked in its declared type, not where it is used, so a linked item gives its body | RED |
| 6 | `node(id:)` accepts an address with a listed name as a prefix (`o/r-private`), or a real node id | RED |
| 7 | A variable's value is checked, but its default is used when the value is absent | RED |
| 8 | A directive, a second operation or a subscription passes | RED |
| 9 | `headRepository` or `parent` leads to the own-repository kind. A test walks the table and allows only the listed links into own kinds | RED |
| 10 | An unlisted type condition keeps the outer kind | RED |
| 11 | `constructor`, `toString` or `__proto__` as field, argument or variable is found through the prototype | RED |
| 12 | The case is changed before the ASCII check (U+212A) | RED |
| 13 | Two arguments of the same name: the first is checked, the second printed | RED |
| 14 | The output is measured after printing, not during the walk | RED |
| 15 | An `email` field is added to the table | RED |
| 16 | Harness: the refusal test's case list is empty | RED |
| 17 | `GraphQL-Features` with another value than `merge_queue` passes | RED |
| 18 | Must pass: a query with other aliases, field order and white space than gh sends | GREEN |

### Guard 2 — GitHub receives only the hook's text

**Property.** The body sent to `/graphql` is byte for byte the body that `rewriteGraphqlRead` returned. Client values of variables can still be in it.

**Assembly.** The `graphql` result of `classifyRequest` carries the body; `inject` in `intercept.ts` sets it and scans it; the `inject` arm of
`handler.ts` builds the forwarded request; `guardRequestReply` compares the two before encoding; iron-proxy applies it. The Cloudflare adapter
has its own `inject` arm.

**Threat model.** Accidental drift between the core and an adapter. Accepted: a fault inside the pinned injector, covered by the session rows.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `handler.ts` uses `req.body()` for class `graphql` | RED |
| 2 | An empty verdict body is forwarded, so iron-proxy keeps the client's | RED |
| 3 | The stand-in scan runs only on the client's body | RED |
| 4 | A verdict for a REST write carries a body | RED |
| 5 | The conformance runner reports 0 GraphQL rows and exits 0 | RED |
| 6 | Must pass: a rewritten body longer than the client's, and a shorter one from a query padded with blanks | GREEN |

### Guard 3 — the gh in the image is the named one

**Property.** The gh binary in the image and in the session rows comes from the package whose sha256 is in the Dockerfile.

**Assembly.** The one `RUN` layer that installs gh and checks `gh --version` as found on `PATH`, `measure.test.sh`, and the fixture file's version. No
other line may install gh.

**Threat model.** Accidental drift. Anchor: the sha256 must match bytes on GitHub's release, which the commit cannot change.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | `sha256sum -c` is removed, or its failure ignored | RED |
| 2 | A second gh install, or the GitHub CLI apt source, is added after the first | RED |
| 3 | `GH_VERSION` changes and the fixtures do not | RED |
| 4 | The Dockerfile test finds no gh layer and passes | RED |
| 5 | Must pass: the layer is split over more lines | GREEN |

## Infrastructure, Encryption and Task Design

No new server, secret, vendor, store, connection or workflow. PR 3's job runs by dispatch from its branch and is removed before the merge, so those
three sections do not apply.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---|---|---|
| 1 | "Parse the query and its variables in the hook, on the server side, under the existing body cap and decision budget." [issue #14892] | PR 4, `graphql-read.ts` | mapped |
| 2 | "Allow it only when every repository it reaches is on the session's list. Refuse anything the check cannot resolve." [issue #14892] | PR 4, Guard 1 | mapped |
| 3 | "Decide each of these explicitly, each with a test: aliases and several repositories in one query, fragments, variables, lookups by global id" [issue #14892] | PR 4a tests | mapped |
| 4 | "Measure what a repository-limited token can really read over GraphQL, so the ADR states a fact and not an inference." [issue #14892] | PR 3 | mapped |
| 5 | "Update the agent text for `graphql-refused`, the audit class and ADR-325." [issue #14892] | PR 4c, PR 4d | mapped |
| 6 | "A mutation needs an approval card that names its repository, resolved server-side, or it is refused (R38)." [issue #14892] | PR 4 refuses mutations; PR 2 uses the REST card | mapped |
| 7 | "`gh pr view`, `gh pr list`, `gh issue view` and `gh repo clone` work for the session's own repositories, shown by session rows on the real proxy." [issue #14892] | PR 4c rows | mapped |
| 8 | "With the broker off, nothing changes." [issue #14892] | acceptance criterion 8 | mapped |
| 9 | "The CLO has re-screened the change" [issue #14892] | PR 4d | mapped |
| 10 | "feel free to look at more recent gh commands as well if we need to upgrade" [brief] | PR 1 | mapped |
| 11 | "Everything now" [brief] | all four PRs | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|---|---|---|
| PRs 1 to 4 | asks 1–11 | asked |
| `gh pr checks`, `gh issue list`, `gh repo view` | — | inferred — justification: they use the same queries and node kinds, and the owner accepted them in the brainstorm's scope |
| Fixture capture script | — | inferred — justification: TR7 asks for real captures, and one command keeps a gh update cheap |
| `--allow-escape-sequences`, telemetry and event request | — | inferred — justification: gh 2.108.0 breaks the log command and adds two outgoing requests |
| Cloudflare adapter change | — | inferred — justification: the verdict type changes, and an adapter that ignores the body would send the client's |
| Runbook row | — | inferred — justification: the existing table names the refusal and becomes wrong |

### Split Assessment

- Subsystems touched: 5 — `apps/web-platform/server`, `apps/web-platform/test`, `.github/workflows`, `knowledge-base/engineering`, `knowledge-base/legal`
- Planned files: about 60 | Estimated changed lines: about 3,000 (PR 1: 250, PR 2: 350, PR 3: 250, PR 4: 2,150)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: split — the four pull requests above. PR 4 stays whole, because the check may not merge without its legal records.

## Domain Review

**Domains relevant:** Engineering, Legal, Product (carried forward from the brainstorm)

### Engineering

**Status:** reviewed
**Assessment:** seven rulings at plan review, all applied. For `/graphql` the hook and the token's scope are the only controls. The CTO advised doing
PR 4 later; the owner chose now.

### Legal

**Status:** reviewed
**Assessment:** design approved with edits (2026-12-28), all applied. Gate B-6 is met for reads if PR 3 passes; none of r3, r4, r8, r9 and r10 fires.
PRs 1 to 3 may go ahead. PR 2 needs no record change unless it adds an endpoint, a body member or a card field. No flag-on is covered.

### Product

**Status:** reviewed
**Assessment:** CPO sign-off with conditions (2026-12-28), all applied. PRs 1 to 3 may start; PR 4's policy code waits for the gate. No UI file
changes, so no wireframe is due. Final texts go to the CPO, then to the copywriter.

**Brainstorm-recommended specialists:** `soleur:marketing:copywriter`, in PRs 2 and 4.

## Acceptance Criteria

1. The image build fails when the gh package's sha256 differs, and prints `SOLEUR_GH_INSTALLED` with 2.108.0. The job-log command works in the
   sandbox, and no request for event subscriptions goes upstream.
2. `sdk-open-pull-request` passes: one card and one POST for the first request. A repeat shows the already-used text and a new card, no second POST.
3. ADR-325 holds PR 3's dated result before PR 4's policy code is written, and #14892 records a decision for each of the eight checks.
4. `pc-graphql-reads` passes for `gh pr list`, `gh pr view`, `gh pr checks`, `gh issue list`, `gh issue view`, `gh repo view` and
   `gh repo clone`.
5. `sdk-graphql-stub` passes: over 100 checks, over 100 comments, more than 30 items, a hidden linked item that does not fail the command, a fork's
   clone, and refused project cards if PR 3 found private data.
6. `sdk-graphql-refusals` passes: one command per subreason, its exact text, nothing upstream, and the command it names then works.
7. Each row of the three mutation matrices was run and gave its expected result. The list is in the pull request.
8. The hook and injector peak stays at or below 262,144 kB after 400 queries at the limits.
9. With the flag off, only three changes reach a session (the two of property 8, and the third in "Changes to PR 4"), no broker module is loaded (`dark-boundary.test.ts`), and the flag reads 0 in dev and prd at each merge.
10. The CPO approved the agent texts of PRs 1, 2 and 4. The CLO attested PR 4's final head against the eight points in `plan-rulings.md`, and
    that no email address is requested.
11. No log line, fixture or workflow output holds a private repository's content, a private name that is not already public, a credential, or query
    text from a session.
12. After the deploy of PR 1, #14892 records whether the image scan recognises the gh package.

## Test Scenarios

- A query names an own and another repository under two aliases → `graphql-repository`, nothing sent.
- A fragment used on an own and on a linked issue → the linked one is limited to reference fields.
- `node(id:)` with an own address, another repository's, one with a suffix, a leading zero, `#fragment`, an upper-case host, and a real id → only the
  first passes.
- A session repository was renamed and its old name is not reused → an error. The name is reused → the hook cannot tell; a private new repository
  returns nothing, a public one is readable as without a credential.
- An own repository with capital letters in its name → later pages still work.
- A linked issue in a private repository the token cannot see → the own issue is shown, the command succeeds.
- A body of 16 KiB + 1, 1,001 tokens, depth 25, a fragment cycle, the 195 MB fragment bomb, invalid UTF-8, a byte order mark → `graphql-form`.
- `gh pr view --json autoMergeRequest` → GitHub is not asked for the email.
- `gh repo clone soleur` and `gh issue list --assignee @me` → `graphql-field` with the way out.
- `rewriteGraphqlRead` is synchronous, and there is no await between the gate and the inject. So the flag is read once per request.

## Risks

| Risk | Response |
|---|---|
| PR 3 fails the gate | PRs 1 and 2 still stand; PR 2's texts read correctly without PR 4 |
| The App token reads more or less than the workflow token | Measured before any flag-on, dev included (#13946) |
| The parser exceeds the memory budget | Tight limits, a burst row, a smaller young generation as second lever |
| A gh update changes its queries | Missing captures and the rows fail before merge |
| A repository renamed during a session gives "not found" over GraphQL, while REST redirects | Accepted: a new session starts only with the current name |
| github.com is down during an image build | The build fails, as the OpenCode download already does. The CTO accepts it |
| PRs 1 and 2 edit the same files; ADR, notice or C4 count conflicts with other work | Fixed merge order, and a check against main just before merge |

## Non-Goals

- GraphQL writes and `search` lists: tracked by #11625.
- GitHub reads with web access off: #14778.
- Turning the broker on: #13946, after #14942.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty or has no threshold fails `deepen-plan` Phase 4.6. This one is filled.
- Do not lower-case the address sent to `resource(url:)`; a repository with capitals would silently lose its later pages.
- Do not log a parser error: graphql-js puts query text in the message.
- `vend-rest-body.ts` refuses a title that ends in a line break. The prompt's command must not read the title from a file.
- Import `graphql/language`, not its `index.mjs`: the package has no types for that file.
- A bare `"github.com"` string in the new files fails the census of inject hosts. Use `GITHUB_HOST`.
- Section 19 must not say that GitHub gets only text that Soleur wrote: the agent's variable values pass.
- `graphql_refused` in `sdk-sandbox-driver.mts` runs `gh pr list`, which PR 4 allows. Use `gh pr create` there.
