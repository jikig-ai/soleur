---
title: "My self-test held one spelling of seven, and the narrower exemption reopened the hole it replaced"
date: 2026-12-02
category: test-failures
module: apps/web-platform/infra
tags: [test-design, self-test, regex, exemption, mutation-testing, review-fix-round, inngest, doppler]
issues: [13315, 13353, 13408]
---

# Learning: a self-test proves only the shapes it holds, and an exemption is only as narrow as the order of its checks

## Problem

PR #13353 tightened the Inngest cloud-init Doppler guard. The guard is a `SURFACE` regex: ng1 reds a matching runcmd line after the
pinned install, and dd (DD-R2) reds a matching line anywhere in the template, because that line could replace the CLI. One unit line (`ExecStart=/usr/bin/doppler run …`)
must match and is exempt.

The 13-seat panel found the same cause behind most of its 21 findings, and fix round 1 recreated it in three new shapes:

1. **One sample for seven alternatives.** DD-R7 proved the predicate with one line. That line hit 1 of SURFACE's 7 branches, so deleting
   any of the other 6 stayed green. The predicate was also called directly, not through the scan DD-R2 reports on.
2. **An exact-line exemption whose FAIL text said "copy the edit into the pin".** Appending a CLI write to the unit line, then
   following the routing text, went green. The remedy text exempted the very regression it reported.
3. **Fix round 1 strip-then-exempt.** Round 1 replaced the exact pin with `UNIT_PREFIX` and scanned the text after it. But `outside()`
   stripped the prefix first and applied the comment and `pinned` exemptions to the remainder. So `UNIT_PREFIX + "#x tee …/doppler"`
   and `UNIT_PREFIX + <a pinned line>` were exempt. A second prefixed line, red at the panel SHA, went green.
4. **Fix round 1 widened `-C`'s target under the existing `(?i)`.** SURFACE already carried `(?i)` and a `-C /usr/(local/)?bin` branch
   (#13292), so `-C` (tar extract) already matched `-c`. Round 1 widened the target to every bin dir, so `sh -c /bin/x` and
   `flock -c /sbin/x` went newly red. The DD-R2 text then said "remove it", during an incident.
5. **Fix round 1 samples without a count.** The fact was `hit:all` or `miss:<names>`. An empty `SAMPLES` dict, or one deleted sample,
   still read `hit:all`.

## Solution

- **One sample per alternative, through the same call as the real input.** `SAMPLES` holds 17 lines: one for each top-level branch, plus
  the inner alternatives (`-C` attached, `/bin`, `//`, `/./`, `mv`/`install` into `sbin`), case, the `ExecStart=` lookbehind, and three unit-prefix lines
  (a tail, a hidden comment, a pinned line).
  dd runs `raw + SAMPLES` through one `outside()` scan; ng1 runs its tail scan the same way.
- **The fact carries a count.** It reads `surface=hit:17` (or `miss:<names>`), and the suite pins the literal. An empty set reads `hit:0`.
- **Whole-line exemptions first, then the prefix.** `outside()` decides blank, comment and `pinned` on the RAW line. Only then does it
  strip `UNIT_PREFIX` and return `SURFACE.search(remainder)`.
- **The prefix is pinned too.** The helper prints `prefix=<sha256[:12]>`, and DD-R1 requires `6895318e4df9`. The unit-tail samples spell the
  prefix as a literal, so widening `UNIT_PREFIX` moves the hash and leaves the samples behind.
- **Case-sensitive where case carries meaning.** `(?-i:-C)`.
- **Routing text that cannot whitelist.** DD-R2 names three cases (remove the text after the prefix; the ExecStart path moved, so
  re-pin the prefix and its hash; a non-CLI binary into a bin dir, so write the full target path). It names every exemption lever
  (`UNIT_PREFIX` beyond ` run `, `pinned`, SURFACE, a condition in `outside()`) as one never to widen.
- **State the contract when the shapes keep coming.** Round 2's findings were sibling spellings (`--target-directory`, `ln`, `rsync`,
  `unzip -d`, `.deb`, argv lists). Rather than chase them, SURFACE is documented as "these literal spellings". The rest are listed
  in RESIDUALS and deferred to #13408 (`contested-design`: path allowlist vs golden render hash vs runtime binary hash).

Measured: 9 mutants in round 1 and 8 in round 2, each red on its named row, with a green control. Suite
`BOOTSTRAP_SUITE_OK unconditional=224 floor=224 total=310 rendered=ran`.

## Key Insight

A self-test is a sample, and it proves the regex alternatives it contains and nothing else. Hold one line per alternative,
run it through the call that grades real input, and report a count so an empty set cannot pass.

Narrowing an exemption, from a whole line to a prefix, is a reordering problem as much as a matching one. Every whole-line
decision has to happen before the strip, or it applies to text it was never written for. Then pin the narrowed key itself,
or the narrowing can be undone by editing one constant.

## Session Errors

1. **The issue cited a plan path that had already been archived.** Recovery: ruling J repointed edits to the archive copy.
   **Prevention:** resolve every path an issue cites with `ls` at plan time (plan skill already requires it).
2. **deepen-plan Check 10 rejected a probe that ran longer than 15 seconds.** Recovery: the probe became the helper's `dd` mode
   (about 1 second). **Prevention:** write discoverability probes as one helper call, not a suite run.
3. **The Guard 2 mutation table had too few rows.** Recovery: listed the existing K probe.
   **Prevention:** count mutation rows against Guard Contract entries before deepen.
4. **A hook blocked a `bash -c` command.** Recovery: ran the command literally.
   **Prevention:** existing hook; write commands without a `bash -c` wrapper.
5. **The Phase 3 edit script hit the wrong anchor.** It aborted before writing. Recovery: fixed the anchor.
   **Prevention:** edit scripts assert their anchor count is exactly 1 before writing.
6. **The g1m3 mutation anchor matched twice.** Recovery: anchored on the full ExecStart tail.
   **Prevention:** same as 5; mut.py asserts uniqueness.
7. **g1m1 took 233 seconds under host load 60.** It took 10 seconds on rerun. Recovery: reran.
   **Prevention:** read `uptime` before calling a slow row a regression.
8. **Some mutants did not land.** M1 and M8 missed (backslash escaping; an ambiguous anchor), M7 landed inside the Doppler item, and Q3
   (`{} or {`) changed nothing. Recovery: re-anchored; added M7b and Q3b, which really empties SAMPLES.
   **Prevention:** a mutant must show a diff and a red row. Read the diff of each mutant before reading its row (work skill: the control and every mutant must be observed).
9. **`gh issue create` was blocked twice:** first for a missing milestone or filing exit, then for no user-visible consequence. The body heredoc in
   the blocked command never ran. Recovery: wrote the body with Write, added `--milestone` and `--label meta/machinery`.
   **Prevention:** write the body file first, and pass a milestone and one filing exit on the first call.
10. **The scan gate was fed paths on stdin.** It printed `skip files=0`. Recovery: passed the paths as arguments.
    **Prevention:** a `skip`/`files=0` receipt is not a scan (review skill already says so); check `files=` against the range count.
11. **The job-log API returned nothing while the run was in progress.** Recovery: read `gh run view --log` after completion.
    **Prevention:** wait for the job to complete before reading its log.
12. **A host sample (`curl … | sh`) tripped the curl-pipe lint.** Recovery: reshaped it to `curl -o`.
    **Prevention:** write sample lines in shapes the repo lints already allow.
13. **`emit-review-trailer.sh --mode pipeline` was rejected.** Recovery: `--mode full`.
    **Prevention:** `--mode` describes panel coverage (full/degraded/…), not the pipeline caller.
14. **Host OOM killed the local affected gate.** Recovery: CI Infra Validation ran the suite (shard 4 PASS); its reds matched main.
    **Prevention:** known host constraint (#6480); compare CI reds to main's latest run by suite name.
15. **Fix round 1 created sibling-shape defects.** These were strip-then-exempt ordering, the widened `-C` target's `-c` false red, and an uncounted sample fact. Recovery: round 2
    (CTO rulings P-A to P-H). **Prevention:** routed to `plugins/soleur/skills/work/SKILL.md` (bullet "A SELF-TEST PROVES ONLY THE ALTERNATIVES ITS SAMPLES HOLD"). When narrowing
    an exemption, decide whole-line exemptions before stripping; pin the narrowed key; count the samples.
16. **Two P3 wording errors remained after the verification pass.** Fixing them would have made a third fix round. Recovery: logged on #13408
    (issuecomment-7359191020). **Prevention:** none needed; the round cap worked as designed.

## Related

- `knowledge-base/project/learnings/2026-12-01-my-guards-checked-the-rule-text-and-every-self-test-case-shared-the-failing-input.md`
  covers the same class (a self-test missing the input that separates the behaviours), from a different direction.
- `knowledge-base/project/learnings/2026-11-29-the-mutant-text-that-proved-my-fix-was-itself-a-credential-read-to-the-census.md`
- `knowledge-base/project/learnings/2026-12-01-i-pinned-the-template-source-and-each-round-found-a-new-escape-until-i-pinned-the-parsed-render.md`
- `knowledge-base/project/learnings/2026-11-30-my-closed-guards-pinned-counts-and-one-sample-per-axis.md` found one point per axis
  too few and an exact count tradeable; this learning's "one sample per alternative, pinned count" is a floor plus a non-empty check, not a ceiling.
- #13408: guard redesign (contested-design).

## Tags
category: test-failures
module: apps/web-platform/infra
