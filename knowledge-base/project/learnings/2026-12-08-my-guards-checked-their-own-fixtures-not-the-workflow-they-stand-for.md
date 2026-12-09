---
title: My guards checked their own fixtures, not the workflow they stand for
date: 2026-12-08
category: test-failures
module: ci/live-verify, review-scan-gate
tags: [guards, follow-through, playwright, semgrep, review]
issues: [13706, 10082, 13738, 13781]
---

# Learning: my guards checked their own fixtures, not the workflow they stand for

## Problem

PR #13738 pinned the post-deploy `live-verify` job to `ubuntu-24.04`, because Playwright 1.58.2 has no chromium build for ubuntu-26.04, and added two guards:
- **Guard 1:** a runner-allowlist suite.
- **Guard 2:** a follow-through probe that closes #13706 on a real pinned PASS.

Both guards passed their own suites, and an 11-seat review still found 36 findings. Most of them were one defect class.

1. **The probe suite never opened the workflow.** It had a check named "the probe's pinned label is the workflow's", but the check grepped the probe for a literal the test itself supplied. The test-design seat drove these mutants:
   - Moving the job to `ubuntu-22.04`, which Guard 1 allows, left every suite green.
   - Renaming the harness step also left every suite green.

   In both cases the probe would print `NO-PASS` forever, and #13706 would never close.
2. **Guard 1 listed install spellings instead of matching the family.** All of these passed as GREEN on `ubuntu-latest`:
   - `npx @playwright/test install`
   - `playwright-core install`
   - `cli.js install`
   - an install script under `apps/**`
   - an expression-valued `container:`
   - a `playwright@1.40.0 install` on the pinned runner
3. **The probe used a different PASS rule from the workflow.** The probe accepted the first PASS line in the log; the workflow's classifier takes the last `RESULT:` line. A PASS followed by a FAIL would close the issue on a red run.
4. **Guard 1 broke a repo-wide ratchet.** Its `( git_fixture_env "$d" && cd … )` form was not recognised as an adoption, so `fixture-env-adoption` counted 24 suites against a ceiling of 23. That would have turned the battery red at ready. No suite selected by changed files could see it.

## Solution

- The probe suite now reads `jobs.live-verify.runs-on` and the name of the `id: harness` step from the workflow with PyYAML. It asserts that the probe's `JOB`, `LABEL` and `STEP` equal those values. A copy of the workflow moved to 22.04 must fail the match (rows W1/W2).
- The probe now follows the workflow's own rule: the last timestamp-anchored `RESULT:` line decides. It also gained:
  - `grep -a`;
  - a stop at the pin boundary;
  - a time budget, plus a per-call cap under the sweeper's 300 s kill;
  - an EXIT trap that maps a stray exit 1 to 2.
- Guard 1 now:
  - matches any Playwright-family package or binary followed by `install`;
  - binds a version named at the install site to the lockfile;
  - exempts only literal `mcr.microsoft.com/playwright` images;
  - runs its census over every tracked script and YAML file through the analyser's own pattern;
  - lists in its header what no static scan can resolve.
- `git_fixture_env "$d" || exit 2` is now on its own line inside each subshell.
- The scan gate (#10082):
  - wraps semgrep in `timeout -k 10s --foreground`;
  - prints the exit code, the stack limit and up to three sanitized `errors[]` entries;
  - its `next:` line now says to raise the stack before a manual rerun.
  - does not yet count files semgrep times out on or cannot parse as unscannable (#13781).

## Key Insight

A guard that copies selectors from another artifact must read them from that artifact. A check that greps the guard for a literal the test also wrote proves only that the file agrees with itself. The same applies to a detector: match the family of spellings and make its census as wide as the property it claims, or say in its header which cases it does not cover.

## Session Errors

1. **`pkill -f` was blocked by the self-match hook.** Recovery: used `proc.sh kill_mine`. **Prevention:** already hook-enforced; use `kill_mine` from the start.
2. **Looked for `battery-owed.sh` under `plugins/soleur/scripts/`.** It lives in `plugins/soleur/skills/ship/scripts/`. **Prevention:** one-off; locate it with `git ls-files | grep`.
3. **Ran the scan gate through the plugin-root path, which in this session was the main checkout's copy (elsewhere it is the installed plugin).** The PR edited that same gate, so the receipt came from the old gate (empty stderr). Recovery: reran the worktree copy. **Prevention:** a pointer in the **Scan gate** paragraph of review/SKILL.md and a section in `review/references/risk-tier-and-fix-rounds.md`: in a repo that tracks the gate, every round runs both the plugin-root and the checked-out copy, with the path list as arguments (the checked-out copy alone would let a PR certify its own scan, and a trigger listing the gate's loaded files would drift); when both resolve to one file, the trusted copy comes from `origin/main`.
4. **`gh issue create` was blocked for missing `--milestone`.** The heredoc that wrote its body file was in the same blocked command, so that file was never written. Recovery: wrote the file with the Write tool, then refiled. **Prevention:** hook-enforced; always pass `--milestone`, and write body files in a separate step.
5. **Guard 1's `( git_fixture_env && … )` form exceeded the fixture-env-adoption ceiling (24 > 23).** Caught by the pattern seat, not by local tests. **Prevention:** covered by the existing work-skill rule that a file-selected suite set cannot see a repo-global ratchet, and by the pre-ready ratchet lane. Use the sibling form, with the call on its own line.
6. **Wrote "1.62+ adds ubuntu26.04" into the ADR, the plan and #13753 without checking the published package.** 1.61.0 is correct. **Prevention:** covered by the review rule to falsify every causal or universal claim the diff adds. Run `npm pack <pkg>@<ver>` and grep for the platform before writing a version floor.
7. **Rewrote a dated 2026-06-17 ADR sentence in place.** Recovery: restored it and added a superseded marker. **Prevention:** covered by the work-skill rule that a dated record is append-only.
8. **The probe suite's check named "the workflow's" never read the workflow** (the core finding above). **Prevention:** a new bullet in `plan/references/plan-sharp-edges.md`.
9. **A scan-gate test stub called `sleep`, which is not on the arm's minimal PATH.** T13 refused for the wrong reason. Recovery: used `python3 -c 'time.sleep'`. **Prevention:** one-off; arm PATHs link only the listed tools.
10. **The new `next:` remedy line exceeded the 200-character format rule.** **Prevention:** one-off; the remedy-format assertion caught it.
11. **`emit-review-trailer.sh --agents-ran 12` was refused against 11 expected.** **Prevention:** one-off; count only the panel seats, and report fix-round seats separately.
12. **Forwarded from the plan phase:** the brief said a 32768 KB stack was enough for semgrep, but every finite soft limit segfaults it. CTO re-ruled. **Prevention:** a measured claim in a brief is a hypothesis to re-measure (already recorded in the PR-3a learning).
13. **Forwarded:** `preflight-discoverability-test` 111 vs 112 baseline; a deepen-gate 4.7 value; stale probe-floor wording. All fixed in the plan phase. **Prevention:** one-off.

## Tags
category: test-failures
module: ci/live-verify, review-scan-gate
