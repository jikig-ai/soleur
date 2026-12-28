---
title: Merge-only approval
issue: 14893
lane: cross-domain
brand_survival_threshold: single-user incident
status: draft
blocked_by: [12668, 11637, 13618]
---

# Feature: Merge-only approval

Decisions and reasons: `knowledge-base/project/brainstorms/2026-12-28-merge-only-approval-brainstorm.md`.

## Problem Statement

Every push and every pull request an agent makes waits for its own approval card. A card for one push shows a fragment of the
work, and many cards teach people to approve without reading. The owner wants to approve once, at the merge, with the whole
change in view.

## Goals

- An agent pushes to its conversation's branch and opens its pull request without a card per step.
- An agent cannot merge without the Owner's approval of that exact pull request and commit.
- The Owner sees every uncarded push and can stop them.
- With the feature off, nothing changes.

## Non-Goals

- Uncarded writes through the credential broker.
- Auto-merge.
- Merging in repositories with a merge queue, adopting an existing branch or pull request, and editing a pull request's title or
  body without a card: deferred to #14896.
- Closing #12668. It is separate work that comes first.
- Detecting personal data or private text in a push.

## Functional Requirements

Wireframes: `knowledge-base/product/design/approvals/merge-and-publish-approval.pen`. Frames by requirement: FR1 and FR5 frame 05, FR2
frames 03 and 04, FR4 frames 01 and 02, FR6 frame 07, FR7 frames 02 and 06.

### FR1: Uncarded push

In an eligible session the agent pushes to the branch Soleur named for the conversation, without a card, after the scan passes.

### FR2: Conversation publishing card

A public repository, a repository whose visibility is unknown, or a private one whose CI can use secrets needs one card per
conversation. The card shows the repository, branch, end date, CI workflows, how to withdraw and, for a public repository, that
anyone can read what is pushed. It covers later pushes and the pull request.

### FR3: Uncarded pull request

The agent opens one pull request from its own branch into the default branch without a further card.

### FR4: Merge card

Only the Owner can approve. The card shows the target branch, exact commit, files changed, flags for sign-in, payments, data,
dependencies and deployment, check results for that commit, that it may go live, and how to undo it. Failing or running checks
remove Approve. No checks shows a warning. The card never says "reviewed".

### FR5: Visibility and stopping

The conversation shows one line per push without a card: branch, commit and link. The Owner can stop uncarded pushes for the
conversation or the workspace, from the next push. The texts say that stopping does not unpublish anything.

### FR6: Workspace setting

Off by default. Only an Owner can turn it on, after a confirmation that says what it allows. No agent tool can change it.

### FR7: Clear refusals

A scan hit, a merge queue, a moved branch or an ended permission each gives a plain message: what did not happen and what to do.
A secret is never shown.

## Technical Requirements

### TR1: Eligibility

Uncarded mode needs a session whose broker posture is `admitted`. Any other session keeps today's cards.

### TR2: Server-owned branch

The server derives and stores the branch, insert-once. The first push needs a branch that does not exist; later pushes are
fast-forwards from the last commit this conversation pushed. One ref per push. Refuse if the pull request has auto-merge armed.

### TR3: Publishing grant

A `publish_grant` table, opened in the transaction that consumes a single-use approval. Each push runs one atomic step that
re-checks Owner and membership, counts the push and writes the audit row. Ending conditions: brainstorm decision 7.

### TR3b: Expiry of requests

Merge and publishing requests expire after 24 hours, as other ADR-309 requests do. The 7-day grant starts when the approval is
used. Before use, a merge re-checks head, base and checks; publishing re-checks Owner, membership, visibility and workflows.

### TR4: Secret scan

Runs on all new commits, messages, file names, and the pull request's title and body, before the push token is minted. Fails
closed. Stores only the verdict and scanner version.

After a hit, the conversation message and the tool result may name the file, as plain text, only when the path itself passes the
scan, uses only `A-Z a-z 0-9 . _ / -` and has at most 200 characters. Otherwise they say "a file in this commit". The path never
goes to the audit row, logs, Sentry, notifications or a card. The CLO confirms this against the storage rule at plan time.

A hit pauses the conversation's branch, also where no publishing card was needed. Resuming needs a clean rescan and then an
Owner-approved publishing card. The card never overrides a hit.

### TR5: CI check

Reads the pushed commit's tree and the default branch for workflows that can use a secret, identity token, write token or
self-hosted runner. An unreadable file counts as a match. Runs at each push and at pull request open. Changes under
`.github/workflows` or `.github/actions` are not pushed without a card.

### TR6: Merge tool

Platform tool only. Sends `sha`. Binds repository, pull request, head, base, method and commit message. Re-reads the pull
request just before merging; refuses a draft, closed, fork, retargeted or moved one. A new push voids a pending merge card. No
fallback merge of any kind.

### TR7: Broker refusals

The broker refuses, card or not: the default branch, `main`, `master`, refs outside `refs/heads/`, deletes, more than one update
and push options. If the default branch cannot be read, refuse.

### TR8: Scoped tokens

Push, pull request and merge use tokens limited to the repository and the permissions the step needs. This changes the live push
path, so it needs its own regression tests.

### TR9: Audit

One durable row per uncarded push: workspace, conversation, requester, grant, repository, action, old and new commit, pull
request number, scan verdict and version, outcome and time. Never commit text, diff, title, body, author emails, matched secrets
or agent-chosen names. Set a retention limit; include it in the data export and in erasure.

### TR10: Flags

Two new flags, uncarded push and merge tool, both default off and failing to today's behaviour. `approval-queue` is on in
production, so it cannot keep this dark.

### TR11: Records

A new ADR owns the uncarded path. ADR-309 invariant 2 gains one exception and invariant 8 is clarified. ADR-311 and ADR-325 get
pointers.

## Gates

| Before | Needed |
|---|---|
| Starting to build | #12668 closed; the broker on for a Jikigai workspace; cards per task measured |
| Turning on for Jikigai | Merge card live; refusal tests green; enabling record, audit row and scan working; DPIA addendum; member notice |
| Turning on for a customer | All of the above; live texts and mirrors; terms version; overdue screening and interest assessment; opt-in through an `Auto` grant for a named action class |

First trial: a private Jikigai repository without a merge queue.

## Acceptance Criteria

- Tests refuse: a push to the default branch; a merge without approval over REST, `gh pr merge`, auto-merge and a fast-forward
  push; a merge after the head moved; a merge after the base changed.
- Each uncarded push has an audit row and a line in the conversation.
- Withdrawal, demotion, removal, a visibility change and expiry each stop the next push.
- With both flags off, existing approval tests pass unchanged.
