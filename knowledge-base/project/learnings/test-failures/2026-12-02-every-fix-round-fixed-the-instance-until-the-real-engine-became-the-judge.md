---
title: "Every fix round fixed the instance, until the real engine became the judge"
date: 2026-12-02
category: test-failures
module: plugins/soleur/test/gitleaks-rules.test.sh
tags: [gitleaks, test-harness, mutation-testing, fix-rounds, vacuity-floor, stand-in-parser]
issues: ["#13336", "#13356", "#13357"]
---

# Learning: every fix round fixed the instance, until the real engine became the judge

## Problem

PR #13336 is generic hardening: it keeps local Doppler CLI files out of git. It adds a root `.gitignore`
entry, a path-only gitleaks rule (`doppler-cli-local-file`), and tests in two suites. An 8-seat review
found that the rule-shape check (T12b) and the ignore probe (T13) were weaker than they claimed.
It then took three fix rounds to close the gaps. Each round fixed the named examples, and the next round
found a sibling shape of the same defect:

1. **Round 1** replaced an awk TOML lexer with `tomllib`, but it checked global allowlists with Python
   `re` standing in for gitleaks' Go RE2. A POSIX class (`[[:alpha:]]`) only *warns* in Python, so an
   allowlist that exempts the rule passed green.
   - The same round tightened the `.gitleaksignore` grep to `…:[0-9]+$`. That was *weaker* than before:
     gitleaks trims each line, so a fingerprint with trailing spaces or CRLF still silences the rule but
     no longer matched the grep.
   - The new counters made the suite floor-bearing for `guard-vacuity-floor.test.sh`, a repo-wide
     ratchet. That guard went red (mutant-construction failures 18 > 17). The fixer's suite list never
     named it.
2. **Round 2** fixed those, but its new floors were computed from the same list the loop iterates.
   - Deleting a probe line, the population source or the whole new block stayed green.
   - The negation scan keyed on the word "doppler", so `!local/*.json` passed.
3. **Round 3** derived every population from an independent source (`git ls-files`) and pinned literal
   minimums. Every mutant (P-1…P-11) then turned a named case red.

## Solution

- **Make the real engine the judge.** T12c plants `{}` files named `doppler.json` and `doppler.env` in
  a synthesized copy of every tracked directory. It runs ONE `gitleaks dir` with the repo config and
  requires exactly one rule finding per planted file. This takes about 2-19 s for about 8,450 files.
  - The Python `re` check stays as a fast pre-filter. It runs with warnings promoted to errors, uses
    `re.ASCII`, and rejects `[[:`.
  - Its comment names what it cannot see.
- **Mirror the consumer's parsing, not a stricter one.** The `.gitleaksignore` counter strips `\r`, trims
  each line, skips a line only when the trimmed text starts with `#`, and matches the rule id unanchored.
  Synthesized rows cover a missing final newline, an indented comment, CRLF and a path containing `#`.
- **Floors come from an independent source and a literal.** Required counts are:
  - planted files ≥ 2 × the tracked-dir count + 2;
  - T13 probes ≥ the independent minimum;
  - `T12B_MIN_ROWS` and `T12_MIN_VERDICTS` are literals;
  - the number of `.gitignore` files read equals the `git ls-files` count.
  - Each floor reports through printf + `exit 1`, in the shape `guard-vacuity-floor` can build mutants of.

## Key Insight

When a test checks a config with a **stand-in** for the tool that reads it (an awk lexer, Python `re` for
RE2, a grep for an ignore-file parser), each fix closes the shapes the reviewer named and the stand-in
diverges on the next one. The class fix is to let the real tool decide over a synthesized input that covers
the whole population. Keep the stand-in only as a fast pre-filter whose limits are written down.

## Session Errors

1. **`fix-round-seats.sh` rejected `--tier`, then a positional file list.**
   - Recovery: `--files "<comma list>"`.
   - **Prevention:** read the `usage()` line before the first call.
2. **`gh issue create` was blocked twice.** It lacked `--milestone` and a filing exit, and the gate cannot
   read a `$VAR` `--body-file` path. The blocked heredoc call wrote nothing, so a follow-up `>>` produced
   a body holding only the `Mandated-By:` line.
   - Recovery: wrote each body with the Write tool, then filed with a literal path.
   - **Prevention:** write the body file in its own step. Pass a literal absolute path plus
     `--milestone` and a filing exit. After a blocked call, re-check any file it was meant to write.
3. **The round-1 fix turned `guard-vacuity-floor` (a repo-wide ratchet) red (P1).**
   - Recovery: round 2 restructured the floors into the shape the guard builds mutants of; the ratchet
     is unchanged.
   - **Prevention:** this is already a rule in review `risk-tier-and-fix-rounds.md` ("brief it on the
     repo-global ratchets by name"). Any fix spec that adds a counter or floor names
     `guard-vacuity-floor.test.sh`.
4. **Each fix round closed instances, not the class (stand-in parser, weaker grep, self-referential floors).**
   - Recovery: round 3, plus the real engine as judge.
   - **Prevention:** a bullet routed to review `risk-tier-and-fix-rounds.md` (stand-in → real engine).
5. **The round-1 id-rename sweep rewrote a dated decision-challenges row in place** and briefly hit the
   plan's filename slug.
   - Recovery: round 2 restored the row byte-for-byte and appended a dated rename row.
   - **Prevention:** scope rename sweeps to code and live docs. Dated records get an appended row.
6. **Memory pressure.**
   - Three parallel sandboxes timed out (rc=124).
   - The full `test-all-affected.test.sh` run was killed, and on a later run an outside process deleted
     its `/var/tmp` temp dir mid-run, which hung it.
   - Recovery: re-ran sequentially. CI runs the full suite, and its census rows passed locally.
   - **Prevention:** check `free -g` first, and run sandboxes and heavy suites one at a time. Treat
     rc=124 under contention as "not measured", never as a verdict.
7. **I started a `test-all-affected` gate run when the next fix round was about to edit that suite.**
   - The operator asked whether it made sense; it did not.
   - Recovery: stopped it, and round 3 ran it once after its last edit.
   - **Prevention:** before starting a gate, check whether pending work edits a file it reads. If it
     does, run the gate after that work.
8. **The plan made two unmeasured claims:**
   - "a file added and removed within one PR is not seen by any merge-blocking scan" (false: the PR-diff
     scan reads each commit);
   - what the Doppler CLI writes (it writes `doppler.json` and `doppler.env` from `secrets download`).
   - Recovery: review measured both, and round 1 corrected the doc and widened the guard.
   - **Prevention:** a bullet routed to plan `plan-sharp-edges.md`.
9. **Forwarded from earlier phases:**
   - `plan-sharp-edges.md` was too large to read whole;
   - Phase 1.5b functional-discovery did not run;
   - the commit-scan hook blocked a scratch-repo test commit.
   - **Prevention:** search the sharp-edges file by keyword. Run planning probes in dir mode and leave
     commit-range proofs to work-phase suites.
10. **Four automatic context compactions.**
    - **Prevention:** delegate fix rounds to implementers with a written spec file (done from round 1),
      and continue in a fresh session after merge.

## Ship Segment (captured after merge, 2026-12-03)

No transcript of the ship segment survives. Evidence for items 1–3: the squash commit message of e8f3a49b99, the
PR timeline and the CI run list. Items 4–5 come from the operator's resume brief, not from those sources. Causes
that could not be measured are marked as such.

1. **The trio census went red on the ready run, because a routed doc bullet named a CLI command in prose.**
   - The `plan-sharp-edges.md` bullet routed by this learning wrote the Doppler download subcommand in
     inline code. `tests/scripts/test-trio-baseline-census.sh` scans `.md` files outside `knowledge-base/`
     and `docs/`. That file already has a `sink` row in `trio-baseline.tsv` and names a trio secret, so a
     Doppler read shape in it, prose included, makes the scanner compute `tier-a`. T5c then failed (ci.yml run
     created 17:10:55Z, failed 17:36:51Z, head a74d0b33). The same run also failed on the KB-consumer ratchet
     (item 2).
   - Measured after merge: appending one such prose line to the file turns T5c red, and restoring it turns the
     suite green again. The census took 25 s on a CI runner and 44 s to 275 s locally, depending on host load.
   - The bullet landed in the compound commit (a45a5a826a). The draft runs skipped `test-scripts`; whether any
     local gate ran on a head containing it is unmeasured.
   - Recovery: named the command in words.
   - **Prevention:** the census joins the pre-ready guard list in ship `ready-run-wait.md`, which runs on the
     head you ready, after the last commit, with a Bash timeout of at least 300000.
2. **The KB-consumer baseline needed a row for the gitleaks suite's synthesized `knowledge-base/` fixture
   path, and CI's ratchet diff asked for it.**
   - The pre-push ratchet lane's `test-affected-kb-consumers` member fires when `.gitignore` moves, and this PR
     moved it, so the member should have run. Why it did not catch the row is unmeasured; item 4 is a plausible
     cause.
   - Found while checking this: the lane compares each `KB_CONSUMERS_INPUTS` entry to changed paths by whole
     line (`grep -qxF` in `conditional_reason`), so the `knowledge-base/` entry and every `glob:` entry can never
     match. Only exact file paths trigger the member. Fixed in a separate PR.
   - Recovery: added the row the CI diff named.
   - **Prevention:** read the `RATCHET_LANE` receipt at push time. A missing or `ABORT` terminal verdict, or a
     `member=test-affected-kb-consumers` line with `verdict=SKIP`, means the lane did not judge that ratchet.
3. **Readied at 16:35:57Z; no ci.yml run appeared within the wait's 300 s budget, but runs on head a74d0b33
   were created at 16:44:35Z, 16:52:15Z and 17:10:55Z.**
   - Converted to draft at 16:51:01Z and re-readied at 16:51:04Z, 6.5 minutes after a run already existed.
     Late event delivery by GitHub is the likely reading; it is unmeasured. Whether the wait block ran is
     unmeasured.
   - **Prevention:** the `no-run` row of ship `ready-run-wait.md` now says to list ci.yml runs for the head
     before undoing. A run created after the ready event means the budget expired, not that no run exists.
4. **Local suite runs were killed (memory pressure suspected, unmeasured), and an outside process deleted their
   `/var/tmp` temp dir.** This repeats Session Error 6 above, in ship.
   - At capture time the host had a few GB available and about 160 worktrees. Memory at the time of the kills
     is unmeasured.
   - **Prevention:** partly covered. Ship `SKILL.md` ("A reaped run is UNRESOLVED — never ship on it") covers a
     run killed with no rc file. A run that hangs after its temp dir is deleted is not that signature: treat it
     as unresolved too. "Run heavy suites one at a time after `free -g`" is not in ship; it lives only in Session
     Error 6 above.
5. **Another session's `cleanup-merged` removed the merged feature worktree while post-merge work was
   running in it.**
   - The worktree lease layer exists. Why it did not protect this worktree is unmeasured.
   - **Prevention:** covered only if the work was a Monitor: ship "Monitor hygiene" runs POST-merge Monitors
     from a detached `origin/main` worktree or `/var/tmp`. Which post-merge work was running is unmeasured; any
     other work in a feature worktree after merge needs an active lease. `/var/tmp` is not immune either: item 4
     and Session Error 6 record an outside process deleting a temp dir there.
6. **Capture and review session (one-off):**
   - The session scratchpad dir did not exist, so the first redirect failed. Recovery: `mkdir -p`.
   - `/usr/bin/time` is not installed (rc=127). Recovery: timed with `date +%s`.
   - The session-start reaper was skipped on purpose: the brief said to leave other sessions' worktrees
     alone.
   - `ci-head-verdict.test.sh` and `ship-phase-7-poll-fixtures.test.sh` hit their timeout (rc=124) under host
     load, twice. Recorded as not measured; CI runs them.
   - The first draft of this section stated three things the review refuted: "no ci.yml run followed" (one
     did, late), "about 50 s" for the census, and "already covered" for items 4 and 5.
   - **Prevention:** none needed beyond the fixes above; the last one is the class this learning is about.

## Tags
category: test-failures
module: plugins/soleur/test/gitleaks-rules.test.sh
