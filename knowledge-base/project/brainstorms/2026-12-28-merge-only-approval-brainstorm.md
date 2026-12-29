---
title: Ask the owner to approve the merge, not each push or pull request
date: 2026-12-28
issue: 14893
related: [12668, 11637, 13618, 14892, 9601]
pr: 14895
lane: cross-domain
brand_survival_threshold: single-user incident
---

# Merge-only approval

> Some decisions here were changed on 2026-12-29, for example one publishing card per pull request instead of per conversation, and no cap on
> pushes. The plan's "Owner Decisions" table is current: `knowledge-base/project/plans/2026-12-28-feat-merge-only-approval-plan.md`.

## What We're Building

An agent in a web conversation pushes to a branch that Soleur names, and opens its pull request, without an approval card each
time. The workspace Owner approves the merge on a card tied to the exact pull request and commit.

Public repositories, and private ones whose CI can use secrets, get one publishing card per conversation. Other private
repositories need no card before the merge.

The feature ships switched off, behind its own flags and an Owner-only workspace setting.

## Why This Approach

A pull request shows the whole change with its checks; a card for one push shows a fragment. Many cards also train people to
approve without reading.

Three shapes were compared:

| Approach | Verdict | Reason |
|---|---|---|
| A second allow path in the credential broker | Rejected | The broker cannot read every pushed object, so content cannot be scanned reliably. ADR-311 Decision 4 requires an approval row for every write. |
| A reusable approval row | Rejected | It breaks ADR-309 invariant 2 (single use). |
| Uncarded pushes only through Soleur's own push tool, to a branch the server names | **Chosen** | The server already pushes a pinned commit from a private copy, so it can scan it. The broker keeps a card for every write. |

## Order (owner decision, 2026-12-28)

1. Close #12668: command-line pushes, pull requests, workflow starts and merges must not bypass the Owner.
2. Turn the credential broker on for a Jikigai workspace and measure cards per task (#13618, second item), before any card goes
   away. Otherwise the baseline is lost.
3. Build this feature. The spec and plan are written now.

## Key Decisions

| # | Decision | By |
|---|---|---|
| 1 | The first version includes a merge card. | Owner |
| 2 | Public repositories: one card per conversation, and only with a tested secret scan before every push. Security and the CTO preferred a card for every push; the Owner chose this knowing it. | Owner |
| 3 | #12668 and the broker come first. | Owner |
| 4 | Only the platform push tool pushes without a card. The broker keeps a card per write and gains refusals: default branch, `main`, `master`, refs outside `refs/heads/`, deletes, more than one ref update, push options. | CTO |
| 5 | The server derives and stores the branch. The first push needs a branch that does not exist; later pushes need the remote tip to equal the last commit this conversation pushed. Existing branches keep a card in version one. | CTO |
| 6 | The publishing permission is its own `publish_grant` record, opened by consuming a normal single-use approval. Each push re-checks the Owner and membership, counts the push and writes the audit row in one step. | CTO |
| 7 | The grant ends on withdrawal, Owner demotion, requester removal, a repository or visibility change, a merged or closed pull request, a foreign branch tip, expiry, the push limit, or a scan hit. Starting values: 7 days and 100 pushes, unmeasured. | CTO |
| 8 | The publishing card names the CI workflows that can use secrets. A new card is needed only when that set gains a workflow, trigger, secret, permission or self-hosted runner. Changes under `.github/workflows` or `.github/actions` are never pushed without a card. | CTO |
| 9 | Merge is a platform tool only: the REST merge call with `sha`. The approval binds repository, pull request, head commit, base branch, method and commit message. Failing or pending checks refuse; no checks is shown as a warning. | CTO |
| 10 | Auto-merge is never armed. Merge-queue repositories are refused before a card is made, with a message to merge on GitHub. | CTO |
| 11 | Uncarded mode needs a session admitted to the broker (an allow-list), because other sessions can hold a GitHub token with write access. | CTO |
| 12 | Force pushes and branch deletes are refused on the uncarded path. Comments keep their card, on the agent's own pull request too. | CPO, CTO |
| 13 | The merge card never says "reviewed". It shows the agent's words, labelled as such, beside facts Soleur computed. | CPO |
| 14 | The secret scan is a condition of switching on, under GDPR Article 32, because it replaces a person's look. Only the verdict is stored. | CLO |
| 15 | Customers keep their push cards until the live texts, terms and screening are updated and the workspace opts in. | CLO |
| 16 | No announcement while it is off. | CMO |
| 17 | Merge and publishing requests expire after 24 hours. A scan hit pauses the branch until a clean rescan and an Owner-approved publishing card. The message may name the file under strict limits, never the value. | CTO |
| 18 | Visual design: `knowledge-base/product/design/approvals/merge-and-publish-approval.pen`, screenshots 42 to 50 beside it. New copy needs a copywriter and a CLO check before it ships. | UX design lead |

## User-Brand Impact

- **Artifact:** the uncarded push and pull request path, the conversation publishing card and the merge card.
- **Vector:** a misled agent publishes customer data or a secret without anyone looking, or an Owner approves a reassuring merge
  card that breaks their live product.
- **Threshold:** `single-user incident`.

## Facts That Shaped the Design

- The approval flow (`approval-queue`) is **on** for every production workspace (live flag read, 2026-12-28), so customers have
  the push card today. The credential broker is off everywhere.
- In sessions without the broker, the agent's command line gets a GitHub token with write access, and the command check has no
  rule for a plain push, `gh pr create` or `gh pr merge` (#12668). A merge that way was read from the code, not run.
- `jikig-ai/soleur` is public and uses a merge queue. It would get the publishing card but **no merge card** in version one.
- In that repository no workflow runs on a feature-branch push. 29 can run when a pull request opens, and 14 of those name a
  secret or an identity token (counted from triggers and names).
- The broker path has no default-branch check today: the card is the only guard.
- `knowledge-base/` writes reach the default branch today without a merge card (KB sync and the diagram editor). "Nothing
  reaches main without you" would be false.

## Open Questions

- What does GitHub do when the head moves while a pull request is queued? This decides whether merge-queue support can follow (#14896).
- Does GitHub refuse a workflow-file push from an App without the `workflows` permission? Confirm with a test.
- Can we tell that a branch push deploys through an outside service? The CI scan cannot see one.
- When is an uncarded push "not consequential"? The validation plan requires zero unapproved consequential actions.
- May one card adopt an existing branch or pull request? Deferred to #14896.
- Updating the pull request's title and body needs a new endpoint. Deferred to #14896.

## Accepted Risks

- The scan finds known key formats. It does not find personal data, private text or disguised values.
- A misled agent could leak CI secrets through a changed test. The card says so; nothing prevents it.
- Withdrawing stops the next push. It does not unpublish anything.
- A small race remains if the pull request's base branch changes between the last check and the merge.

## Domain Assessments

**Assessed:** Marketing, Engineering, Operations, Product, Legal, Sales, Finance, Support

### Engineering

**Summary:** One uncarded route, to a server-named branch, with its own grant record. A new ADR owns it; ADR-309 invariant 2
gains one exception. Six small pull requests, more than a week of work. A separate security review ranked the server-named
branch, the CI check and the absence of a raw token as the top conditions.

### Product

**Summary:** Design now. Measure cards per task before switching on. Off by default, Owner-only opt-in, one quiet line per push.

### Legal

**Summary:** Build and merge dark. Turning it on for Jikigai needs the grant record, audit row, scan, DPIA addendum and a member
notice. Customers also need the live texts, a terms version, the overdue screening and an `Auto` grant for a named push and pull
request action class; a plain toggle does not satisfy terms section "drafts everywhere, sends nowhere".

### Marketing

**Summary:** No launch. The merge card contradicts the AI CTO page ("not a checkbox inside our product"), so that line changes
with it.

Operations, Sales, Finance and Support: no material implications found, and no leader was consulted.

## Capability Gaps

- **Server-side secret scan of a push** (Engineering). Checked with
  `grep -rlniE 'secret.?scan|gitleaks|push.?protection' apps/web-platform/server`; the hits are unrelated to pushes.
- **Server-chosen conversation branch** (Engineering). Checked with
  `grep -rnE 'session_branch|feature_branch|conversation_branch|working_branch' apps/web-platform/{server,lib,supabase/migrations}`: no
  hits.
- **Merge tool for conversations** (Engineering). `VEND_REST_ENDPOINTS` in `server/approval/canonical.ts` has two endpoints,
  neither a merge; `server/tool-tiers.ts` has no merge tool.
- **Push and pull request action class for grants** (Legal). None in `action-class-map.ts` (CLO).

## Session Errors

- The shared brief told all six reviewers that `approval-queue` was off in production. It is on. Marketing caught it; the CTO and
  CLO redid the affected parts. The CPO, security and learnings reports were not re-run; their conclusions do not rest on it.
- The Owner was first told that an agent cannot merge today. That holds for the tools and the broker, not for the command line
  in ordinary sessions. The Owner was corrected before the later decisions.

## Roadmap Drift

```text
none
```

roadmap.md was not edited by this brainstorm.
