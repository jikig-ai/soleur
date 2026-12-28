---
title: "Credential broker: gh commands that use GraphQL"
date: 2026-12-28
issue: 14892
branch: feat-broker-graphql-repo-check
draft_pr: 14894
brainstorm: knowledge-base/project/brainstorms/2026-12-28-broker-graphql-repo-check-brainstorm.md
lane: cross-domain
brand_survival_threshold: single-user incident
---

# Feature: gh commands that use GraphQL, with the credential broker on

## Problem Statement

With the credential broker on, every GraphQL request is refused, so the agent's `gh pr view`, `gh pr list`, `gh issue view`,
`gh repo clone` and `gh pr create` fail. A GraphQL request does not carry its repository in its address, and the hook does not read
queries. The flag is off everywhere, so nobody is affected today.

## Goals

- The everyday `gh` read commands work for the session's own repositories.
- The agent can open a pull request, approved on the existing card.
- The gh version in the image is fixed and current.
- ADR-325 states what a repository-limited token reads over GraphQL as a measured fact.

## Non-Goals

- GraphQL mutations; `gh pr create` itself stays refused.
- List filters that use `search`.
- GitHub reads with web access off (#14778); turning the flag on.

## Functional Requirements

### FR1: gh version (PR 1)

The image installs gh 2.108.0 from its release `.deb`, checked against a committed sha256. A failed check fails the build. The build
prints the installed version.

### FR2: open a pull request (PR 2)

The agent text names the `gh api` command for `POST /repos/{owner}/{repo}/pulls`. The card shows repository, head and base. Approval
opens exactly one pull request.

### FR3: own-repository reads (PR 4)

These work through the real proxy with the image's gh: `gh pr list`, `gh pr view`, `gh pr checks`, `gh issue list`, `gh issue view`,
`gh repo view`, `gh repo clone`. `gh pr view` and `gh pr checks` also work on a pull request with over 100 checks.

### FR4: links to other repositories (PR 4)

A link from an own issue or pull request can show only id, number, title, URL, state and repository or owner name. A link the token
cannot see shows nothing and does not fail the command.

### FR5: refusals (PR 4)

A query that names another repository, or that the hook cannot resolve, is refused and no credential is sent. The text names the refused
form and its REST replacement, and never calls a filtered list complete.

### FR6: flag off

Nothing changes with the broker off.

## Technical Requirements

### TR1: accepted request

POST to exactly `/graphql`, no URL query, JSON content type, identity encoding. Body members only `query`, `variables`, `operationName`.
Exactly one operation, of type `query`. Directives, unknown fields and unresolved variables are refused. Parsing is bounded in tokens and
depth and stays inside the 4.5 s decision budget and the 3 MiB body cap.

### TR2: field table

A closed table keyed by path, deny by default. Root fields: `repository` with owner and name on the session's list, `__typename`, and
`__type` with a literal name and field names only. Aliases, fragments and several root fields are each resolved and checked.

### TR3: re-serialized body

The hook forwards its own printed query and variables, never the client's bytes. The stand-in check runs on the new body.
This is for GraphQL reads only: an approved write still goes on byte for byte.

### TR4: later pages

- `id` under an own pull request or issue is forwarded as `id: url`.
- `node(id: $id)` is accepted only when the value is exactly `https://github.com/{own repository}/(pull|issues)/{number}`, and is
  forwarded as `resource(url:)`.
- `isRequired(pullRequestId: $id)` is forwarded as `isRequired(pullRequestNumber: {number})`: a URL fails there (measured).
- Real node ids, `nodes` and client-sent `resource` are refused.
- `--json id` then prints a URL; ADR-325 and the agent text say so.

### TR5: token reach (PR 3, gates PR 4)

With a repository-limited token:

1. every promised query shape works on the own repository, `resource(url:)` included;
2. another private repository in the organization returns nothing through `repository`, `resource`, `node`, a linked item, a count such as
   `totalCount`, or `owner{repositories}`. An authorized account first confirms that each target exists;
3. no private organization data is returned;
4. `projectItems` returns data, or an error that gh ignores ("Resource not accessible by");
5. whether `repository.issue(number:)` and `resource(url:)` follow an issue that was transferred to another repository. A form that follows is
   refused or replaced by one that does not; if neither is possible, the CLO rules again before PR 4 merges.

A failure of 2 or 3 stops PR 4. The logs are public: record outcomes only, never the private repository's name. Before any
flag-on, dev included, repeat with a Soleur App token that has the broker's own permissions, on a private own repository (recorded on #13946).
Until then ADR-325 and section 19 call the App token's reach inferred.

### TR6: controls that change

`secretsPathRules` gains `/graphql`, which cannot be limited by repository. ADR-325 states that the hook and the token's scope are the only
controls on that path, and that an `inject` verdict can carry a rewritten body.

### TR7: tests

- One test per construct in the issue's scope item 3, and one per refusal.
- Unit fixtures captured from the real gh, not written by hand.
- Session rows run the image's gh through the production policy, so a new gh version with a new query shape fails CI.
- The bundled hook is run, not only built, and its memory is measured against the 256 MiB chain budget.

### TR8: audit

An allowed read writes no line. A refusal uses the existing keys with `class: graphql` and a closed set of subreasons. Never logged: query
text, variables, the URL value, repository or owner names, node ids, aliases, operation names, parser errors, response content.

### TR9: legal records (PR 4)

- DPIA memo section 19, with markers at B-6, B-10, R2, section 15 item 10 and section 18 items 1 to 3.
- Section 19 has its own item for the rewritten query, and states that for r10 and section 6 "the vend decision" includes the rewriting.
- Notice section 1.1, "Send with the token": Soleur rewrites the query, and the agent sees a URL as `id`.
- Notice `b11-v4`, `B11_NOTICE_VERSION`, the PA-43 tokens and the LIA re-read note.
- ADR-325's R38 text.
- CLO design ruling at plan time, and an attestation on the final head.

## Acceptance Criteria

- [ ] FR1 to FR6 hold, shown by session rows on the real proxy where a command is named.
- [ ] TR5's result is recorded in ADR-325 before PR 4's policy code is written.
- [ ] The CPO approved PR 2's and PR 4's agent texts, and the CLO attested PR 4.
- [ ] The flag reads 0 in dev and prd at every merge.
