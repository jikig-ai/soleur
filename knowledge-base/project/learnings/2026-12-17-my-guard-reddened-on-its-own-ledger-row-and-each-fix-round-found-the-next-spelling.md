---
title: My guard went red on its own ledger row, and each fix round found the next spelling
date: 2026-12-17
category: test-failures
module: ci / Guard 1 (check-buildx-pins.sh), Guard 2 (dockerfile-pqc-runtime-floor.test.ts)
tags: [guard, deny-by-default, ratchet, yaml, buildkit, docker-hub, mirror-gcr]
issue: 14288
pr: 14289
---

# Learning: my guard went red on its own ledger row, and each fix round found the next spelling

## Problem

PR #14289 moved BuildKit and the web-platform node base from anonymous Docker Hub to
`mirror.gcr.io`, digest-pinned, and added two guards: Guard 1, a line-based checker over every
`docker/setup-buildx-action` step, and Guard 2, the Dockerfile pin census. Two things went wrong.

1. **The always-on live suite was red at the PR's own HEAD.** Guard 1 clause 5 refuses the text
   `buildx create` in any tracked file outside a short allowlist. The ratchet-registration commit
   added a row to `scripts/always-on-justifications.tsv` explaining the suite, and that row said
   "buildx create". The live suite had passed before that commit and was never re-run after it. The
   review's test-design seat found it, and the lead reproduced it (`Failed: 2`).
2. **Each review round found the next spelling.** The panel found that a pin under `env:` passed,
   that composite actions outside `.github/actions/` escaped, and that `docker buildx --debug create`
   and `docker builder create` escaped. Fix round 1 then found `"uses":`, `uses: >-`, `\x2d` escapes,
   a pin folded into a sibling's quoted value, a folded `run: >`, a quoted mount field in the
   Dockerfile, and `# escape=`. This is the closed-allow-list-one-level-down shape from
   `2026-11-10-a-closed-allow-list-that-pins-names-leaves-the-deny-list-one-level-down.md`.

## Solution

- Reworded the ledger row. Then, instead of patching spellings, added a **second, independent
  enumerator**: `plugins/soleur/test/lib/buildx-pins-yaml.py` parses every workflow and action file
  with PyYAML (decoding the YAML first) and checks `with.driver-opts` plus the decoded `run:`
  strings. The always-on live suite requires the line checker, the YAML enumerator and a grep
  count to agree (4 == 4 == 4). A spelling the line parser misreads now reds as a count disagreement.
- In Guard 2, a quote-aware flag tokenizer refuses parser directives (`syntax`, `escape`, `check`),
  `BUILDKIT_SYNTAX`, and any `--from` or mount `from=` that does not name an earlier stage.
- The registry claims were measured rather than argued. On 2026-12-17, with anonymous HEAD
  requests, `buildx-stable-1` and `v0.35.2` both resolved to `sha256:806a47f6…`. The mirror served
  both pinned digests (200), answered `tags/list` (200) and returned 404 for an absent digest.

## Key Insight

A deny-by-default **text** guard scans the repository, so the PR that introduces it is its first
input. That includes the PR's own registration prose: ledger rows, ADRs, runbooks, comments.
Re-run the always-on and live suites after the **last** commit of the work phase, not after the
commit that added the guard. And when a line-based checker stands in for a structured format
(YAML, a Dockerfile), the fix for the third escaped spelling is not a fourth regex. It is a second
enumerator that decodes the format, required to agree with the first.

## Session Errors

1. **Context7 monthly quota hit (plan phase).** Recovery: read the pinned `action.yml` through
   `gh api`. **Prevention:** none needed; the fallback is the repo's documented route.
2. **A PreToolUse hook false-matched a heredoc (plan phase).** Recovery: wrote the file with the
   Write tool, with no bypass. **Prevention:** prefer the Write tool for multi-line file bodies.
3. **plan-review asked to push from the planning subagent.** Recovery: committed locally, and the
   parent pushed after the secret scan. **Prevention:** already covered by the one-shot brief.
4. **CI lint failed on credential-path literals and a bot-status line in plan and spec files.**
   Recovery: neutralised them in `d9eee3d9cb`. **Prevention:** run `lint-bot-statuses` and the
   credential-path lint on `knowledge-base/project/{plans,specs}` before the first push.
5. **The affected gate hit its 7200 s timeout.** A workflow-file edge selects almost the whole
   battery; 361 suites passed and none failed. Recovery: recorded as incomplete, not passed.
   **Prevention:** for workflow-touching PRs, expect the gate to be near-full and budget for it,
   or rely on CI's sharded run.
6. **completion-floor `--phase work` reported `missing=clean-tree`.** Recovery: committed, then
   re-ran. **Prevention:** commit before running the floor.
7. **Seat-guard preflight printed `SEAT_GUARD_INACTIVE reason=no-loaded-root`.**
   `CLAUDE_PLUGIN_ROOT` is unset in Bash. Recovery: re-ran with the loaded root passed explicitly.
   **Prevention:** when the variable is unset, pass the substituted plugin root as `--loaded-root`
   (the check fails closed, so this costs one re-run, never a silent pass).
8. **The PR's own always-on suite was red at HEAD because of its own ledger row (P1).** Recovery:
   reworded the row. **Prevention:** after the ratchet-registration commit, re-run the PR's own
   always-on and live guard suites (routed to `work` as a Sharp Edge).
9. **Line-based guard escapes, one spelling per round.** Recovery: added a PyYAML enumerator that
   must agree with the line checker and a grep count. **Prevention:** when a line checker stands in
   for a structured format, add a decoding enumerator in the same PR, not after the third escape.
10. **My first ADR alternatives table paraphrased the rejection reasons and got two of them wrong.**
    Recovery: diffed it against the plan's table and copied the recorded reasons. **Prevention:**
    when moving a rationale from a plan into an ADR, copy the recorded reason and compare the two
    side by side; never reconstruct it from memory.
11. **Unescaped backticks inside a TS template literal broke esbuild.** Recovery: escaped them.
    **Prevention:** none needed (one-off); the suite caught it at once.
12. **My runbook draft said "a fresh pull usually re-populates the mirror", which nobody had
    measured.** Recovery: removed it before commit. **Prevention:** give every causal sentence
    added to a runbook a falsifying command; if none was run, phrase it as unknown.
13. **The same defect recurred in the compound route commit.** The Sharp Edge bullet routed to
    `work-test-harness-sharp-edges.md` quoted the forbidden command as its example, and the live
    suite went red again after the `origin/main` sync. Recovery: reworded the bullet to describe
    the command instead of quoting it. **Prevention:** the bullet itself: re-run the live suite
    after the last commit, and the route commit counts.
