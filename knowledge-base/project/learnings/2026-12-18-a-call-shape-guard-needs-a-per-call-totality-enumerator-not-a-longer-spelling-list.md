---
title: A call-shape guard needs a per-call totality enumerator, not a longer spelling list
date: 2026-12-18
category: security-issues
module: apps/web-platform/infra (doppler-no-fallback guard)
issue: 13634
pr: 14358
tags: [guard-design, totality, tokenizer, doppler, regex-backtracking, review-rounds]
---

# Learning: a call-shape guard needs a per-call totality enumerator

## Problem

#13634 added `--no-fallback` to host cloud-init `doppler run` / `secrets download` calls, plus a
guard (`apps/web-platform/infra/doppler-no-fallback.test.sh`) that turns red when any call lacks
the flag. The guard's first form was one regex (`INVOKE_RE`) listing the spellings the author knew.
Three review rounds each found the guard narrower than the property it named:

- **Panel (521af03):** the regex missed `@@DOPPLER_BIN@@` sentinels, quoted paths,
  `$(command -v doppler)`, `${V:-doppler}`, list/argv forms and non-scanned extensions. Two live
  inngest units (heartbeat, trace-retention `ExecStart`) sat outside it. `--no-fallback=0` read as
  compliant. The flag group could backtrack exponentially.
- **Round 1 (460c176)** added a second regex (`CANDIDATE_RE`) as a "totality" check, judged per
  LINE. A compliant call on a line hid an unparsed one beside it
  (`doppler run --no-fallback -- a || "$(type -P doppler)" run -- b`), `doppler --token "$(cat f)" run`
  evaded both regexes, and `CANDIDATE_RE` itself took 54 s on a 4 kB line.

## Solution

Round 2 (8c55c685b5) replaced the second regex with a linear shell-word tokenizer, `call_shapes()`:

1. Prefilter on `oppler`/`OPPLER`. Split the line into quote-aware and `$( )`-aware words in one
   pass, with no backtracking (0.5 ms on the 900-character worst case).
2. A word *names the binary* only when it is `doppler`, ends in `/doppler` or `=doppler`, or is an
   expansion or `@@SENTINEL@@` containing DOPPLER. Prose such as `doppler:` or
   `soleur-doppler-fetch.sh` does not name it.
3. Skip flags and their values. If the next word is `run` or `secrets download`, record
   `(offset, length)`. Recurse once into every quoted span inside a word, to cover `bash -c '...'`
   bodies and JSON command strings.
4. **Check call by call.** Every shape must contain the start of a parsed `INVOKE_RE` match (window
   `o-1 .. o+len`, because the regex may start on the opening quote). Otherwise the finding is
   `UNPARSED`.

Supporting changes:

- `INVOKE_RE` reads quoted and `$( )` global-flag values.
- Ack anchors are matched against the line with its trailing comment stripped.
- Row H9 pins the red-baseline `exit 1`.
- Mutants on each tokenizer branch (the secrets verb, quoted-span recursion, `$`-expansion naming)
  each turn exactly one row red.
- The guard header names what a line scanner cannot see, as accepted residuals: an alias, a wrapper
  function, an array, a variable without DOPPLER set in another file, and argv split across lines.

## Key Insight

For a guard whose property is "every X call has flag F", **a second spelling list is not a totality
check**. It inherits the first list's blind spots, and the two lists drift apart. The independent
enumerator must work at a different level: a tokenizer that finds "a word naming the binary,
followed by a verb". It must be compared to the parser **per call, by offset**. A per-line or
per-file comparison lets one compliant call certify its neighbours, because a count or a
line-level boolean is evidence about the container, not about each member. Build the enumerator
without regex backtracking, because it runs on every tracked file, including ones the parser
never scans.

## Session Errors

1. **Plan-review edit re-applied after a line-wrap mismatch** (forwarded). Recovery: re-applied against
   the wrapped text. **Prevention:** anchor mechanical plan edits on a short unique substring, not a
   whole wrapped sentence.
2. **Deepen gate 4.7 probe was written as a test suite** (forwarded). Recovery: replaced with a single
   grep. **Prevention:** a gate probe is one command whose output is the evidence.
3. **Deepen gate 4.8 false positive on a Better Stack variable name** (forwarded). Recovery: reworded.
   **Prevention:** none needed (one-off wording collision).
4. **user_data budget first measured on a bare infra copy** (forwarded). Recovery: re-measured on a
   full-path mirror (520 B headroom). **Prevention:** measure a render budget only on a tree whose
   paths match the real render.
5. **No live Doppler probe** (forwarded; the brief forbids doppler against real configs). Recovery: a
   fake-API probe of the sha256-verified CLI against a local HTTPS stub. **Prevention:** keep the stub
   probe (`specs/.../fallback-probe/`) as the pattern for CLI side effects.
6. **The guard's matcher was narrower than its property, across three rounds** (the main class above).
   Recovery: per-call tokenizer. **Prevention:** for a call-shape guard, build the totality
   enumerator first, at the tokenizer level and per call, before the parser's spelling list grows.
7. **`=0` read as compliant.** Recovery: Go `ParseBool` truth set, last occurrence wins.
   **Prevention:** a boolean flag guard must parse the value with the tool's own boolean rules.
8. **The red-baseline exit could be mutated to `exit 0` unnoticed.** Recovery: row H9 runs the guard on a
   red copy and requires rc=1 plus the finding and its remedy. **Prevention:** every early-exit branch
   of a guard gets a row that drives it.
9. **A rebase conflict in `scripts/guard-vacuity-floor.test.sh`**: main had promoted a sibling suite.
   Recovery: merged both paragraphs and appended to the regex. **Prevention:** already covered by
   review's pre-panel `git merge-tree` check; it fired as designed.
10. **Main added a `secrets download` without `--no-fallback`** (relay script, #14328). It was caught
    only after the rebase (CQA-1). Recovery: flag added. **Prevention:** the guard now covers it; this
    is the guard working.
11. **Ack keys landed on the wrong sites once the sentinel line parsed** (ACK-ANCHOR findings).
    Recovery: swapped the two anchors. **Prevention:** acks are keyed by content anchor and re-checked
    by the suite, so it showed loudly.
12. **The totality check gave 6 UNPARSED false positives on `sentry/README.md`.** Recovery: `DOC_EXT`
    skip for `.md`. **Prevention:** decide a doc-prose policy before a repo-wide enumerator first runs.
13. **Round-2 rows 27 and H10 failed first.** The binary-naming rule was too broad, a JSON quoted span
    did not recurse, and a quoted `bash -c` call was off by one. Recovery: a narrower `names_doppler`,
    quoted-span recursion and an `o-1` window. **Prevention:** run the mutation battery before the
    first commit of a tokenizer change.
14. **The `gh issue create` hook blocked twice** (milestone, a filing exit and a `Mandated-By:` body).
    Recovery: body written with the Write tool and passed by absolute path. **Prevention:** already
    hook-enforced.
15. **`/usr/bin/time` was absent.** Recovery: `date +%s%N`. **Prevention:** none needed (host fact).
16. **The local affected-test gate expired its 2400 s budget** (rc=6, `budget-deferred`) at load 11–16,
    and `scratch-residue` `[sh-ship-unpushed]` timed out (rc=124). Recovery: CI is the authoritative
    gate. The leaf timeout is outside this diff, and is recorded on #13330 as a load-driven sibling.
    **Prevention:** tracked (#12013, #13330).
17. **The first local `git-data-runcmd-rehearsal` run used a 280 s timeout against a measured 228 s**
    under load. Recovery: re-ran at 580 s, 110/0. **Prevention:** read `suite-durations.tsv` and allow
    at least 2.5× under load before choosing a local `timeout`.

## Tags

category: security-issues
module: apps/web-platform/infra
