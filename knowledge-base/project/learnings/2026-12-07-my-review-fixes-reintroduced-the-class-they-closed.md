---
title: My review fixes reintroduced the class they closed
date: 2026-12-07
category: test-failures
module: zot-fill-rate-probe
tags: [review, fix-round, mutation-testing, fixtures, bash-traps, zot]
issues: [10462, 10463, 10464, 13658, 13682]
---

# Learning: my review fixes reintroduced the class they closed

## Problem

PR #13658 combined three probe issues:

- #10464: check the level before the span gate.
- #10462: rename the probe and its header token.
- #10463: move the parse into `zot_samples_json` in the shared lib.

The 8-seat review panel found five P2 test gaps, and each one was an unpinned wire:

- Only one of the five header lines went through the workflow's regex.
- No test placed the `zot_last_err` cut at the FIRST occurrence.
- The level check after the span gate lost its only coverage when the early check was hoisted in front of it.
- The probe was tested as "calls the lib", never as "uses what the lib returns".
- Removing the lib's own refusal checks still passed.

Round 1 closed them. The fix-round panel then found that three of the fixes had reintroduced the same class:

1. **Fixture rows with more than one defect.** Lib case 13 put `x_inode_pcent=97 pcent=-1 x_prev_boot_id=abcdef boot_id=unknown` in one row. When I removed only the pcent boundary check, the suite still passed 16/16: the refused `boot_id` dropped the row anyway. The "walk past a refused value" guard was never reached either.
2. **One message covering two checks.** `declare -F zot_samples_json zot_envelope_anchor` printed one message naming both functions. The test's only lib lacked both, so dropping either name from the check still passed 49/49. With the check gone, a lib that renamed `zot_envelope_anchor` produced a headed `TRANSIENT no_emission_rows` that blamed the heartbeat. ALARM_EXIT 2/3/4 suppresses that verdict.
3. **Traps that only clean up.** I replaced `trap 'rm -rf "$S"' EXIT INT TERM HUP` with separate `exit 1xx` traps, a form the repo already kills as a mutant in `monitor-lock.test.sh`. Bash already runs the EXIT trap when a signal ends the script. Background children start with SIGINT ignored and outlived the parent: 9 processes survived until the EXIT trap was made to TERM `jobs -p` and their children.

## Solution

- **One defect per fixture row.** Case 13 became a five-row loop, one bad key per row, plus a row where a valid first value comes before a later one. The walk-on, last-occurrence and per-key boundary mutants each now fail.
- **Per-function refusal messages.** A loop names whichever function is missing, and case 46 drops only `zot_envelope_anchor`.
- **EXIT-only traps.** Both the probe and the wiring suite use an EXIT-only trap; the wiring one reaps its background jobs. After SIGTERM: 0 survivors, rc 143, no false FAIL lines.
- **Header pin in `expect()`.** Every row now requires exactly one workflow-shaped header that agrees with the exit code. A token reverted on any of the five lines fails about 30 rows. Case 47 injects a header-shaped line into the query's stderr.
- **Behavioural wire tests.** Case 44 uses a stub lib whose samples must decide the verdict. Case 43 uses a lib that fails to `source` even though it defines the function.

## Key Insight

Grade a fix commit as its own change. A mutant only shows that one guard is necessary if it removes exactly that guard and every other guard on the fixture stays green. Put two refused values in one fixture row and each guard covers for the other, so a per-guard mutant passes. Use one fixture per defect, and one refusal message per checked symbol.

Measured: in round 1, every mutant the commit message listed was killed. The fix round then found new survivors, because round 1's mutants each removed several guards at once ("unbounded key regex" broke the pcent and boot_id boundaries together).

## Session Errors

1. **The scan gate refused `scripts/test-all.sh`** as `unscannable-timeout` at the 30 s bound. This is pre-existing (#13222). Recovery: a hunk-only receipt plus an unbounded 43 s head scan, per the CTO ruling for PR #13640; the measurement is commented on #13222. **Prevention:** #13222 tracks it. Until it lands, cite the #13640 precedent directly instead of retrying the gate.
2. **shellcheck on main's copy of test-all.sh was killed** (rc 137) at load 39. Recovery: the hunk-only check sufficed. **Prevention:** do not run unbounded full-file shellcheck on the main copy under heavy load; the head copy plus the hunk is enough evidence.
3. **The Monitor on the affected-gate wait expired** (30 min) before the verdict arrived. Recovery: re-ran the wait script directly and got QUEUE_IN_LOCK. **Prevention:** for a wait that can outlast 30 minutes, use a persistent Monitor, or read the rc file at the next boundary.
4. **`fix-round-seats.sh` rejected `--since`, and then rejected space-separated `--files` arguments.** Recovery: `--files "$(cat list)"`, which is newline-separated. **Prevention:** read its usage line (`--files <newline-or-comma file list>`) before calling it.
5. **Parallel mutation runs shared one sandbox copy of the probe**, so each run could overwrite another's mutant. Recovery: re-ran with one sandbox per mutant. **Prevention:** routed to `review/references/risk-tier-and-fix-rounds.md` (fix-round briefing bullet).
6. **The safety check blocked an `rm -rf "$SB"`** on a variable path. Recovery: used fixed scratchpad paths and left cleanup to the scratchpad. **Prevention:** do not `rm -rf` a variable path; reuse a fixed scratch subdirectory.
7. **The self-match hook blocked `pgrep -f` and `ps | grep`**, and the block took an edit in the same command down with it. Recovery: count processes with argv-slot `awk` and run edits as separate calls. **Prevention:** never put a file edit in the same Bash call as a process-list probe.
8. **`gh issue create` was refused three times:** no `--milestone`, then a `$F` body file the gate cannot read, then no filing exit. Recovery: a literal body path, `--milestone "Post-MVP / Later"` and `--label meta/machinery`. **Prevention:** probe findings are `meta/machinery`; pass a literal `--body-file` path.
9. **Switching the probe to `zot_envelope_anchor` broke two stub-lib cases**, because the stubs did not define it. Recovery: added it to the presence check and to the stubs. **Prevention:** when a script starts calling a new library function, add that function to the load-time presence check in the same edit.
10. **Three round-1 fixes reintroduced their own class** (fixtures with several defects, one message covering two checks, traps that only clean up). Recovery: fix round 2 (`d924891531`). **Prevention:** routed bullet in the fix-round reference: one defect per fixture row, one mutant per guard.
11. **Review seats' wiring-suite runs hit `timeout 600` at load ~75**, and the trap that only cleaned up printed 111 false FAILs. Recovery: an EXIT-only trap that reaps children; full runs are green at 253/253. **Prevention:** fixed inline in this PR.
12. **Forwarded from the plan phase:** `plan-sharp-edges.md` exceeded the read limit (recovered with targeted reads), an MD038 lint error (fixed), and a gitleaks hook timeout on a combined commit (recovered by splitting the commit). **Prevention:** read large reference files by section, and keep commits small enough for the hook bound.
13. **Five automatic context compactions.** **Prevention:** start PR-B (#13134) in a fresh session.

## Tags

category: test-failures
module: zot-fill-rate-probe
