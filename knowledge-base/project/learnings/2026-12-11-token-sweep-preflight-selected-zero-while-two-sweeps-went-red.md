---
title: The token-sweep preflight selected zero suites while CI turned two token sweeps red
date: 2026-12-11
category: test-failures
module: scripts/token-sweep-registry.tsv
tags: [ratchet, token-sweep, ci, review, credential-broker]
issue: 11637
pr: 13857
---

# Learning: `selected=0` from the token-sweep preflight is a claim about the registry, not about the repo

## Problem

PR-3b2 of the credential broker (#13857) is fix round 1, commit 7c2423e04e. Full CI on that commit went red on two
repo-wide guards. The targeted suites had passed 1915/1915 before the push.

- `iron-proxy-image-pin.test.ts` Guard 3 runs `git grep -lIiE 'iron[^a-z0-9]{0,3}proxy|<digest>|<binary sha>'`
  over every tracked file and requires each hit to be on a reviewed list. Fix agent D had added a comment to
  `test/egress-chain.test.ts` that named the adapter's test path, `test/egress-adapters/iron-proxy/handler.test.ts`.
  That comment is a hit.
- `workflow-run-deploy-invariants.test.sh` G8 requires every `gh run list ... web-platform-release` consumer to name
  an arm. The runbook section added for the failed release fetch listed runs without one.

`token-sweep-preflight.sh --base origin/main` exists to catch exactly this class: a sweep keyed on text that the
path-based affected selection never runs. Against the same tree it printed `TOKEN_SWEEP selected=0`. The registry
`scripts/token-sweep-registry.tsv` held 5 rows, and neither guard was one of them.

## Solution

- Reworded the comment and named the push arm (`--event push`) in the runbook line (aaa6672efb).
- Added two registry rows, plus their `SCOPE_PROBES` in `plugins/soleur/test/token-sweep-registry.test.sh`:
  - `ipp-image-scope`: case-insensitive `iron.{0,3}proxy`, scope `.`, runs the vitest image-pin suite.
  - `g8-release-arm`: `web-platform-release`, scoped to plugins/ scripts/ .github/ knowledge-base/, runs the
    deploy-invariants suite.

  The registry test passes 57/57. Against the same branch the preflight now prints `selected=2`, and the two suites
  it selects are the two that went red.

## Key Insight

A closed-set preflight answers "which registered sweeps does this diff owe". It cannot answer "which sweeps does this
diff owe", and its output reads the same either way. When CI reds a token-keyed repo-wide sweep that the preflight
did not select, the registry is missing a row. That row belongs in the same PR, while the miss is visible. A later PR
has no red check to point at it.

## Session Errors

1. **census-git-push-sites went red on a `"receive-pack"` subreason literal in `server/egress-chain/protocol.ts`.**
   - Recovery: the first fix imported `VEND_SUBREASONS` and tripped the dark-boundary and transport-boundary tests.
     The second loosened the schema to a bounded regex. The CTO's fix-round ruling R9 restored the closed enum, kept as
     `as const satisfies`, and added a reviewed census row.
   - Prevention: the brief named this ratchet up front. Grep new push and receive-pack tokens against the census
     before committing a protocol literal.
2. **A test file imported `handler.ts` and broke transport-boundary scan 3.**
   - Recovery: the import was removed, and the `connect: true` pin moved into the adapter's own handler test.
   - Prevention: only the admitted adapter tests may import the adapter. Pin adapter-side facts in those tests.
3. **iron-proxy-image-pin Guard 3 went red on a test comment that named an iron-proxy test path.**
   - Recovery: the comment was reworded in aaa6672efb.
   - Prevention: the new `ipp-image-scope` registry row now selects this suite for any diff that names the image.
4. **workflow-run-deploy-invariants G8 went red on a runbook `gh run list --workflow web-platform-release.yml` line
   with no arm.**
   - Recovery: the line now carries `--event push`.
   - Prevention: the new `g8-release-arm` registry row.
5. **The token-sweep preflight printed `selected=0` for a diff that owed both suites.**
   - Recovery: the two registry rows above.
   - Prevention: a bullet in review's `risk-tier-and-fix-rounds.md` item 5: a CI red on an unselected token sweep
     means adding its registry row in the same PR.
6. **An issue comment on #13946 asked the operator to accept a product-text reach (flag-unreadable).**
   - Recovery: a follow-up comment withdrew the operator line and recorded CPO ruling P6.
   - Prevention: `hr-technical-fork-is-not-an-operator-question` already covers this. Product text goes to the CPO
     before any comment is posted.
7. **The measure run failed on a 403 from the packages.microsoft.com apt mirror.**
   - Recovery: re-ran the failed job, which then passed.
   - Prevention: none needed. It was a transient upstream fault, a one-off.
8. **tsc was OOM-killed (rc 137) on a contended host.**
   - Recovery: re-ran with `NODE_OPTIONS=--max-old-space-size=8192`, which passed.
   - Prevention: the existing guidance to give tsc its own call on a loaded host covers it.
9. **The nav-states QA gate failed 6/43 locally at load average 25.**
   - Recovery: classified with the #5009 discriminator. Four failures were launch or goto timeouts. The two
     assertion failures passed when rerun alone with one worker.
   - Prevention: the existing qa skill note on the #5009 discriminator covers it.
10. **A background task notification reported `exit code 0` for a gate whose own `NAV_RC=1` line said it failed.**
    - Recovery: read the explicit `RC=` line, not the notification.
    - Prevention: work's instrument rule already says the notification is authoritative for liveness, never for the
      verdict.
11. **`token-sweep-preflight.sh` printed an awk `Invalid multibyte data` warning under a UTF-8 locale.**
    - Recovery: a rerun under `LC_ALL=C` printed no warning and gave the same `selected=` count.
    - Prevention: fixed inline. Both awk passes in the preflight now run under `LC_ALL=C`, and the registry test
      passes 57/57.
12. **The session compacted 14 times.**
    - Recovery: resumed from summaries and re-read the files each summary named.
    - Prevention: end-of-pipeline resume prompt with a fresh-session recommendation, per
      `wg-end-of-work-emit-resume-prompt`.
13. **A compound command chained in an incidental `git stash list` and was blocked by the guardrails hook.**
    - Recovery: re-ran the command without it.
    - Prevention: the `hr-never-git-stash-in-worktrees` hook already enforces this. Inspect old code with `git show`.

14. **Commit 7750a2c8e9 added two files naming the iron-proxy suite path, and Guard 3 (A-5 scope list) went red on them.** The registry row and its contract test name `iron-proxy-image-pin.test.ts` by path, which matches Guard 3's `iron[^a-z0-9]{0,3}proxy` grep. I ran the registry test and the sweep, but not the pin suite the new row selects.
    - Recovery: added both paths to Guard 3's reviewed list with a reason line. The pin suite then passed 291/291.
    - Prevention: after editing the token-sweep registry, run every suite the new row names (here the pin suite), not just the registry's own contract test.
15. **Five technical rows in decision-challenges.md held measurements or plan fallbacks instead of rulings.** The ship technical-ruling gate failed them as bad-ruling-shape.
    - Recovery: one batched CTO spawn ratified all five. One ruling (chain-root R9) was amended: an Agent SDK bump must re-run AC-L6, so `sandbox-canary-argv.json` joined the measure workflow's trigger paths, pinned in `iron-proxy-image-pin.test.ts`. The AC-L6 rows never read that file (they run a fixed worst case), so a second test there checks the re-captured argv cannot do worse than that worst case, with positive controls; the escalated review found the gap.
    - Prevention: write a `technical` row's Ruling cell only as `Ruled by CTO agent, <date>: ...`. Record measurements in premise-probe-measurements.md and point to them.

16. **A fix-round edit wrote `codeload.github.com` into the agent text, and the server-tree census in `cron-egress-firewall.test.sh` went red in CI.** The census permits that literal only in `inject-hosts.ts`. The first local infra pass was stopped before it reached that suite, so CI found it.
    - Recovery: the host-spelling sentence is now rendered from `GITHUB_INJECT_HOSTS`, with the text unchanged (pinned by `vend-agent-text.test.ts`). The census is unchanged and passes 430/430.
    - Prevention: never spell an inject host in `server/` outside `inject-hosts.ts`. Render it from the tuple.

## Tags

category: test-failures
module: scripts/token-sweep-registry.tsv
