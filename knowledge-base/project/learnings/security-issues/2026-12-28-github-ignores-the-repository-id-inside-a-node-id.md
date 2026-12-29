---
title: "GitHub ignores the repository id inside a GraphQL node id, so decoding it is no authorization check"
date: 2026-12-28
category: security-issues
module: apps/web-platform/server/credential-broker
issue: 14892
tags: [github, graphql, authorization, node-id, gh-cli, credential-broker]
---

# Learning: an id that names a repository does not bind the lookup to it

## Problem

The credential broker must allow a GitHub GraphQL query only when it targets the session's own repository. `gh pr checks`, and
`gh pr view` on a pull request with over 100 checks, send `node(id: $id)`, which names no repository. New-style node ids look like a way
out: `PR_` plus base64url of msgpack `[0, repositoryId, pullRequestId]`. A check could decode the id and compare the repository id.

## Solution

It cannot. This repository's id, placed in a cli/cli pull request's id, returned the cli/cli pull request. GitHub reads only the last
number. A client that writes its own query can pass that check for any pull request the token can read.

A checkable form exists, because a URL names its repository and GitHub does resolve by it:

- first query: forward `id` as `id: url`, so gh carries the URL as its id;
- later pages: accept only an exact own-repository URL, and forward `resource(url: $id)` instead of `node(id: $id)`;
- `isRequired(pullRequestId: $id)` in the same query then fails with NOT_FOUND. Forward `isRequired(pullRequestNumber: n)`.

Each query form was run against the live API. The real gh has not yet run through a rewriter. A URL did not follow three transferred
public issues; the repeat with a token limited to one repository is still open (spec TR5).

## Key Insight

A structured id that contains an owner is a description, not a binding, until the server is shown to reject a mismatch. The test is one
request: put owner A in an id of owner B's object and see which object comes back. Run it before a design depends on the id.

A rewrite of one variable must follow every use of it. The ruling covered `node(id: $id)` and missed the second use, three levels deeper.

## Session Errors

1. **Captures were written into the worktree.** `cd <scratchpad> && gh --version` failed because the directory did not exist, and the
   commands on the next lines ran in the old directory. Recovery: 18 files moved out before any commit. **Prevention:** `mkdir -p` the
   directory first, and write to absolute paths, so a failed `cd` cannot redirect the output.
2. **A measured fact was stated too narrowly to the reviewers.** Only `--search` was tested, so the prompt said only `--search` uses
   GitHub's search. The CTO found that `--label`, `--draft` and `--milestone` do too. Recovery: all were run and the spec corrected.
   **Prevention:** when a flag changes a client's request, capture its sibling flags in the same run.
3. **The first extraction missed queries.** The pattern required a variables section, which gh leaves out when there are none, so the
   schema lookups did not show. Recovery: the count of requests did not match the count printed. **Prevention:** compare the number of
   parsed items with the number of requests in the log.
4. **A turn ended on a commitment.** The stop hook caught it while the documents could already be written. Recovery: written in the same
   turn. **Prevention:** already enforced by `unkept-promise-hook.sh`.

## Tags

category: security-issues
module: apps/web-platform/server/credential-broker
