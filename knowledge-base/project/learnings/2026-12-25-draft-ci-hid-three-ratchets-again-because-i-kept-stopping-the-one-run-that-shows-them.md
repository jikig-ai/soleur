---
title: "Draft CI hid three ratchets again, because I kept stopping the one run that shows them"
date: 2026-12-25
category: workflow-issues
module: apps/web-platform/infra
tags: [ci, draft-light, ratchets, affected-gate, review-rounds, inngest, runbook]
issue: 12158
pr: 14686
---

# Learning: draft CI hid three ratchets again, because I kept stopping the one run that shows them

## Problem

PR #14686 went through a 12-seat panel, two fix rounds, a verification seat, two escalated panels and a capped seat. All the
draft's CI jobs were green except `test`, which is red on a draft by design. QA then found three red repo-wide checks, all
caused by the diff:

| Check | What the diff did | In the branch since |
|---|---|---|
| `tests/scripts/test-trio-baseline-census.sh` | a stub in `cutover-inngest-workflow.test.sh` compared its arguments with a string that ended in the Doppler CLI's name, which the census counts as a secret read; the file also names the deploy credentials | `ad5be16373` |
| `plugins/soleur/test/fixture-relative-assert.test.sh` | one more redirect into a fixture path in `test-cf-account-migration-scope.sh` | `796ca32013` |
| `scripts/test-affected-kb-consumers.test.sh` | `zot-soak-6122.sh` now names a runbook in two messages, and one hop from a registered suite reaches that script | `13e95f74f8` |

The last two are the same ratchets that PR #13216 hit
(`2026-12-01-draft-ci-hid-three-ratchets-and-a-generated-header-cost-three-merge-conflicts.md`). That learning named them, and
nothing runs them earlier because of it.

The affected gate (`test-all.sh --affected`) shows all three. It never finished during review: an early run hit a time limit, and I
stopped three more because the head had moved. Each stop was reasonable alone. Together they meant that no head of this branch had
a finished run until review was over.

## Solution

- The stub keeps the CLI's name in its own variable, so the check is the same and the line no longer reads as a command.
- One write site plants both fixture files.
- The consumer baseline was regenerated with `--write-baseline`: one row in, three stale rows out.

## Key Insight

**A gate that is restarted on every head change never reports.** When the head moves, first ask what the new commits can change. A
documentation fix does not make a half-finished run useless: let it finish on the old head and read its reds, because a red that
is already in the branch stays there. Stop a run only for a commit that changes what the run is testing.

**When a stopped run cannot be avoided, run the repo-wide ratchets by name.** No search for "suites that mention my files" returns
them. The list from December 1 plus one: `.claude/hooks/grep-q-pipe-guard.test.sh`,
`plugins/soleur/test/fixture-relative-assert.test.sh`, `scripts/test-affected-kb-consumers.test.sh`,
`tests/scripts/test-trio-baseline-census.sh`.

**A red from a loaded machine still needs its own run.** The same gate had nine more suites that did not pass. Running my own test
lanes beside it pushed the load to 43 on 16 cores, and other suites' temporary copies of the repository were scanned by the web app's
repo-wide tests. The three real reds sat in the same list as those.

## Session Errors

1. **Three repo-wide ratchets were red from the first panel head or an early fix commit until QA.** Recovery: commit `f66164898d`. **Prevention:** null
   guardrail, unwired: the checks exist but run only in the affected gate and in CI after ready. Proposal below.
2. **The affected gate was stopped or cut off four times.** Recovery: a full run on the last head. **Prevention:** the first insight
   above.
3. **My QA lanes ran beside the gate and caused timeouts in it.** Recovery: the suites that failed were run again on their own.
   **Prevention:** do not start a second set of suites while the gate runs with eight workers.
4. **My 200-second limit killed a mutation battery that copies the repository, and its folder stayed in the worktree.** Recovery:
   checked that it held no links, then removed it. **Prevention:** no short `timeout` around a suite that makes a sandbox inside the
   tree.
5. **The first version of the finished-run filter in a runbook could only ever read clear.** It used `.updatedAt`, which was not in
   the `--json` list. Recovery: tested with an earlier start time before the commit. **Prevention:** give every new check one input
   that must make it fire.
6. **A runbook step set a shell variable that a later step read from another terminal.** Seven review seats found it. Recovery: the
   step prints the value and the loop refuses to run without it. **Prevention:** in a runbook that opens a second terminal, every
   value the second one needs is printed and set again.
7. **`ps … | grep` was refused by a hook because it matched its own command line.** Recovery: `list_runs` from
   `plugins/soleur/scripts/lib/proc.sh`. **Prevention:** already enforced by the hook.
8. **Commands that mention shipping were refused while a commit was unpushed.** Recovery: scan, push, then run them. **Prevention:**
   already enforced by the hook.

## Proposed, not applied

For the owner to accept or skip; nothing below is in this PR.

- **Skill instruction** (`plugins/soleur/skills/review/references/risk-tier-and-fix-rounds.md`): "Before a fix round's seats are
  spawned, one finished affected run exists for a head of this branch that has all its code changes, or the repo-wide ratchets were run
  by name. A stopped run is not a result."

## Tags

category: workflow-issues
module: apps/web-platform/infra
