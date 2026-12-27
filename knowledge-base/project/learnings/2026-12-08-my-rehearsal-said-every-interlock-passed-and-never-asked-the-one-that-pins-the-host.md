---
title: My rehearsal said every interlock passed and never asked the one that pins the host
date: 2026-12-08
category: logic-errors
module: inngest-host dispatch interlocks (apply-web-platform-infra.yml, tests/scripts/lib/inngest-*.sh)
tags: [review, fix-round, rehearsal, verdict-file, anchor-assertion, negation-heuristic]
issue: 13751
---

# Learning: My rehearsal said every interlock passed and never asked the one that pins the host

## Problem

PR #13751 added pre-destroy interlocks to every dispatch that can boot the Inngest scheduler host, and a `plan_only`
rehearsal that prints the exact real-dispatch command "only when every interlock passed". The 11-seat panel's fixes
landed in one commit (17f56088e0). A targeted fix round on that commit found the same shape four times: the fix was
applied to the instance the reviewer named, not to the class.

1. **The rehearsal withheld its command on the bundle's verdicts, never on the id-pin.** It printed
   `expected_inngest_server_id=<live id>` when the plan's `before.id` was a different server, a command
   `inngest_replace_identity` refuses with `id-pin-mismatch`. The ADR and runbook sentence "printed only when every
   interlock passed" was false for the one interlock the command itself carries.
2. **The verdict file was last-wins.** The plan step re-runs `scope --plan`, which re-records `scope=`. An `ok` there
   erased the bundle's `scope=would-refuse`, so the report counted zero refusals.
3. **Comment-stripping fixed one consumer of the anchor class.** The liveness suite got comment-stripped pins; the
   parity I-tests (same class: a pinned workflow line) still matched a commented copy. Simulated: `scope --plan … || true`
   with the tolerance line left in a comment stayed green.
4. **The negation heuristic was a closed list.** `not currently verified`, `cannot be verified`, a curly `isn’t`, `non-`
   and a line break all read as `scope=ok`; and the check ran as `printf | grep -q` under `pipefail`, where a SIGPIPE
   turns a match into a miss on a large row.

## Solution

- The report runs `inngest_replace_identity "$live" "$doc" "$before"` before printing, and withholds on a missing or
  malformed verdicts file (G4-19p..s).
- `record_verdict` keeps the WORSE verdict within one job (`ok < would-refuse < refused < instrument-fault`); `all`
  still truncates the file first.
- The parity `at()` helper strips shell comments and requires exactly one live copy of each pinned line.
- The negation check runs as `[[ "${row,,}" =~ $RE_NEGATED ]]` (no pipe; `[[:space:]]` spans newlines), with
  `can('|’)t` as alternation (a multibyte `’` inside a bracket expression is three bytes under `LC_ALL=C`), and
  drift rows run both the bash and the TypeScript reader on every form.

## Key Insight

A claim of the form "X only when every check passed" is a claim about a SET. Enumerate the set from the consumer's
side (what would the real dispatch run on this exact command?), not from the producer's side (which verdict lines do I
have?). And when a state file is written by more than one step in a job, decide its merge rule (worst-wins) before the
second writer exists: last-wins silently lets a weaker check overwrite a stronger one.

## Session Errors

1. **Plan-phase `gh issue create` (#13758) refused by the filing hook.** Recovery: refiled with `meta/machinery`.
   **Prevention:** the hook's message names the three exits; read it once and pick the exit, never retry bare.
2. **Opus weekly limit exhausted.** Recovery: every spawn on `model: "sonnet"`. **Prevention:** none needed (one-off).
3. **semgrep-core SIGSEGV at the default 16 MB stack; the scan gate refused.** Recovery: `(ulimit -s unlimited; bash
   review-scan-gate.sh …)`. **Prevention:** tracked by #10082 (workaround measured 2026-12-07/08).
4. **The `none` pin contradicted CTO ruling F2, and the rehearsal result lived only in the step summary.** Recovery:
   refused `none`; one `::notice::[inngest-rehearsal]` log line plus the command on stdout. **Prevention:** before
   implementing a ruling, grep the plan for every place the ruled value is accepted; a step summary has no REST read, so
   an agent-facing verdict always goes to the log too.
5. **The fix commit fixed instances, not classes (the four findings above).** Recovery: this learning's Solution.
   **Prevention:** for each fix, grep every other consumer of the same input or state before committing; for a
   "printed only when" claim, run the real gate on the printed value.
6. **A resolvable Docker-config path in the plan failed CI `guards-ruleset`.** Recovery: described the file instead.
   **Prevention:** run `python3 scripts/lint-credential-path-literals.py` before pushing any knowledge-base edit.
7. **`gh issue create` (#13789) refused twice (no milestone, then no filing exit).** Recovery: `--milestone` plus
   `meta/machinery`. **Prevention:** same as 1.
8. **Three sed-targeted mutants landed on 0 lines after their target code moved.** Recovery: retargeted. **Prevention:**
   the suites already fail loudly on a 0-line landing; retarget in the same edit that moves the code.
9. **Gating `STUB_*` under `GITHUB_ACTIONS` broke the suite's Actions-mode rows.** Recovery: reverted; documented that
   no runner sets a `STUB_*`. **Prevention:** before gating a test seam, grep the suite for rows that set
   `GITHUB_ACTIONS=true` together with that seam.
10. **A parity test timed out at 5 s and the `test-all-affected` meta suite was killed under load average 18.**
    Recovery: re-ran parity alone (475/475); left the meta suite to CI. **Prevention:** do not run heavy suites
    concurrently with a background meta suite on a loaded host.
11. **Two test rows were written ahead of their fixture or with the wrong fixture.** Recovery: moved and re-fixtured.
    **Prevention:** one-off.

## Tags
category: logic-errors
module: inngest-host dispatch interlocks
