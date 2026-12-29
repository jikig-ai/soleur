---
title: A format rule rebuilt four times, and each fix reopened an edge the last one closed
date: 2026-12-05
category: logic-errors
module: session-retrospective-compound/triage-session.sh
tags: [triage, format-detection, mutation-testing, review-fix-round, stacked-pr, squash-merge]
pr: 13581
---

# Learning: a format rule rebuilt four times

## Problem

The session-retrospective triage scored a session with 10 compactions and 15 tool errors as clean. There were two causes:
- A hook refusal reaches the agent as an `is_error` result starting `PreToolUse:<Tool> hook error:`, which no pattern matched.
- The scorer read only the last 2 MiB of the transcript.

The fix counts refusals and streams the whole file for `tool_failure` and the new `compaction` signal. That part was quick. Most of the review time went to one question: **is this file a Claude Code transcript?** The answer decides which counting path runs and whether `compaction` can fire.

That rule went through four versions, and each fix round found a hole the previous version had closed:
1. **"The tail holds a Claude record."** A clean session whose 2 MiB tail is one cut line failed it, so the plain-text fallback ran over the session's own prose and fired `operator_correction`.
2. **"Otherwise, the file's first line."** A text log that echoed Claude records in its tail still switched paths and raised `compaction` (R16h). A blank, BOM-prefixed or 8 MiB+ first line hid a real transcript (R16g, R16i).
3. **"The first *record* is Claude, and the tail's complete lines are not mostly text."** This closes both. The fix commit for it still introduced three P3s, which the one fresh-eyes verifier found:
   - The 8 MiB cut was judged after stripping, so a cut that landed on whitespace was missed.
   - `str.strip()` does not remove U+FEFF, so a BOM on the tail's first line was counted as text.
   - The deny-arm lookahead `(?!PreToolUse)` blocked an embedded `pretooluse_guard.sh`, which can never start a match.
4. **"One classifier for every line" (`classify()`), escalated panel.** The 10-seat escalated panel found that the majority vote counted any JSON object as Claude, and that the read-error path re-applied the retired tail-record rule. Every line now gets one vote (claude / other / skip) from a single function that both the head scan and the tail count call. A tie is not Claude. Any failed read makes a below-threshold verdict `Inconclusive:`. The separate unterminated-last-line exclusion was then deleted; see Session Error 21 for why that was not the no-op it was first called.

## Solution

The bullets below describe the shipped rule (version 4).

- **One format function, used everywhere.** `classify()` gives every line one vote: claude, other, or skip. `head_is_claude` and the tail count both call it. Blank lines and unparsable `{` lines skip. A leading BOM is skipped once, through one `base` offset that every reader applies. The head scan has one 8 MiB budget across the whole scan, and whether the last record was cut is decided **before** stripping.
- **Majority, tie toward text.** The file is Claude only if its first voting line is a Claude record and Claude votes outnumber other votes in the tail, or the tail cast no vote (a tail that is one cut line). A non-zero tie is not Claude, so a forged Claude-looking first line cannot turn off a text log's fallback signals (R16f).
- **A failed read is never clean.** Any failed or refused read warns on stderr and marks the rationale; a below-threshold verdict then reads `Inconclusive:`.
- **Settings never exit.** Every threshold, and the byte bound, warns and falls back to its default. The Stop hook ignores the exit code, so an exit-2 used to silence every signal.
- **Cheap deny arm.** `deny` is a second substring guard before the regex, and the gap cannot cross a word-bounded `PreToolUse`. On an 8 MB dense case this took 2.84 s down to 0.31 s.
- **Mutation-checked.** Each fix was undone in a `soleur-sandbox` copy, and every row that pins it went red. Across five batteries every mutant went red once coverage gaps were filled, except one, whose code was removed (Session Error 21).
- **Measured.** All 741 local transcripts are still recognised as Claude, all 9 with 10 or more compactions fire both signals, and the 86 MB transcript scores in 0.29–0.49 s.

## Key Insight

A classifier with several inputs (here: first record, tail records, text majority) has to apply **one normalisation to all of them**, and the durable form of that is **one function both readers call**, not two copies kept in step: the same blank, BOM and malformed-line handling, and the same cut detection. Each version of this rule fixed one input and left a sibling input normalising differently. Every defect the verifier found was a place where `head_is_claude`, `file_lines` and the tail loop disagreed about the same bytes.

The review loop worked because it ended with a **fresh** verifier given the fix range, not the findings list. It found three defects in code that 9 seats had just reviewed.

## Session Errors

1. **`gh issue create` was blocked twice:** first for `--milestone` inside `eval`, then for a `--body-file` that a blocked heredoc never wrote. Then a third time, for missing `meta/machinery`. Recovery: literal flags, the body written with the Write tool inside the worktree, and `--label meta/machinery`. **Prevention:** write the body with Write in a separate step, and add `meta/machinery` to any finding about Soleur's own tooling.
2. **`bc` is not installed.** Recovery: `python3 -I -c`. **Prevention:** do arithmetic in Python.
3. **Two mutants survived the first battery** (`head-always-true` and `deny-unicode`): the plain-text first line returned early, and the substring guard masked the regex. Recovery: added R16e, plus a plain-text half to R23. **Prevention:** for each guard, add a row where the guard passes and only the guarded code decides.
4. **A stray `r23_claude=$?` was left in R23.** Recovery: removed. **Prevention:** a one-off; covered by reading the diff before committing.
5. **The block rewrite dropped `claude_records = 0`, and 86 rows failed with a NameError.** Recovery: restored. **Prevention:** after rewriting a block, grep every variable it used to initialise.
6. **The first `head_is_claude` was too strict.** A malformed first line returned False, and T8b and T14 went red. Recovery: skip malformed lines, as the tail loop does. **Prevention:** reuse the tail loop's skip rules rather than restating them.
7. **I wrote an equivalent mutant (`max-knob-exit`), which could not fail.** Recovery: caught before the run and replaced. **Prevention:** a mutant must change the behaviour of the line it replaces; read old and new side by side.
8. **Mutant anchors were double-escaped inside an `r'''` source string.** Recovery: an anchor-count check (each must be exactly 1) caught it before the run. **Prevention:** always assert anchor count == 1 before mutating.
9. **The R23c fixture was missing from the generation loop**, so the row failed with empty output instead of reporting a broken suite. Recovery: added it, and `tri()` now exits 2 on a missing fixture (fixed inline here). **Prevention:** the guard itself.
10. **Fix commit `4283e8bcc9` introduced three P3s in the class it fixed** (cut-after-strip, tail BOM, lookahead too broad). Recovery: `f89df47902`. **Prevention:** a single normalisation shared by every input (Key Insight), and a fresh verifier on the fix range.
11. **The plan addendum said the pin was 139 and left out R16e.** Recovery: corrected by appending a second addendum. **Prevention:** compute counts from the suite output, not from memory.
12. **The affected-test gate never ran:** it queued behind other sessions' `test-all` lock and hit RC=124. Recovery: not counted as a pass; ran the one suite that references the changed files, and left the rest to PR CI. **Prevention:** run `test-all.sh --capacity` first, and treat a lock timeout as "not measured".
13. **#13545 was squash-merged mid-review, which made #13581 `CONFLICTING`.** No `pull_request` CI runs on a conflicting PR, and this surfaced only at the trailer step. Recovery: merged main and kept this branch's side; main's copy of the 4 files was byte-identical to #13545's head, which is an ancestor of this branch. **Prevention:** #13594, which checks `mergeable` once a stacked parent merges.
14. **`emit-review-trailer.sh` skipped this PR's own review,** because the squash-merged parent's trailer stays in `origin/main..HEAD`. Recovery: a hand-written superseding trailer whose body names what it supersedes. **Prevention:** #13594.
15. **The fix-round trailer was emitted with `--findings 0`, but the verifier found 3 P3s** (all fixed in `f89df47902`; the summary text says so). Recovery: disclosed here. **Prevention:** pass the verifier's count, not the count left open.
16. **Errors carried over from the plan and deepen phases:**
    - `plan-sharp-edges.md` was too large to read whole.
    - An advisor prompt was sent with a literal `$(cat …)` in it.
    - Minor tool recoveries.
    - Deepen fixed four plan defects, including a missing `O_NONBLOCK` and a FIFO hang.

    Recovery: handled in those phases. **Prevention:** see `session-state.md`.

17. **I fixed the verifier's findings in `f89df47902`, then emitted a fix-round trailer whose range covered that commit, which no seat had read.** `risk-tier-and-fix-rounds.md` §4 says a fix made after the verification pass is a third round: it escalates to the full class panel, and a `Reviewed-Fix-Range` may not name an unread commit. Recovery: found while routing this learning; ran the escalated 10-seat panel over the cumulative fix diff (`f03491095d..059ee027d1`) and superseded trailer `d2ad43fc7f` afterwards. **Prevention:** before applying the verifier's findings, read §4. Post-verification fixes go to the escalated panel, not to the trailer.
18. **After the escalated panel I added R25 with a stray `tri` call on a missing file.** `tri` now exits the suite on a missing fixture, so that line would have killed the run. Recovery: caught on re-read, before running. **Prevention:** after adding a fail-loud guard, grep for callers that pass the input it refuses.
19. **The new timing row reused an existing row's label (`T19h`), and the pin was set one too high (159 vs 158).** Recovery: renamed it T19i; the pin was taken from the suite's own count. **Prevention:** grep the label before adding a row; take the pin from `passes=`.
20. **T19i first read `TR_RC` after `$(…)`,** a subshell, so the exit code it checked was stale. Recovery: the function prints `<ms> <rc>`, read with `read -r … < <(…)`. **Prevention:** a value set inside `$(…)` never reaches the caller; return it on stdout.
21. **I called the unterminated-last-line exclusion an equivalent mutant once `classify()` existed, and deleted it. It was not equivalent.** `classify()` skips only an unterminated last line that starts with `{` and fails to parse. An unterminated plain-text last line now votes `other`, and a complete record without its trailing newline now votes. A two-line synthetic file (a Claude record, then `plain log tail line` with no newline) reads `unrecognized` at HEAD and Claude before the deletion. The claim reached this learning, the ruling and the PR body before the post-verifier review refuted it. Recovery: the behaviour was kept, because a mid-write Claude record is a `{` line that still skips; the change moves a tie both ways: an unterminated text line moves it toward text, and an unterminated complete Claude record moves it toward Claude, which stays inside the ruling's stated residual (a file whose first voting line and most tail votes are Claude-shaped reads as Claude). The first correction of this item said "only toward text", which a second probe refuted; the corrected record is appended to `decision-challenges.md`, and the stale "complete tail lines" code comments plus a regression row are tracked in #13595. **Prevention:** before calling a surviving mutant equivalent, build the input that would tell the two versions apart, including every arm the replacing code treats differently. Until such a probe comes back identical, a survivor means "no row covers this", not "dead code".

## Tags
category: logic-errors
module: session-retrospective-compound
