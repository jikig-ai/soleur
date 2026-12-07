---
title: A journald MESSAGE_ID copied into the test stub, and three systemd facts the container could not show
date: 2026-12-07
category: test-failures
module: bastion jump log (apps/web-platform/infra/bastion-jump-log.sh)
tags: [journald, systemd, sigpipe, logind, test-stub, mutation-testing]
pr: 13671
issues: [12867, 13681]
---

# Learning: a journald MESSAGE_ID copied into the test stub, and three systemd facts the container could not show

## Problem

The J-log emitter (`bastion-jump-log.sh`, draft PR #13671) reads sshd and kernel lines from journald and posts
them to Better Stack. Its review round found four defects. Each one passed the suite.

1. **The wrong MESSAGE_ID, pinned by a copy.** The first cut selected `fe6faa94…` as journald's
   "Suppressed N messages" notice. That ID is systemd's OOM-killer message. The suite's PATH-shimmed `journalctl`
   accepts only the argv the emitter is modelled to send, and that argv held the same literal ID. A constant written
   into both the code and its stub is checked against itself, so no row could fail.
2. **`journalctl | head -c` exits 0 on a cut read under systemd.** systemd starts services with SIGPIPE ignored, and
   children inherit that. When `head -c` closes the pipe, journalctl gets EPIPE on write instead of dying, and its
   exit is not the 141 a shell run gives. The emitter now runs `env --default-signal=PIPE journalctl`, and a
   separate check detects a read cut mid-line.
3. **logind moves sshd out of `ssh.service`.** After authentication, logind moves the session's sshd process into
   `session-N.scope`. A read filtered on `_SYSTEMD_UNIT=ssh.service` loses every line logged after login, including
   the forward-refusal (`denied`) line. The emitter selects sshd by `_EXE` (`/usr/sbin/sshd`,
   `/usr/lib/openssh/sshd-session`). journald sets `_EXE` itself, so the sender cannot forge it.
4. **awk reports its own SIGPIPE setting.** To prove the stub saw SIGPIPE at default, the first test read
   `/proc/self/status` through awk. awk resets SIGPIPE itself, so it reported its own disposition, not the one
   journalctl inherited. The stub now reads `SigIgn:` with a bash `while read` loop on `/proc/$$/status`.

Items 2 to 4 are about the host, not the code. The test container has no logind and does not run the emitter under
systemd, so none of them could show up there.

## Solution

- Item 1: the suite now checks each MESSAGE_ID in the emitter's `args=(…)` line against
  `/usr/lib/systemd/catalog/systemd.catalog`. That file is a source neither the emitter nor the stub writes. The row
  expects the subjects "Messages from a service have been suppressed" and "Journal messages have been missed".
  Setting the OOM ID back in a copy of the emitter fails the row
  (`got [A process of @UNIT@ unit has been killed by the OOM killer.]`). With no catalog the row prints SKIP, and on CI
  (`CI` set; the runner is `ubuntu-24.04`, which ships the catalog) it fails.
- Items 2 to 4: fixed in `e0e78a9ef5`. Each has a mutation row in `bastion-jump-log.test.sh`
  (`the journal read inherits an ignored SIGPIPE`, `sshd selected by its unit (misses session-N.scope)`), and the
  stub measures SIGPIPE with builtins.

## Key Insight

When a test stub has to repeat an external constant to model an argv, the stub cannot check that constant. Check
it against the source that defines it (the systemd catalog, a header, a vendor schema), and keep a mutation row that
swaps in a plausible wrong value. Any process-attribute fact (signal disposition, cgroup or unit membership) also
needs one of two things: a measurement on the real host (here, the J-log boot rehearsal), or an instrument that does
not change the attribute it measures.

## Session Errors

1. **The scratchpad directory did not exist when the first write to it ran.** Recovery: `mkdir -p` and retry.
   **Prevention:** none needed. A one-off: the session's scratchpad is created lazily.
2. **The OOM-killer MESSAGE_ID shipped as "Suppressed", and the suite passed** (forwarded from the review round).
   Recovery: the review caught it, the ID was corrected in `e0e78a9ef5`, and the catalog row was added here.
   **Prevention:** the catalog cross-check row in `bastion-jump-log.test.sh`, plus a Sharp Edge in the review skill:
   a constant a stub repeats must be checked against its defining source.
3. **The emitter suite's mutation-instrument check failed once under a 9-suite parallel load** (forwarded; it did
   not reproduce in 4 reruns). The suspect is journalctl's 5 s `timeout` around the bash stub when the machine is
   loaded. **Prevention:** read the row name if CI shows it. If it recurs, give the stub path a longer timeout
   through the test-only seam rather than raising the production one.
4. **The panel range was not SAST-clean: `scripts/test-all.sh` scanner timeout** (forwarded, pre-existing).
   **Prevention:** tracked in #13681.

5. **CI went red at `6692dbcfd2`: `web-hosts-generic.test.sh` counted 319 web-1 private-IP literals against a
   ceiling of 318.** The review round's new `denied` fixture named `10.0.1.10` (web-1). Recovery: the fixture now
   names `10.0.1.12`, the web-3 literal that the ratchet's own comment sets as the fixture convention (measured 318).
   **Prevention:** already covered. The ratchet caught it on CI, and the miss was not re-running the infra
   registered-suite battery after the fix round. Repo fixtures use `10.0.1.12` for any host address.

## Tags
category: test-failures
module: bastion-jump-log
