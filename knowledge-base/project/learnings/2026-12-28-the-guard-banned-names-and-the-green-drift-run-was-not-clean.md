---
title: "The guard banned names, and the green drift run was not clean"
date: 2026-12-28
category: security-issues
module: infra-validation plan job, token relays, drift check
issue: 14331
pr: 14866
related_issues:
  - 10390
  - 10835
  - 12158
tags:
  - ci-credentials
  - guard-design
  - terraform-drift
  - acceptance-criteria
---

# Learning: the guard banned names, and the green drift run was not clean

## Problem

PR A of #14331 takes the Terraform state key away from the pull-request `plan` job and from two token relays. Two things in it
looked finished and were not.

1. **The guard on the job.** Its property is "one way to a secret". The first version looked for three literal strings; `toJSON(secrets)`
   and `github['token']` passed. The second matched a pattern of known spellings; `format()` passed. The third refused every expression that
   was not listed, and a script that the credentials step starts could still hold the token. The fourth pins that step.
2. **The drift condition.** The acceptance criterion said "the latest drift run is clean". The run was green. Its log said
   `Drift detected in web-platform`, with six pending changes, one of them a replace of the bastion server. The drift workflow
   ends green when it finds drift; it reports the drift in a standing issue (#10835).

## Solution

1. A closed list of what is allowed (expressions, step keys, workflow keys, `env` blocks) plus a digest of the one step that holds the
   token. The header names the threat model (accidental drift) and the shapes known not to be seen.
2. The criterion now tests the property that it stood for: no pending change is one that this merge applies. The evidence is the
   list of addresses in the drift run, the push apply's `-target` list with its dependencies, and the last push apply, which left the
   same six untouched. The PR body names all six.

## Key Insight

- **A guard for "only one way" must list what is allowed.** A list of what is forbidden is a list of the spellings that its author
  knew. When a step holds the secret, the content of that step is part of the property too.
- **Read a check's verdict from what it reports, not from the colour of its run.** A workflow that files an issue when it finds
  something ends green on purpose. `conclusion=success` means that the check ran.
- **Write the property into an acceptance criterion, not a stand-in.** "The drift run is clean" is easy to read and has not been
  true since October. "No pending change is one that this merge applies" can be measured, and it is what protects the user.
- **A commit marker works wherever its text ends up.** The draft PR body explained the destroy-acknowledgement marker and quoted it.
  In a squash message that quotation would have acknowledged every pending delete. Describe such a marker; never quote it in a
  PR title, body or commit message.

## Session Errors

1. **The credential guard was fixed by instance twice before it was fixed by class.** Recovery: closed lists in round 2 and a digest in round 3.
   **Prevention:** for a guard with an "only" in its property, start from the list of allowed forms, and ask what the allowed code can start.
2. **Two Python checks inside shell suites crashed, and their rows passed on empty output.** Recovery: `|| echo "the census did not run"`,
   so that a crash prints a violation. **Prevention:** a check that passes on empty output needs a line that proves that it ran.
3. **The green drift run was nearly recorded as clean.** Recovery: the job log and #10835 were read before the PR body was filled in.
   **Prevention:** for `scheduled-terraform-drift.yml`, search the job log for `Drift detected` and list the addresses from the newest comment
   on the standing issue.
4. **AC 14 could not be met as written.** Recovery: CTO rulings Y1 to Y3 and a renewed CPO sign-off. **Prevention:** run each acceptance
   criterion's command once while planning. One that is already false on `main` tests the wrong thing.
   (Corrected 2026-12-30, PR #14986: that holds only for a criterion about something the PR must not disturb. One that proves the
   change must fail on `main`.)
5. **The draft PR body quoted the destroy marker.** Recovery: rewritten before it was posted; branch commits searched, none has it.
   **Prevention:** search the PR title, body and every branch commit for the marker before the merge, because the squash message is built
   from the commit messages.
6. **A commit message said that the relays carry a rule that only the runbook has.** Recovery: corrected in `session-state.md` and in the PR body.
   **Prevention:** write the message from `git diff --cached`, not from the plan of the round.
7. **An edit script stopped halfway on a string that occurred twice.** Recovery: a second script for the rest. **Prevention:** check that every
   old string occurs exactly once before the first write.
8. **The scan gate and the ratchet lane ran into their time limits on a loaded machine.** Recovery: reruns with a load wait; the 11 suites that
   were left ran on their own. **Prevention:** none needed; the tools say that a timeout is not a verdict.
9. **Forwarded from the planning phase: the cold plan was measured with a local stub, and 0/0/0 is expected, not verified.** Recovery: the PR's own CI run
   measured the first (414 resources on both sides). **Prevention:** the second is AC 15, read after the merge.

## Related

- `2026-12-27-the-ban-missed-the-second-name-and-its-backstop-could-not-block.md`: the same class, one PR earlier.
- `2026-09-27-an-import-block-breaks-terraform-test-and-a-count-ack-reaches-every-destroy.md`: what the marker releases.

## Tags

category: security-issues
module: infra-validation plan job, token relays, drift check
