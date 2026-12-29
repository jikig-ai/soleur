---
title: "Credential broker: gh commands that use GraphQL"
date: 2026-12-28
issue: 14892
branch: feat-broker-graphql-repo-check
draft_pr: 14894
lane: cross-domain
brand_survival_threshold: single-user incident
---

# Brainstorm: gh commands that use GraphQL, with the credential broker on

## What We're Building

With the credential broker on, `gh pr view`, `gh pr list`, `gh pr checks`, `gh issue view`, `gh issue list`, `gh repo view` and
`gh repo clone` work for the session's own repositories. The hook parses each GraphQL query, allows only what it can check, and
forwards its own rewritten query. The agent can open a pull request through the approval card that already exists for REST.

Four pull requests, in the owner's chosen scope ("Everything now", 2026-12-28):

1. **gh install.** gh 2.108.0 from its GitHub release `.deb` with a committed sha256, not from the apt repository.
2. **Pull requests over REST.** Agent text that names `gh api` on `POST /repos/{owner}/{repo}/pulls`, and a real-proxy row.
3. **Token reach.** Measure what a repository-limited token reads over GraphQL. It gates PR 4.
4. **GraphQL reads.** The checked and rewritten queries, with the ADR, DPIA and notice changes.

PRs 1 to 3 run in parallel. PR 4 starts after PR 3's result and merges after PRs 1 and 2.

## Why This Approach

The options for the check:

| Option | Verdict |
|---|---|
| A. Parse with graphql-js, closed table of fields by path, forward our own re-serialized query | Chosen (CTO) |
| B. The same with GitHub's schema vendored | Rejected: large, and stale as GitHub changes it |
| C. Allow any query and rely on the token's scope | Rejected: gate B-6 requires a repository check (CTO, CLO) |
| D. Allow gh's exact query texts | Rejected: gh's version, and so its texts, can change at an image build |

Forwarding our own output means that GitHub parses only text we wrote, so duplicate JSON keys, comments and escapes in the
client's body cannot be read in two ways.

## What Was Measured (2026-12-28)

Read-only, with the developer's own login unless stated. gh 2.106.0 ran; the source of 2.96.0 and 2.108.0 was compared.

- **The pin no longer resolves.** The Dockerfile pins gh 2.96.0. The apt repository serves only 2.108.0, so the documented
  fallback installs the newest. Which version production runs today was not confirmed: the build log shows no marker.
- **An upgrade does not remove GraphQL** from these commands. 2.97.0 to 2.108.0 fix about 18 security advisories.
- **`gh issue view` selects linked issues by default** (`parent`, `subIssues`; newer versions also `blockedBy`, `blocking`), and
  these can be in other repositories. The issue's two acceptance lines therefore conflict as written.
- **Node ids are forgeable.** An id embeds a repository id, but GitHub ignores it: this repository's id placed in a cli/cli pull
  request's id returned the cli/cli pull request. Decoding the id is not a check.
- **`gh pr checks` and long `gh pr view` page by node id.** This includes any pull request with over 100 checks, which this
  repository's own have.
- **`resource(url:)` can replace `node(id:)`.** `id: url` in the first query and `resource(url:)` for later pages return the same
  shape. `isRequired(pullRequestId:)` rejects a URL, so the rewrite must use `isRequired(pullRequestNumber:)`, which works.
- **Filtered lists use `search`:** `--search`, `--label`, `--draft` on `gh pr list`, and `--search`, `--label`, `--milestone` on
  `gh issue list`. `gh issue list --assignee` does not.
- **Introspection:** gh sends `__type(name:)` for `PullRequest`, `StatusCheckRollupContextConnection`, `WorkflowRun` and
  `SearchType` on these commands, cached 24 hours.
- **Not measured:** what a repository-limited token reads over GraphQL (PR 3), and real gh through the rewriter (PR 4).

## User-Brand Impact

- **Artifact:** the credential broker's GraphQL check (the hook's `/graphql` route) and the agent's `gh` commands behind it.
- **Vector:** an agent's query returns content of a private repository outside the session into the chat or a pull request, or
  partial data is reported as complete and the owner approves a change on it.
- **Threshold:** `single-user incident`.

## Key Decisions

| # | Decision | Decided by |
|---|---|---|
| 1 | Build all four pull requests now | Owner, 2026-12-28 |
| 2 | Option A: closed field table by path, deny by default, re-serialized body. POST to exactly `/graphql`, one operation of type `query`, keys `query`, `variables`, `operationName`; directives and unresolved variables refused | Ruled by CTO agent |
| 3 | Links to other repositories are references, not targets: only id, number, title, URL, state and repository or owner name are selectable, one level deep. A repository's `parent` may also give the settings `gh repo clone` requests | Ruled by CTO agent; accepted by CLO agent on conditions |
| 4 | A private linked item shows nothing, and never blocks the own issue. The agent says that some links may be missing | CPO agent |
| 5 | Later pages: the hook rewrites `id` to `id: url` and accepts only an exact own-repository URL, forwarded as `resource(url:)`. Real node ids, `nodes` and client-sent `resource` are refused. Fallback: refuse, with the REST form in the text | Ruled by CTO agent; confirmed by CLO agent, 2026-12-28 (r3 and r9 do not fire), on the transfer condition in decision 11 |
| 6 | Refuse `search`, `viewer`, `organization`, `user`, `__schema`. Allow `__type` with a literal name and field names, and `projectItems` under an own issue or pull request | Ruled by CTO agent |
| 7 | No GraphQL writes. Pull requests go over REST with the existing card. `gh pr create` itself stays refused, and the text names the replacement | Ruled by CTO agent; CPO and CLO agents agree |
| 8 | Refusal text names the refused form and its exact REST replacement. It never calls GraphQL as a whole refused, or a filtered list complete | CPO agent |
| 9 | An allowed GraphQL read writes no audit line, like a REST read. A refusal uses the existing keys with a closed set of subreasons. Query text, variables, names, node ids and operation names are never logged | CLO agent |
| 10 | The measurement gates PR 4. The workflow token is enough to start and to merge dark; a Soleur App token on a private own repository is needed before flag-on | Ruled by CTO agent |
| 11 | A transferred issue is not covered by decision 3, because later pages return comments and authors. PR 3 measures whether `repository.issue(number:)` or `resource(url:)` follows a transfer. If one does, that form is refused or replaced; if neither is possible, the CLO rules again | CLO agent |

## Non-Goals

- GraphQL mutations.
- `--search`, `--label`, `--draft` and `--milestone` lists over GraphQL. The refusal names the REST list with the same filter.
- GitHub reads with web access off (#14778), and turning the flag on.

## Open Questions

- Does a transferred issue lead to another repository, in the first query or on a later page? PR 3 measures it (decision 11).
- How much memory graphql-js adds to the hook, whose chain budget is 256 MiB. Measure in PR 4.
- `gh pr create`'s sign-off: the CPO ruled today's "open it on GitHub" text, so PR 2 needs the CPO's approval of the new text and
  the copywriter sign-off of #13618.

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Engineering

**Summary:** Feasible in the hook. PRs 1 to 3 are small and PR 4 is large. For `/graphql` the path rules cannot name a repository, so
the hook and the token's scope are the only two controls there. The CTO advised building PR 4 later, before customer workspaces;
the owner chose now.

### Legal

**Summary:** PR 4 can merge dark with a new DPIA memo section 19 (B-6, B-10, R2, section 15 item 10, section 18 items 1 to 3), notice
`b11-v4`, the ADR-325 text and a CLO attestation in the same pull request. The token's scope alone would not satisfy B-6. The
Article 30 amendments are due before flag-on, and gates C-1 to C-9 before customer workspaces.

### Product

**Summary:** Opening a pull request matters most to a founder, more than all the reads. The CPO advised holding PR 4 until usage after
flag-on shows the need, because it moves no design partner closer to the acceptance test; the owner chose now.

## Capability Gaps

- **Parser in the hook (Engineering).** `graphql` 16.14.2 is a devDependency only (`apps/web-platform/package.json`), and
  `hook-closure.test.ts` fails on a package outside `ADMITTED_PACKAGES`.
- **Rewritten body (Engineering).** The `inject` verdict in `intercept-contract.ts` has no body field. The iron-proxy adapter already
  sends a rewritten request with body bytes (`handler.ts`).
- **App-token probe (Engineering).** The earlier probe was retired in #14682 (`git log -S no_token_delta`).

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.
