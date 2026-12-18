---
title: "Sentry dataset migration: prefer a structural constraint decision over incremental scanner hardening"
date: 2026-12-18
category: engineering
module: scripts/lib/sentry-events-dataset-scan.py
tags:
  - sentry
  - shell
  - curl
  - scanner
  - review-fix-rounds
  - workflow
issue: 14247
pr: 14248
---

# Learning: Sentry dataset migration — constraint-first scanner scope

## Problem

What began as a bounded Sentry organization-events dataset migration became a multi-round adversarial shell/curl scanner exercise. The original migration was straightforward: Sentry retired the implicit organization-events discover dataset, so fixed error probes needed `dataset=errors` and the two transaction/performance probes needed `dataset=spans` with migrated transaction/span fields.

The expensive part was the regression scanner. Review rounds correctly found that early static checks could certify a compliant-looking pinned request while adjacent ordinary shell code rewrote the URL or host before a credentialed curl ran. Each fix closed a measured shape, and the next round found a sibling shape: command substitution, same-line assignment ordering, folded intermediates, arrays, `printf -v`, `read`, namerefs, loop fixed-point ordering, heredocs, command lookup, curl config channels, and producer-line helper forwarding.

The stop rule eventually fired. The operator ruled on 2026-12-17 to scope back and ship: the PR owns the fixed-corpus migration regression property only, does not claim credential/host confinement, and defers the structural runtime constructor/validator to #14301. The final capped verification seat returned `0/1/0`; its one P2 was a residual workflow-text hole in the new constraint-first routing and was filed as #14400 under the post-cap rule.

## Root Cause & Solutions

1. **The security class was larger than the bug class.** The dataset migration did not itself require solving every possible malicious shell rewrite, but the scanner text and review treatment drifted toward credential-host confinement. The correction was to narrow the claimed contract rather than keep pretending another lexical rule would finish the class.
   - **Prevention:** before hardening a guard, write the exact property it owns, the assembly it can realistically constrain, and the residual channels it does not own.
2. **Incremental scanner hardening has no natural termination in shell.** Shell expansion, execution, and curl configuration form a language/runtime problem, not a regex enumeration problem. A lexer that grows one production-shape rule per review finding will always be one sibling behind.
   - **Prevention:** after repeated sibling escapes, compare a runtime chokepoint or narrowed accepted grammar with more scanner rules before dispatching the next spelling fix.
3. **The right structural closure is runtime enforcement in the process that holds the credential.** A shared credential-owning Sentry constructor/validator can validate fully expanded argv/config immediately before execution; a static scanner cannot see the runtime values that matter.
   - **Prevention:** for bearer-carrying requests, prefer a credential-owning wrapper or typed constructor when feasible; keep static scans as migration prefilters, not security boundaries.
4. **The operator ruling was a scope decision, not a proof of safety.** PR #14248 may claim that each finite manifest row keeps the intended constructor shape and dataset cardinality. It may not claim that hostile sibling shell cannot redirect the bearer. #14301 owns the security closure.
   - **Prevention:** when accepting a residual, write the accepted residual beside the owned property and link the tracking issue in the same decision artifact.
5. **The workflow itself needed the lesson encoded.** This branch added constraint-first guidance to plan/review/one-shot/security-sentinel surfaces and parity pins so future guard/scanner findings must record the structural-vs-incremental decision, accepted residuals, and stop rule before another hardening round.
   - **Prevention:** encode repeated review failure classes in the workflow surface that dispatches the work, not only in a retrospective.
6. **Even new workflow rules need adversarial closure checks.** The capped verifier found that the one-shot resolver paragraph still read as an unconditional spawn after the class-path fork. Because this was a post-cap P2, it was filed as #14400 rather than fixed in this PR.
   - **Prevention:** pins for routing rules must test the downstream action's exclusion condition as a whole sentence, not only count the upstream decision paragraph.

## Session Errors

1. **Treating the initial dataset fix as only a small caller migration underestimated the review surface.**
   - **Prevention:** when a bugfix adds a guard or scanner, price review of the guard as its own security-sensitive component before choosing the implementation shape.
2. **Choosing incremental scanner hardening first created a multi-round treadmill.**
   - **Prevention:** make the structural-constraint-vs-incremental-hardening comparison at the first guard/scanner bypass finding, not after several rounds.
3. **Several rounds expanded the lexer one shape at a time before the stop rule was honored.**
   - **Prevention:** increment a family/round counter for sibling bypasses; at the second sibling, stop spelling fixes unless the contract has been narrowed or the owner accepts the residual.
4. **A bare monolithic `scripts/test-all.sh --affected` run was launched instead of the canonical budgeted front door and had to be discarded.**
   - **Prevention:** always enter affected testing through the canonical token-aware wrapper/gate so budget, rc accounting, and suite ownership are interpretable.
5. **Timeout-shaped infra failures under sibling-worktree load were initially indistinguishable from product regressions.**
   - **Prevention:** classify per suite and per assertion, rerun narrowly in isolation where cheap, and use exact-head CI for heavyweight mutation matrices on a contended host.
6. **The architecture review seat was lost to harness mechanics (`set -u` / heredoc permission shape), leaving a degraded panel.**
   - **Prevention:** seat prompts must name headless shell restrictions explicitly, and degraded coverage must be attested as degraded rather than silently retried indefinitely.
7. **A local test-harness edit moved positional-parameter confinement before initializing the expected shape, producing a self-inflicted failure.**
   - **Prevention:** when changing test harness control flow, run the smallest real-file probe before rerunning the expensive corpus.
8. **A CodeQL high alert was introduced by using regex comment stripping in a test helper.**
   - **Prevention:** avoid sanitizer-shaped regexes in test helpers; prefer direct raw-text cardinality probes when the pinned sentence is already unique.
9. **The draft `test` check was investigated as a possible product failure even though draft-light intentionally reds it with `draft: full battery owed at ready`.**
   - **Prevention:** read the workflow's draft-light aggregate contract before treating expected draft red as branch evidence; still distinguish that line from any additional red output.
10. **The PR body initially carried stale evidence numbers from earlier heads.**
    - **Prevention:** regenerate the PR evidence section after the final head is known, and label older rows as historical rather than current-head proof.
11. **A process-list probe using `ps | rg` was rejected as self-matching by the local hook.**
    - **Prevention:** use `pgrep -a <name>` or argv-slot-anchored `awk` probes for one-off process inspection.
12. **The GitHub REST job-log endpoint hit a user rate limit while investigating the draft aggregator.**
    - **Prevention:** use already available workflow source and `gh pr checks` output first; reserve REST log fetches for failures whose classification is still uncertain.

## Recurring-vs-One-Off Triage

| Item | Recurring? | Disposition |
|------|------------|-------------|
| Structural constraint skipped before scanner hardening | recurring | fixed inline in this PR through the constraint-first workflow contract; residual one-shot spawn hole filed as #14400 |
| Static scanner treated as credential boundary | recurring | scope narrowed in this PR; runtime constructor tracked as #14301 |
| Non-canonical affected-test entry | recurring | already covered by the canonical gate instructions; no new issue filed |
| Contention-shaped heavyweight infra timeouts | recurring | rely on exact-head CI for heavyweight shards; pre-existing timeout tracker remains #14278 |
| Review-seat harness restrictions | recurring | documented in seat briefs; no additional issue filed in this PR |
| Test-helper regex sanitization CodeQL class | recurring | fixed inline by removing the regex; no additional issue filed |
| Harness initialization mistake | one-off | fixed immediately; no recurrence vector beyond ordinary focused rerun discipline |
| Draft-light expected red misread | recurring | documented here; CI workflow already carries the explicit line |
| Process probe self-match hook rejection | one-off | use the hook's suggested process inspection form |
| GitHub REST rate limit | one-off | no workflow change; use local workflow source first |

## Verification Notes

The final capped verification seat on merge head `255301df87ea4568fbb85f9587014a52e20bde94` reported `0/1/0`. It verified that the scope-back diff narrowed the contract consistently, the fixed manifest still passed `303` pins, the scope-back scanner executable behavior was unchanged apart from contract text, the merge-aware scan receipts were byte-equivalent and non-zero-finding, and the workflow contract mostly agreed. Its single P2 was the one-shot resolver spawn-loop hole filed as #14400.

The exact-head Infra Validation run for `255301df87ea4568fbb85f9587014a52e20bde94` completed green, including validate, fixed deploy-script tests, all four deploy-script shards, bastion boot rehearsal, and the aggregate. Draft CI's `test` red remained the intentional draft-light `full battery owed at ready` state, not a Sentry assertion failure.
