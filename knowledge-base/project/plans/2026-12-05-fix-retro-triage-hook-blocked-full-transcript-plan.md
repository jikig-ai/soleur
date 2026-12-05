---
title: "fix: session-retro triage scores hook-blocked, multi-compaction sessions as clean"
date: 2026-12-05
slug: fix-retro-triage-hook-blocked-full-transcript
branch: feat-one-shot-retro-triage-hook-blocked-full-transcript
issue: none
closes: none
type: fix
priority: p2
domain: engineering
brand_survival_threshold: none
related: [13545, 13584, 13585]
lane: cross-domain
---

## Enhancement Summary

**Deepened on:** 2026-12-05
**Sections enhanced:** 9 (Research Insights facts, Proposed Solution, Phase 2, Phase 3, Technical
Considerations, User-Brand Impact, Guard Contract, Test Scenarios, Dependencies & Risks)
**Research used:** halt gates 4.6-4.13 (all pass; 4.5/4.55/4.9/4.10/4.13 not triggered), precedent
diff (4.4) against `plugins/soleur/scripts/spec-kit-intake.sh`, a read-only timing run of the
redesigned loop on the largest local transcript, round-1 verify-the-negative and post-edit
self-audit pass (standard tier, ADR-053), live `gh` checks of #13545/#13584/#13585 and rule IDs.

### Key Improvements

1. The single open gains `O_NONBLOCK` (repo precedent `FILE_FLAGS`): without it, deleting today's
   `isfile` precheck lets a FIFO at the transcript path hang `os.open`, and so every turn end.
   New control row R18 (FIFO under `timeout`, leaf symlink) and Guard 1 mutation 11.
2. `count_lines()` now returns the `seen` total that fragment-tail format detection (R16) needs;
   the sketch and prose had diverged.
3. Phase 2 names every hoist (`block_text()`, `claude_types`, the patterns) and the deletion of
   the `isfile`/`islink` precheck, without which R18 and mutation 11 could never go RED.
4. The fallback arm's discard of pass totals is stated (where "a non-Claude transcript never
   raises `compaction`" is enforced), and the `count=tail-only` placement is fixed.

### New Considerations Discovered

- Measured: one handle plus a per-line decode of prefiltered lines costs 0.14-0.23 s on the
  86 MB transcript (Python 3.15.2, warm), matching the earlier prefilter measurement.
- #13545 already moves the docs to "six" signals and `tool_failure >= 3`, and the stop hook to
  `--live-run`; Phase 3 and the research facts now say so per base.
- The "stdout carries only integers" claim was too strong: sanitized ledger fields and the fixed
  marker also reach RATIONALE. Reworded; no transcript text reaches stdout either way.

## Overview

Spec lacks valid lane: — defaulted to cross-domain (TR2 fail-closed).

The session-retrospective triage scorer (`triage-session.sh`) rated a long session with ten
automatic compactions and fifteen failed tool calls as clean. Two causes: hook refusals reach the
transcript as `PreToolUse:<Tool> hook error: ...` tool results, which no `tool_failure` pattern
matches; and the scorer reads only the last 2 MiB of the transcript, so failures and compactions
before that window are invisible. This plan widens the failure matching to the real refusal form
and makes failure and compaction counting cover the whole transcript, with failing tests first.

## Research Insights

**Premise Validation.** No issue is cited by the brief. The one cited artifact is open PR #13545
(branch `feat-one-shot-retro-13415-batch-proposals-13494`): `gh pr view 13545` on 2026-12-05 reports
`state=OPEN, mergeable=MERGEABLE` (the brief said CONFLICTING; that no longer holds), auto-merge not
armed. `collision-precheck.sh 13545` reports #13545 as the only open change naming it; no other
open PR touches `session-retrospective-compound/`, `hooks/stop-hook.sh` or the analyst agent
(`gh pr list --state open -L 200 --json files` filter). The scorer, the tail bound
(`RETROSPECTIVE_MAX_TRANSCRIPT_BYTES`, default 2097152) and the deny pattern
`(?i)\bPreToolUse\b[^\n]{0,512}\bdeny\b` exist on `origin/main` as the brief describes (the deny gap
is already bounded at 512, not `[^\n]*`).

**Incident reproduced (count-only, read-only survey of `~/.claude/projects/*/*.jsonl`, 2026-12-05;
no transcript content printed or stored).** Of the 9 local transcripts holding >= 10 compactions
(35-86 MB), the current scorer prints `SIGNALS_MATCHED: none` on 8 (the ninth fires only
`abandoned_approach`). Each holds 17-85 `is_error:true` tool_result lines and 8-37 hook-refusal
lines. Command: `bash .../triage-session.sh --transcript <f>` per file.

**Hook refusal wire form (measured, 708 top-level transcripts).**

- 1,490 lines carry `hook error: BLOCKED`, 1,632 carry `hook error`. The counted record is a
  `type:"user"` record whose `message.content[]` holds a `tool_result` block with
  `is_error: true` (1,270 of 1,270) and a **string** `content` that begins at line start with
  `PreToolUse:<ToolName> hook error: <message>`. Tool names seen: `Bash` 1,467, `Write` 8,
  `Edit` 4, `Monitor` 2, `CronCreate` 9, one MCP tool (`mcp__<server>__<tool>`, no colon).
- `<message>` starts `BLOCKED:` on 1,169; the other refusal messages start `[background-...`,
  `unparseable`, `Net-issue-...`, `[durable-...`, `Approvals`. All are hook refusals.
- The same text also lands in `api-request-blob` records (308) and a few assistant/text mentions;
  the scorer reads tool results from `type:"user"` records only, so those never count (unchanged).
- Coverage of all 2,189 `is_error:true` tool results: `origin/main` patterns match **3**; #13545's
  patterns match 557; the `PreToolUse:<T> hook error:` class (1,249 in `user` records) is matched
  by neither. The current deny arm needs the word `deny`, which the refusal form never contains.

**Compaction wire form.** Every compaction writes one
`{"type":"system","subtype":"compact_boundary","compactMetadata":{"trigger":"auto",...}}` record
(711 records in 179 files, all `trigger: auto`), paired 1:1 with an `isCompactSummary: true` user
record. The 2 MiB tail saw >= 2 compactions in **0 of 692** transcripts; the whole file: >= 1 in
179, >= 2 in 149, >= 3 in 108, >= 5 in 62, >= 10 in 9. No shipping code counts compactions from a
transcript: `hooks/compaction-state.sh` counts from its own per-window ledger and states "The
transcript is NOT read" (repo research). Learning
`workflow-patterns/2026-09-18-compaction-state-lives-in-the-transcript-not-a-counter-file.md`
names `compact_boundary` as the transcript's own record of each compaction.

**Duplicates.** 0 duplicate `tool_use_id` among 2,195 `is_error` tool results and 0 duplicate record
`uuid`s across all transcripts: a whole-file count needs no dedupe across compaction segments.

**Size and latency (measured on the 86 MB / 37,324-line / 18-compaction transcript, warm cache).**

| Variant | Wall time | Verdict on that file |
|---|---|---|
| Current scorer, 2 MiB tail | 0.09 s | clean (`none`) |
| Current scorer, unbounded (`RETROSPECTIVE_MAX_TRANSCRIPT_BYTES=0`, every line parsed) | 1.31 s | `tool_failure=17` |
| Streaming pass, parse only lines containing `"tool_result"` or `"compact_boundary"` | 0.23-0.40 s (2,393 lines parsed) | 18 compactions, 65 failed calls, 28 hook refusals |
| Same pass on a p95-size (24 MB) transcript | 0.07-0.12 s | 6 compactions, 12 failed calls |
| Adding a case-folded operator_correction prefilter to the pass | 1.15 s | - |
| Same with a case-insensitive bytes regex prefilter | 9.56 s | - |

Size distribution (706 files): p50 0.9 MB, p90 19.7 MB, p95 24.5 MB, p99 42 MB, max 86 MB; 195
exceed the 2 MiB tail. Scripts: scratch only (`calib2.py`, `structpf.py`), not committed.

**Firing rate of `tool_failure` (692 transcripts with tool results).**

| Threshold | main, tail | #13545, tail | #13545 + hook, tail | main, whole | #13545, whole | #13545 + hook, whole |
|---|---|---|---|---|---|---|
| >= 2 | 13 | 39 | 108 | 112 | 160 | 207 |
| >= 3 | 7 | 17 | 71 | 93 | 136 | 185 |
| >= 5 | 3 | 5 | 27 | 57 | 98 | 157 |
| >= 8 | 0 | 0 | 3 | 25 | 53 | 124 |
| >= 10 | 0 | 0 | 0 | 19 | 38 | 102 |
| >= 15 | 0 | 0 | 0 | 4 | 17 | 61 |

Only 3 transcripts hold >= 2 compactions with fewer than 3 whole-file tool failures: the two
signals mostly co-occur.

**Relevant files (verified).**

- `plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh`: header
  "Transcript arm" paragraph; `# 3. Inspect transcript (bounded to tail max_tr_bytes to keep
  Stop-hook latency O(1))`; the record loop `for line in tr_text.split("\n"):`; `tf_patterns`;
  the `tf_hits = sum(` expression; the `if claude_records == 0:` fallback arm.
- `plugins/soleur/hooks/stop-hook.sh` `maybe_trigger_retrospective`: passes only `--transcript`
  and/or `--run-dir` (plus `--live-run` on #13545's tree), discards stderr, `|| true`; runs on every turn end; `hooks.json` sets no
  Stop timeout. On `WARRANTS_DEEP_ANALYSIS: true` it prints one stderr line and blocks the stop only
  under `SOLEUR_RETROSPECTIVE_BLOCK_ON_STOP=1`. `SIGNALS_MATCHED` is passed through, never switched on.
- Other callers (unaffected by signal names): `session-retrospective-compound/SKILL.md` Phase 1
  step 2 (`--run-dir --transcript`), `one-shot/references/run-health-schema.md`
  (`--run-dir --session-state`), `test-fix-loop/SKILL.md` (`--run-dir`).
- Signal documentation that names the signal set: `session-retrospective-compound/SKILL.md`
  "Two-tier trigger" bullet ("five calibrated signals", `tool_failure >= 2` on main; "six" and
  `>= 3` on #13545);
  `agents/engineering/research/session-retrospective-analyst.md` §"Calibrated Warrant Thresholds"
  (its `tool_failure` row already claims "permission/hook denials" are counted, which is false
  today).
- Tests: `session-retrospective-compound/test/proposal-queue.test.sh` is the triage suite
  (`triage_tr`, `has_sig`, `has_fmt` helpers; T8 pins the tail cut; T17/T19h pin `tool_failure`
  counting); ends `[[ "$passes" -eq 76 ]]`. Registered by the `scripts/test-all.sh`
  `SUITE_GLOBS` glob `plugins/soleur/skills/*/test/*.test.sh`; rows in `scripts/suite-durations.tsv`
  (`proposal-queue.test.sh 1539 floor`) and `scripts/suite-shard-legs.tsv`.
- No ADR covers retrospective triage; ADR-227 covers the compaction ledger (SessionStart timing,
  not Stop-time triage, where the file is complete).

**PR #13545 overlap (read with `gh pr diff 13545`).** It edits the same `tool_failure` block: adds
`tool_errors` (one `is_error is True` flag per tool result, `[True]` on the fallback), moves the
exit-code pattern out of `tf_patterns` into `exit_pattern` counted only on an `is_error` result,
raises the default threshold 2 -> 3, adds `--live-run` (the stop hook always passes it) and the
`run_health_unsealed` signal, and grows `proposal-queue.test.sh` by ~390 lines with the pin moving
to `[[ "$passes" -eq 104 && "$fails" -eq 0 ]]`. Its CTO ruling calibrated threshold 3 against the
2 MiB tail (~3% firing).

**Institutional learnings applied.**

- `2026-12-03-a-per-item-count-fix-must-keep-the-fallback-arms-unit.md`: the fallback arm's
  `tool_results` is one whole-text entry; a counting change must name what one item is on each arm.
  The new count pass runs only on the Claude arm; the fallback keeps counting matches.
- `2026-10-22-a-hop-regex-was-quadratic-...md`, `security-issues/2026-09-23-my-redaction-fix-was-quadratic-...md`,
  `2026-10-11-my-tests-pinned-the-helper-and-the-regex-ran-on-the-event-loop-i-never-timed.md`:
  every new pattern is bounded and gets a timing row on one long adversarial line.
- `2026-11-03-fixture-fields-must-match-the-wire-shape-...md`,
  `2026-10-15-i-wrote-the-fixtures-from-my-model-of-the-tool-...md`: fixture records copy the
  measured *shape* above (field names, string content, `is_error: true`), with synthesized values
  only (`cq-test-fixtures-synthesized-only`).
- `2026-07-24-count-vs-floor-guard-single-value-fixtures-cannot-discriminate-operator.md`: pin each
  threshold with a below / at / above trio.
- `workflow-patterns/2026-07-17-source-scan-guard-battery-must-vary-shape-not-just-value.md`: vary
  the refusal shape (tool name, message, `is_error` true/false, string vs list content).
- `2026-09-30-plugin-stop-hooks-run-in-web-sessions-...md`: the Stop hook runs on every turn in
  web sessions too, so per-turn latency is a real budget.

**Property List.**

1. A tool call refused by a PreToolUse hook counts as a failed tool call, whatever the hook's
   message says.
2. A failed tool call counts wherever it sits in the transcript, not only in the last 2 MiB.
3. A session with repeated automatic compactions is reported as not clean, with the compaction
   count named in the rationale.
4. The Stop hook's per-turn cost stays bounded and small on the largest real transcripts.
5. Text a call merely READ (a doc or issue quoting the refusal form) never counts.
6. The non-Claude whole-text fallback and every existing signal keep their behaviour.
7. Properties 1-3 each have a test that fails on the pre-fix scorer; properties 4-6 are pinned by
   control rows that must stay green after the fix (Guard Contract mutations drive them RED).

**Cut List.**

- "Make the scan cover the whole transcript" for every signal -> properties 2, 3 -> covered by a
  whole-file count pass for `tool_failure` and compactions; whole-file `operator_correction` costs
  1.15 s per turn on the largest file and is outside the two named defects (see Ruling table).
- A compaction-count helper shared with `compaction-state.sh` -> property 3 -> that hook counts a
  per-window ledger at SessionStart, a different population and timing (ADR-227); a 6-line
  in-scorer count is the cheaper mechanism.
- A dedupe of tool results by `tool_use_id` -> property 2 -> measured 0 duplicates.
- A `--compaction-threshold` CLI flag -> property 3 -> no caller passes flags (the Stop hook sends
  only `--transcript`/`--run-dir`); the env var `RETROSPECTIVE_COMPACTION_THRESHOLD` is the reachable
  knob (CTO Item 8, plan review).
- A second, tail-only compaction counter for the read-error arm -> property 3 -> the shared
  `score_record()` helper run over the tail lines covers it (CTO Item 10, plan review).
- A tail-plus-whole double-count control row (R12) -> property 2 -> the single helper and single
  Claude-arm feed make the double count structurally absent (plan review).
- A separate `triage-session.test.sh` suite -> property 7 -> `proposal-queue.test.sh` is already
  the triage suite (ruled for #13545, 2026-12-04).

## Research Reconciliation — Brief vs. Codebase

| Brief claim | Reality (2026-12-05) | Plan response |
|---|---|---|
| Deny pattern is `(?i)\bPreToolUse\b[^\n]*\bdeny\b` | It is `[^\n]{0,512}` (bounded since #13467) | Keep the arm unchanged; add a separate hook-refusal pattern |
| PR #13545 is CONFLICTING, not armed | `MERGEABLE`, auto-merge enabled 2026-12-05T18:30:21Z | Rebase onto it after it merges (Phase 0); fallback below |
| "No compaction-count signal may exist yet" | None exists in the scorer; `compaction-state.sh` counts a per-window ledger and never reads the transcript | New `compaction` signal counted from `compact_boundary` records |
| Hook refusals print `hook error: BLOCKED` | The full form is `PreToolUse:<Tool> hook error: <message>`; `BLOCKED:` is one message among six | Match the prefix, not the message |
| The analyst agent says hook denials count (`tool_failure` row) | False today: none of 1,249 refusals match | The new pattern makes the row true; reword it to name the form |

## Problem Statement

`triage-session.sh` decides whether a session warrants a deep retrospective. It runs on every turn
end through the Stop hook and at the start of `soleur:session-retrospective-compound`. Two defects
let a visibly rough session score clean:

1. **Hook refusals are invisible.** A refusal is a failed tool call (`is_error: true`) whose
   content starts `PreToolUse:Bash hook error: BLOCKED: ...`. The only hook arm,
   `PreToolUse ... deny`, needs the word `deny`, which the refusal never carries.
2. **Only the tail is read.** The scorer seeks to the last 2 MiB for Stop-hook latency. 195 of 706
   local transcripts are larger; a multi-compaction session's failures and every compaction
   boundary but (at most) the last sit before that window. The tail saw two or more compactions in
   0 of 692 transcripts.

Measured result: 8 of the 9 local transcripts with ten or more compactions score
`SIGNALS_MATCHED: none` today.

## Proposed Solution

Three changes inside the embedded Python of `triage-session.sh`, built on #13545's `tool_failure`
block (Phase 0):

1. **Hook-refusal pattern.** `hook_pattern = r"(?m)^PreToolUse:[^\s:]{1,128} hook error:"`,
   counted only on an `is_error` result, exactly like #13545's `exit_pattern`. Line-anchored and
   bounded (`{1,128}`, no nested quantifier), so it is linear on a long line. On the non-Claude
   whole-text fallback it joins the `findall` list, as `exit_pattern` does there.
2. **One per-record helper, two feeds.** A single function scores one parsed record; it is the
   only place the `tool_failure` gates and predicate live on the Claude arm. The tail loop's own
   `tool_result` collection is deleted on the Claude arm (the non-Claude fallback keeps its
   whole-text `findall` counting unchanged).

   ```python
   # triage-session.sh, embedded Python (sketch; names are the plan's, not final)
   def score_record(rec):
       """-> (failed_calls, hook_refusals, is_compaction) for one parsed record."""
       if rec.get("type") == "system" and rec.get("subtype") == "compact_boundary":
           return 0, 0, True
       if rec.get("type") != "user":
           return 0, 0, False
       msg = rec.get("message")
       content = msg.get("content") if isinstance(msg, dict) else None
       if isinstance(content, str):
           content = [{"type": "text", "text": content}]
       failed = refusals = 0
       for blk in content if isinstance(content, list) else []:
           if not (isinstance(blk, dict) and blk.get("type") == "tool_result"):
               continue                          # no isSidechain exclusion (tail-loop parity)
           t = block_text(blk.get("content"))
           is_err = blk.get("is_error") is True
           hook = is_err and re.search(hook_pattern, t) is not None
           refusals += hook
           if hook or (is_err and re.search(exit_pattern, t)) or any(re.search(p, t) for p in tf_patterns):
               failed += 1                       # one per tool_result block (#13545 unit, T19d)
       return failed, refusals, False

   def count_lines(lines, prefilter):        # lines are bytes in both feeds
       f = h = c = seen = 0
       for raw in lines:
           if prefilter and b'"tool_result"' not in raw and b'"compact_boundary"' not in raw:
               continue                          # structural prefilter: sound for any spacing
           try:
               rec = json.loads(raw.decode("utf-8", "replace"))   # parity with the tail's decode
           except (ValueError, RecursionError):
               continue                          # a line cut at the size bound, a nesting bomb
           if isinstance(rec, dict):
               seen += rec.get("type") in claude_types or "sessionId" in rec
               a, b, comp = score_record(rec)
               f += a; h += b; c += comp
       return f, h, c, seen                  # seen: Claude records among the parsed lines
   ```

   **Single handle, one size.** The transcript is opened once (`os.open(path, os.O_RDONLY |
   os.O_NOFOLLOW | os.O_NONBLOCK)`, then `os.fstat` with an `S_ISREG` check, then
   `os.fdopen(fd, "rb")`); `fsize` comes from that `fstat`. `O_NONBLOCK` is load-bearing: today's
   `os.path.isfile` precheck keeps a FIFO away from `open()`, and without it a FIFO at the
   transcript path would block `os.open` before `S_ISREG` can refuse it, hanging every turn end
   (precedent: `FILE_FLAGS` in `plugins/soleur/scripts/spec-kit-intake.sh`).
   The tail read (`seek(max(0, fsize - max_tr_bytes))`, read at most up to `fsize`) and the
   whole-file pass (`seek(0)`, iterate lines, stop once `fsize` bytes are consumed) both use that
   handle and that bound, so a file the harness is still appending to cannot make them disagree,
   and today's `os.path.islink`-then-`open()` gap closes. A line cut at the bound fails to parse
   and is skipped, exactly like the tail's cut first line.

   **Which feed runs.** Format detection stays on the tail loop (the pass can parse zero lines on
   a clean transcript), with one widening: when the tail finds no Claude record and
   `fsize > max_tr_bytes` (the tail is a fragment of one long last line), the count pass runs
   anyway and its `seen` total (parsed records whose `type` is in `claude_types` or that carry
   `sessionId`) decides: `seen > 0` selects the Claude arm. `seen` counts only prefiltered lines,
   so a Claude transcript with a fragment tail and no `tool_result`/`compact_boundary` line stays
   `unrecognized`; harmless, because such a file has nothing to count either way. Largest line measured locally is
   1.53 MB, under the 2 MiB tail, so this arm is rare but it is the incident's shape (R16). On Claude JSONL, `count_lines(<handle lines from 0 to fsize>,
   prefilter=True)` supplies `tool_failure`, the refusal count and compactions. On any `OSError`
   mid-stream, the totals are discarded and `count_lines(<tail lines>, prefilter=False)` supplies
   them instead (compactions from the tail, never 0); one stderr line
   `triage-session: warning: whole-transcript count failed (<errno name>); tail counts used` is
   printed and RATIONALE carries the marker `count=tail-only` on both the warrants-true and the
   clean wording (the Stop hook discards stderr). `RETROSPECTIVE_MAX_TRANSCRIPT_BYTES` keeps
   bounding the tail only: format detection, `operator_correction`, `abandoned_approach`; the
   usage text and header say it does not bound `tool_failure` or `compaction`.
3. **`compaction` signal.** Fires when `compactions >= comp_thresh`. Threshold from
   `RETROSPECTIVE_COMPACTION_THRESHOLD`, default 2, passed as a new python argv and validated like
   `tf_thresh` plus `>= 1` (exit 2 otherwise); no CLI flag (CTO Item 8: no caller passes flags).
   Detail: `compactions=<N>>=<T>`, appended right after `tool_failure`'s, so a session with both
   prints `SIGNALS_MATCHED: tool_failure,compaction`. The `tool_failure` detail becomes
   `tool_failures=<N>>=<T>+hook_refusals=<H>` when `H >= 1` (the `+` join of `abandoned_reasons`),
   on the Claude arm only. A non-Claude transcript never raises `compaction`: when
   `transcript_format == "unrecognized"` (tail found no Claude record and the pass's `seen == 0`),
   the pass totals, `hook_refusals` and `compactions` are discarded and the fallback `findall` sum
   alone supplies `tool_failure`. Placement of the marker: ` count=tail-only` is appended to the
   RATIONALE line before its final period.

Measured cost of the pass: 0.23-0.40 s on the largest local transcript (86 MB), 0.07-0.12 s at
p95 size (24 MB), against 0.09 s today; the median transcript (0.9 MB) is unaffected in practice.

**Not changed:** `operator_correction` and `abandoned_approach` stay on the tail (#13584); the
`deny`, `permission.rejected`, `SOLEUR_FLOOR_HALT`, `[FAIL]` arms stay ungated; #13545's threshold
3, `--live-run` and `run_health_unsealed` are untouched; `stop-hook.sh` needs no edit (it passes
`SIGNALS_MATCHED` through).

## Implementation Phases

### Phase 0 — Base on #13545

1. `gh pr view 13545 --json state,mergedAt`. If merged: merge `origin/main` into this branch
   (repo convention) and confirm `tool_errors`, `exit_pattern`, the `live_run` argv slot and the
   `[[ "$passes" -eq 104 && "$fails" -eq 0 ]]` pin are present.
2. If still open (it was `BLOCKED`, auto-merge armed with merge method MERGE on 2026-12-05): stack
   on it — `git fetch origin feat-one-shot-retro-13415-batch-proposals-13494 && git merge
   FETCH_HEAD` — and build on its tree. Do not hand-copy its lines onto `main`: both PRs edit the
   `python3 - ... <<'PY'` argv line, the `sys.argv[1:N]` unpack and the usage line, and the RED
   baseline must use its threshold 3 and its pass pin. Because #13545 merges with a merge commit,
   merging `origin/main` after it lands leaves only this PR's changes in the diff. Mark the PR body
   "stacked on #13545" until then.
3. If #13545 is closed unmerged: revert the stacking merge, rebuild on `origin/main` with an
   `is_error` flag per tool result (CTO fallback), keep main's threshold, record the deviation in
   the PR body.
4. Record the RED baseline (Phase 1) only after this step, against the resulting tree.

### Phase 1 — RED tests (before any scorer edit)

Add the rows in `## Test Scenarios` to `proposal-queue.test.sh` after the last existing triage row,
move the pass pin, and run the suite against the unmodified scorer of the Phase 0 tree:
`bash plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh`.
Expected RED (fails on the pre-fix scorer): R1, R2a, R2b, R5, R6, R7b, R7e, R7f, R8, R11, R13,
R15, R16, R17. Expected control (passes on both trees by design; each exists to drive a Guard Contract
mutation RED after the fix): R2c, R3, R4, R7a, R7c, R7d, R9, R10, R14, R18a, R18b. Paste the RED summary
(row names and pass/fail) into the PR body.

### Phase 2 — Scorer

1. Add `hook_pattern` next to `exit_pattern`; add it to the fallback `findall` list.
2. Hoist `block_text()`, `claude_types` and the pattern definitions (`tf_patterns`,
   `exit_pattern`, `hook_pattern`) out of the `if tr_text.strip():` block; add `score_record()` and
   `count_lines()` as sketched. Delete the tail loop's `tool_results` / `tool_errors` collection
   on the Claude arm (keep `tool_results = [tr_text]`, `tool_errors = [True]` for the fallback),
   so `score_record()` is the only Claude-arm definition of a failed call.
3. Replace the transcript open with the single handle: `os.open(..., O_RDONLY | O_NOFOLLOW |
   O_NONBLOCK)` (an `OSError` here, including `ELOOP` for a symlink, means no transcript: same
   as today's `islink` skip); delete the `os.path.isfile` / `os.path.islink` precheck on the
   transcript (the `if transcript_path and os.path.isfile(transcript_path) and not
   os.path.islink(transcript_path):` line), or R18a/R18b and Guard 1 mutation 11 can never go RED;
   `fstat` + `S_ISREG`, `fsize` from that `fstat`; tail read bounded to `fsize`; the count pass
   iterates the same handle from 0, stopping at `fsize` (track consumed bytes; a final line that
   straddles the bound is cut and skipped).
4. On the Claude arm take `tf_hits`, `hook_refusals`, `compactions` from the pass. On `OSError`
   mid-stream: discard, recompute with `count_lines(<tail lines>, prefilter=False)`, one stderr
   line (`errno.errorcode.get(e.errno, type(e).__name__)`), and `count=tail-only` in RATIONALE on
   both wordings. Print the full stdout contract, exit 0. No test-only seam is added: a mid-stream
   read error on a regular file cannot be produced deterministically from the suite, so this arm
   is a named code-review item (see Sharp Edges); the helper it calls is covered by every row.
5. Add `RETROSPECTIVE_COMPACTION_THRESHOLD` as a new python argv appended after the existing
   ones (on #13545's tree: `argv[9]`, unpack `sys.argv[1:10]`; on a main base: `argv[8]`,
   `sys.argv[1:9]`), parsed inside the existing `int()` try (integer and `>= 1`, else exit 2).
   Also add the `compaction` signal and its detail, and the `hook_refusals` detail. Update the header comment (usage block, "Transcript arm" paragraph, the
   `# 3. Inspect transcript` comment, which no longer claims O(1)) and `-h` text to say
   `RETROSPECTIVE_MAX_TRANSCRIPT_BYTES` bounds only the tail, and to name the new env var.

### Phase 3 — Docs

- `session-retrospective-compound/SKILL.md` "Two-tier trigger" bullet: add `compaction`, say
  `tool_failure` and `compaction` count the whole transcript; take the thresholds from the code's
  defaults on the built tree (`TOOL_FAILURE_THRESHOLD`, `RETROSPECTIVE_COMPACTION_THRESHOLD`), not
  from this plan, and state the signal count from the analyst table.
- `agents/engineering/research/session-retrospective-analyst.md` §"Calibrated Warrant Thresholds":
  reword the `tool_failure` row to name the `PreToolUse:<Tool> hook error:` form and the
  whole-transcript count; add a `compaction` row; update the signal count ("five" on main, "six" on #13545,
  which already edits both docs for `run_health_unsealed` and `tool_failure >= 3`) to include
  `compaction`; state the number from the table.

### Phase 4 — GREEN and measure

1. Suite green; the pass pin matches the row count.
2. Re-run the read-only local survey (counts only) and paste into the PR body: the 9 transcripts
   with >= 10 compactions now fire (`tool_failure` and `compaction`), and the wall time of the new
   scorer on the largest local transcript (`time bash .../triage-session.sh --transcript <f>`),
   both warm and cold (first read of a fresh copy of the file), with the Python version. State
   "per-turn cost ~4 ms/MB of transcript, paid on every turn end". Put the survey script (counts
   only, ~40 lines) in a `<details>` block of the PR body so a reviewer can rerun it.
3. `bash scripts/test-all.sh` scoped run per repo convention; update the
   `scripts/suite-durations.tsv` row for `proposal-queue.test.sh` only if the runner asks for it.

## Files to Edit

- `plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh` — hook pattern,
  `score_record()` / `count_lines()`, single-handle open, `compaction` signal and env var,
  header/usage text.
- `plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh` — rows R1-R18 (no R12),
  pass pin.
- `plugins/soleur/skills/session-retrospective-compound/SKILL.md` — "Two-tier trigger" bullet
  (body only; no `description:` edit, so no skill-description budget check).
- `plugins/soleur/agents/engineering/research/session-retrospective-analyst.md` — signal table (body
  only; no `description:` edit).

## Files to Create

None.

## Open Code-Review Overlap

None (checked `gh issue list --label code-review --state open` bodies for all four paths and
`stop-hook.sh`).

## Technical Considerations

- **Latency (the Stop hook's budget).** The Stop hook runs triage on every turn end with no
  `timeout` in `hooks.json`. Cost grows linearly with transcript size: +0.0-0.3 s per turn on the
  measured range (0.9 MB median to 86 MB maximum). The pass streams in binary mode (`for raw in
  fh`), so memory stays one line deep; it never `read()`s the whole file. The tail read keeps its
  2 MiB bound.
- **Prefilter soundness.** Every counted record contains the literal JSON string `"tool_result"`
  (as a block `type` value) or `"compact_boundary"` (as the `subtype` value), whatever the
  spacing. All gates and patterns then run on the parsed, decoded record, so the case-insensitive
  `deny` arm, list-form content and spaced `"is_error": true` all keep working.
- **Counting unit.** One count per `tool_result` block (#13545's unit; T19d pins it). The
  non-Claude fallback keeps counting matches over its single whole-text entry (learning
  2026-12-03).
- **Monotonic counts.** A whole-file count never shrinks, so a session that fires keeps firing on
  later turn ends. Default effect: the same one stderr line per turn. Under the opt-in
  `SOLEUR_RETROSPECTIVE_BLOCK_ON_STOP=1`, one blocked stop per later turn: tracked in #13585.
- **Rebase order.** #13545 lands first (armed); this PR rebases onto it. The overlap is the
  `tool_failure` block, the usage/header text and the `proposal-queue.test.sh` pass pin.
- **Security.** Input is the operator's own transcript; the new regex is line-anchored and bounded
  (timing row R10). Transcript values never reach RATIONALE except as integers; ledger-derived
  fields are sanitized (#13545); the only other additions are fixed markers (`count=tail-only`).
- **NFRs.** No `nfr-register.md` entry covers plugin hook latency; the measured numbers above are
  the record.

## User-Brand Impact

- **If this lands broken, the user experiences:** either a slower turn end in every Claude Code
  session with the Soleur plugin (the Stop hook waits on triage), or retrospective triage that
  stays silent on rough sessions (today's defect). A crash is invisible: the Stop hook runs triage
  with `2>/dev/null || true`.
- **If this leaks, the user's workflow is exposed via:** nothing new. The scorer reads the
  operator's own local transcript and prints signal names, integer counts, fixed markers
  (`count=tail-only`) and the existing sanitized ledger fields; no transcript text reaches stdout,
  and nothing leaves the machine.
- **Brand-survival threshold:** `none`
- **Threshold decision (challengeable):** local developer tooling with no data egress and a
  failure mode that degrades to today's behaviour; a latency regression would be an aggregate
  annoyance caught by the measured timing in the PR body, not a single-user incident.

`threshold: none, reason: the diff touches only a local plugin triage script, its test suite and two prose docs; no user data path, auth surface or network call.`

## Observability

```yaml
liveness_signal:
  what: "triage-session.sh --discover self-test (run_health clean/fail fixtures) printing ok"
  cadence: "per run of proposal-queue.test.sh (CI and pre-push lane) and on demand"
  alert_target: "CI check failure on the PR / main (proposal-queue.test.sh Case 1)"
  configured_in: "plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh (--discover)"
error_reporting:
  destination: "stderr of the caller; the skill's Phase 1 step 2 shows it, the Stop hook discards it (layer 7: self-hosted CLI, no Sentry)"
  fail_loud: "stderr: triage-session: warning: whole-transcript count failed (<errno name>); tail counts used; stdout RATIONALE: count=tail-only"
failure_modes:
  - mode: "count pass cannot read the transcript (OSError)"
    detection: "count=tail-only in the RATIONALE stdout line (both wordings) plus the stderr warning"
    alert_route: "visible to the operator in the skill run; silent in the Stop hook by design (degrades to pre-fix behaviour)"
  - mode: "hook-refusal form changes upstream (prefix no longer PreToolUse:<Tool> hook error:)"
    detection: "deep retro of a session with refusals reports tool_failure=0; R2 still green on synthesized fixtures"
    alert_route: "session-retrospective-compound proposal queue (pending-operator)"
  - mode: "per-turn latency regression on very large transcripts"
    detection: "RATIONALE unchanged; measured with time bash triage-session.sh --transcript <largest local file> in the PR body"
    alert_route: "PR review; operator notices slow turn ends"
logs:
  where: "none persisted; stdout/stderr of each invocation"
  retention: "per invocation"
discoverability_test:
  command: "bash plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh --discover"
  expected_output: "ok"
```

## Guard Contract

### Guard 1 — whole-transcript tool_failure count

**Property.** Every failed tool call in a Claude JSONL transcript (an `is_error` result starting
`PreToolUse:<Tool> hook error:` or `Exit code N`, or any result carrying an ungated failure
marker) counts exactly once toward `tool_failure`, wherever it sits in the file.

**Assembly.** One chokepoint per arm. Claude arm: `score_record()` (record gates, `block_text()`
decoding, the per-result predicate with `hook_pattern` and `exit_pattern` gated on `is_err` and
`tf_patterns` ungated), reached through `count_lines()` with two feeds: the whole-file stream
(structural prefilter, single handle bounded to `fsize`) and, on `OSError`, the in-memory tail
lines. Upstream of both: format detection (tail records, plus the count pass's `seen` total when
the tail is a fragment), which decides the arm. Fallback arm: the whole-text `findall` sum over
`[exit_pattern, hook_pattern] + tf_patterns`. Two arms, so two sets of rows.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Delete `hook_pattern` from `score_record()` | RED (R1, R2a) |
| 2 | Drop the `is_err` gate on `hook_pattern` | RED (R3) |
| 3 | Remove the `^`/`(?m)` anchor from `hook_pattern` | RED (R4) |
| 4 | Guard's own dispatch: the Claude arm feeds `count_lines()` the tail lines instead of the whole-file stream | RED (R1, R8) |
| 5 | Second member: `score_record()` returns after the first `tool_result` block of a record | RED (R13) |
| 6 | Prefilter keyed on `b'"is_error":true'` instead of the structural tokens | RED (R5, R6) |
| 7 | The count pass seeks to the tail (honours `RETROSPECTIVE_MAX_TRANSCRIPT_BYTES`) | RED (R8, R1) |
| 8 | `hook_pattern` missing from the fallback `findall` list | RED (R11) |
| 9 | Format detection ignores the pass's `seen` total (fragment tail falls back to whole text) | RED (R16) |
| 10 | `json.loads(raw)` on undecoded bytes (invalid UTF-8 line dropped) | RED (R17) |
| 11 | The single open drops `O_NONBLOCK` (FIFO hangs) or `O_NOFOLLOW` (symlink followed) | RED (R18a timeout, R18b fires) |

**Harness rows.** (H1) Make `has_sig` always return 0: the negative rows R2c, R3, R4, R7a go
RED. (H2) Must-PASS non-canonical inputs the contract permits: a refusal with list-form content,
an MCP tool name and a non-`BLOCKED` message counts (R2a, R5); a clean transcript larger than
2 MiB (R14) stays `none`. (H3) The pass pin `[[ "$passes" -eq N ... ]]` moves by exactly the
number of new `pass` calls; a row that stops calling `pass`/`fail` drops the count and reds the
pin.

**Anchor.** The pass pin is a stored count edited in the same diff; it proves the suite ran every
row, not that the rows are right. Row identity is anchored by the Phase 1 RED summary in the PR
body, captured against the pre-fix scorer.

### Guard 2 — compaction signal

**Property.** A Claude JSONL transcript holding at least the threshold number of
`{"type":"system","subtype":"compact_boundary"}` records anywhere in the file raises
`compaction`; nothing else raises it.

**Assembly.** The `"compact_boundary"` prefilter token, `score_record()`'s parsed-record gate
(`type == "system"` and `subtype == "compact_boundary"`), the same two feeds as Guard 1,
threshold resolution (`RETROSPECTIVE_COMPACTION_THRESHOLD`, default 2, integer `>= 1`), the
signal append, and the fallback arm, which must never raise it.

**Mutation matrix:**

| # | Mutation | Expected |
|---|---|---|
| 1 | Count the byte token without the parsed-record gate | RED (R7d structural decoys) |
| 2 | `>` instead of `>=` | RED (R7b at threshold) |
| 3 | Guard's own dispatch: compactions taken from the tail feed only | RED (R1, R7e) |
| 4 | Second member: a boolean "seen a boundary" instead of a count | RED (R7b: two boundaries) |
| 5 | Raise `compaction` on the non-Claude fallback | RED (R9) |
| 6 | Ignore `RETROSPECTIVE_COMPACTION_THRESHOLD` | RED (R7c) |
| 7 | Accept a threshold below 1 | RED (R7f) |

**Harness rows.** (H1) as Guard 1 (R7a below-threshold goes RED). (H2) Must-PASS: a boundary record
with extra `compactMetadata` keys and spaced JSON counts (R7b).

## Domain Review

**Domains relevant:** Engineering

### Engineering

**Status:** reviewed
**Assessment:** `soleur:engineering:cto` ruled the eight technical forks recorded in
`knowledge-base/project/specs/feat-one-shot-retro-triage-hook-blocked-full-transcript/decision-challenges.md`
(pattern scope, whole-file scope, compaction signal and threshold, firing-rate calibration,
composition with #13545, prefilter and detection, read-error degradation, `isSidechain` parity).
Risk recorded: monotonic counts under the opt-in block mode (#13585). No other domain is touched:
no UI, copy, pricing, legal surface, data egress or infrastructure.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "Find the triage scorer (session-retrospective-compound skill / session-retro triage scripts)" [brief] | Research Insights, Relevant files | mapped |
| 2 | "widen the deny/error matching to cover the \"hook error: BLOCKED\" form (and verify against real transcript lines)" [brief] | Proposed Solution 1; Research Insights hook wire form; R2-R5 | mapped |
| 3 | "make the scan cover the whole transcript, or at least count compactions and errors across all segments, rather than the tail only" [brief] | Proposed Solution 2-3 (count pass, `compaction`); text signals stay on tail (#13584) | mapped |
| 4 | "Add failing tests first: a synthesized transcript fixture with hook-BLOCKED refusals and errors before the tail must score not-clean." [brief] | Phase 1; R1 | mapped |
| 5 | "measure on a real large transcript under ~/.claude/projects/*/ to justify the choice" [parent context] | Research Insights latency table; Phase 4 step 2 | mapped |
| 6 | "Verify the real wire form of a hook refusal in real transcripts ... report counts and the JSON shape" [parent context] | Research Insights hook wire form | mapped |
| 7 | "design this change so it composes with it ... note in the plan which PR rebases on which" [parent context] | Phase 0; Technical Considerations (rebase order) | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `hook_pattern` (all `PreToolUse:<T> hook error:` messages, `is_error` gated) | "widen the deny/error matching to cover the \"hook error: BLOCKED\" form" | asked |
| whole-file count pass (`score_record()` / `count_lines()`) | "make the scan cover the whole transcript, or at least count compactions and errors across all segments" | asked |
| `compaction` signal + env var | "count compactions ... across all segments" | asked |
| `hook_refusals=<H>` in the `tool_failure` detail | — | inferred — justification: names the new population in RATIONALE so a reviewer can see refusals were counted; one integer, no new signal |
| OSError degradation line | — | inferred — justification: the count pass adds a whole-file read that can fail mid-stream; CTO ruled the failure arm (Items 7, 10) |
| Analyst/SKILL.md doc rows | — | inferred — justification: they list signal names and already mis-state hook-denial coverage; a new signal name must appear there |
| Tracking issues #13584, #13585 | — | inferred — justification: deferral tracking for the descoped text signals and the CTO-recorded block-mode risk |

### Split Assessment

- Subsystems touched: 2 — `plugins/soleur/skills/session-retrospective-compound/`, `plugins/soleur/agents/`
- Planned files: 4 | Estimated changed lines: ~350 (scorer ~80, tests ~250, docs ~20)
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Acceptance Criteria

- [ ] Phase 0 recorded in the PR body: #13545's state at work start and which base was used.
- [ ] Every row in `## Test Scenarios` (R1-R18, no R12) exists in `proposal-queue.test.sh`, and the Phase 1 RED summary (run against the
      pre-fix scorer in the tree) shows exactly the Phase 1 RED list failing; it is pasted in the PR body.
- [ ] `bash plugins/soleur/skills/session-retrospective-compound/test/proposal-queue.test.sh` exits 0
      with the pass pin moved to the new total.
- [ ] `triage-session.sh` contains `hook_pattern` gated on `is_err`; one `score_record()` that both
      feeds call (`git grep -c 'def score_record' <script>` prints 1 and the Claude arm has no
      other `tool_result` collection); a single `O_NOFOLLOW | O_NONBLOCK` open whose `fstat` size bounds both the
      tail read and the pass; the `compaction` signal with `RETROSPECTIVE_COMPACTION_THRESHOLD`
      (default 2, `>= 1`); the `OSError` warning line and `count=tail-only` marker; the header and
      `-h` text name the env var and say `RETROSPECTIVE_MAX_TRANSCRIPT_BYTES` bounds only the tail;
      the `# 3. Inspect transcript` comment no longer claims O(1).
- [ ] `SKILL.md` "Two-tier trigger" bullet and the analyst signal table name `compaction` and the
      `PreToolUse:<Tool> hook error:` form; the stated signal count matches the table rows.
- [ ] PR body carries the measured table: the 9 local transcripts with >= 10 compactions now print
      both `tool_failure` and `compaction`, and the new scorer's wall time on the largest local
      transcript (counts and timings only; no transcript content).
- [ ] `bash plugins/soleur/skills/session-retrospective-compound/scripts/triage-session.sh --discover` prints `ok`.
- [ ] PR body references #13584 and #13585 (not `Closes`).

## Test Scenarios

All rows are `unit` layer, in `proposal-queue.test.sh`, with synthesized fixtures that copy the
measured record *shape* only (`toolu_fixture*` ids, `fixture` text, no real content). Claude rows
use the existing `triage_tr` / `has_sig` / `has_fmt` helpers. Every `tool_failure` row runs as
`env -u RETROSPECTIVE_TOOL_FAILURE_THRESHOLD ... --tool-failure-threshold 3` (the #13545 Case 5
form), so no row depends on the base's default. Padding is many assistant records under 4 KiB
each with neutral text (`fixture padding <n>`), never one large record and never a correction
phrase. Large fixtures are written by one `python3 -c` into `$TMP` (no committed fixture file).

- **R1 (incident).** > 2 MiB file: 15 `is_error: true` results `PreToolUse:Bash hook error:
  BLOCKED: fixture refusal <n>`, two `is_error: true` results `Exit code 1\nfixture failure`, and
  10 `compact_boundary` system records, then > 2.1 MiB of padding (default tail bound). Expect
  `WARRANTS_DEEP_ANALYSIS: true`, exactly `SIGNALS_MATCHED: tool_failure,compaction`, RATIONALE
  contains `tool_failures=17>=3+hook_refusals=15` and `compactions=10>=2`.
- **R2a / R2b / R2c (shapes and threshold).** a: three refusals `PreToolUse:Bash ... BLOCKED:`,
  `PreToolUse:Write ... [background-fixture]`, `PreToolUse:mcp__fixture__tool ... unparseable`
  (all `is_error: true`) fire at threshold 3; b: the first two fire at `--tool-failure-threshold 2`;
  c (control): the first two do not fire at threshold 3.
- **R3 (control).** Three results quoting the refusal form with `is_error: false` and three with no
  `is_error` key (a document a Read returned): no `tool_failure`.
- **R4 (control).** Three `is_error: true` results with the form mid-line only: no `tool_failure`.
- **R5.** Spaced JSON (`"type": "tool_result"`, `"is_error": true`) with list-form content
  `[{"type":"text","text":"PreToolUse:Edit hook error: BLOCKED: fixture"}]`, three records: fires.
- **R6.** Three results with no `is_error` key whose content starts `[FAIL] fixture` (ungated arm),
  followed by > 4 KiB padding, under `RETROSPECTIVE_MAX_TRANSCRIPT_BYTES=4096`: fires.
- **R7a-f (compaction).** a (control): 1 boundary -> no `compaction`; b: 2 boundaries, one with
  spaced JSON and extra `compactMetadata` keys -> fires; c (control): 2 boundaries with
  `RETROSPECTIVE_COMPACTION_THRESHOLD=3` -> no; d (control): structural decoys where the token is a
  real JSON value — `{"type":"system","subtype":"informational","content":"compact_boundary"}` and
  `{"type":"user","subtype":"compact_boundary","message":{"role":"user","content":"fixture"}}` —
  plus 1 real boundary -> no; e: 2 boundaries then > 4 KiB padding under
  `RETROSPECTIVE_MAX_TRANSCRIPT_BYTES=4096` -> fires; f: `RETROSPECTIVE_COMPACTION_THRESHOLD=0` and
  `=abc` each exit 2.
- **R8 (before the tail).** Three refusals, then > 4 KiB padding, under
  `RETROSPECTIVE_MAX_TRANSCRIPT_BYTES=4096`: fires (the pass ignores the tail bound).
- **R9 (control).** Plain-text (non-Claude) transcript with two lines `compact boundary
  subtype=compact_boundary` that do not start with `{`: `has_fmt`, no `compaction`.
- **R10 (smoke).** One `is_error: true` result whose content is `PreToolUse:` plus 200,000
  non-space characters and no ` hook error:`, under `timeout -k 2 20`: rc 0, no `tool_failure`
  (mirrors T19g; a smoke row, not a regex-blowup guard — the anchored pattern is linear).
- **R11 (fallback).** Plain-text transcript with three lines starting `PreToolUse:Bash hook error:
  BLOCKED:`: `has_fmt` and `tool_failure` (the fallback counts matches).
- **R13 (second member).** Three user records each holding two `tool_result` blocks, the first
  clean, the second a refusal: fires at threshold 3.
- **R14 (control, must-PASS).** A clean Claude transcript > 2 MiB (padding plus two
  `is_error: false` results): `SIGNALS_MATCHED: none`, no `TRANSCRIPT_FORMAT`.
- **R15 (sidechain parity).** Three refusals in `isSidechain: true` user records: fires.
- **R16 (fragment tail).** Three refusals, then one final assistant record longer than 4096 bytes,
  under `RETROSPECTIVE_MAX_TRANSCRIPT_BYTES=4096` (the tail holds only a fragment): fires, no
  `TRANSCRIPT_FORMAT` line.
- **R17 (undecodable bytes).** Three refusals whose content carries one invalid UTF-8 byte
  (written with `printf '\xff'`): fires.

- **R18 (control, open guard).** a: `--transcript` names a FIFO (`mkfifo "$TMP/fifo"`, no writer),
  run under `timeout -k 2 10`: rc 0 (not 124), `SIGNALS_MATCHED: none`, no `TRANSCRIPT_FORMAT`;
  b: `--transcript` names a symlink to an R1-shaped fixture: same `none` result (the leaf symlink
  is refused, as today). Both pass on the pre-fix scorer (`isfile`/`islink` precheck) and go RED
  if the single open drops `O_NONBLOCK` (a hangs) or `O_NOFOLLOW` (b fires).

Not tested (named code-review item): the `OSError` arm of the count pass (no deterministic way to
fail a mid-stream read on a regular file without a test-only seam in the shipped script); the
helper it calls is exercised by every row above.

## Dependencies & Risks

- **#13545 not merged at work start** — Phase 0 steps 2-3; the conflict is confined to the
  `tool_failure` block, header/usage text and the pass pin.
- **Firing rate rises from ~3% to ~27% of local sessions** (threshold 3, whole file) — intended
  per CTO Item 4; the default path costs one stderr line per turn. Would flip on deep-run
  precision data.
- **Upstream wire-form change** (Claude Code renames the refusal prefix) — R2 stays green on
  synthesized fixtures; detection is the deep retro, listed under Observability.
- **Very large transcripts** (beyond the measured 86 MB) — cost is linear (~4 ms/MB measured);
  no cap is added; a cap would reintroduce the tail blind spot.
- **Maximum regex input.** The patterns run on one decoded `tool_result` content at a time; its
  size is bounded by one JSONL line. Longest `tool_result` line in the 20 largest local
  transcripts: 920,990 bytes. Every pattern is line-anchored or has a bounded gap (`{1,128}`,
  `{0,512}`), so cost is linear in that size; R10 (200k-character token) and the existing T19g
  (~660k characters) pin it under `timeout 20`. No pre-regex slice is added: `[FAIL]` and
  `Exit code` lines can sit anywhere in a long result, and a slice would hide them.
- **Precedent diff: the guarded open (deepen-plan 4.4).** The repo's canonical read-only guarded
  open is `spec-kit-intake.sh`:

  | | `spec-kit-intake.sh` (`FILE_FLAGS`, regular-file read) | this plan |
  |---|---|---|
  | flags | `O_RDONLY \| O_NOFOLLOW \| O_NONBLOCK` | same |
  | type check | `os.fstat(fd)` then `stat.S_ISREG(st.st_mode)` | same |
  | size | `st.st_size` from that `fstat`, capped at `CAP` | `fsize` from that `fstat`; tail capped at `max_tr_bytes`, pass bounded at `fsize` |
  | `dir_fd` walk per component | yes (it must refuse a symlinked parent) | no: the transcript path comes from the harness, and today's `islink` check covers only the leaf too |
  | refusal | prints a reason, exit 1 | silent: no transcript, full stdout contract, exit 0 (Stop hook contract) |

  Divergence on the parent walk is deliberate and matches today's leaf-only check.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits the
  threshold will fail `deepen-plan` Phase 4.6. Fill it before requesting deepen-plan or `soleur:work`.
- The OSError degradation arm is untested by design: review must confirm (a) partial totals are
  discarded, never mixed with tail counts, (b) exactly one stderr line, (c) stdout contract printed
  and exit 0.
- Run Phase 1 RED against the pre-fix scorer **in the tree** (learning 2026-12-03), never a
  relocated copy; after the #13545 rebase, re-run RED because the base changed.
- The pass pin moves twice if #13545 lands mid-work (its +28 rows, then these); recount from
  `pass` calls, never add the two deltas by hand.
- A non-integer or `< 1` `RETROSPECTIVE_COMPACTION_THRESHOLD` exits 2 with empty stdout, which the
  Stop hook swallows (`2>/dev/null || true`), so a typo silences every signal for that session.
  This matches the existing `RETROSPECTIVE_TOOL_FAILURE_THRESHOLD` behaviour (CTO Item 8); do not
  silently default it in this PR.
- The non-Claude whole-text fallback counts per pattern, so one plain-text line matching both
  `hook_pattern` and the `deny` arm counts twice there; that is the fallback's existing unit
  (learning 2026-12-03), not a Claude-arm defect. `hook_refusals` is reported on the Claude arm
  only.
- Both reads go through one `O_NOFOLLOW | O_NONBLOCK` handle bounded to the `fstat` size: a reviewer seeing two
  `open()` calls on the transcript, or a tail read to EOF, has found a regression of CTO Item 10.

## Addendum — 2026-12-05 (review of PR #13581)

The 10-seat review changed four things this plan specified. The plan text above is left as written; the rulings are in `decision-challenges.md` § Review re-rulings.

- **Bad compaction threshold:** a bad `RETROSPECTIVE_COMPACTION_THRESHOLD` now warns and uses 2 instead of exiting 2. The earlier lines that say "exit 2" are superseded, and R7f was rewritten to match.
- **Hook-refusal detail:** it is spelled `tool_failures=<N>>=<T>(of_which_hook_refusals=<H>)`, so R1 now asserts `tool_failures=17>=3(of_which_hook_refusals=15)`.
- **Format on a fragment tail:** decided by the file's first line, not by a Claude-record count inside the pass.
- **Embedded Python:** runs with `-I`.

New rows R16b, R16c, R16d, R21, R22, R23, R24 and R7g take the pass-count pin to 139.

## Addendum 2 — 2026-12-05 (fix round 1 of PR #13581)

Correction to the addendum above: the first fix commit added R16e as well, so the pin went from 131 to 140, not 139.

The fix round (9 seats) brought these changes:
- **One format rule.** The file's first record decides whether it is a Claude transcript, and the tail's complete lines must not be mostly text.
- **Thresholds and byte bound.** Every one warns and falls back to its default instead of exiting.
- **Deny arm.** A `deny` guard and a tempered gap keep it fast.

New or split rows: R7g gains an `abc` case, plus R7h, R16f, R16g (blank line and BOM), R16h, R16i, and R23a/R23b. The pin goes from 140 to 146.
