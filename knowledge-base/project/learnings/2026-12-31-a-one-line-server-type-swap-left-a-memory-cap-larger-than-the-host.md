---
title: A one-line server type swap left a memory cap larger than the host
date: 2026-12-31
category: integration-issues
module: apps/factory-runner/host
issue: 14503
pr: 15077
tags: [hetzner, server-type, memory-limit, tmpfs, node, guard, allowlist, runbook]
---

# Learning: a one-line server type swap left a memory cap larger than the host

## Problem

The preflight refused the committed server type (`cx23`, 4 GB) because Hetzner had none left. The runbook named `cpx12` (2 GB) as the alternative, so the cure looked like a small PR that changes one value.

That one line was not enough. The container unit had `--memory 3g`, a 2 GiB workspace tmpfs, and a bootstrap that unpacked its downloads in `/run`. On a 2 GB host a 3 GiB cap can never
be reached, so a runaway process takes the whole host down, log shipper included, instead of ending one container. With only that line changed, two tests failed, and both only pinned the
name `cx23`. None compared the limits with the host.

## Solution

- The limits now fit the smallest allowed type: `--memory 1g`, no swap, a 512 MiB workspace. They hold on both types, so a swap back needs no edit to the limits
  (the committed value and two tests that name the type still change).
- The bootstrap unpacks on disk.
- A row in `host.test.sh` caps the memory value, and ADR-352 names the events that reopen the sizing.
- The runbook has a pin rule: an older commit would put the old unit on the small host.

## Key Insight

**When a PR changes a machine type, list every limit that was sized from the old one before calling it a one-line change.** Search for the old type's name, its memory and its CPU count
in the units, the bootstrap, the tmpfs sizes, the comments and the decision records. For each limit ask whether it can still bind on the new host, and for
each fixed demand (an unpack directory, a tmpfs) whether it still fits. A cap above the size of the host is
no cap.

Two smaller points:

- **A memory shortage of a Node process has two exit codes.** The container limit ends it with 137. Node's own heap limit ends it with 134, and that limit is lower: local Node 26 under
  a 1 GiB container limit set 536 MiB. Not measured in the pinned Node 24 container. Name both codes where a signal is described.
- **A list of refused spellings failed again.** The first review fix refused six spellings of the memory, tmpfs and mount flags. The next round found quoted, bundled and variable forms. A list of
  allowed options closed all of them in one row. The day before, #14986 had recorded the same lesson.

## Session Errors

1. **A temp directory form that satisfied one check and broke another.** The tempfile lint refuses a literal `/var/tmp`, and the relative-path ratchet refuses a new `${TMPDIR:-...}` site.
   The second one does not run on a draft PR, so the reviewed head was red. — Recovery: a literal `/var/cache` path. — **Prevention:** after an edit to a `.sh` file, run
   `scripts/guard-vacuity-floor.test.sh`, `plugins/soleur/test/fixture-relative-assert.test.sh` and `scripts/lint-trap-tempfile-ownership.py` before the review, not only before ready.
2. **The first guard fix was a refuse-list.** — Recovery: an allow-list in the second round. — **Prevention:** the constraint-first fix fork of the review skill already asks for the
   structural form first; apply it to the first fix, also when the finding is only a P3.
3. **The ADR and the plan said that two values "are read" at the A2 stage, and nothing on the host reports them.** — Recovery: the text now names the signal that exists. —
   **Prevention:** for each sentence that says a value is read, name the line that prints it.
4. **A runbook check printed a count and gave no output from a subdirectory.** — Recovery: it now prints the line itself and uses a path from the repository root (`:/`). —
   **Prevention:** run a runbook command from the root, from a subdirectory, and on an input that must fail.
5. **A hook refused a combined shell call** that piped a script into a shell and also held the word "commit". — Recovery: separate calls. — **Prevention:** one-off; keep the seat-guard
   preflight in its own call.
6. **Long combined commands passed the time limit of the shell tool, and `tail -2` on two files failed.** — Recovery: a longer limit, split calls, `tail -n 2`. — **Prevention:** one-off.
7. **One Playwright server had no browser.** — Recovery: the server of the Soleur plugin. — **Prevention:** one-off; use the plugin's server first.
8. **This file first said that every test was green, that the runbook named this cure, and gave decimal units.** The commit came after the verification pass of the review, so three
   wrong sentences cost a full review panel. — Recovery: corrected against the plan's measurement. — **Prevention:** check each factual sentence of a learning against its source before
   its commit, and write the learning before the verification pass where the run allows it.
9. **Forwarded from planning:** a suite timed out in an incomplete scratch copy, and the plan review ran with two seats. — Recovery: a complete rerun passed; the main review had all 11
   seats. — **Prevention:** one-off.

10. **A red check was put down to a known failure without reading the rest of the log.** `deploy-script-tests (1/4)` was red for the expired date of #15045 and also for this PR: a variable
    description named the tfvars file, and `pr-plan-inert-tfvars.test.sh` counts such lines. Seen only after the PR was ready. — Recovery: the name was removed from the description. —
    **Prevention:** list every failed suite in a red job before calling it known. The affected run does not select that suite for a diff under `apps/factory-orchestrator/infra/`, so run
    it by name.

## Related

- `knowledge-base/project/learnings/2026-12-30-two-lists-of-refused-lines-missed-what-one-list-of-accepted-lines-could-not.md`
- `knowledge-base/project/learnings/2026-10-05-a-guard-built-from-spellings-needed-an-allowlist-and-the-affected-run-saw-two-ratchets-my-targeted-tests-could-not.md`
- ADR-352, addendum 2026-12-31 (#14503)

## Tags

category: integration-issues
module: apps/factory-runner/host
