---
title: "My 'real runner' fixture was written from memory, and my census counted with the same blind regex it compared against"
date: 2026-12-05
category: test-failures
module: ci
tags: [ci, apt, fixtures, census, mutation-testing, test-design]
issues: [13512, 13582]
pr: 13577
---

# Learning: a fixture labelled "the real shape" must be captured, and a census equality needs an independent count

## Problem

PR #13577 bounded the bubblewrap/socat `apt-get` calls behind `.github/scripts/apt-install-retry.sh`, with a
fixture suite and a workflow census. Its first full panel was green at 113/113, and three defects survived it:

1. **The diagnostic line could never fire.** On exhaustion the helper prints `APT_LISTS archive_indexes=N` to
   tell "source missing" from "fetch skipped". It counted `var/lib/apt/lists/*archive*Packages*`. The R11
   fixture, commented "the real runner shape", created
   `azure.archive.ubuntu.com_ubuntu_dists_noble_main_binary-amd64_Packages`. But apt names a list file after
   the **source URI**, not the mirror it reached. A `mirror+file:/etc/apt/apt-mirrors.txt` source writes
   `_etc_apt_apt-mirrors.txt_dists_noble_main_binary-amd64_Packages.lz4` (measured in ubuntu:24.04 with the
   source pointed at `mirror+file:`, as the runner image configures it; a stock image writes host names). On every
   real runner the count was 0 — the same value as the failure signature it existed to separate from.
2. **The census was blind to every call spelling but one.** W1 counted `calls` with
   `bash[[:space:]]+\.github/scripts/apt-install-retry\.sh`. W2, W4 and W5 then asserted "examined == calls"
   against that same count. `./.github/...`, `"$GITHUB_WORKSPACE/..."`, `bash -e ...` and a direct exec of the
   (100755) script all escaped every row at once, because the equalities agreed with each other by
   construction.
3. **A fit check collapsed to a floor.** W5 asserted `job >= sum(other step ceilings) + 690 s + 180 s`. ci.yml's
   long steps carry no `timeout-minutes`, so they summed as 0, and the check became `job >= 14.5 min` there:
   ci.yml's 45-min job could drop to 15 and stay green.

## Solution

- Count both list-file name forms (`_etc_apt_apt-mirrors.txt_*_Packages*`, `*archive.ubuntu.com_*_Packages*`,
  plus `ports.ubuntu.com`), and rename the fixture to the measured name with a Microsoft index beside it that
  must not count.
- Discover helper steps by **any mention of the name under `jobs:`** (a trigger `paths:` entry sits outside and
  is not a call), then let W2 require the one allowed spelling. The census count is now wider than any single
  row's acceptance test, so a mis-spelled call reds instead of vanishing.
- Give ci.yml's untimed long steps a declared budget (`UNTIMED_BUDGET`, from the derivations in the job
  comments), and fail on a budget key no job uses, so the table cannot go stale.
- Every mutant the reviewers reported was re-driven against the fixed tree in a sandbox copy, with an unmutated
  control first and each mutation required to land exactly once.

## Key Insight

Two shapes of "the test agrees with itself":

- **A fixture written from memory encodes the author's model of the system, so a check against it can only
  confirm that model.** If a fixture is labelled as a real artifact's shape (a file name, a listing, a
  response), capture it from the real thing before writing the check: here, a probe step running
  `ls /var/lib/apt/lists` on the target runner. A container only stands in if it is configured like the runner (a
  stock `ubuntu:24.04` reads `archive.ubuntu.com` and writes host-named lists, which reproduces the wrong fixture).
  Capture the shape (names, keys); keep the values synthesized.
- **An equality between two counts that share one discovery predicate is not coverage; it is a tautology over
  that predicate's blind spot.** Make the census count strictly wider (match the name, not the form), and make
  the narrow form an assertion over the wide set.

And a third: a ceiling-fit sum that treats "undeclared" as 0 silently becomes a floor. Undeclared must be a
declared budget or a failure, never zero.

## Session Errors

1. **The first run-all exited 1 because a concurrent suite shared `/var/tmp`.** — Recovery: reran with `TMPDIR` set to the session scratchpad; the suite passed alone and on main. — **Prevention:** run side suites with `TMPDIR=<scratchpad>`, as the one-shot anti-bypass protocol already says (covered).
2. **`check-workflow-duplicate-keys.py` was run without its ROOT argument.** — Recovery: passed `.`. — **Prevention:** one-off; read a checker's usage before running it.
3. **The R11 fixture used a list-file name written from memory (review P2).** — Recovery: measured the real names and renamed the fixture. — **Prevention:** a fixture labelled "real shape" is captured from a real listing (routed to plan-sharp-edges.md).
4. **The census found helper calls by one spelling, and all the counts compared against that same count (fix-round P2).** — Recovery: count by name under `jobs:`, and require the spelling in W2. — **Prevention:** the census count must be wider than the acceptance pattern (this learning).
5. **W5 summed untimed steps as 0 minutes (fix-round P2).** — Recovery: an `UNTIMED_BUDGET` table, with a stale-key check. — **Prevention:** in a fit check, an undeclared term is a budget or a failure, never 0 (this learning).
6. **"Slowest success 8.5 min" was written into the plan and two workflows before it was derived.** The real figure is 11.2 min. — Recovery: corrected the comments and appended a plan addendum. — **Prevention:** existing work-skill rule "verify a measurement once, before it propagates" (covered).
7. **The helper comment claimed "about 31 s" for the mirror failover.** The incident log it cites shows 17 s, then a stall that no timeout ended. — Recovery: reworded so the 90 s cap is the stated bound. — **Prevention:** existing review rule "check every claim the diff's prose asserts" (covered; the review caught it).
8. **I added a review-suggested probe `pull_request.paths` entry without running that workflow's posture suite.** The suite's PR-PATHS pin went red. — Recovery: reverted the entry and declined the suggestion (the list gates a paid run). — **Prevention:** existing rule "run the suites covering each changed file before pushing" (covered; it caught this locally).
9. **The census counted that `paths:` entry as a helper call.** — Recovery: discovery is scoped to `jobs:`/`runs:`. — **Prevention:** a name-match census scopes itself to the section where execution happens (this learning).
10. **Two mutation anchors matched more than once, so those mutations did not land.** — Recovery: re-drove them by line number. — **Prevention:** one-off; the harness already refuses to run a mutation that did not land.
11. **A watch expired before the dry run finished, and the probe suite overran the 600 s foreground timeout.** — Recovery: re-armed the watch and let the command move to the background. — **Prevention:** one-off; run suites known to take more than 10 min in the background from the start.
12. **A background command's notification said "exit code 0" while the suite inside it had failed.** — Recovery: read the suite's own verdict line in the log. — **Prevention:** existing work-skill rule "the notification is authoritative for liveness, never verdict" (covered).
