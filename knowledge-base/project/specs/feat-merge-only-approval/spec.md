---
title: Merge-only approval
issue: 14893
lane: cross-domain
brand_survival_threshold: single-user incident
status: draft
blocked_by: [12668]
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
- With the feature off, nothing changes. The broker refusals (TR7) are the exception: they have no flag.

## Non-Goals

- Uncarded writes through the credential broker.
- Auto-merge.
- Merging in repositories with a merge queue, adopting an existing branch or pull request, and editing a pull request's title or
  body without a card: deferred to #14896.
- Closing #12668. It is separate work that comes first.
- Detecting personal data or private text in a push.
- Scanning the two existing writes to the default branch (#14926), and limiting the token of today's carded push (#14927).

## Functional Requirements

Wireframes: `knowledge-base/product/design/approvals/merge-and-publish-approval.pen`. Frames by requirement: FR1 and FR5 frame 05, FR2
frames 03 and 04, FR4 frames 01 and 02, FR6 frame 07, FR7 frames 02 and 06. Images 51 to 56 show the push card with a reason, more
refusals, the two versions of the setting for the test and after it, the test version of the "Allow pushes" card, and the merge card after a
decision. The wording is in `texts.md`.

### FR1: Uncarded push

In an eligible session the agent pushes to the branch Soleur named for its pull request, without a card, after the scan passes. A push to
any other branch gets today's card.

### FR2: Publishing card

A public repository, one whose visibility is unknown, or one whose CI can use secrets needs a card once per pull request. It comes only
after a clean check. The title is "Let this conversation send work to its own branch on GitHub" ("… in a public GitHub repository" if it
is public), the button "Allow pushes". The card shows the repository, branch, end date, CI workflows and how to withdraw, says that the
Owner will not see each push before it goes out, and that Soleur will not merge without asking. For a public repository it also says that anyone can
read what is pushed, commit messages, file names and the pull request's text included, and not to approve if the work may contain customer
data. If visibility is unknown, it says so and asks the Owner to treat the repository as public. It covers one branch and one pull request;
a later one in the same conversation asks again.

### FR3: Uncarded pull request

The agent opens one pull request from its own branch into the default branch without a further card. The pull request tool does not
exist in web conversations today and has no approval check of its own; both come first, with a card.

### FR4: Merge card

Only the Owner can approve. The card shows the target branch, exact commit, files changed, flags for sign-in, payments, data,
dependencies and deployment, check results for that commit, that it may go live, and how to undo it. No card is shown while checks fail
or run, or while GitHub requires a review: a message says so, with a link. The same holds when GitHub does not force a pull request on the target branch.
With no check runs it says "Soleur found no automatic tests for this version". Text the agent wrote, the commit title included, appears only
under a label that says so. The card never says "reviewed", "safe", "secure", "verified" or "no secrets".

### FR5: Visibility and stopping

The conversation shows one line per push without a card: branch, commit and link. The Owner can stop uncarded pushes for the
conversation, or for the workspace by turning the setting off, from the next push. The texts say that stopping does not unpublish anything.

### FR6: Workspace setting

Off by default. Only an Owner can turn it on, in a workspace with one member, after a confirmation that says what it allows and that a
hosting service may publish previews. It also says that knowledge-base sync still saves to the default branch without a check. While the
setting is on, the agent's diagram tool is off. No agent tool can change the setting, and the page shows it only while the feature is on.

### FR7: Clear refusals

A scan hit, a block by GitHub's push protection, a merge queue, a moved branch or an ended permission each gives a plain message: what did
not happen and what to do.
A secret is never shown.

Texts: `knowledge-base/project/specs/feat-merge-only-approval/texts.md`.

## Technical Requirements

### TR1: Eligibility

Uncarded mode needs a session whose broker posture is `admitted`. Any other session keeps today's cards. It is switched on at least one
hour after the broker, so that tokens from earlier sessions have expired. In this version uncarded push and the merge tool work only in a
workspace with one member, and the server enforces it.

### TR2: Server-owned branch

The server names and stores one active branch per pull request. The first push needs a branch that does not exist; later pushes are
fast-forwards from the branch's live tip on GitHub, read once per push. The push carries a lease on that tip, and the server checks ancestry itself, because a lease alone accepts a rewritten history. One ref per push. Refuse if any open pull request from that branch has auto-merge armed, or if this cannot be read.

### TR3: Publishing grant

The grant is part of the row that `conversation_publish` keeps for each branch and pull request, opened in the transaction that consumes a
single-use approval. Each push runs two atomic steps: *authorize*, after the scan and before the token, re-checks Owner, membership,
setting, visibility and stop, and writes the event row as started; *settle* records the outcome after the push, on every exit. The grant
ends after 7 days or when its pull request is merged or closed. A stop, a pause or turning the setting off also ends every pending or
approved publishing request. The plan says what restarts pushing.

### TR3b: Expiry of requests

Merge and publishing requests expire after 24 hours, as other ADR-309 requests do. The 7-day grant starts when the approval is
used. Before use, a merge re-checks head, base and checks; publishing re-checks Owner, membership, visibility and workflows.

### TR4: Secret scan

Runs on every new object, commit messages and file names included, and on the pull request's title and body, before the push token is
minted. "New" excludes only commits that GitHub confirms are in the default branch, and the branch's live tip on GitHub.
Whole objects are scanned, not diffs. Fails closed. The scan record stores only the verdict and scanner version.

Too much new content, an archive or a compressed file gives today's card instead in a private repository, and a refusal in a public or unknown one. A value is not a new hit if the same rule flags it in the
old version of the same path in the default branch. Settings, ignore files and inline waivers in the repository have no effect.

After a hit, the conversation message and the tool result may name the file, as plain text, only when the path itself passes the
scan, uses only `A-Z a-z 0-9 . _ / -` and has at most 200 characters. Otherwise they say "a file in this commit". They may name a fixed
category, such as "looks like a private key", but no line number, excerpt, length or hash. The path never goes to the audit row, logs,
Sentry, notifications or a card; it is conversation content and is deleted with the conversation (CLO, 2026-12-28).

A hit, and a block by GitHub's push protection, pauses the conversation, also where no publishing card was needed. Resuming needs a clean check-only run and then an
Owner-approved publishing card. The card never overrides a hit. While paused, all other pushes and new pull
requests of the conversation are refused, through the broker too.

### TR5: CI check

Reads the pushed commit's tree and the default branch for workflows that can use a secret, identity token, write token or
self-hosted runner. A job with an environment, a reusable workflow, missing permissions and a file that cannot be read count as a match. Runs at each push and at pull request open. A workflow that can merge or push by itself keeps today's card for every push. A known config file of an outside build service needs the
publishing card. Changes under
`.github/workflows` or `.github/actions` are not pushed without a card. The App has no `workflows` permission, so GitHub may refuse them
even with one: measure it, and offer no card that cannot work.

### TR6: Merge tool

Platform tool only. Sends `sha`. Binds repository, pull request, head, base (name and commit) and method. The server writes the merge message; none of it comes from the agent. Re-reads the pull
request just before merging; refuses a draft, closed, fork, retargeted or moved one. Merges only when GitHub's merge state is clean and no
check run is failing or pending. An unknown state, or an unknown merge queue, refuses. GitHub must force a pull request on the target
branch and block force pushes and deletion there, without a bypass for the App and with auto-merge off; missing or unreadable rules refuse. The
tool exists only in a session whose broker posture is `admitted`. The merge commit names the approval id. A new push voids a pending merge card. No
fallback merge of any kind. An unclear answer is resolved by reading the pull request again.

### TR7: Broker refusals

The broker refuses, card or not: the default branch, `main`, `master`, refs outside `refs/heads/`, deletes, more than one update
and push options. If the default branch cannot be read, refuse. Once uncarded push exists, it also refuses the conversation's open
branch, so that every push there goes through the scan.

### TR8: Limited tokens

The new calls use tokens limited to the repository: `contents: write` for push and merge, `pull_requests: write` for opening a pull request,
read-only for the checks, except where GitHub shows a repository setting only to a token with
`contents: write`. Today's carded push keeps its token (#14927).

### TR9: Audit

One durable row per uncarded push, pull request, merge, refused attempt, fallback to a card, and start or end of a permission: workspace, conversation, requester, authority, repository,
action, old and new commit, pull request number, scan verdict and version, stage, closed reason, outcome and time. For a merge also the
approver, merge commit, state of the checks and card text version. The authority is the publishing grant, the
workspace setting (which Owner turned it on, and when) or the merge approval. Never commit text, diff, title, body, branch, author
emails, matched secrets or agent-chosen names. No push or merge runs if its row cannot be written.

Rows are deleted 36 months after creation (12 months for fallbacks to a card), settings 36 months after they end. All new tables
are in the data export. Account deletion
clears that person's ids; a personal workspace with no member left loses all its rows.

### TR10: Flags

Two new flags, uncarded push and merge tool, both default off and failing to today's behaviour. `approval-queue` is on in
production, so it cannot keep this dark.

### TR11: Records

A new ADR owns the uncarded path. ADR-309 invariant 2 gains one exception and invariant 8 is clarified. ADR-311 and ADR-325 get
pointers.

### TR12: Proof before the card goes

The scanner is replayed over at least 300 past merges, reported per rule. Then every push in one Jikigai workspace runs the real order of
steps while it still shows a card. Only after that live test, and only after the Owner has confirmed the new setting text, may a push skip the card. Until then the checks go on.

## Gates

| Before | Needed |
|---|---|
| Starting to build | #12668 closed. The measuring task and the broker refusals (TR7) may start now |
| The live test | The broker on in that workspace (#11637, after #14883 and #14892); replay done; legal records in place; a named private repository without third-party data; one member |
| The trial | The live test passed. Cards are counted once, here, without a pass mark |
| Turning on for a customer | All of the above; the trial decided; at most 1 in 20 merged pull requests with a false alarm; both default-branch writes scanned (#14926); the full DPIA and counsel's answer to Q-1; live texts and mirrors; terms version; overdue screening and interest assessment; opt-in through an `Auto` grant for a named action class |
| The first partner, who approves on the merge card | All of the above; the conditions that replace C3 (#14928) |

First trial: a private Jikigai repository without a merge queue.

## Acceptance Criteria

- Tests refuse: a push to the default branch; a merge without approval over REST, `gh pr merge`, auto-merge and a fast-forward
  push; a merge after the head moved; a merge after the base changed.
- Each uncarded push has an audit row, which names its authority, and a line in the conversation.
- A planted secret stops the push before a token exists and appears in no row, log, Sentry event or notification.
- An approval given after a stop opens nothing.
- A new way to write to GitHub turns a test red until its approval rule is recorded.
- Withdrawal, demotion, removal, a visibility change and expiry each stop the next push.
- With both flags off, existing behaviour is unchanged, including the registered tools and the prompt.
