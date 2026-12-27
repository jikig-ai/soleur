---
title: "feat(egress): fork-network admission check at the broker token mint"
type: feat
date: 2026-12-24
slug: feat-fork-network-admission-scoped-mint
branch: feat-one-shot-13946-fork-network-admission
issue: 13946
related: [11637, 14393]
priority: p2-medium
domain: engineering
lane: cross-domain
brand_survival_threshold: single-user incident
requires_cpo_signoff: true
---

# feat(egress): fork-network admission check at the broker token mint

## Enhancement Summary

**Deepened on:** 2026-12-24. Seven reviewers read the plan and the code: TypeScript, simplicity, architecture, flow, security, tests with observability, and an advisor. The skill's "run all agents" step was scaled to these because the change is small.

1. The runbook must not send an on-call person to the flag-off remedy, which hands out a token without this check.
2. One planned mutation would have left its test green, so it was redefined. Rows for the Sentry event, the warn line and a public repository listed first were added.
3. The refused-session prompt text moves after the public-repositories-only sentence, so the agent names the true cause.
4. The ADR text no longer credits `allow_forking: false` with excluding forks that already exist.
5. One false clause in the user text was corrected by the CPO.

## Overview

The credential broker mints one GitHub token per session, scoped to the session's repositories. GitHub may serve an object from any repository in a fork network through the path of another repository in it. So a read of an allowed private repository could return content from a private fork that nobody shared with the session.

`mintScopedInstallationToken` will refuse, and revoke the token, when a repository that is not public is a fork, has forks, or allows forking. A missing field on such a repository also refuses. Public repositories pass. The founder chose this check on 2026-12-24 instead of measuring a private repository pair.

No live session reaches this code yet. Flagsmith decides per workspace whether the broker is on, and the B-1 lists must also admit the workspace; `FLAG_CREDENTIAL_BROKER` is only the environment mirror, read after a failed flag read and only to refuse. It reads 0 in dev and prd. This is PR 1 of 3. The PR body uses `Ref #13946` and `Ref #11637`, never a closing keyword.

Spec lacks valid lane: defaulted to cross-domain (TR2 fail-closed).

## Research Insights

**Premise validation (2026-12-24).** #13946, #11637 and #14393 are open. The only open PR naming #13946 is this branch's draft, #14634. All cited code is on `origin/main`. The "ADR-325 note" on a private-read credential does not exist: both FR-S2 script headers and #13946 mark that credential as still to be chosen, and CTO-F7 (2026-12-17) deferred the ADR entry to the private-pair PR. No private pair is built, so no credential is needed. PR 2 deletes both headers.

**Measured (open point 1).** Two mints with the `soleur-ci-fixture` App on its one public repository, scoped to that repository, with the headers `githubFetch` sends:

| Source | `private` | `fork` | `forks_count` | `allow_forking` |
|---|---|---|---|---|
| Mint reply | boolean | boolean | number | **boolean, present** |
| `GET /repos/{owner}/{repo}`, same token | same value | same value | same value | same value |

- Both tokens were revoked with a 204. In the first run one read straight after the 204 still answered 200. In the second run every read from 0.3 s to 40 s answered 401.
- A third mint request lost its connection before any reply. If GitHub did mint that token, it had read access to one public repository and expired within the hour.
- **Inferred, not measured:** that the reply for a private repository also carries `allow_forking`. GitHub's OpenAPI file marks it optional there, and marks `private`, `fork` and `forks_count` required.

**Counts (open point 2).** Production, read-only: 0 workspaces and 0 people on the broker's State B lists, 0 workspaces connected to one of the operator's private personal repositories, 1 connected to a private org repository. The 4 private org repositories pass the check. The 2 personal ones are refused, which the founder accepted. No State B workspace is affected.

**GitHub documentation (open point 3).** The [forks page](https://docs.github.com/en/pull-requests/collaborating-with-pull-requests/working-with-forks/about-permissions-and-visibility-of-forks) says "Git data from any repository in a network may be accessed from any repository in the same network", even after a fork is deleted. The [token endpoint page](https://docs.github.com/en/rest/apps/apps#create-an-installation-access-token-for-an-app) does not mention fork networks. The [forking policy page](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/managing-repository-settings/managing-the-forking-policy-for-your-repository) covers private repositories owned by an organization and says nothing about personal accounts.

**Learnings applied.**

- `2026-06-22-union-widening-sweep-must-include-hardcoded-op-list-contract-tests.md`: the compiler does not see literal lists in contract tests.
- `2026-07-12-dry-run-fixture-must-derive-from-producer-source-not-fabricated-format.md`: the fixture uses the measured reply shape.
- `2026-09-18-my-supersession-pointer-named-the-wrong-bracket.md`: an ADR amendment names its target by date and item, never by position.

**Property List.**

- P1: no live brokered session holds a token for a private repository known to share a fork network, or able to gain one.
- P2: a reply that does not prove P1 refuses.
- P3: the refused user is told the true cause, and an operator can tell a policy refusal from a GitHub reply that lacks a field.
- P4: the record states what was decided, what was measured and what is still open.

**Cut List.**

- Fallback `GET /repos/{owner}/{repo}` when the field is missing: it returned the same values as the mint, so it would probably lack the field too (CTO T1).
- New log or Sentry field for the failing condition: two closed `reason` values already tell the cases apart (CTO T2).
- Comment edit in `infra/sentry/issue-alerts.tf`: the comment stays true, and any edit there starts a production apply of the whole Sentry root (CTO T7).
- Legal document edits and a notice version bump (CLO Q3). The CLO later ruled that the B-11 notice needs correcting before any flag-on; #13946 tracks it.
- C4 edit: see Architecture Decision.

## Stack Skills

- soleur:typescript-node
- soleur:nextjs-react (stack=nextjs; app_dirs=apps/web-platform; server code only, no component or route changes)

## Design

### The check (`apps/web-platform/server/github-app.ts`)

`ScopedTokenReplySchema`'s repository object gains `private`, `fork`, `forks_count` and `allow_forking`, each `z.unknown().optional()`. A missing or wrong-typed value then reaches the check instead of becoming `malformed-reply`.

The check runs last in the readback chain, after `permission-excess`. The fork refusal does not page, so running it earlier could hide a permission excess, which must page (CTO T5).

```ts
const notPublic = data.repositories.filter((r) => r.private !== false);
if (
  notPublic.some(
    (r) =>
      typeof r.private !== "boolean" ||
      typeof r.fork !== "boolean" ||
      typeof r.forks_count !== "number" ||
      typeof r.allow_forking !== "boolean",
  )
)
  return refuse("repository-fork-fields-missing");
if (notPublic.some((r) => r.fork !== false || r.forks_count !== 0 || r.allow_forking !== false))
  return refuse("repository-fork-network");
```

`refuse` already revokes, logs `{installationId, reason}` and throws. It does not change.

### What each refusal becomes

| `ScopedMintRefusal` | Chain stage | Sentry | Agent and user text |
|---|---|---|---|
| `repository-fork-network` | `repository-fork-network` (new) | event, does not page | `refusedForkNetwork` (new) |
| `repository-fork-fields-missing` | `mint-failed` | pages, as today | generic `refused` |
| `scope-empty` | `scope-empty` | log line only, as today | unchanged |
| `scope-mismatch`, `mint-failed`, `malformed-reply`, `selection-not-selected`, `repositories-empty`, `repository-outside-allowlist`, `permission-excess` | `mint-failed` | pages, as today | unchanged |

A missing field pages because it can refuse every private repository at once: GitHub's reply changed, or a private reply never carried the field.

### The text

One constant, `EGRESS_CHAIN_NOTICES.refusedForkNetwork`, used twice:

1. By `egressChainNoticeFor`, for the new stage.
2. As the body of the `## GitHub access unavailable in this session` prompt section in `cc-dispatcher.ts`, for the new stage only. The dispatcher adds one sentence after it that retracts the earlier `gh`, git and retry statements. Today's body forbids the commands and says "right now". The notice fires only after a command, so an obedient agent would never learn the cause (CTO T6).

For the new stage, that section goes where `BROKER_LIVE_PROMPT_ADDENDUM` goes today: after `githubReadPromptSuffix`. That suffix tells the agent that reads are limited to public repositories while web access is on. If it came last, the agent could blame web access.

Final text (CPO, byte for byte; the copy deck gets the same row):

```text
Soleur notice: this session has no GitHub access for `git` or `gh`, so commands that reach GitHub will fail here, including reads such as `git clone`, `git fetch` and `gh api`. The reason is a safety rule: a private repository connected to this conversation is a fork, has forks, or allows forking, and GitHub may serve content from another fork through a repository like that. Do not run or retry those commands, and do not try to work around this; a new conversation is refused too while any of these is still true. For a push, use `github_push_branch` if it is in your tool list. After a push, the user opens the pull request for that branch on GitHub. If `github_push_branch` is not in your tool list, tell the user before you start work that would need a push that it can't be pushed from this conversation right now, and give the reason above. If the user's request needs something else from GitHub that your tools can't do, tell the user it can't be done from this conversation right now and give the reason above; otherwise you do not need to mention this. If the user asks what they can change: turning off forking on GitHub can help only if the repository is not a fork and has no forks, and not in this session; a new conversation picks up the change. It takes someone who can change that repository's settings. GitHub documents that setting for private repositories an organization owns; a private repository on a personal account may not have it. Do not suggest deleting a fork to get past this rule.
```

## Files to Edit

| File | Change |
|---|---|
| `apps/web-platform/server/github-app.ts` | two union members, four schema fields, the check, the doc comment |
| `apps/web-platform/server/egress-chain.ts` | new member of `CHAIN_REFUSED_STAGES`, mapping in the `io.mint` catch, the three comments that list stages |
| `apps/web-platform/server/egress-chain-notice-hook.ts` | the constant and its selection by stage |
| `apps/web-platform/server/cc-dispatcher.ts` | keep the refused outcome's `stage` in a variable declared outside the `try` (typed from `BrokerChainOutcome`, because it can also be `disposed`); choose the prompt body and its place; the two comments that say every such session gets the generic text |
| `apps/web-platform/server/credential-broker/b1-seam.ts` | header comment only (stage list) |
| `apps/web-platform/test/github-app-scoped-mint.test.ts` | fork fields in the `good()` fixture; the new rows |
| `apps/web-platform/test/egress-chain.test.ts` | both stage mappings; the new stage in the per-stage fingerprint list |
| `apps/web-platform/test/egress-chain-notice-hook.test.ts` | cause row, deck label, platform-tools key |
| `apps/web-platform/test/cc-dispatcher-real-factory.test.ts` | prompt rows for the new stage and for `mint-failed` |
| `apps/web-platform/test/sentry-egress-chain-refused-alert-op-contract.test.ts` | name the new stage as not alerted |
| `knowledge-base/product/design/approvals/credential-vend-copy-deck.md` | one "Agent notice" row |
| `knowledge-base/engineering/operations/runbooks/credential-broker-alerts.md` | see Phase 3 |
| `knowledge-base/engineering/architecture/decisions/ADR-325-egress-credential-injection-is-a-property-of-the-hop.md` | dated amendment |

## Files to Create

None in the product. Planning records: this plan, and `tasks.md`, `decision-challenges.md` and `issue-13946-update.md` in `knowledge-base/project/specs/feat-one-shot-13946-fork-network-admission/`.

## Open Code-Review Overlap

#2246 names `server/github-app.ts` only as a possible home for a shared `parseOwnerRepo`. Acknowledged: a different concern, and it stays open.

## Implementation Phases

### Phase 1: failing tests

1. Give the `good()` fixture `fork: false`, `forks_count: 0`, `allow_forking: false` on both repositories. Otherwise its must-pass rows fail for the wrong reason.
2. Write the rows listed in the Guard Contract and see them fail.
3. Write the stage, notice, prompt and alert-contract rows and see them fail.

### Phase 2: the code

1. `github-app.ts`, then `egress-chain.ts`, then the notice hook with its deck row, then `cc-dispatcher.ts`, then the `b1-seam.ts` comment.
2. Run `./node_modules/.bin/tsc --noEmit` in `apps/web-platform` after the union edits and fix whatever it names.

### Phase 3: the records

1. **ADR-325 amendment**, dated and appended, naming its targets by amendment date, because both amendments have an item 5: item 5 (accepted risk) of "Amendment — 2026-12-10 (PR #13848 fix round 2)"; and item 5 (readback conditions), item 6 (refused sessions) and the "Not measured" bullet of "Amendment — 2026-12-11 (#11637, PR-3b2)". Content is under Architecture Decision.
2. **Runbook.**
   - Add the new stage under "Egress-chain Sentry issues with no alert rule". Say that a new conversation is refused again until the repository changes, and that deleting a fork is not a fix because its objects may stay readable.
   - In the `mint-failed` row, add: search Better Stack for `Scoped installation token readback refused` in the event's time window and read `reason`. The line carries no conversation id. `repository-fork-fields-missing` means GitHub's reply lacks a field the check needs: it changed, or a private reply never carried it.
   - Say that this reason repeats in every new conversation, that the "Action" paragraph does not apply to it, and that the check, the flag and the release stay as they are until the CTO rules.
   - For both the new stage and the missing-field reason, say not to turn `credential-broker` off as a remedy. With the flag off, the session gets today's unscoped token without this check. The "Action" paragraph recommends that step today for repeated `mint-failed` events.
3. **#13946.** At ship, apply the prepared text in `issue-13946-update.md`.

### Phase 4: CLO confirmation

Before the PR is marked ready, `soleur:legal:clo` confirms the reviewed head against the six points of its Q2 ruling in `decision-challenges.md`. Record the result there and in the PR body.

## Architecture Decision (ADR/C4)

### ADR

Amend ADR-325; no new ADR. The amendment says:

- **Decision.** The check above, in place of the private measurement. It discharges FR-S2 for State B only.
- **Readback and stage.** The new condition joins the readback list, and the new non-paging stage joins the refused-session stages.
- **Basis.** GitHub documents that git data may be accessed across a fork network. It does not say how a repository-scoped installation token behaves there, and Jikigai has not measured it on a private network. The public pair was measured (run 51468034918, `no_token_delta`), and it cannot discharge FR-S2. The check assumes the read succeeds.
- **Why not at the hop.** The core cannot tell whether a SHA is reachable from the allowed repository: it has no GitHub read of its own, and `rest-read` accepts any path tail and query except a compare that names another repository.
- **What fails closed.** A missing or wrong-typed field. A present but wrong value, such as `forks_count: 0` on a repository that has forks, would admit.
- **Residuals, accepted for State B and ruled on again before State C:**
  1. Objects of a deleted private fork may stay readable, and `forks_count` does not show them.
  2. Whether `forks_count` includes private forks the App cannot see is unverified, which is why `allow_forking === false` is also required. That setting stops new forks only. A fork made before forking was turned off would be admitted if GitHub leaves it out of the count.
  3. The check runs once per mint. A fork made, or a setting changed, during the token's life of up to about 1 hour is not seen.
  4. The revoke of a refused token is one best-effort attempt. The token never reaches the sandbox, and lapses at GitHub's expiry if the revoke fails.
  5. The private reply shape is inferred from a public one.
  6. The check covers only the token a brokered session gets (the merged ADR text also names the other tokens). With the flag off, or when the flag read fails while its environment mirror is 0, a session gets today's unscoped token without it.
- **Assumptions about visibility, not measured.** A public repository passes because anyone can already read its network's public path without a token. GitHub is taken to report an organization's internal repositories as `private: true`; Jikigai has none on its current plan.
- **State C.** Customers whose private repositories allow forking would be refused. That is a CPO question then.

### C4 views

No C4 change. All three model files were checked. The external system (`github`), the containers (`api`, `egressInjector`, `egressHook`) and the edges `api -> github` and `egressGw -> github` are already modelled. No external person, store or access relationship is added, and no element description lists the mint's readback conditions. `plugins/soleur/test/c4-count-parity.test.sh` passes.

### Sequencing

The amendment is true at merge. ADR-325 stays `adopting`.

## Guard Contract

### Guard 1 — fork-network admission at the scoped mint

**Property.** `mintScopedInstallationToken` returns a token only if every repository in GitHub's reply is either explicitly public, or explicitly private, not a fork, reporting zero forks and closed to forking.

**Assembly.** One chokepoint: the readback chain between the schema parse and the function's only `return` of a token. The check reads every element of `data.repositories`, the array the returned list is mapped from. `egress-chain.ts` is the only caller, and there is no unscoped fallback (Guard 13). A requested repository that is absent from the reply is not checked. That cannot matter today, because a session requests exactly one repository and an empty reply is refused.

**Mutation matrix:**

| # | Mutation | Row that must go red |
|---|---|---|
| 1 | Delete the check | all refusal rows |
| 2 | Drop any one of the three value conditions | the row for that field, the other two compliant: `fork: true`, `forks_count: 1`, `allow_forking: true` |
| 3 | Drop any one of the four `typeof` clauses, or default a missing field to a safe value | the row for that field missing |
| 4 | Read only the first repository, or skip the check when any repository is public | a public repository first and a private one with `allow_forking: true` second |
| 5 | Use `r.private === true` as the filter | `private` missing on an otherwise clean repository |
| 6 | Move the check before `permission-excess` | both faults in one reply expects `permission-excess` |
| 7 | Test the two reasons per repository in a loop | a repository with forks first and one with a missing field second expects `repository-fork-fields-missing` |
| 8 | Throw without `refuse` | for both reasons: one revoke, and the warn line's text and exact fields |
| 9 | Map the new reason to `mint-failed`, or the missing one to the new stage | the two mapping rows in `egress-chain.test.ts` |
| 10 | Send the new stage to the log-only branch | the mapping row and the fingerprint row both expect a Sentry event |

**Harness rows:**

- Must pass: a public repository with `fork: true`, `forks_count: 9`, `allow_forking: true`; a public repository with all three fork fields missing; a public repository with forks beside a compliant private one.
- Wrong types (`"false"`, `"0"`, `null`) refuse as missing.
- The override rows for repositories outside the allowlist stay without fork fields, so they go red if the check moves ahead of the allowlist check.

**Anchor.** The conditions come from the CTO ruling and the ADR-325 amendment, not from a stored value in the code.

## User-Brand Impact

- **If this lands broken, the user experiences:** either every session on a private repository loses `git` and `gh`, or a session is admitted that should have been refused. Neither reaches a user before flag-on: it takes Flagsmith answering on for the workspace and an entry on the B-1 lists (review UI-2).
- **If this leaks, the user's data is exposed via:** a brokered read of their private repository's path that returns content from another person's private fork, or the reverse.
- **Other failure modes (review UI-3):**
  - GitHub's reply lacks a field, so every private repository is refused: pages; one admitted dev session is required before the prd flag (CTO T1, REVIEW-2). The user gets the generic text with no cause (accepted, CTO T3).
  - A deleted fork, or one the App cannot see, still shares objects: accepted for State B, ruled on again before State C (CTO).
  - A fork made during the token's life of up to about 1 hour: accepted for State B (CTO T4).
  - A session outside the broker, or a failed flag read at mirror 0, gets today's unscoped token: accepted (CTO REVIEW-4).
  - Work done in a session refused over the fork network cannot be pushed when `github_push_branch` is missing: the notice makes the agent say so before the work starts (CPO, 2026-12-24). A missing-field refusal gets the generic text without that warning.
  - A policy refusal pages nobody: accepted (CTO T3); #13946 asks who reads that issue once the flag is on.
- **Brand-survival threshold:** single-user incident
- **Threshold decision (challengeable):** one private fork's content reaching one person it was not shared with is already a breach of trust.

CPO signed off at plan time, for State B only (`decision-challenges.md`). `soleur:engineering:review:user-impact-reviewer` runs at review.

## Observability

```yaml
liveness_signal:
  what: Sentry event feature egress-chain, op chain-refused, tag stage repository-fork-network, one per refused session
  cadence: per refused cold dispatch; none while the credential-broker flag is off in Flagsmith
  alert_target: none for the policy refusal; the existing egress-chain-refused alert for a missing field (stage mint-failed)
  configured_in: apps/web-platform/server/egress-chain.ts (reportEgressChainRefused); apps/web-platform/infra/sentry/issue-alerts.tf (unchanged)
error_reporting:
  destination: Sentry web-platform through reportSilentFallback
  fail_loud: warn line "Scoped installation token readback refused" with installationId and reason, in Better Stack
failure_modes:
  - mode: a private repository is a fork, has forks or allows forking
    detection: stage repository-fork-network in Sentry; reason repository-fork-network in the warn line
    alert_route: no page; runbook section "Egress-chain Sentry issues with no alert rule"
  - mode: GitHub's reply lacks a field or changes its type
    detection: stage mint-failed in Sentry; reason repository-fork-fields-missing in the warn line
    alert_route: egress-chain-refused issue alert
  - mode: the revoke of a refused token fails
    detection: Sentry feature github-app, op revoke-installation-token
    alert_route: no page, as today; the token expires within the hour
logs:
  where: Better Stack, through the web-platform container log pipeline
  retention: 90 days (measured, ADR-284)
discoverability_test:
  command: grep -o -m1 err.reason.===..repository-fork-network apps/web-platform/server/egress-chain.ts
  expected_output: "repository-fork-network"
```

No live signal exists while the flag is off in Flagsmith, so the command shows only that the mint refusal maps to the new stage. The behaviour is proved by the `egress-chain.test.ts` mapping row.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "refuse and revoke unless `fork === false`, `forks_count === 0` and `allow_forking === false`. A missing field refuses. Public repositories pass." | Design, "The check"; Phase 2 | mapped |
| 2 | "Add a named ScopedMintRefusal reason and carry it through every consumer of that union." | Design, "What each refusal becomes"; Files to Edit | mapped |
| 3 | "Tests first: one per field including each missing field, public pass, revoke on refusal." | Phase 1; Guard Contract | mapped |
| 4 | "A dated ADR-325 amendment (item 5 and its \"Not measured\" line)" | Phase 3; Architecture Decision | mapped |
| 5 | "Record both rulings below in the branch's decision-challenges.md" | `decision-challenges.md` | mapped |
| 6 | "prepare the #13946 item 4 text and FR-S2 checklist update" | `issue-13946-update.md`; Phase 3 | mapped |
| 7 | "Establish what the live reply carries, or rule on a fallback read" | Research Insights, "Measured"; CTO T1 | mapped |
| 8 | "Check whether any State B workspace uses a personal-account private repository, and make the user-facing refusal clear." | Research Insights, "Counts"; Design, "The text" | mapped |
| 9 | "Word the ADR accordingly; do not claim GitHub documents the token case." | Architecture Decision, "Basis" | mapped |
| 10 | "The \"ADR-325 note\" on the private-read credential ... was not found on main." | Research Insights, "Premise validation" | mapped |
| 11 | "asks the CLO to confirm before the PR is marked ready" | Phase 4 | mapped |
| 12 | "Track both on #13946 and #14393." | `issue-13946-update.md` | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `github-app.ts` and its test | asks 1–3 | asked |
| `egress-chain.ts`, `b1-seam.ts` comment, their tests, alert contract test | "carry it through every consumer of that union" | asked |
| Notice hook, copy deck, `cc-dispatcher.ts` prompt body | "make the user-facing refusal clear" | asked |
| ADR-325 amendment | ask 4 | asked |
| Second reason, `repository-fork-fields-missing` | — | inferred — justification: a missing field can refuse every private repository at once and must page, while the policy refusal must not (CTO T2, T3) |
| Runbook entry | — | inferred — justification: the `mint-failed` row's advice is wrong for a missing field, and the new stage would have no entry |

### Split Assessment

- Subsystems touched: 2 — `apps/web-platform`, `knowledge-base`
- Planned files: 13 | Estimated changed lines: about 330
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Out of Scope

- **PR 2** retires the FR-S2 probe, with TS-7, TS-8 and the TR4 file split from #14393. It must not merge before this check is live.
- **PR 3** is the test-helper fix: TS-E1, FR1-3 and FR1-5 from #14393.
- Every other flag-on blocker on #13946 stays.
- No change to `FLAG_CREDENTIAL_BROKER`, any organization setting, App install or Doppler value.

## Risks

- **The private reply lacks `allow_forking`.** Every private repository is then refused with a page. Nothing leaks. A new blocking line on #13946 requires one admitted dev session before the prd flag goes on, through an App installation that already exists, on an organization repository confirmed private, not a fork, with zero forks and forking off (CTO, REVIEW-2). If dev has no such installation, the line stays unmet and returns to the CTO.
- **Natural repairs that reopen the hole.** Treating a missing field as safe is Guard row 3. Deleting a fork, or turning the broker flag off, to get past the check is ruled out in the runbook; the notice also rules out deleting a fork.
- **Legal triggers.** `server/egress-chain*` and `server/credential-broker/` are on the CLO's re-evaluation paths. The CLO ruled that this change does not re-open either attestation, because it refuses more and emits no new field. Phase 4 confirms that on the diff.

## Acceptance Criteria

### Pre-merge (PR)

- [x] AC1: every Guard Contract row exists as a test and passes. Mutations 1, 3 (each field), 4, 6 and 10 were applied once and turned the named row red.
- [x] AC2: in `apps/web-platform`, `./node_modules/.bin/tsc --noEmit` passes, and `./node_modules/.bin/vitest run` passes on the five edited test files plus `test/github-app-kind-isolation.test.ts` and `test/credential-broker/`.
- [x] AC3: the refused-session prompt holds the new text once and not the generic body. It comes after the public-repositories-only sentence, in a row with a private repository. `spawn-failed` and `mint-failed` sessions still get the generic body.
- [x] AC4: `git diff --quiet origin/main...HEAD -- docs/legal knowledge-base/legal apps/web-platform/infra apps/web-platform/supabase apps/web-platform/server/credential-broker/b1-notice-version.ts` exits 0.
- [x] AC5: `git diff origin/main...HEAD -- apps/web-platform/server/credential-broker` shows comment lines only.
- [x] AC6: the ADR-325 amendment carries the decision, the basis, why not at the hop, the wrong-value limit, the seven residuals and the State C line. It does not say GitHub documents the token case, or that fork content is unreachable.
- [x] AC7: the CLO's diff-level confirmation is recorded in `decision-challenges.md` and the PR body.
- [ ] AC8: the PR body, commits and issue text name no private repository and use no closing keyword for #13946 or #11637.
- [ ] AC9: #13946 carries the text from `issue-13946-update.md`, and #14393 carries the PR 2 and PR 3 split. Applied just before the merge, because the ADR points at the new #13946 line (review ARCH-4).

AC8 to AC10 are checked at ship, after this plan is archived; the results are on PR #14634.

### Post-merge (agent)

- [ ] AC10: `credential-broker` is off in Flagsmith (default off, no override on), and `FLAG_CREDENTIAL_BROKER` still reads 0 in dev and prd.

## Domain Review

**Domains relevant:** Engineering, Legal, Product

### Engineering

**Status:** reviewed
**Assessment:** the CTO ruled seven forks (T1 to T7) in `decision-challenges.md`. The plan follows all of them.

### Legal

**Status:** reviewed
**Assessment:** the CLO ruled that neither attestation re-opens, that no legal document changes, and that a diff-level confirmation is due before the PR is marked ready. L9b is recorded as lapsed, not discharged.

The five mandatory `soleur:gdpr-gate` checks were read against this plan because its threshold is single-user incident. None fires: no schema, foreign key, vendor or special-category column is added. This is a heuristic, not legal review.

### Product/UX Gate

**Tier:** advisory
**Decision:** reviewed
**Agents invoked:** soleur:product:cpo, soleur:product:spec-flow-analyzer, soleur:marketing:copywriter
**Skipped specialists:** none
**Pencil available:** N/A (no UI surface)

#### Findings

The CPO signed off for State B with conditions, all taken in, and wrote the final text. The copywriter's definition of "fork" was not adopted; the CPO's text governs. Flow analysis found that the prompt hid the cause, which became the `cc-dispatcher.ts` change.
