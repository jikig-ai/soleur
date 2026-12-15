---
title: My fix commit pinned step ids and variable names while the defect lived in step bodies and spellings
date: 2026-12-13
category: workflow-issues
module: apps/web-platform/infra/ci-ssh-key-root
tags: [review, guard-design, terraform, ci-ssh, census, plan-claims]
issues: ["#13786", "#12867", "#14105", "#14106"]
---

# Learning: a guard that pins identifiers can be satisfied while the defect lives in bodies and spellings

## Problem

The #13786 M1 branch adds the privileged Terraform root `ci-ssh-key-root` and a dispatch-only apply workflow. A
14-seat review returned 0 P1 and 19 P2 findings. The fix commit (1088f6994f) answered each finding with a guard.
The 4-seat fix round then showed that two of those guards could be satisfied while the defect they named was still
live:

- **Step-id pin.** "Only the gate step sits between the allowlist and the apply" checked step **ids**. A
  `terraform plan -out="$RUNNER_TEMP/tfplan"` added *inside* the gate step re-graded new bytes. The bound check then
  accepted them, because it binds to the gate's own hash.
- **Allowed set over names.** "The extract step reads exactly the two `GIT_DATA_ROOT_STATE_*` names" parsed `$NAME`
  reads. `${!k}` indirection, `$(printenv TF_STATE_AWS_…)` and a self-assignment line all passed.
- **Owner exemption.** The census G7c owner-root exemption `continue`d before the plain-project check. An aliased
  `locals` project and a `doppler_secrets_sync_github_actions` both passed in the owner root.

Three prose defects came from the same habit of asserting rather than measuring:

- **Provider validation at plan time.** "A precedence clash fails the first plan." Terraform plans a create without
  calling the provider, so a precedence or uniqueness clash surfaces mid-apply, after every sibling create has run.
- **Stale vendor quota.** "The Doppler plan caps projects at 10, all used." A live names-only read counted 11.
- **Missed sibling walker.** Adding the new root under `apps/web-platform/infra/` broke Q12 in
  `test-deploy-access-token-forget.sh`, whose recursive `.tf` walk found a second
  `cloudflare_zero_trust_access_policy.ci_ssh_service_token`. None of the plan's listed suites read that walk.

## Solution

- **Bodies, not identifiers.**
  - A closed step-set pin: the apply job's steps (id, name, action) equal a literal list.
  - A closed gate-body pin: the gate's comment-stripped lines equal a literal list.
  - Exactly one `terraform … plan` across every run body, in any spelling, and only in the "Terraform plan" step.
  - Exactly one writer of `$RUNNER_TEMP/tfplan`.
  - A mutant for each: a re-plan inside the gate, both `-out=` and `mv`.
- **Effect, not names.**
  - Run the extract step with decoy `TF_STATE_AWS_*` and `AWS_*` exported, and assert none reaches `$GITHUB_ENV`.
  - The census refuses `${!`, `printenv` and `env |`.
  - A name counts as assigned only if no assignment's right-hand side reads it.
- **Exemption narrowed to a shape.** The owner exemption covers only a plain `doppler_secret` whose `project =` is
  `doppler_project.X.name` for a project declared in that root.
- **Claims measured.**
  - The comment and plan now say a clash fails the first apply.
  - A read-only Cloudflare read confirmed the application id and that only precedence 1 is taken.
  - CTO ruling V1 added a plan-time data-source equality check on the committed application id, plus
    `prevent_destroy` on the main root's application.
  - The Doppler count was measured, and the runbook marks the limit `unverified`.
- **Sibling walker.** Q12 skips the separate root, and a new Q12k pins that root's only Access-family block.

## Key Insight

When a guard closes "X was replaced after it was checked", pin what **is executed** (bodies, the single writer, the
single producer), not what is **named** (ids, variable names). An identifier pin can be met while the body changes.
A name list can be met while indirection, `printenv` or self-assignment supplies a different value. Litmus before
shipping a guard: name an input that passes it while the property fails, in a different SPELLING of the same
operation.

## Session Errors

1. **The first scan-gate run exited 2 under host load.** Recovery: re-ran, `ok`. **Prevention:** none needed; the
   gate's `next:` line names load, and a rerun is the documented path.
2. **I looked for the seat-guard hook under `.claude/hooks/`; it lives in `plugins/soleur/hooks/`.** Recovery: found
   it. **Prevention:** cite the hook by its repo path in seat briefs (the brief now does).
3. **A hook blocked writing the seat brief under the main checkout's `.git/worktrees/`.** Recovery: wrote it to the
   scratchpad. **Prevention:** put seat briefs in the session scratchpad from the start.
4. **One command ran from the main checkout instead of the worktree.** Recovery: the next call returned to the
   worktree. **Prevention:** always `cd` to the worktree absolute path in compound commands.
5. **Two Python edit scripts failed:** a `""""` quoting error, and an anchor missing a leading backtick. Recovery:
   switched to `'''` strings and the Edit tool. **Prevention:** write multi-line replacement scripts to a file with
   `'''` literals, and assert `count == 1` before writing, as these did.
6. **New ruling ids D1–D3 collided with an existing D1.** Recovery: renamed them V1–V3 everywhere they were cited.
   **Prevention:** `grep '^| <id> '` in decision-challenges.md before minting a ruling id.
7. **A replace assumed one occurrence of a plan sentence; it appeared twice.** Recovery: replaced both. **Prevention:**
   the `count == 1` assertion caught it; keep it.
8. **The issue-filing hook refused three times:** missing milestone, no filing exit, and a `$VAR` body-file path.
   Recovery: wrote the body to a literal path and used `meta/machinery`. **Prevention:** test-harness and gate
   findings take `--label meta/machinery --milestone "Post-MVP / Later"` with a literal `--body-file` path.
9. **The affected-suite preview timed out at 300 s under load.** Recovery: a 900 s rerun reported 505 of 868
   suites; the full battery is left to CI. **Prevention:** run `--print-selection` with a 900 s bound.
10. **The branch broke Q12 in `test-deploy-access-token-forget.sh`.** A recursive `.tf` walk saw the new root's
    same-named policy, and no plan-listed suite read that walk. Recovery: skip the separate root and pin its one
    Access block (Q12k). **Prevention:** #14106, one root manifest that root registries and walkers derive from or
    are checked against.
11. **The plan claimed "a clash fails the first plan".** Recovery: reworded to first apply, measured the live
    policies, added CTO V1's plan-time equality check. **Prevention:** routed to plan Sharp Edges: a create's plan
    never calls the provider.
12. **A stale vendor quota (Doppler 10 projects) was recorded as current.** Recovery: a names-only read counted 11;
    the runbook marks the limit `unverified`. **Prevention:** measure vendor counts at go time, never carry them
    forward from an older plan (the runbook now says so).
13. **The first fix commit reintroduced the class it closed:** a step-id pin, and an allowed set over `$NAME`
    spellings. Recovery: body and single-writer pins, effect tests with decoys. **Prevention:** the review skill's
    "a fix commit is the least-audited surface" rule; the litmus in Key Insight above.
14. **A fix-round seat wrote 8 stray harness files into the worktree** through a backgrounded `cd … &` subshell.
    Recovery: the seat deleted exactly those files. **Prevention:** seats run harness scripts from the sandbox path,
    never from a subshell that inherits the worktree as its working directory.

## Tags

category: workflow-issues
module: apps/web-platform/infra/ci-ssh-key-root
