---
title: A measurement record is only as trusted as its least trusted field
date: 2026-11-29
category: logic-errors
module: SDK allow-cache re-measure (apps/web-platform/scripts/remeasure-sdk-sandbox-network-cache.sh)
tags: [agent-sdk, sandbox, measurement, record-integrity, containment, review]
issues: [12906, 12914, 12969]
---

# Learning: a measurement record is only as trusted as its least trusted field

## Problem

The re-measure script (PR #12966) runs an untrusted candidate SDK and writes a verdict that ADR-278 quotes. The
first version contained the candidate's network but trusted its output. The full panel found four P1s, three of
them ways for the candidate's text to become the record:

- An arm name from the harness was not validated, so a crafted name could forge a verdict line.
- A host field accepted an IPv6 zone id, so free text reached a clean `CACHES` record.
- The record named the SDK version that was requested, not the one that was loaded. Nothing tied the arms to the
  module that ran them.
- The suite ran on a CI leg without `npm ci`, so it could not have run there at all.

## Solution

- Every field from the child is a member of a closed set or matches a strict shape. Anything else is `<invalid>`,
  and an `<invalid>` field cannot produce a conclusive verdict.
- The SDK is loaded once in `main()`, `query` is passed to each arm, and step 0 records the version read from the
  loaded module. A source pin refuses a second import.
- A candidate arm is recorded only as `same-as-baseline` or `differs`, plus sorted host sets.
- The record carries `scriptCommit` and `scriptDirty`. Both records in the ADR come from one clean commit and are the first
  run at that commit. Each later code fix required a new run.

## Key Insight

Containment answers "what can the candidate reach". It says nothing about "what can the candidate say". When the
output of an untrusted program becomes evidence, list each field of the record and name who writes it.

The second lesson is about order: a fix after the measurement voids the measurement. Finish the code, commit, then
measure, and fix the stop rule (which severity re-opens the code) before the run, not after seeing it.

## Session Errors

1. **The record was measured before the fix rounds ended, several times**: each pair before the one ADR-278 now
   quotes was voided by a later code fix. Recovery:
   re-run at each clean commit. **Prevention:** measure last; a ruling fixes the stop rule before the run.
2. **`.mts`/`.cts` files were not counted as source** by the scan gate, seat selector and classifier. Recovery: fixed in
   this PR with rows. **Prevention:** the parity rows this PR adds.
3. **A failed `mktemp` with `set -u` but no `-e` left an empty path**, and `cd ""` is a no-op in bash 5.2, so the fixture
   path became the cwd. Recovery: `|| exit 2` on each line. **Prevention:** in a suite without `set -e`, every `mktemp` and
   `cd` that defines a fixture root carries `|| exit 2`.
4. **An inherited `GIT_DIR`/`GIT_WORK_TREE` made the provenance read another repository.** Recovery: `unset` before the
   first git call. **Prevention:** the record-foreign-git rows.
5. **ADR prose cited a comment that was not yet posted**, and "first run" was not scoped to a commit. Recovery: posted the
   comment, reworded. **Prevention:** post first, then cite; say "first run at that commit".
6. **CI reds after push** (gitleaks rename guard, trap-tempfile high-water, SKILL.md byte ratchet). Recovery: trailer,
   high-water with a reason, trimmed phrase. **Prevention:** existing gates caught all three; none is new.
7. **A commit was denied (`git-commit-secret-scan-undeterminable`)** when the same Bash call created paths. Recovery:
   commit in its own call. **Prevention:** hook-enforced already.
8. **Local full suites were slow and the operator asked to rely on CI.** Recovery: CI is the declared gate.
   **Prevention:** `ci-is-the-gate` in `session-state.md`.
9. **The plan-phase subagent could not read one oversized reference and used a wrong script path.** Recovery: paged read,
   right path. **Prevention:** one-off.

10. **An exit code stood in for the kernel's state.** Ubuntu 24.04's mount(8) takes `ro=recursive`, exits 0 and remounts `/`
    alone; on that host every submount stayed writable and no probe looked. `mount --move` there exits 16 after it worked,
    and a relative `HOME` made "not writable" read as "masked". Recovery: read the mount list, list the masked dirs, require
    absolute paths. **Prevention:** after a containment step, read the state it was for; run the suite on the CI image's
    distribution, not only on this host (the attack rows cannot run there: #13162).
11. **Auto-merge was armed before CI had run, and repo-wide guards then went red one round at a time** (eslint baseline,
    grep-q pipe guard, fixture-relative baseline, a row that assumed installed tools). Recovery: one ruling per round.
    **Prevention:** before arming, run the guards that read the changed files and read every failing row of a red job, not
    the first.
12. **A review seat cleaned up with `rm -rf /var/tmp/gh*`** and removed two temp dirs of another suite. Recovery: told the
    operator; both were mutation copies a run recreates. **Prevention:** a seat removes only paths it created, by exact name;
    the brief says so.

## Tags

category: logic-errors
module: sdk-allow-cache-remeasure
