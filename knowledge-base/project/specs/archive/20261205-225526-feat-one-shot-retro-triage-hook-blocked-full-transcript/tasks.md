# Tasks — fix: session-retro triage scores hook-blocked, multi-compaction sessions as clean

Plan: `knowledge-base/project/plans/2026-12-05-fix-retro-triage-hook-blocked-full-transcript-plan.md`
Rulings: `knowledge-base/project/specs/feat-one-shot-retro-triage-hook-blocked-full-transcript/decision-challenges.md`

## 1. Setup

- [x] 1.1 `gh pr view 13545 --json state,mergedAt`; if merged, merge `origin/main`; if open, merge
      `FETCH_HEAD` of `feat-one-shot-retro-13415-batch-proposals-13494` (stack); if closed unmerged,
      follow plan Phase 0 step 3.
- [x] 1.2 Confirm `tool_errors`, `exit_pattern`, the `live_run` argv slot and the pass pin exist on
      the resulting tree; note the base in the PR body ("stacked on #13545" while it is open).

## 2. RED tests (plan Phase 1)

- [x] 2.1 Add rows R1, R2a-c, R3, R4, R5, R6, R7a-f, R8, R9, R10, R11, R13, R14, R15, R16, R17, R18a-b to
      `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh`
      (synthesized fixtures only; `env -u RETROSPECTIVE_TOOL_FAILURE_THRESHOLD ...
      --tool-failure-threshold 3` on every `tool_failure` row; small-record padding).
- [x] 2.2 Move the pass pin to the new total (count `pass` calls).
- [x] 2.3 Run the suite against the unmodified scorer; confirm exactly the plan's RED list fails
      and the control rows pass; save the RED summary for the PR body.

## 3. Scorer (plan Phase 2)

- [x] 3.1 `hook_pattern = r"(?m)^PreToolUse:[^\s:]{1,128} hook error:"`, gated on `is_err`; add to
      the fallback `findall` list.
- [x] 3.2 Hoist `block_text()`, `claude_types` and the patterns; add `score_record()` and `count_lines()`; delete the Claude-arm
      `tool_results`/`tool_errors` collection in the tail loop (fallback keeps `[tr_text]`/`[True]`).
- [x] 3.3 Single handle: `os.open(O_RDONLY|O_NOFOLLOW|O_NONBLOCK)`, `fstat` + `S_ISREG`, `fsize`; tail read and
      count pass both bounded to `fsize`; delete the `isfile`/`islink` precheck; `json.loads(raw.decode("utf-8", "replace"))`.
- [x] 3.4 Format detection: tail records, widened by the pass's `seen` total when the tail found
      none and `fsize > max_tr_bytes`.
- [x] 3.5 `OSError` mid-stream: discard, `count_lines(<tail lines>, prefilter=False)`, one stderr
      warning (`errno.errorcode.get(e.errno, type(e).__name__)`), `count=tail-only` in RATIONALE on
      both wordings, exit 0.
- [x] 3.6 `RETROSPECTIVE_COMPACTION_THRESHOLD` (new argv appended; integer `>= 1`, else exit 2);
      `compaction` signal after `tool_failure`; details `compactions=<N>>=<T>` and
      `tool_failures=<N>>=<T>+hook_refusals=<H>` (H >= 1, Claude arm only).
- [x] 3.7 Header comment, usage block and `-h` text: new env var; `RETROSPECTIVE_MAX_TRANSCRIPT_BYTES`
      bounds only the tail; `# 3. Inspect transcript` comment no longer claims O(1).

## 4. Docs (plan Phase 3)

- [x] 4.1 `session-retrospective-compound/SKILL.md` "Two-tier trigger" bullet: `compaction`,
      whole-transcript counting, thresholds and signal count taken from the built code.
- [x] 4.2 `agents/engineering/research/session-retrospective-analyst.md` signal table: reword
      `tool_failure` row (hook-refusal form, whole transcript), add `compaction` row, fix the count.

## 5. GREEN and measure (plan Phase 4)

- [x] 5.1 Suite green; pin matches.
- [x] 5.2 Read-only local survey (counts only): the 9 transcripts with >= 10 compactions fire
      `tool_failure` and `compaction`; warm and cold wall time on the largest local transcript;
      survey script in a `<details>` block of the PR body.
- [x] 5.3 `bash plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh --discover` prints `ok`.
- [x] 5.4 PR body references #13584 and #13585 (not `Closes`) and carries the RED summary.

## Addendum — 2026-12-05 (#13581, at ship)

All boxes above were ticked at ship. Five items shipped in a later form than written here, and the later form is the record:

- 3.4 (format detection) was rebuilt in review; the shipped rule is the single `classify()` line vote described in `decision-challenges.md` § Escalated-panel rulings.
- 3.5 (`OSError` mid-stream): a failed pass keeps the format and counts the tail as `count=tail-only`; a failed format read takes the unrecognized fallback.
- 3.6: an invalid threshold warns and falls back to the default instead of exiting 2 (§ Fix-round 1 re-rulings). The "exit 2" text above, and in `red-summary.md`, records the plan as written.
- 3.5 (tail feed): `count_lines` has no `prefilter` parameter; the tail feed after a failed pass is prefiltered like the whole-file pass (`count_lines(tr_bytes.split(b"\n"))`).
- 3.6 (rationale field): the hook-refusal count shipped as `(of_which_hook_refusals=<H>)` inside the `tool_failures` field, not as a separate `+hook_refusals=<H>` term.
