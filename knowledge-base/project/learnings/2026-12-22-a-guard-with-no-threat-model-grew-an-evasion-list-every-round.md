---
title: A guard with no stated threat model grew an evasion list every round
date: 2026-12-22
category: test-failures
module: apps/factory-orchestrator/infra/scripts/runner-scripts.test.sh
tags: [guard-contract, threat-model, fixture-vacuity, review-fix-round, f23-heartbeat]
issues: [14504, 14530, 14550]
---

# Learning: A guard with no stated threat model grew an evasion list every round

## Problem

PR #14530 (#14504 part 1) added a paused Better Stack heartbeat and the F23 block in
`runner-scripts.test.sh`. The block has two guards:

- The NAME literal agrees across the `.tf`, `create-betterstack-source.sh` and `runner-apply.sh`.
- The per-merge `arm-heartbeats.sh --arm` never reaches this heartbeat.

How the evidence bar grew:

- **Round 0:** the arm guard was a spelling scan. The structural seat mapped about 11 shapes it missed.
- **Fix round 1:** replaced the scan with a behavioural run (a fake curl, this heartbeat the only resource in state).
- **Fix round 2:** the structural seat came back with 8 more P1s. Each is arm code the run cannot reach because it is gated: an env value, a state shape, a clock, a post-success branch, curl outside PATH, an obfuscated NAME write.

Each round's fix was correct, and each round raised the bar, because nothing said whose mistakes the guard was meant to catch.

Two fixture defects rode along:

- The round-1 row "script appends to NAME" passed for the wrong reason. The fixture directory had no copy of the sourced lib, so the "lib unreadable" branch produced the expected generic verdict before the row's own mutation was ever judged.
- The round-2 `env -i` hardening shipped with no row that goes red without it. The verification seat removed it and the suite stayed 288/0 (#14550).

## Solution

- **CTO ruling (2026-12-22):** the threat model is accidental drift. A test in the repo cannot stop someone who can edit the test, so deliberate evasion is a review matter. That turned an open-ended list into a fixed bar:
  - the run hardened with `env -i` and the workflow's push-to-main `GITHUB_*` values;
  - a literal check that no non-comment line of `arm-heartbeats.sh` names the factory runner, which catches the gated arm written the obvious way;
  - the residuals listed by name.
- The threat-model sentence now sits in the F23 block header, so a later round does not reopen the question.
- `script-NAME-*` now names its failing branch. The script rows run beside the real lib, and an unmodified-copy row must pass, so each row fails for its own reason. Five mutations each went red on exactly their own row.

## Key Insight

- Write a guard's threat model before the first review panel. Without "accidental drift" or "deliberate evasion" on the page, every structural-enumeration pass is right to find more evasions, and the fix rounds never converge.
- Every hardening step needs a row that goes red when the step is removed. Every fixture row needs a sibling control in which only the row's own mutation differs. A generic verdict (`unreadable`) is satisfied by any upstream failure, so split verdicts per branch.

## Session Errors

1. **`command arm_one` in a brace-group fixture.** `command` bypasses functions, so the row gave `unmeasurable-arm-run-rc-1`. Recovery: dropped `command`. **Prevention:** fixture a shell function call bare, or through `"$fn"`.
2. **shellcheck SC2016/SC2013/SC2034 and SC2337.** SC2337, a pipefail race, appeared only under 0.12. Recovery: directives, a `while read` loop, process substitution. **Prevention:** run both 0.9.0 (CI) and the local 0.12.0 on new blocks.
3. **A hook blocked `rm -rf $VAR` on scratch.** Recovery: `mkdir -p` only. **Prevention:** already hook-enforced.
4. **A hook blocked heredoc plus `bash -s` (the commit-target check).** Recovery: wrote the scripts to scratch files first. **Prevention:** run `git show ... > file && bash file`.
5. **Offline terraform validate in a scratch copy failed (module cache unreadable).** Recovery: not pursued; the `.tf` change was comment-only. **Prevention:** validate in the worktree with `-backend=false`.
6. **The semgrep seat refused to write its findings file.** Recovery: the lead transcribed it. **Prevention:** a seat that is inline-only by design gets its receipt transcribed by the lead.
7. **The unpushed-commits hook blocked an unrelated mutation command.** Recovery: secret scan plus push first. **Prevention:** push each fix commit before starting mutation batteries.
8. **Mutated copies named `*.mut` failed the unrelated census check.** Recovery: filtered census rows out of the mutation verdict. **Prevention:** run mutants under the original filename in a sandbox.
9. **Two `# shellcheck disable` directives suppressed nothing.** Recovery: deleted each one after checking that the total finding count was unchanged without it. **Prevention:** check every directive by deleting it and comparing counts.
10. **The fixture row passed for the wrong reason (lib absent).** Recovery: rows run beside the real lib, an unmodified-copy ok row, verdicts split per branch. **Prevention:** give every fixture family an unmodified-copy control row.
11. **The runbook stated a false reason ("runner-apply needs it for pause and preflight").** Recovery: dropped the reason. **Prevention:** run the command that would falsify each causal sentence before writing it.
12. **`lint-orphan-test-suites` timed out at 280 s under load.** Recovery: left to CI, disclosed as unverified. **Prevention:** none (host load).
13. **Affected gate refused (`runner-refused`, sibling full gate in flight).** Recovery: ran the direct suites. **Prevention:** none; covered by the gate contract.
14. **`gh issue create` blocked by the user-impact hook.** Recovery: added `meta/machinery`. **Prevention:** label guard findings `meta/machinery` from the start.
15. **CI `test` red only from draft-light.** Recovery: read the aggregate log ("full battery owed at ready"). **Prevention:** read the aggregate step before treating a red draft as a failure.
16. **An evidence bar with no threat model grew 11, then 8, findings.** Recovery: a CTO ruling. **Prevention:** a Guard Contract states its threat model (plan-sharp-edges bullet, this PR).
17. **The `env -i` hardening has no red row (VF-1).** Recovery: filed #14550. **Prevention:** mutate each hardening step away and require a row to go red before claiming it.

## Tags
category: test-failures
module: factory-runner F23 heartbeat guard
