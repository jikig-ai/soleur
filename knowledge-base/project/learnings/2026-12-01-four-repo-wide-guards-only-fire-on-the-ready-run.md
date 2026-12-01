---
title: Four repo-wide guards fire for the first time on the ready run, and two of them are not in the pre-ready list
date: 2026-12-01
category: workflow-patterns
tags: [workflow-patterns, ci, ready-run, grep-q-guard, pii-grep, plugin-registry-pins, session-retrospective-compound]
---

# Learning: Four repo-wide guards fire for the first time on the ready run, and two of them are not in the pre-ready list

## Problem

PR #13126 (`#12532` and its four children) passed every guard I ran before `gh pr ready`, then the ready run went red four times over. Each red was a repo-wide guard that walks the whole tree or the whole PR diff rather than the subset a local battery exercises. Two of them were already named in `plugins/soleur/skills/ship/references/ready-run-wait.md`; two were not.

| Red | Guard | Why it only fired on the ready run |
|---|---|---|
| `quality-advisory` → `pii-grep` | `pr-quality-guards.yml` scans **the PR diff** for `https?://uploads.linear.app/` with a single allowlist slot anchored right after the hostname (`/TEST-FIXTURE-NOT-REAL`) | No local suite reads the workflow's inline predicate. A test fixture used a realistic `https://uploads.linear.app/<uuid>/…` URL, which is indistinguishable from a real signed CDN URL |
| `test-scripts (12/12)` → `.claude/hooks/grep-q-pipe-guard.test.sh` | The guard sweeps every extension in its `SWEEP_EXTS` for `producer \| grep -q` under `pipefail` | `test-bun` and the per-suite batteries do not run it; only `test-all.sh`'s shard does |
| `test-bun` → `devin-cloud-mode.test.ts` | Pins the counted marked-skill cohort (`69`) **and** the member list `MARKED_SET` | `components.test.ts` counts components dynamically; it does not pin this cohort. Adding the cloud-mode block to an existing skill bumps both numbers |
| `test-bun` → `docs-agents-data.test.ts` | `docs/_data/agents.js` `extractSummary()` takes the agent body's first prose line and strips only `soleur:a:b`-shaped ids | Nothing in the implement/test loop reads the docs card. A first sentence containing a one-segment id (`soleur:session-retrospective-compound`) survives the strip and is rendered as card text |

The two already-covered rows were in the doc's pre-ready list and I simply did not run that list in full — `grep-q-pipe-guard.test.sh` is listed there by name. That is the first half of the lesson: the list is a gate, not a menu.

The two uncovered rows are the durable half: **the pre-ready list has no registry/docs probe and no diff-scanning predicate**, so a PR that adds a skill, an agent body, or a test fixture can only discover those reds on the ready run.

## Solution

1. Treat `ready-run-wait.md` §"Before `gh pr ready`" as a gate to run in full, on the head you are about to ready — every row, not the subset that looks relevant.
2. Add the two missing probes to that list so the next PR does not pay for a CI cycle each:
   - the plugin registry/docs pins: `bun test plugins/soleur/test/` from the repo root (catches `devin-cloud-mode`'s marked-set cohort and `docs-agents-data`'s card-summary contract at the same time as everything else in the plugin suite);
   - a local replay of the `pii-grep` predicate against the diff:
     `git diff origin/main...HEAD | grep -E '^\+' | grep -vE '^\+\+\+' | grep -iE 'https?://uploads\.linear\.app/' | grep -ivE 'https?://uploads\.linear\.app/TEST-FIXTURE-NOT-REAL'`
     — any output is a red; fix the fixture to use the `/TEST-FIXTURE-NOT-REAL/` slot.
3. When a test fixture needs a dangerous-looking URL, put the allowlisted token in the **positional slot the guard pins**, not at the end of the path: the allowlist is anchored to the segment immediately after the hostname precisely so a hostile `<uuid>/screenshot-TEST-FIXTURE-NOT-REAL.png` cannot slip through.
4. When an agent's docs card is derived from its body, keep registry ids out of the **first sentence**. `extractSummary()` splits on `. ` and returns only the first sentence, so moving the `soleur:` references into the second sentence keeps the card prose and keeps the ids in the document.

## Key Insight

A guard's blast radius decides when it can fire. Guards keyed on **the PR diff** or on **the whole tracked tree** are invisible to a battery that runs the suites the diff touches — they cost one CI cycle each, and they fail in the ready run, which is the most expensive place to spend a cycle. Before readying, run the repo-wide guards by name and read the diff-level predicates, not only the suites that reference the files you changed.

## Why

Measured on #12532 / PR #13126 (2026-12-01). The four reds cost two full CI cycles (~17 min of shard time each) and one re-push. The runner backlog the same day (#13283) turned each extra cycle into hours of wall clock, so the cost of a late-discovered guard red is not its own runtime.

## References

- `plugins/soleur/skills/ship/references/ready-run-wait.md` §"Before `gh pr ready`: the repo-wide guards"
- `knowledge-base/project/learnings/2026-11-11-a-deferred-battery-and-a-draft-light-ci-left-the-repo-wide-guards-for-the-ready-run.md`
- `.github/workflows/pr-quality-guards.yml` (`steps.pii-grep`)
- `.claude/hooks/grep-q-pipe-guard.test.sh`
- `plugins/soleur/test/devin-cloud-mode.test.ts`, `plugins/soleur/test/docs-agents-data.test.ts`
