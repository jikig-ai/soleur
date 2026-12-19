---
title: "Sentry dataset migration: prefer a structural constraint decision over incremental scanner hardening"
date: "2026-12-18"
category: engineering
module: scripts/lib/sentry-events-dataset-scan.py
problem_type: security_issue
component: tooling
symptoms:
  - "Static review accepted compliant-looking pinned requests while adjacent shell could rewrite the URL or host"
  - "Repeated sibling bypasses expanded scanner hardening beyond the dataset migration's owned property"
  - "Recovery found early-archived plan/spec artifacts and invalid final-head verification receipts"
root_cause: scope_issue
resolution_type: workflow_improvement
severity: medium
tags:
  - sentry
  - shell
  - curl
  - scanner
  - review-fix-rounds
  - workflow
  - recovery
issue: 14247
pr: 14248
synced_to: ["soleur:compound-capture", "soleur:one-shot"]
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

## Recovery Capture (OpenCode, 2026-12-18)

Reviewed-Coverage: sequential-fallback

### Problem and investigation

The Devin parallel session died after the implementation and review commits had been pushed. Recovery began with a timestamped run name rather than a branch name, an early-archived plan/spec, stale seat metadata, and inherited verification receipts of mixed validity. Branch/PR/plan identity probes established that the real branch was `feat-one-shot-14247-sentry-dataset-errors`, its clean head and remote were both `c4d2779d2e212cb11a19017888a422e8a426eaf0`, and PR #14248 was the open self-artifact. Detailed receipts live in this branch's `session-state.md` **Recovery Phase** rather than being duplicated here.

The inherited evidence could not simply be trusted: the final-ratchet log was a script-path failure, the default TypeScript run had OOM'd, and current Infra Validation had a suite timeout. Each was re-measured or classified against the current head. The timeout matched pre-existing #14278 and the post-SIGTERM cleanup shape matched #13055; neither was relabeled as a Sentry migration regression.

### Solution

Restore the active artifacts without changing their scope, then re-run the gates that consume them:

```bash
git mv knowledge-base/project/plans/archive/20261218-160411-2026-12-15-fix-sentry-events-dataset-plan.md \
  knowledge-base/project/plans/2026-12-15-fix-sentry-events-dataset-plan.md
git mv knowledge-base/project/specs/archive/20261218-160411-feat-one-shot-14247-sentry-dataset-errors \
  knowledge-base/project/specs/feat-one-shot-14247-sentry-dataset-errors
bash plugins/soleur/scripts/completion-floor.sh --phase qa
```

Current archive (2026-12-19): the plan is at `knowledge-base/project/plans/archive/20261219-203119-2026-12-15-fix-sentry-events-dataset-plan.md` and the spec is at `knowledge-base/project/specs/archive/20261219-203119-feat-one-shot-14247-sentry-dataset-errors/`. The paths in the restore example above are historical and intentionally retained.

The first QA floor read failed with `missing=test-scenarios-or-marker`; after restoration, its single retry passed. QA re-read the active plan and confirmed that its scenarios are prose only, so no dev server was started. Ten stale seats were swept to `status=crash` without a blind respawn. The technical-ruling and review floors passed, and the branch tally remained below its agent-round gate with the escalation cap unchanged.

The inherited TypeScript crash has a measured workaround, not an unverified success claim:

```bash
NODE_OPTIONS=--max-old-space-size=4096 bunx tsc --noEmit
# recovery receipt: rc=0, empty stdout/stderr
```

The repository already owns the canonical prevention in `lefthook.yml` **web-platform-typecheck**: it pins `node_modules/.bin/tsc` and sets `--max-old-space-size=6144` (#9384). The 4 GB run is supplementary recovery evidence, not a replacement for that hook or a new workflow proposal.

### Key insight and prevention

Recovery is a new measurement of the current tree, not a continuation of an old green claim. Verify branch/PR/plan identity before touching a worktree; keep plan/spec artifacts active until the last live ship read; sweep stale seats before recovery; and accept only receipts whose command, path, head and rc actually ran. Repository-owned scripts resolve from the worktree, while loader-owned scripts resolve from the verified installed plugin root. The canonical ratchet runner is `scripts/pre-push-ratchet-lane.sh`; a nonexistent `scripts/prepush-ratchet-lane.sh` receipt is not evidence.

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
13. **The recovery request's timestamped worktree name did not match a branch.**
    - **Recovery:** compared both names against GitHub and matched the plan/spec to open issue #14247 and open PR #14248 before reusing anything.
    - **Prevention:** verify branch, PR and plan identity before resetting or reusing a recovered worktree; treat a timestamp as a possible run ID, not proof of a second branch.
14. **The first capacity probe used a plugin-relative path for repository-owned `scripts/test-all.sh`.**
    - **Recovery:** located the actual worktree script and reran the capacity probe from it.
    - **Prevention:** resolve repository-owned scripts from the worktree and loader-owned scripts from the verified installed plugin root.
15. **One GitHub job-log download failed with `zip: not a valid zip file`.**
    - **Recovery:** retried the same `gh run view --job … --log` download successfully and used only the complete retry.
    - **Prevention:** retry a corrupt log-cache download once and never treat a missing log as evidence about the job.
16. **Four diagnostic operations mistyped `jikig-ai` as `jikog-ai` (a log tail, a tally increment, a seat-file read and a run-health prompt path).**
    - **Recovery:** corrected every operand, discarded output from failed invocations, verified the existing compound snapshot by `cmp`, and switched file tools to worktree-relative paths.
    - **Prevention:** use worktree-relative paths for repository files and one carefully verified literal root for loader scripts; never retype a long root for each operand.
17. **Early archival removed the active plan/spec and caused `SOLEUR_FLOOR_GATE phase=qa status=fail missing=test-scenarios-or-marker`.**
    - **Recovery:** restored the same artifacts to their active paths and passed the single allowed floor retry.
    - **Prevention:** keep plan/spec artifacts active until ship's last live read; on recovery, restore them before rerunning artifact-dependent floors. **Null-guardrail finding:** `completion-floor.sh` exists and one-shot invokes it, but no `.github/` or `.claude/hooks/` reference was found; this is **unwired outside the skill**. Do not auto-wire CI in this PR—record the finding for a dedicated reviewed change.
18. **The inherited final-ratchet receipt used nonexistent `scripts/prepush-ratchet-lane.sh`.**
    - **Recovery:** excluded the receipt from evidence and identified canonical `scripts/pre-push-ratchet-lane.sh` for the ship run.
    - **Prevention:** accept only a receipt whose command path, head, rc and verdict all ran; a path failure is not a test result.
19. **Ten seats from the dead Devin session remained falsely active in run metadata.**
    - **Recovery:** swept all ten to `status=crash` and did not respawn over the clean diff.
    - **Prevention:** sweep and decide stale seats before any recovery spawn, and inspect the diff first.
20. **Current Infra Validation timed out in `web-host-provisioner-parity-mutation.test.sh`, followed by the known post-SIGTERM cleanup abort.**
    - **Recovery:** pulled the job and per-suite logs, confirmed 68 other leg suites passed and many mutation controls had succeeded, and matched the existing #14278/#13055 classes.
    - **Prevention:** classify timeout and assertion evidence per suite under load; use the existing trackers and exact-head CI rather than guessing a product regression.
21. **The inherited default TypeScript run crashed with `JavaScript heap out of memory`.**
    - **Recovery:** ran `NODE_OPTIONS=--max-old-space-size=4096 bunx tsc --noEmit` and recorded rc 0 with empty stdout/stderr.
    - **Prevention:** use the existing `lefthook.yml` **web-platform-typecheck** guard with its pinned binary and 6144 MB heap (#9384); keep any supplementary retry on an explicit rc receipt and investigate only if the canonical guarded path also crashes.
22. **Session-start maintenance printed a dirty-root pull warning and a temp-quarantine notice.**
    - **Recovery:** preserved the operator's dirty root files and continued in the clean feature worktree without resetting or stashing anything.
    - **Prevention:** read maintenance markers and protect unrelated operator state instead of forcing a pull or cleanup.
23. **Overlap preflight and capacity probes reported shared files and sibling runs.**
    - **Recovery:** recorded advisory overlap exit 13 and deferred heavy local gates rather than competing with sibling suites.
    - **Prevention:** use the existing overlap and capacity gates; shared filenames and contention are not permission to run a duplicate full gate.
24. **The first faceted learning search truncated its input with `SIGPIPE`.**
    - **Recovery:** reran with a bounded reader that consumed the full match stream, then narrowed by facet and keyword.
    - **Prevention:** bound output with a reader that drains the producer instead of an early-exit `head` pipeline whose status can be misread.
25. **The existing learning initially lacked the capture schema's required enum fields.**
    - **Recovery:** added valid `problem_type`, `component`, `symptoms`, `root_cause`, `resolution_type` and `severity` metadata before documentation editing.
    - **Prevention:** validate every required capture-schema field before creating or updating a learning.
26. **YAML validation parsed the unquoted ISO date as `datetime.date` instead of the schema-required string.**
    - **Recovery:** quoted `date: "2026-12-18"` and reran validation to `YAML_VALIDATION=PASS`.
    - **Prevention:** quote ISO dates in capture frontmatter and validate the parsed YAML type, not only the text shape.
27. **Some loader-owned reads used the main-checkout plugin root after the session moved into a linked worktree, conflicting with the corpus's bare-root read rule.**
    - **Recovery:** kept repository-owned artifact reads and edits on worktree-absolute paths, retained only the verified installed root that OpenCode's adapter names for loader-owned scripts, and spawned no subagent over the ambiguous boundary.
    - **Prevention:** pass worktree-absolute paths plus HEAD for repository content and subagents, keep the loader root distinct, and resolve any adapter/corpus conflict in a dedicated reviewed clarification rather than silently widening either rule.
28. **`run-health-emit.sh` exited 0 when its `--prompt-file` operand did not exist.**
    - **Recovery:** proved the already-recorded `phase_prompts/6.md` was byte-identical to the intended brief with `cmp`, then re-emitted with a worktree-relative operand and verified `phase_prompts/6.attempt-2.md` in the ledger.
    - **Prevention:** after every prompt-bearing emit, assert that `prompt_snapshot` names a regular non-empty file under `phase_prompts`; exit 0 alone does not prove a snapshot was written. Route this caller-side check to one-shot's run-health guidance.
29. **Seat sweep classified ten seats as crashed but left their status `running`, so the run-health summary still reported ten active.**
    - **Recovery:** verified artifacts and decided nine seats as `recovered`; left the original semgrep seat `running` with `classification=crash` because its own artifact is absent, yielding an honest `active=1, recovered=9` ledger without a fabricated respawn.
    - **Prevention:** follow sweep with an artifact-backed `decide` for every seat and disclose any unresolved seat instead of treating classification alone as terminal bookkeeping.
30. **A preflight SSOT probe typed the Doppler alternative as `.+ /doppler` with an extra space instead of the canonical `.+/doppler`.**
    - **Recovery:** re-read the literal directly from preflight Check 10 Step 10.1 and confirmed the same sole match, `apps/web-platform/infra/scripts/fresh-host-boot-trail.sh`.
    - **Prevention:** copy SSOT literals instead of retyping them and compare them byte-for-byte before using a probe verdict.
31. **The first vendor-keyword scan printed the downstream `sed` status rather than grep's status, which could make an empty result look successful.**
    - **Recovery:** reran grep directly to a file and captured `VENDOR_GREP_RC=1` (no matches).
    - **Prevention:** capture the producing command's rc before any filter and never report a pipeline's last-command status as the producer's verdict.
32. **Two heavyweight main-side comparison suites were launched close enough to contend with each other.**
    - **Recovery:** identified the actual processes by `/proc/<pid>/cwd` and process group, terminated only the later `ci-deploy` group (rc 143), and marked that A/B result invalid; the Zot comparison was left running, and `ci-deploy` later passed sequentially on the merged head.
    - **Prevention:** run heavyweight A/B suites one at a time and resolve each process's own cwd/process group before signalling anything.
33. **The inherited `preflight-result.md` recorded Check 10 as PASS for a command containing `| sort -u`, but the canonical shell-active reject fails that command.**
    - **Recovery:** confirmed the verb gate passes while the shell-active reject fails, removed only the pipe from the plan command, and verified on `8a3fe6b03b` that the canonical sandbox returns rc 0 with stdout exactly `dataset=errors` and empty stderr.
    - **Prevention:** re-run inherited verification claims against the current tree and the actual sandbox instead of trusting an old PASS receipt.
34. **A scratch-copy command repeated the `jikog-ai` typo in its workdir, so the copy did not run.**
    - **Recovery:** reran with the correct worktree path and verified the updated draft before scanning it.
    - **Prevention:** omit the workdir argument when the session is already in the feature worktree and use repository-relative paths for file operands.
35. **The final founder-check invocation also mistyped the plugin root as `jikog-ai`, producing rc 2 before any check ran.**
    - **Recovery:** corrected the root and reran `founder-check.py verify` to `NO-BLOCK` with rc 0 on head `9227722f01`.
    - **Prevention:** use one verified literal root or a repository-relative script path, and never treat the failed invocation as a founder-check result.
36. **The archival-head TypeScript check was repeatedly invoked from the repository root rather than `apps/web-platform`, so it printed compiler help and exited 1 without checking the project.**
    - **Recovery:** discarded every root-level invocation as evidence, then used an explicit project-directory change and reran `bunx tsc --noEmit` with the canonical 6144 MB heap from `apps/web-platform` to rc 0.
    - **Prevention:** verify the shell's actual working directory before project-local commands, use an explicit project-directory change when the workdir field is not applied, and require the expected project marker in the output before accepting a TypeScript receipt.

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
| Recovery 13 — worktree/run identity confusion | one-off | resolved with branch, PR and plan identity probes |
| Recovery 14 — repository/plugin path confusion | recurring | already covered by absolute-path rules; captured here without a new issue |
| Recovery 15 — corrupt GitHub log cache | one-off | identical retry succeeded; incomplete download excluded |
| Recovery 16 — repeated absolute-path typos | recurring | already covered by absolute-path rules; corrected outputs discarded |
| Recovery 17 — early artifact archival | recurring | fixed inline by restoration; null-guardrail finding **unwired outside one-shot** deferred for dedicated review |
| Recovery 18 — invalid ratchet receipt | recurring | failed receipt excluded; canonical exact-head runner remains owed to ship |
| Recovery 19 — stale crash seats | recurring | existing seat-liveness sweep used; no blind respawn |
| Recovery 20 — infra timeout and cleanup abort | recurring | already file-tracked in #14278 and #13055 |
| Recovery 21 — inherited TypeScript OOM | one-off | supplementary 4 GB retry passed; canonical 6144 MB lefthook guard already covers prevention |
| Recovery 22 — session-start host warnings | one-off | unrelated operator state preserved; clean feature worktree used |
| Recovery 23 — overlap and capacity friction | recurring | existing advisory and load gates used; no duplicate full gate |
| Recovery 24 — facet search SIGPIPE | one-off | rerun with a full-stream bounded reader |
| Recovery 25 — missing capture-schema fields | one-off | required metadata added and validated before editing |
| Recovery 26 — YAML date type mismatch | recurring | quote ISO dates; route the prevention to `compound-capture` |
| Recovery 27 — loader/worktree root boundary conflict | recurring | worktree-absolute repository reads restored; adapter/corpus clarification deferred for dedicated review |
| Recovery 28 — prompt emit fail-open | recurring | snapshot verified by `cmp` and re-emitted; caller-side snapshot assertion routed to one-shot |
| Recovery 29 — sweep did not finalize seat status | recurring | nine artifact-backed decisions recovered; one artifact-less semgrep seat disclosed unresolved |
| Recovery 30 — SSOT regex transcription | one-off | canonical literal re-read from preflight; match unchanged |
| Recovery 31 — pipeline status misattribution | recurring | producer rc captured directly; no-match result confirmed |
| Recovery 32 — concurrent A/B contention | one-off | invalid run discarded; sequential merged-head rerun passed |
| Recovery 33 — inherited preflight false PASS | recurring | minimal no-pipe plan correction applied; canonical sandbox rerun passed |
| Recovery 34 — scratch-copy workdir typo | one-off | corrected path and verified the updated draft before scanning |
| Recovery 35 — founder-check root typo | one-off | corrected root and reran verify to NO-BLOCK with rc 0 |
| Recovery 36 — repeated TypeScript workdir mistake | recurring | discarded every root-level help output and reran from `apps/web-platform` with the canonical heap |

## Verification Notes

The final capped verification seat on merge head `255301df87ea4568fbb85f9587014a52e20bde94` reported `0/1/0`. It verified that the scope-back diff narrowed the contract consistently, the fixed manifest still passed `303` pins, the scope-back scanner executable behavior was unchanged apart from contract text, the merge-aware scan receipts were byte-equivalent and non-zero-finding, and the workflow contract mostly agreed. Its single P2 was the one-shot resolver spawn-loop hole filed as #14400.

The exact-head Infra Validation run for `255301df87ea4568fbb85f9587014a52e20bde94` completed green, including validate, fixed deploy-script tests, all four deploy-script shards, bastion boot rehearsal, and the aggregate. Draft CI's `test` red remained the intentional draft-light `full battery owed at ready` state, not a Sentry assertion failure.

Recovery verification on `c4d2779d2e212cb11a19017888a422e8a426eaf0` recorded a passing review floor, a passing QA floor after artifact restoration, `YAML_VALIDATION=PASS`, and the explicit 4 GB TypeScript rc 0 receipt. The current draft `test` red was read as draft-light only after its log printed `draft: full battery owed at ready`; the separate infra timeout remains tracked by #14278. Final exact-head ratchet, ready-state full CI, merge, release and postmerge are not claimed by this learning.

Recovery follow-up on merged head `4cf7ec30baff505acc6ef1c14d9abf7787edd220`: the Check 10 command was corrected to remove only the shell-active pipe, and CMO issue #14410 now tracks a draft technical write-up for 2–5 days after merge and exact-head verification. Infra classification finished with `inngest-host` confirmed pre-existing in #13687, while `ci-deploy` and the Zot mutation suite each passed isolated reruns on the merged head (rc 0). The general-subagent advisor still withholds an unqualified completeness claim until current-head AC10 and the deterministic ready gates finish; no final validation is claimed here.
