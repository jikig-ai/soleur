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

The agent text names the `gh api` command for `POST /repos/{owner}/{repo}/pulls`, with the description read from a file. The card shows repository, head and base. Approval
opens exactly one pull request.

### FR3: own-repository reads (PR 4)

These work through the real proxy with the image's gh: `gh pr list`, `gh pr view`, `gh pr checks`, `gh issue list`, `gh issue view`,
`gh repo view`, `gh repo clone`. `gh pr view` and `gh pr checks` also work on a pull request with over 100 checks.

### FR4: links to other repositories (PR 4)

A link from an own issue or pull request can show only id, number, title, URL, state and repository or owner name. A repository's `parent`
also gives the settings that `gh repo clone` requests; a requested team gives name, slug and organization login. A link the token cannot see
shows nothing and does not fail the command.

### FR5: refusals (PR 4)

A query that names another repository, or that the hook cannot resolve, is refused and no credential is sent. The text names the refused
form and its REST replacement, and never calls a filtered list complete. The live prompt says that lists stop at 30 items.

### FR6: flag off

With the broker off, only two things change: the image's gh is 2.108.0, and hosted sessions get `GH_TELEMETRY=false`. No broker code runs.

## Technical Requirements

### TR1: accepted request

POST to exactly `/graphql`, no URL query, JSON content type, identity encoding. Body members only `query`, `variables`, `operationName`.
Exactly one operation, of type `query`. Directives, unknown fields and unresolved variables are refused. Limits: 16 KiB body, 1,000
tokens, and after fragments are expanded depth 24, 2,000 selections and 64 KiB of output.

### TR2: field table

A closed table keyed by path, deny by default. Root fields: `repository` with owner and name on the session's list, `__typename`, and
`__type` with a literal name and field names only. Aliases, fragments and several root fields are each resolved and checked. The table names every
link that leads to an own kind, and no `email` field. The hook adds `followRenames: false`.

### TR3: re-serialized body

The hook forwards its own printed query and variables, never the client's bytes. The stand-in check runs on the new body.
This is for GraphQL reads only: an approved write still goes on byte for byte.

### TR4: later pages

- `id` under an own pull request or issue is forwarded as `id: url`.
- `node(id: $id)` is accepted only when the value is exactly `https://github.com/{own repository}/(pull|issues)/{number}` in ASCII. Letter case of
  the repository is ignored when comparing. It is forwarded as `resource(url:)` in the client's spelling.
- `isRequired(pullRequestId: $id)` is forwarded as `isRequired(pullRequestNumber: {number})`: a URL fails there (measured).
- Real node ids, `nodes` and client-sent `resource` are refused.
- `--json id` then prints a URL; ADR-325 and the agent text say so.

### TR5: token reach (PR 3, gates PR 4)

With a repository-limited token:

1. every promised query shape works on the own repository, `resource(url:)` included;
2. another private repository in the organization returns nothing through `repository`, `resource`, `node`, a linked item
   or `owner{repositories}`. A field that gives away only a count leaves the table. An authorized account first confirms that each target exists;
3. no private organization data is returned;
4. `projectItems` returns an error that gh ignores ("Resource not accessible by"). If it returns private data, the hook refuses it with a text that
   gh ignores;
5. whether `issue(number:)`, `issueOrPullRequest(number:)` and `resource(url:)` follow an issue that was transferred to another repository. A form that follows is
   refused or replaced by one that does not; if neither is possible, the CLO rules again before PR 4 merges;
6. whether a hidden linked item adds an `errors` entry;
7. what `statusCheckRollup` gives without the `statuses` permission;
8. whether `resource(url:)` follows an old repository name.

A failure of 2 or 3 stops PR 4. The logs are public: record outcomes only, never private content, and no private name that is not already public. Before any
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

- DPIA memo section 19, and every other record in the CLO's table in `plan-rulings.md`.
- Section 19 has its own item for the rewritten query, and states that for r10 and section 6 "the vend decision" includes the rewriting.
- Notice section 1.1, "Send with the token": Soleur rewrites the query, and the agent sees a URL as `id`.
- Notice `b11-v4`, `B11_NOTICE_VERSION`, the PA-43 tokens and the LIA re-read note.
- The merge author's email is removed from the query and never reaches GitHub.
- ADR-325's R38 text.
- CLO design ruling at plan time, and an attestation on the final head.

## Acceptance Criteria

- [x] FR1 to FR6 hold, shown by session rows on the real proxy where a command is named.
- [x] TR5's result is recorded in ADR-325 before PR 4's policy code is written.
- [x] The CPO approved the agent texts of PRs 1, 2 and 4, and the CLO attested PR 4.
- [ ] The flag reads 0 in dev and prd at every merge.
