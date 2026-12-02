---
title: "A token guard spelled outside every census reproduced the #9972 class a third time, and a report-only seat ran a data file as scripts"
date: 2026-12-02
category: security-issues
module: scripts/iron-proxy-image-mirror.sh + scripts/lint-shell-trace-credential-refusal.test.sh (Guard 3)
issues: [9972, 13316, 13327, 13331, 11637]
---

# Three tail errors from PR #13316 (iron-proxy image mirror, PR-2 of #11637)

## Problem

1. **Token-shape class, third occurrence.** The new mirror engine hand-wrote
   `[[ "$GITHUB_TOKEN" =~ ^[A-Za-z0-9_]+$ ]]` before writing the token into a
   curl stdin config line. CI's rehearse job (head 0989c2fa72) refused the
   workflow's own `secrets.GITHUB_TOKEN`, which carries `.` and `-`; it was
   fixed before merge, so the defect never reached `main`. The review
   seats had assumed `ghs_` plus base62. This is the class #9972 recorded on
   2026-10-11 (`test-failures/2026-10-11-a-credential-guard-modeled-on-the-vendor-format-refused-the-vendors-next-format.md`),
   and `scripts/lib/bearer-curl.sh` already carried the right alphabet
   `[A-Za-z0-9._~+/=-]` (ADR-280).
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

1. Fixed in 88dbe210a4: the engine's class is now the canonical alphabet. This
   PR also closes the census gap that let the narrow class through. Guard 3 of
   `lint-shell-trace-credential-refusal.test.sh` keyed on a `gh?_` prefix
   literal (arms A-D), and the copy census keyed on the `_bearer_ok` spelling.
   A prefix-less guard on a token *variable* matched neither. New arm E keys on
   the variable name (`GITHUB_TOKEN`, `GH_TOKEN`, `*GH*_TOKEN`, `*GITHUB*_TOKEN`,
   `*INSTALLATION_TOKEN`, braced or `${VAR:-}`-expanded) followed by
   `=~ ^[...]` or `=~ ^([...]`. The existing judge then rules on its class.
   Arm E is dark on today's corpus, so a probe row pins it with one stale probe
   per name alternative and spelling. Deleting any one alternative turns the row
   red. Mutant:
   appending the pre-fix line to the engine turns the census red
   (659 passed, 1 failed). Routing the engine through `bc_curl` itself is #13327.
2. Fixed in 88dbe210a4: `case "$-" in *x*) exit 78` with no condition.
   df643cabfe added a row for `bash -x` and an inherited `SHELLOPTS`.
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
the guarded *subject*.

For error 2, the same reasoning applies over time. A refusal that depends on
the current state of the environment protects only the state at that line. A
script that acquires a credential later needs an unconditional refusal.

For error 3, "report only" in a brief is a request, not an enforced boundary.
A seat holding the session's credentials can do anything the session can,
including running a file it misread as a script. The same session also showed
that the `infra-privileged` environment, where the mirror job runs, has no
required reviewers. Any credentialed session that dispatches the workflow
therefore writes production at once. The operator go-ahead is enforced only
by agent discipline (noted on #13331).

## Session Errors

1. **PR #13316: the engine's token-shape class `[A-Za-z0-9_]` refused the Actions `GITHUB_TOKEN`.** Recovery: 88dbe210a4 widened it to the canonical class. **Prevention:** Guard 3 arm E (this PR) fails any single-line `=~` shape guard on a GitHub-token variable that lacks the canonical class. Shell scripts should source `scripts/lib/bearer-curl.sh` instead of copying its check (#13327).
2. **PR #13316: the xtrace refusal ran only when a credential was already in the environment.** Recovery: 88dbe210a4 made it unconditional. **Prevention:** already covered: `lint-shell-trace-credential-refusal` fails it in CI's `lint-bot-statuses` job. Lefthook does not run it, so the cost is one CI round-trip. Write the refusal unconditionally in any script that handles a credential.
3. **PR #13316 review: a report-only seat executed the 18 paths in a baseline `.txt` with live credentials.** Recovery: the orchestrator deleted the two stray alert comments and checked Doppler activity for writes. **Prevention:** #13331 (no-argument write paths refuse with exit 64; report-only seats run without `GH_TOKEN`/`DOPPLER_TOKEN`, or a subagent-scoped hook refuses `bash <non-.sh path>`).
4. **This session: a `Bash` call with `run_in_background` that polled the mirror run was refused by `background-poll-prefer-monitor`.** Recovery: used the Monitor tool. **Prevention:** already hook-enforced (`hr-monitor-not-run-in-background-for-polling`).
5. **This session: a session-only `CronCreate` for the 3 h verify was refused by `durable-reminder-prefer-inngest`.** Recovery: armed the Inngest reminder `iron-proxy-verify-13323-20261202` (issue-comment on #13323 at 10:35Z), with a session cron as a twin. **Prevention:** already hook-enforced; for a wait of hours, use the Inngest reminder first.
6. **This PR's review: the first cut of arm E was narrower than its own header.** It missed `"${GITHUB_TOKEN:-}"`, the usual spelling under `set -u`, and a `^(` group. Its probe row pinned 2 of the 5 name alternatives, so deleting `*INSTALLATION_TOKEN` or `*GITHUB*_TOKEN` from the ERE left the suite green. Recovery: widened the ERE and added one stale probe per alternative and spelling. In a sandbox, each of four deletion mutants turned the row red. **Prevention:** a census arm that lists N alternatives in a comment owes N probes. Mutate each alternative out before claiming the arm.

## Tags

category: security-issues
module: bearer-guard census, iron-proxy mirror engine, review seat credentials
