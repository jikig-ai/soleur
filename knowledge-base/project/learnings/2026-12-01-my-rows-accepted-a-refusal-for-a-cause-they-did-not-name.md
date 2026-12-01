---
title: My rows accepted a refusal for a cause they did not name
date: 2026-12-01
category: test-failures
module: .github/scripts
tags: [review, fix-round, retry, terraform-init, curl, github-actions, signals, mutants]
issue: 12742
pr: 13256
---

# Learning: my rows accepted a refusal for a cause they did not name

## Problem

GitHub release downloads returned HTTP 618 to CI runners from 2026-11-30T23:06Z (cause unknown). Three runs of the host replace
stopped before plan: two at `terraform init`, one at the Doppler CLI download. `curl --retry 3` never retried, because curl does not
treat 618 as transient; terraform 1.10.5 makes one attempt per provider ZIP and has no setting for it.

The fix was small: a bounded retry script and a few curl flags. It passed its own suites, and the review panel then found six P2s.
Five were in the tests. Five rows went green for a failure other than the one they name:

- T5 said "the last attempt's exit code", with a stub that returned the same code each time.
- D3 and D4 said "sha256sum refuses it", and also passed on a 404, on a dead server, and on curl's own failure.
- D5 compared the curl arguments sorted, so swapping two timeouts stayed green.
- T7 accepted any failure of an empty `INFRA_DIR`, including the one bash 5.3 raises by itself.

## Solution

- The rows D3, D4 and T7 (empty or unset `INFRA_DIR`) now assert the refuser by its message text, and D3 and D4 also the number of
  requests, not only a non-zero exit.
- The stub returns a different code per attempt, and the arguments are compared in order.
- The 429 fixture became a 304: curl exits 0 with no file on a 304 in both curl 8.5.0 and 8.23.0, while the 429 case exits 22 on 8.5.0.

## Key Insight

**A row that asserts "it failed" is satisfied by every failure. Assert who refused and how often it was asked.** For each refusal row,
run it once with the dependency removed (server dead, file missing). If it stays green, the row does not test what its name says.

Two more, each measured here:

- **A signal trap in a script a workflow step calls is dead code unless the step uses `exec`.** The runner sends INT, then TERM 7.5 s
  later, to the step's own shell only. Without `exec` the retry loop outlived the cancelled step and made further attempts. The
  ruling that called the trap sufficient was measured on the helper alone, without the step shell above it; a replay of the two
  signals through that shell refuted it.
- **A wider matcher can be a narrower one.** The row "no other terraform init" was changed three times. The first change missed
  `-chdir=${{ … }}`; the second caught that and lost `terraform init; …`, `(… terraform init)` and `bash -c "terraform init"`,
  which the old one matched; the third holds. Keep one list of spellings and run the old and the new matcher over all of it before committing.

## Session Errors

1. **The first T8 fix and the second T8 fix each left spellings out** — Recovery: boundary `init([^[:alnum:]_-]|$)`, ten spellings run through it, and a full panel on the result. **Prevention:** diff the old and new matcher over one spelling list (above).
2. **Planning accepted "the INT trap covers a cancel" from a measurement of the helper alone** — Recovery: CTO ruling amended, `exec` at both call sites, T8 pins it. **Prevention:** replay INT then TERM to the step pid before writing a sentence about cancellation.
3. **Two neighbouring suites were run by a wrong path (rc 127)** — Recovery: correct paths, both green. **Prevention:** take the path from `git ls-files`, and read rc 127 as "not run".
4. **I told the owner the failing providers shared one publisher** — Recovery: corrected in the same session. **Prevention:** list the provider and its publisher per run before naming a pattern.
5. **A commit in the same call as a sandbox variable was refused by the commit hook** — Recovery: two calls. **Prevention:** put `git commit` in a call that has no expanded path in it.
6. **A `SendMessage` batch sent together with a `git push` got no permission verdict** — Recovery: sent again in its own call. **Prevention:** push first, then message.
7. **A second monitor was armed on the same PR** — Recovery: the first was stopped. **Prevention:** `TaskStop` before re-arming.

Triage: 1 to 3 recurring, covered by the text above and by T8 in the suite; 4 to 7 one-off. No AGENTS rule added (the always-loaded
payload is in the WARN tier, and each item is local to a suite). No skill edit in this PR: the diff on an infra workflow has to stay small and
easy to read. Deviation Analyst: no violations found.

## Related

- [my-closed-guards-pinned-counts-and-one-sample-per-axis](2026-11-30-my-closed-guards-pinned-counts-and-one-sample-per-axis.md)
- 13 further `terraform init` sites without the helper: #12440.
