---
title: "My guards checked the rule's text, and every self-test case shared the failing input"
date: 2026-12-01
category: test-failures
module: apps/web-platform/infra/bastion-runcmd-rehearsal.test.sh
tags: [test-design, vacuity, netns, apt, mutation-testing, bastion]
issues: [13286, 12867, 13305]
---

# Learning: grade a guard by the effect it exists to produce, and give every self-test the input that must NOT trigger it

## Problem

PR #13290 made the bastion rehearsal's M2 row die without the live archive. In M2's netns, and in B2's (its control), `ip rule add pref 1 ipproto tcp dport 80 prohibit` closes tcp/80. It also moved the fixture image build to https.
The first cut passed a full cold run and an 18-mutant matrix. The review panel then showed that three of its guards could not go red against the defect they were named for:

1. **B2's control evidence greps `ip rule show` for `dport 80 prohibit`.** A rule added at `pref 40000`, below `lookup main`, prints the same text and closes nothing. The grep passed, B2 went ready with :80 open, and M2 was graded by the live archive's 404. The text of a firewall rule is not its effect.
2. **`https-check.sh` used a denylist of spellings** (`"false|0|no"`). apt's boolean parser also accepts `off`, `without`, `disable`, `00` and `0x0`, plus per-host keys (`Acquire::https::<host>::Verify-Peer`). Every one of those got past the check, and the suite contained no refusal case at all: the 14 hand-measured refusals all used spellings the regex already knew.
3. **Every case of the decline self-test (`_decline`) hard-coded `REPROBE_OK=0`.** The mutant `if true; then` (decline whatever the probes say) stayed green across all seven cases. The one input that separates "decline only on an outage" from "always decline" is both probes healthy, and no case used it.

## Solution

- **Effect, not text.** `ip route get <archive ip> ipproto tcp dport 80` must fail with `Permission denied` (rc 2). It is checked right after the add on every boot, where a failure is a HARNESS fault and removes the container, and again as an end-of-row fact (`closed80`). M2 also refuses any `[IP: … 80]` or `Get:`/`Hit: http://` line in its log. Measured: a pref-40000 rule now turns both rows red.
- **Use the tool's own parser.** `apt-config shell VAR Key/b` returns apt's reading as `true`/`false`; `/d` and `/f` resolve directory and file paths the way apt will. The check compares those literals. Any `Verify-*`, per-host https key or `AllowUnauthenticated` is refused whatever its value, because the recipe sets none of them.
- **The refusals live in the suite.** An offline image row builds 22 broken copies of the recipe and requires rc 1 for each and rc 0 for the control. A denylist reversion now goes red.
- **Every decision self-test gets the input that must NOT trigger it.** `_decline` gained `F1-healthy` (both probes OK, expect FAIL, not SKIP). Measured: `if true` now goes red.
- The same pattern found smaller gaps:
  - the `deleted` predicate had no failing input of its own;
  - `eacces80`'s anchor had no multi-segment near miss;
  - the cert-failure exception had no row.

  Each got one.

## Key Insight

A guard's name states a property. The test of the guard is a mutant that breaks the property while keeping the guard's input looking the same. A rule that prints right but does nothing, a spelling the regex does not know, and a decline that fires regardless of the probes are each that mutant for one guard. Two checks catch them before a reviewer does:

- **The guard reads the effect.** Ask what observable thing the property produces: a refused route, apt's parsed value, a verdict that changes. Read that, never the configuration's text.
- **Every self-test spans both answers.** If each case of a self-test shares one value of an input, no mutant that ignores that input can fail. List the inputs the decision reads and make sure each one takes both values somewhere in the cases.

## Session Errors

1. **A hook blocked `pgrep -f` and `ps | awk`, which match themselves.** Recovery: iterated `/proc`. **Prevention:** already hook-enforced; use `/proc` or `proc.sh` first.
2. **The gate monitor expired after 30 minutes.** Recovery: re-armed it. **Prevention:** arm a long gate's monitor with a timeout above its measured wall time.
3. **The local gate ended rc 1 (failed-before-budget) on reds unrelated to the diff.** Recovery: ran each red alone. `ci-path-gating` flaked 2 of 15 (filed as #13305); two SIGTERM kills are unresolved. **Prevention:** #13305; run each red in isolation before attributing it.
4. **A scripted multi-edit aborted on an anchor that matched twice**, leaving half the edits applied. Recovery: handled both occurrences explicitly. **Prevention:** count-assert every anchor before the first write (the scripts did, which is why it aborted rather than mis-editing).
5. **A mutant's replacement pattern matched nothing** because it was escaped wrong. Recovery: fixed the escape. **Prevention:** assert each mutant differs from the source before running it (`t != src`).
6. **The `rm -rf` hook blocked a path variable that resolved to empty.** Recovery: used a fixed `/var/tmp` path. **Prevention:** already hook-enforced; never `rm -rf "$VAR"` on an unchecked variable.
7. **The first decline self-test's cap case used `apt-get update`**, so the "M2 designed only at apt_update" mutant survived. Recovery: changed the case to `apt_install`. **Prevention:** the Key Insight above. Each self-test case must differ from the others in the input the mutant ignores.
8. **A helper was placed after its first caller** (caught before running). **Prevention:** in a top-to-bottom bash suite, define helpers above the first static row that uses them.
9. **A new local variable `H` shadowed an array of the same name**, raising SC2178/SC2128. That cost one more commit and CI cycle. Recovery: renamed it `HC_DIR`. **Prevention:** run shellcheck before the commit, not after the push (the scan gate caught it).
10. **The shell's working directory reset to the main checkout mid-session.** **Prevention:** use worktree-absolute paths in every command.
11. **Three prose claims were false until measured:** "at most 64 s" (the measured maximum was 66.6 s), "apt-get update exits 0 on a dead mirror" (it exits 100 under EACCES with empty lists), and a TLS citation at 12:57Z. Recovery: the CTO amended ruling 2, and the plan and comments were corrected. **Prevention:** existing rule. For every causal sentence a diff adds, name and run the command that would falsify it.
12. **The guards graded text, and the self-test cases shared the failing input** (the Problem above). Recovery: the Solution above. **Prevention:** routed to the test-design-reviewer agent (one bullet).
13. **The fix round added a sixth `docker run` site to the suite and I did not re-run the sibling suites that count those sites.** `apt-bounded.test.sh` A10 declares each consumer's unmounted sites; it went red in CI (`docker-sites=6 … unmounted` 4, declared 3). The sibling run I cited (37/0) predated the fix round. Recovery: declared 4 (the new site is an offline `--network none` container running `apt-config`, not apt-get). **Prevention:** after any fix round that adds a `docker run`, re-run every suite that names the edited file (`grep -l <file> apps/web-platform/infra/*.test.sh`), not only the edited suite.
14. **Two lines of the new `https-check.sh` piped into `grep -q`**, which the repo-wide `grep-q-pipe-guard` refuses (#9217: under pipefail an early exit can turn a match into a miss). It surfaced only in the ready-time full battery (`test-scripts 12/12`), not the draft run. Recovery: captured the producer's output and tested it with `[ -z … ]`; the suite stayed 143/0 and the image row still refuses all 22 copies. **Prevention:** already scanner-enforced; run `.claude/hooks/grep-q-pipe-guard.test.sh` locally whenever a diff adds a `| grep -q`, since the draft CI run does not include it.
