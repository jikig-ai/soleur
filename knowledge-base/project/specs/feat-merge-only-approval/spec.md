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
Plan: `knowledge-base/project/plans/2026-12-28-feat-merge-only-approval-plan.md`. Requirements below include the CTO and CLO rulings and
the Owner's answers of 2026-12-28 and 2026-12-29.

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

In an eligible session the agent pushes to the branch Soleur named for the conversation, without a card, after the scan passes. A
push to any other branch gets today's card.

### FR2: Conversation publishing card

A public repository, one whose visibility is unknown, one whose CI can use secrets, or one that lists environments on GitHub needs a
card once per conversation and pull request. The card shows the repository, branch, end date, CI workflows, how to withdraw, and that the Owner will not see each push
before it goes out. For a public repository it also says that anyone can read what is pushed, commit messages, file names and the pull
request's text included, and not to approve if the work may contain customer data. If visibility is unknown, it says so and asks the
Owner to treat the repository as public. It covers later pushes to that branch and its one pull
request. A later pull request in the same conversation asks again.

### FR3: Uncarded pull request

The agent opens one pull request from its own branch into the default branch without a further card. The pull request tool does not
exist in web conversations today and has no approval check of its own; both come first, with a card.

### FR4: Merge card

Only the Owner can approve. The card shows the target branch, exact commit, files changed, flags for sign-in, payments, data,
dependencies and deployment, check results for that commit, that it may go live, and how to undo it. No card is shown while checks fail
or run, or while GitHub requires a review: a message says so, with a link. With no check runs it says "Soleur found no check runs". Text the agent wrote, the commit title included, appears only
under a label that says so. The card never says "reviewed", "safe", "secure", "verified" or "no secrets".

### FR5: Visibility and stopping

The conversation shows one line per push without a card: branch, commit and link. The Owner can stop uncarded pushes for the
conversation, or for the workspace by turning the setting off, from the next push. The texts say that stopping does not unpublish anything.

### FR6: Workspace setting

Off by default. Only an Owner can turn it on, in a workspace with one member, after a confirmation that says what it allows and that a
hosting service may publish previews. No agent tool can change it.

### FR7: Clear refusals

A scan hit, a merge queue, a moved branch or an ended permission each gives a plain message: what did not happen and what to do.
A secret is never shown.

## Technical Requirements

### TR1: Eligibility

Uncarded mode needs a session whose broker posture is `admitted`. Any other session keeps today's cards. It is switched on at least one
hour after the broker, so that tokens from earlier sessions have expired. In this version uncarded push and the merge tool work only in a
workspace with one member, and the server enforces it.

### TR2: Server-owned branch

The server names and stores one active branch per pull request. The first push needs a branch that does not exist; later pushes are
fast-forwards from the branch's live tip on GitHub. The push carries a lease on that tip, and the server checks ancestry itself, because a lease alone accepts a rewritten history. One ref per push. Refuse if the pull request has auto-merge armed.

### TR3: Publishing grant

A `publish_grant` table, opened in the transaction that consumes a single-use approval. Each push runs two atomic steps: *authorize*,
after the scan and before the token, re-checks Owner and membership, counts the push and writes the audit row as started; *settle*
records the outcome after the push. The grant ends when its pull request is merged or closed. The plan's table says what else ends it and
what restarts it.

### TR3b: Expiry of requests

Merge and publishing requests expire after 24 hours, as other ADR-309 requests do. The 7-day grant starts when the approval is
used. Before use, a merge re-checks head, base and checks; publishing re-checks Owner, membership, visibility and workflows.

### TR4: Secret scan

Runs on every new object, commit messages and file names included, and on the pull request's title and body, before the push token is
minted. "New" excludes only commits that GitHub confirms are in the default branch, and the branch's live tip on GitHub.
Whole objects are scanned, not diffs. Fails closed. The scan record stores only the verdict and scanner version.

Too much new content, an archive or a compressed file gives today's card instead. A value that the same
rule already flags anywhere in the default branch is not a new hit. Settings, ignore files and inline waivers in the repository have no effect.

After a hit, the conversation message and the tool result may name the file, as plain text, only when the path itself passes the
scan, uses only `A-Z a-z 0-9 . _ / -` and has at most 200 characters. Otherwise they say "a file in this commit". They may name a fixed
category, such as "looks like a private key", but no line number, excerpt, length or hash. The path never goes to the audit row, logs,
Sentry, notifications or a card; it is conversation content and is deleted with the conversation (CLO, 2026-12-28).

A hit pauses the conversation's branch, also where no publishing card was needed. Resuming needs a clean check-only run and then an
Owner-approved publishing card. The card never overrides a hit. While paused, the conversation's carded pushes to other branches are
refused too.

### TR5: CI check

Reads the pushed commit's tree and the default branch for workflows that can use a secret, identity token, write token or
self-hosted runner, and GitHub's list of environments. An unreadable file or list counts as a match. Runs at each push and at pull request open. Changes under
`.github/workflows` or `.github/actions` are not pushed without a card. The App has no `workflows` permission, so GitHub may refuse them
even with one: measure it, and offer no card that cannot work.

### TR6: Merge tool

Platform tool only. Sends `sha`. Binds repository, pull request, head, base, method and commit message. Re-reads the pull
request just before merging; refuses a draft, closed, fork, retargeted or moved one. Merges only when GitHub's merge state is clean and no
check run is failing or pending. An unknown state, or an unknown merge queue, refuses. A new push voids a pending merge card. No
fallback merge of any kind. An unclear answer is resolved by reading the pull request again.

### TR7: Broker refusals

The broker refuses, card or not: the default branch, `main`, `master`, refs outside `refs/heads/`, deletes, more than one update
and push options. If the default branch cannot be read, refuse.

### TR8: Scoped tokens

Push and merge use tokens limited to the repository and `contents: write`; opening a pull request uses `pull_requests: write`. This
changes the live push path, so it ships alone with its own regression tests.

### TR9: Audit

One durable row per uncarded push, pull request, merge and refused attempt: workspace, conversation, requester, authority, repository,
action, old and new commit, pull request number, scan verdict and version, outcome and time. The authority is the publishing grant, the
workspace setting (which Owner turned it on, and when) or the merge approval. Never commit text, diff, title, body, branch, author
emails, matched secrets or agent-chosen names. No push or merge runs if its row cannot be written.

Rows are deleted 36 months after creation (12 months for record-only rows), grants and settings 36 months after they end. All new tables
are in the data export. Account deletion
clears that person's ids; a personal workspace with no member left loses all its rows.

### TR10: Flags

Two new flags, uncarded push and merge tool, both default off and failing to today's behaviour. `approval-queue` is on in
production, so it cannot keep this dark.

### TR11: Records

A new ADR owns the uncarded path. ADR-309 invariant 2 gains one exception and invariant 8 is clarified. ADR-311 and ADR-325 get
pointers.

### TR12: Record-only step

Before uncarded push ships, the scan, CI check and records run on carded pushes in one Jikigai workspace, without changing any push. At
least 20 recorded pushes must meet the plan's limits first.

## Gates

| Before | Needed |
|---|---|
| Starting to build | #12668 closed; the broker on for a Jikigai workspace; cards per task counted (recorded only, no pass mark) |
| Turning on for Jikigai | Merge card live; refusal tests green; enabling record, audit row and scan working; DPIA addendum; interest assessment; member notice; a recorded erasure run; a trial workspace with one member |
| Turning on for a customer | All of the above; the full DPIA and counsel's answer to Q-1; live texts and mirrors; terms version; overdue screening and interest assessment; opt-in through an `Auto` grant for a named action class |

First trial: a private Jikigai repository without a merge queue.

## Acceptance Criteria

- Tests refuse: a push to the default branch; a merge without approval over REST, `gh pr merge`, auto-merge and a fast-forward
  push; a merge after the head moved; a merge after the base changed.
- Each uncarded push has an audit row, which names its authority, and a line in the conversation.
- A planted secret stops the push before a token exists and appears in no row, log, Sentry event or notification.
- Withdrawal, demotion, removal, a visibility change and expiry each stop the next push.
- With both flags off, existing behaviour is unchanged, including the registered tools and the prompt.
