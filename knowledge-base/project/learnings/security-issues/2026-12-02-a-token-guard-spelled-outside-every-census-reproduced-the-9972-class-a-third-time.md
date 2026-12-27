---
title: "A token guard spelled outside every census reproduced the #9972 class a third time, and a report-only seat ran a data file as scripts"
date: 2026-12-02
category: security-issues
module: scripts/iron-proxy-image-mirror.sh + scripts/lint-shell-trace-credential-refusal.test.sh (Guard 3)
issues: [9972, 9999, 13316, 13327, 13331, 13346, 11637]
tags: [credential-guard, github-token, token-shape, census, xtrace, review-seat-safety]
---

# Three tail errors from PR #13316 (iron-proxy image mirror, PR-2 of #11637)

## Problem

1. **Token-shape class, third occurrence.** The new mirror engine hand-wrote
   `[[ "$GITHUB_TOKEN" =~ ^[A-Za-z0-9_]+$ ]]` before writing the token into a
   curl stdin config line. CI's rehearse job (head 0989c2fa72) refused the
   workflow's own `secrets.GITHUB_TOKEN`, which carries `.` and `-`; it was
   fixed before merge, so the defect never reached `main`. The review
   seats had assumed `ghs_` plus base62. This is the narrow-class defect
   #9972 recorded on 2026-10-11 as a refusal
   (`test-failures/2026-10-11-a-credential-guard-modeled-on-the-vendor-format-refused-the-vendors-next-format.md`)
   and #9999 recorded the same day as partial disclosure
   (`security-issues/2026-10-11-a-widened-class-reopens-the-partial-disclosure-class-through-the-arms-beside-it.md`);
   this is its third occurrence. `scripts/lib/bearer-curl.sh` already carried
   the right alphabet `[A-Za-z0-9._~+/=-]` (ADR-280).
2. **Conditional xtrace refusal.** The engine refused `-x` only when
   `GITHUB_TOKEN`, `ZOT_PULL_TOKEN` or `DOPPLER_TOKEN` was set at the top of the
   script. The engine acquires a credential later, so tracing could still begin
   before the credential exists and print it afterwards.
   `lint-shell-trace-credential-refusal` failed it in CI (the `lint-bot-statuses` job).
3. **A report-only review seat executed a data file.** It ran `bash "$L"`, where
   `$L` resolved to `scripts/lint-shell-trace-credential-refusal.baseline.txt`, a
   list of 18 script paths. Bash executed each one with no arguments, using the
   session's live `gh` and `doppler` credentials. Three of those scripts ran
   their production write path when given no arguments (details and fix: #13331).

## Solution

1. Fixed before merge in PR #13316's own commits (88dbe210a4 widened the
   class; df643cabfe rewrote the guard as a C-locale `case` glob), squash-merged
   as 05cdd824c1. This PR closes the census gap that let the narrow class
   through. Guard 3 of `lint-shell-trace-credential-refusal.test.sh` keyed on a
   `gh?_` prefix literal (arms A-D), and the copy census keyed on the
   `_bearer_ok` spelling. A prefix-less guard on a token *variable* matched
   neither. Two new arms key on the variable name instead: any name with `GH`
   or `GITHUB` as a whole `_` segment plus a `_TOKEN` segment, and
   `*INSTALL_TOKEN`/`*INSTALLATION_TOKEN`, in any `${VAR<op>…}` expansion
   including the repo's nested `${GH_TOKEN:-${GITHUB_TOKEN:-}}` fallback.
   Arm E judges every class in a single-line `=~` operand; arm F judges the
   negated globs of a `case` on such a name, which is how the merged engine
   now writes its guard. The existing judge rules on each class. The sweep is
   one function, and an end-to-end row runs it on a throwaway repo holding a
   stale `=~` guard, a stale `case` glob and a canonical guard of each kind;
   only the two stale ones may be flagged. Arm E is dark on today's corpus, so
   a probe row also pins its ERE: one stale probe per alternative and
   spelling, plus near-miss names that must be spared (`GHOST_TOKEN`,
   `SENTRY_FOLLOWTHROUGH_RO_TOKEN`, the Doppler token `GHCR_MINTER_DOPPLER_TOKEN`).
   Routing the engine through `bc_curl` itself is #13327.
2. Fixed before merge in 88dbe210a4: `case "$-" in *x*) exit 78` with no
   condition. df643cabfe added a row for `bash -x` and an inherited
   `SHELLOPTS`.
3. Tracked in #13331: no-argument write paths must refuse, and report-only
   seats must run without live credentials or be barred from executing repo
   paths. This file records the class only.

## Key Insight

A census finds copies by their spelling, so a copy written in a different
spelling escapes it. The bearer guard has two censuses: one keyed on the
function name, one on the `gh?_` prefix literal. A third hand-written guard,
spelled as neither, reproduced the exact defect both censuses exist to stop.
Two things recur: copying a check that a library already owns, and keying a
census on how known copies are written rather than on what they guard (here,
the token variable). When a census exists for a class, ask what a new copy
would look like if its author had never seen the library. Then key one arm on
the guarded *subject*. Arms E and F still key on spelling, one level down: on
variable names and on two operators. A guard on a lowercase copy, a renamed
variable or a regex held in a variable passes them. The property is about
data flow, which no grep census sees, so the durable fix is the library:
scripts that run from a checkout should source `scripts/lib/bearer-curl.sh`
(#13327). The census is a backstop for the copies that cannot source it,
and only for the names it lists.

For error 2, the same reasoning applies over time. A refusal that depends on
the current state of the environment protects only the state at that line. A
script that acquires a credential later needs an unconditional refusal.

For error 3, "report only" in a brief is a request, not an enforced boundary.
A seat holding the session's credentials can do anything the session can,
including running a file it misread as a script. The same session found a
related gap in how production dispatches are gated; it is recorded on #13331.

## Session Errors

1. **PR #13316: the engine's token-shape class `[A-Za-z0-9_]` refused the Actions `GITHUB_TOKEN`.** Recovery: 88dbe210a4 widened it to the canonical class before merge. **Prevention:** Guard 3 arms E and F (this PR) fail a non-canonical class in a single-line `=~` or a `case` glob on a variable whose name the arms list; other spellings are listed in the Guard 3 header as not seen. Shell scripts that run from a checkout should source `scripts/lib/bearer-curl.sh` instead of copying its check (#13327).
2. **PR #13316: the xtrace refusal ran only when a credential was already in the environment.** Recovery: 88dbe210a4 made it unconditional. **Prevention:** `lint-shell-trace-credential-refusal` reports it in CI's `lint-bot-statuses` job, but that job is advisory (a PR can merge with it red) and lefthook does not run it. #13346 tracks making it a required check. Until then, read that step's result before merging, and write the refusal unconditionally in any script that handles a credential.
3. **PR #13316 review: a report-only seat executed the 18 paths in a baseline `.txt` with live credentials.** Recovery: the orchestrator deleted the two stray alert comments and checked Doppler activity for writes. **Prevention:** #13331 (no-argument write paths refuse with exit 64; report-only seats run without `GH_TOKEN`/`DOPPLER_TOKEN`, or a subagent-scoped hook refuses `bash <non-.sh path>`).
4. **This session: a `Bash` call with `run_in_background` that polled the mirror run was refused by `background-poll-prefer-monitor`.** Recovery: used the Monitor tool. **Prevention:** already hook-enforced (`hr-monitor-not-run-in-background-for-polling`).
5. **This session: a session-only `CronCreate` for the 3 h verify was refused by `durable-reminder-prefer-inngest`.** Recovery: armed the Inngest reminder `iron-proxy-verify-13323-20261202` (issue-comment on #13323 at 10:35Z), with a session cron as a twin. **Prevention:** already hook-enforced; for a wait of hours, use the Inngest reminder first.
6. **This PR's review: the first cut of arm E was narrower than its own header.** It missed `"${GITHUB_TOKEN:-}"`, the usual spelling under `set -u`, and a `^(` group. Its probe row pinned 2 of the 5 name alternatives, so deleting `*INSTALLATION_TOKEN` or `*GITHUB*_TOKEN` from the ERE left the suite green. Recovery: widened the ERE and added one stale probe per alternative and spelling. In a sandbox, each of four deletion mutants turned the row red. **Prevention:** a census arm that lists N alternatives in a comment owes N probes. Mutate each alternative out before claiming the arm.
7. **This PR's eight-seat review: the widened arm E was still narrower than the repo's own spellings, and its tests could not see a broken sweep.** Findings, all fixed here: two name alternatives were dead (the `*GH*_TOKEN` and `*GITHUB*_TOKEN` globs already matched the literals, so "every alternative is pinned" was false for them); `*GH*` matched `GHOST_TOKEN` and `SENTRY_FOLLOWTHROUGH_RO_TOKEN`; the nested `${GH_TOKEN:-${GITHUB_TOKEN:-}}` fallback, `INSTALL_TOKEN` and `GH_TOKEN_FOR_ENGINE` escaped; only the first class of an operand was judged; and the merged engine's own guard is a `case` glob that no arm saw. The P1: every arm-E row tested the regex on strings, so a different regex in the sweep, a misspelled variable (`set -u` exits 1, which reads as "no match"), or a hit dropped from the merge left the suite 660/0 with a stale guard planted in the corpus. Recovery: the sweep became one function and an end-to-end fixture row drives it; arm F covers the `case` glob. The fix round then showed the fixture held inputs for arms e and f only, in one spelling each, so arm d and the merge slots of arms a2, b and c stayed untested, as did the one-line `(LC_ALL=C; case … esac)` idiom, `*[^…]` globs and a glob far down the window; the fixture now holds one stale input per arm in the repo's idioms and asserts every arm's count and rc. Fix round 2 found the path hardening had added a second, locale-sensitive matcher (system `grep` re-reading files that `git grep` listed, so a non-UTF-8 head line yielded nothing and passed); head lines now come from the same `git grep` (with `-a`, so a NUL-bearing file is read as text), a listed file with no head line is rc 2, and each hardening claim (NUL path list, `:` in a path, the 30-line window edge, the `esac` stop, the label, a NUL-bearing file, a failed `mktemp`) has a fixture input or a mutant that fails the suite. Round 3 also showed that reshaping one fixture input to pin a new claim silently unpinned an old one (the `esac` stop), so the whole mutant list is re-run after any fixture change. **Prevention:** a census arm that matches nothing in today's corpus owes an end-to-end row through the real sweep, not only a probe row on its regex, and that fixture owes one input per arm and per claimed spelling; derive the spellings from the repo's own idioms (`git grep` of the variable names) before writing the ERE.
8. **This PR: wrapping the sweep in a function indented two string literals that span a line break.** `_ghs_stale="…"` gained two spaces after each embedded newline. The new end-to-end row caught it on its first run. **Prevention:** when re-indenting shell, skip lines that continue a quoted string, and read the deleted-versus-added diff of the moved block before running.
9. **This PR's fix round: a report-only seat ran `git init`, `git add -A` and `git commit` in the live worktree.** Its sandbox setup started with a bare `cd "$SBX"` in one call and ran git in the next, but the agent shell does not keep `cd` across calls. The commit failed ("nothing to commit"), so HEAD, the index and refs were unchanged; `git init` rewrote the shared `.git/config` with the same contents and left `COMMIT_EDITMSG`. Same class as the #12198 seat that wrote into the live repo, and the fourth way a report-only seat acted on the live session in this PR's history (#13331). **Prevention:** a seat brief that allows execution gives every command as one call that starts `cd "$SBX" &&` or uses `git -C "$SBX"`, never a bare `cd`; and after a panel the lead checks `git rev-parse HEAD`, `git diff --cached --stat` and `git config --local --list | grep '^user'`. Tracked with the seat restrictions in #13331.
10. **Ship: the census comments named the image-mirror engine's file, and a different guard rejected it.** Arm F's comment and its floor message cited `scripts/<image>-image-mirror.sh` by path. Gate A-5's scope guard (`apps/web-platform/test/infra/iron-proxy-image-pin.test.ts`, "only reviewed files name the image or its digest") greps every tracked file for the image name, so the test file became an unreviewed mention and `test-webplat (2/2)` went red. Every local run before that was the touched suite alone (661/0), which cannot see a guard in another suite that reads this file's bytes. Fixed by referring to the engine as "the #13316 image-mirror engine" instead of by path. **Prevention:** before shipping a file that names another subsystem's file or artifact, `git grep -l` the name across the repo's test suites: a closed-set scope guard over file contents fires on any new mention, comments included.
11. **Ship: the non-UTF-8 fixture input passed on this host and failed in CI, and the first diagnosis of it was wrong.** CI's end-to-end row read `n_f=5`: arm F never judged `latin1.sh`. I first blamed `git grep`'s locale, pinned `LC_ALL=C` on all eight census `git grep` calls, wrote that cause into a code comment and into this entry, and pushed, without reproducing the failure. CI failed identically. Reproduced in CI's own image (`ubuntu:24.04` under Docker), the real cause is bash 5.2.21: under a UTF-8 locale, `read` from a here-string returns nothing for a line that ends in an invalid UTF-8 byte, so arm F's `while read … <<< "$_ghs_f_heads"` loop skipped the head line. Listing, head read and window all worked; this host's bash 5.3 reads the line, so no local run or mutant could see the bug. Fix: `_ghs_census_scan` sets `LC_ALL=C` for bash itself on entry and restores the caller's value on exit. Rows pin that first statement and the restore (set and unset). Dropping the pin reproduces CI's `n_f=5` in the container, and dropping the restore trips the leak row. **Prevention:** when CI fails and this host cannot reproduce it, reproduce in CI's image before writing a cause anywhere: a diagnosis made by reasoning went into a comment, a commit message and this learning, and all three were wrong. And a "byte-wise" claim covers the shell's own `read` and pattern matching, not only the tools it calls.

## Tags

category: security-issues
module: bearer-guard census, iron-proxy mirror engine, review seat credentials
