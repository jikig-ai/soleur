---
title: Uncarded publishing goes only to a server-named branch, and every merge needs its own approval
status: proposed
date: 2027-01-01
supersedes: none
issue: 14893
related: [14893, 12668, 11637, 14926, 14935]
related_adrs: [ADR-309, ADR-311, ADR-325, ADR-350]
tags: [approval, github, agent-runtime, security]
brand_survival_threshold: single-user incident
---

# ADR-361: Uncarded publishing goes only to a server-named branch, and every merge needs its own approval

> The number is provisional. 360 is used on another open branch.

## Status

Proposed, 2027-01-01. Nothing here is live: `merge-tool` is off, and `uncarded-push` comes with Phase 6. It becomes `adopting` when the real push order
is built (Phase 7 of #14893) and `accepted` after the trial. Until Phase 8 every push and pull request still shows a card.

## Context

Today the Owner approves each push and each pull request by the agent. Those cards ask about work in progress; the decision that matters is
the merge. #14893 moves the question there. That is safe only if a push without a card cannot reach a protected branch, leak a secret or
start a workflow that publishes, and if nothing merges without an approval of exactly that state.

GitHub's behaviour decides which checks are possible. It was measured on 2027-01-01
(`knowledge-base/project/specs/feat-merge-only-approval/phase-0-measurements.md`).

## Decision

1. **One door.** Publishing without a card exists only in the platform push tool, to a branch that Soleur names, after a secret scan, a check
   of the repository's workflows and an authorize step in the database. The credential broker keeps one approval per write.
2. **A merge always needs its own approval**, bound to repository, pull request, head, base, method and the action the card was
   built from. No setting turns that off.
3. **GitHub's merge state is the gate for checks.** `mergeStateStatus` reads `UNSTABLE` for a failing or pending commit status although the
   App may not read statuses. The App gets no new permission.
4. **The queue is read separately**, by GraphQL (`mergeQueue(branch)`), and by the rule type `merge_queue`. A branch with a queue still reads `CLEAN`, and the REST
   rules do not show a queue set by classic protection.
5. **The target branch must force a pull request and refuse force pushes and deletion**, without a bypass for our App, and "Allow auto-merge"
   must be off. Rulesets are judged by `current_user_can_bypass: never`, classic protection by a separate token with `administration: read`,
   auto-merge by GraphQL with a read token. What cannot be read counts as missing, and the merge card is not offered.
6. **Workflow files.** GitHub refuses an App push that changes a workflow, so the push tool refuses it before any card. GitHub does let the App
   merge a pull request that contains one; that merge needs the same approval as any other.
7. **A workflow can merge without Soleur.** A job with `contents: write` can merge its own pull request, and one with `actions: write` can start
   another workflow, under the rules of point 5. Pushes in a repository with such a workflow keep a card, and from Phase 7
   on the merge card says so.
8. **Our own secret scan is required.** GitHub's push protection blocks App pushes only where it is switched on, and it is off on a new public
   repository in our organisation. The scanner is gitleaks with our own rule file; it is replaced if it misses a promised format or cannot be
   updated.
9. **Two writes to the default branch stay outside this rule**: the knowledge-base sync and, while the setting is off, `edit_c4_diagram`.
   Owner: CTO. They end as exceptions when both are scanned, which must be before any customer (#14926).
10. **Every fallback to a card records its reason** from a closed list.
11. **The flags go** once the trial is decided: `merge-tool` and `uncarded-push` are removed from the code when the feature is on for
    customers, or together with the feature if the trial fails.

## Consequences

- The Owner sees fewer cards, and the one that is left asks about the real decision.
- Repositories without branch rules, or with a merge queue, get no merge card and merge on GitHub. GitHub's free plan has no such rules for
  private repositories.
- When the failing check is a commit status, the card cannot name it.
- The measurements describe GitHub on one day. They are repeated before Phases 3 and 8 when older than 60 days, and with the trial's App.
- ADR-309 changes with it: the merge tool in Phase 3, the publishing grant in Phase 7.

## Alternatives considered

| Alternative | Why not |
|---|---|
| Add `statuses: read` to the App | Not needed: the merge state already reflects statuses. Every installation would have to accept it |
| Trust `CLEAN` alone | It hides a merge queue and says nothing about missing branch rules |
| Rely on GitHub's push protection | Off by default, and a person can allow a blocked secret through a link |
| Let the broker push without a card | It would open a second door without the scan and the authorize step |
| Withhold the merge card where a workflow can merge | Merging on GitHub leaves the same route open |

## C4

Phase 3 changed three descriptions in `model.c4`: `approvalStore`, `engine -> github` and `engine -> approvalStore`. Phases 4, 6 and 7 change it with their code.
