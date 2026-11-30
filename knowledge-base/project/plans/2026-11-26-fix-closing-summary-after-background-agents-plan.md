---
title: "fix: end a run with a closing summary after background agents finish"
date: 2026-11-26
slug: fix-closing-summary-after-background-agents
branch: fix2-closing-summary-after-bg-agents
issue: ISSUE_PENDING
closes: ISSUE_PENDING
type: bug
lane: single-domain
brand_survival_threshold: none
---

# fix: end a run with a closing summary after background agents finish

## Overview

When a turn pauses for background agents and those agents later finish, the turn the
completion wakes can end with no new readable text. The operator's last readable message
then still says the run is paused, even though the work was done and committed. A second,
related defect: the end-of-turn hook that refuses unkept promises also blocks turns that only
answered a question or gave an estimate, which pushes the model to append a needless
`Paused:` or `Blocked:` line. This plan extends the existing Stop hook
`plugins/soleur/hooks/unkept-promise-hook.sh` rather than adding a new one.

Issue: pending (filed by the coordinator; body at the run scratchpad `issues/2.md`). PR body
reference: `Closes #ISSUE_PENDING (item 2)`.

## Research Insights

### Premise Validation

- Cited issue #11382 (`gh issue view 11382`): OPEN, "closing hook judges the labelled sentence
  only and ships one cue (PR 11254)". It governs the repo-local
  `.claude/hooks/pre-closing-technical-fork-gate.sh`, not the plugin hook this plan edits. Held.
  Consistency obligations taken from it: judge only the labelled final sentence when reading a
  `Paused:`/`Blocked:` label, and widen vocabulary only on a measured miss.
- Collision pre-check (`plugins/soleur/scripts/collision-precheck.sh 11382`): `gh pr list`
  could not run (read-only proxy); the three foreign `test-all.sh` processes belong to the
  sibling worktree `fix2-brainstorm-roadmap-report-only` (a different item's test gate), not a
  duplicate of this work.
- Cited files exist on `origin/main`: `plugins/soleur/hooks/stop-hook.sh`,
  `plugins/soleur/hooks/unkept-promise-hook.sh`, `plugins/soleur/test/unkept-promise-hook.test.sh`,
  `plugins/soleur/test/ralph-loop.test.sh` (pins `stop-hook.sh` REMINDER byte-exactly as
  `RB3_REMINDER`).
- ADR corpus: ADR-084 (2026-10-26 addendum, B3/B3c) defines the ralph-loop REMINDER and records
  that "Reminder efficacy is unverified"; ADR-093 records that the web runtime disables
  `unkept-promise-hook.sh` via `SOLEUR_DISABLE_UNKEPT_PROMISE_HOOK=1`; ADR-178 places shared
  bash primitives consumed by plugin code inside `plugins/soleur/`, so the plugin hook cannot
  source `.claude/hooks/lib/*` (where the only other transcript reader's helpers live).

### Measured evidence (local transcripts, read-only; Claude Code 2.1.332)

Command used (one transcript per run, read-only):
`tail -c 4194304 <transcript.jsonl> | jq -R -r -f bg.jq | awk '<reduce>'`, with `bg.jq` the
program that became `BG_JQ` in the hook. Results on the two local transcripts that contain
notifications: 11 launches with 1 reported (10 item agents still running), and 3 launches with 1
reported.

- Record shapes in real transcripts of this harness:
  - operator prompt: `type=user`, `origin.kind=human`; a prompt typed mid-turn arrives as
    `type=attachment`, `attachment.type=queued_command`, `attachment.commandMode=prompt`;
  - turn end: `type=system`, `subtype=stop_hook_summary` then `subtype=turn_duration`
    (both are written after the Stop hooks of that turn ran);
  - background task notification: `type=user`, `origin.kind=task-notification`
    (`origin.producer=session-task`), `message.content` a string of `<task-notification>` blocks;
    mid-turn delivery: `type=attachment`, `queued_command`, `commandMode=task-notification`,
    `attachment.prompt` a string;
  - each block: `<task-id>`, `<status>completed|failed|killed|stopped</status>` in the header,
    then `<summary>`, `<note>`, `<result>`, `<usage>`;
  - an INTERIM agent notification carries `<status>completed</status>` but the summary
    `Agent "..." is waiting on its own background work` (the agent is not done);
  - background agent launch: a tool-result `type=user` record with
    `toolUseResult.status=async_launched` and `toolUseResult.agentId`, which equals the
    notification's `<task-id>`;
  - Stop-hook feedback injected after a block is `type=user`, `isMeta=true`.
  - Sequence observed around a woken turn: `E:stop E:turn U:task-notification A:text E:stop E:turn`.
- Not measurable under this run's constraints: the exact `last_assistant_message` of a woken turn
  that wrote no text (empty, or the previous turn's text carried over). Capturing it needs a live
  session with a payload-logging Stop hook; `claude -p` and settings edits are out of bounds here.
  The design is therefore robust to both readings (D7).
- Measured false positive of the promise arm (a real closing, operator had asked a question):
  the closing sentence "After you set it, I'll check again and file and push straight away."
  was blocked; the forced follow-up was "Blocked: filing issues and pushing branches need you to
  update the GitHub token on the host as described above." `CONDITIONAL_RE` has `once you`,
  `when you`, `if you` but not `after you`.
- Cost: the jq pass over the 4 MiB tail of a 3.6 MB transcript runs in about 0.05 s.

### Relevant files

- `plugins/soleur/hooks/unkept-promise-hook.sh`: owns "how a turn may end" and the
  `Paused:`/`Blocked:` vocabulary; loop safety via `stop_hook_active`; arms: parked-deliverable,
  label exit, question exit, promise arm (`PROMISE_RE`, `GERUND_RE`, `CONDITIONAL_RE`,
  `PENDING_RE`).
- `plugins/soleur/hooks/stop-hook.sh`: ralph-loop driver; exits before reading stdin unless a
  loop is active; appends the constant `REMINDER` to every in-loop block reason.
- `.claude/hooks/monitor-supersede-guard.sh`: the repo's other transcript reader; documents the
  same record shapes and the block-by-block header rule. Repo-local; not sourceable from the
  plugin (ADR-178).
- `plugins/soleur/test/unkept-promise-hook.test.sh`: both-direction rows, SUT-written execution
  trace floor, literal floors checked by `scripts/guard-vacuity-floor.test.sh`.
- `scripts/lib/test-affected-paths.sh` `AFFECTED_PLUGINS_SOLEUR_TEST_UNKEPT_PROMISE_HOOK_TEST_SH_PATHS`
  selects the suite on a hook or suite edit.
- `plugins/soleur/README.md`: the only prose describing this hook (its web opt-out paragraph);
  not edited (plan review cut the README paragraph; the hook header documents every arm).
- No skill prose tells the model to write a closing summary after background agents finish
  (grep for `task-notification`, `background agents finish`, `closing summary` over skills and
  agents: one unrelated hit in `work/SKILL.md` about verifying a background bash died).

### Institutional learnings applied

- `knowledge-base/project/learnings/2026-10-11-a-plain-word-escape-hatch-needs-an-empty-label-exclusion.md`:
  label anchored to the final sentence, colon required, empty labels excluded. Reused, not changed.
- `knowledge-base/project/learnings/2026-11-03-a-pause-label-the-hook-offers-becomes-a-parking-lot-for-agent-owned-steps.md`:
  a label exit invites parking; a carried-over pause on agents that have all reported is the same
  class (a pause on work that is no longer running), and the summary reason offers `Paused:` only
  for an agent that is still running.
- `knowledge-base/project/learnings/2026-09-30-plugin-stop-hooks-run-in-web-sessions-and-a-strip-wider-than-its-producer-is-a-defect.md`
  and ADR-093: the web opt-out stays first; the new arm inherits it.
- `knowledge-base/project/learnings/2026-10-22-a-closed-world-recogniser-in-a-fail-open-hook-and-a-depth-bound-that-did-not-bound-work.md`
  and `knowledge-base/project/learnings/2026-09-21-every-gate-this-pr-added-failed-open-on-the-input-it-could-not-measure.md`:
  the transcript arm fails open on input it cannot measure; this is stated as a residual. It is
  also why the predicate is structural rather than a closed vocabulary over free text (D5).
- `knowledge-base/project/learnings/2026-07-16-a-mutation-battery-only-covers-what-you-mutate.md`,
  `knowledge-base/project/learnings/2026-10-12-the-closing-message-was-the-third-carrier-the-rule-had-no-reader-for.md`:
  every new allow/deny term is pinned by its own row; each fail-open branch gets a row.
- `knowledge-base/project/learnings/2026-10-26-a-label-escape-hid-a-hand-off-the-hook-had-no-phrase-for-and-the-prefilter-never-read.md`:
  `reason` is model-visible, `systemMessage` is user-visible; instructions go in `reason`.

### Functional overlap (community registries)

No registry entry detects finished background-task notifications and requires a closing summary.
Nearest: Stop hooks that keep a session going or check "done" claims (herald, andon). Nothing
installed; nothing copied.

### Property List

1. P1: A turn woken by launched background agents finishing (a final notification for a launched
   agent arrived after the previous turn ended, and the operator has not spoken since) does not
   end with no new readable text: neither an empty message nor the previous turn's message
   carried over.
2. P2: The one exception is a carried-over `Paused:`/`Blocked:` line while a launched agent is
   still out: that pause is still true.
3. P3: A turn that only answered a question or gave a hypothetical estimate is not blocked by the
   promise arm when its future step depends on the operator (the measured `after you` miss) or is
   stated in the conditional mood (`would/could take|need|cost|require`) with no first-person
   commitment; and the promise arm's block reason tells an answer/estimate turn not to add a
   `Paused:`/`Blocked:` line.
4. P4: Any problem reading the transcript fails open; the hook still blocks at most once per
   stop chain.
5. P5: A deterministic test shows P1 to P3 in both directions with transcript fixtures.

### Cut List

- New Stop hook file -> P1 -> cut; `unkept-promise-hook.sh` already owns how a turn ends and the
  `Paused:` vocabulary.
- On-disk state or a per-session counter -> P4 -> cut; `stop_hook_active` already bounds the chain.
- Shared transcript-parsing library -> P1 -> cut; the only other parser is repo-local
  (`monitor-supersede-guard.sh`) and ADR-178 forbids the plugin sourcing it.
- Keyword facets (`done` / `left` / `where` regexes) over the final message -> P1 -> cut (advisor
  consult); the facets live in the block reason instead (D5).
- Stale-pause rule with a "waiting on agents" vocabulary -> P1 -> cut (plan review: DHH,
  simplicity); the reported symptom is the carried-over case, which the no-new-text test catches
  without a vocabulary; a freshly worded stale pause has no measured miss (#11382 discipline).
- `as soon as you`, `until you` -> P3 -> cut (plan review: DHH, simplicity, CTO); only `after you`
  has a measured miss.
- Duration/number terms and bare `would|could|might` in the estimate arm -> P3 -> cut (plan
  review: Kieran measured five real promises they let through).
- README paragraph -> no property -> cut (simplicity); the hook header documents every arm.
- Behaviour change in `stop-hook.sh` -> P1 -> cut; see D3 (Ruled by CTO agent).

## Decisions (made without the operator)

- D1. The closing-summary arm lives in `unkept-promise-hook.sh`. Reason: it already owns the end
  of a turn and the `Paused:` label; a separate hook would duplicate the label logic and run
  against the same Stop event.
- D2. Detection reads `transcript_path` with the record shapes measured above and fails open on
  any doubt. Reason: the Stop payload carries no field that says "background work finished";
  the transcript is the only source, and `monitor-supersede-guard.sh` already relies on the same
  shapes. A parity row in the suite keeps the two readers' selector literals in step.
  [Amended in review, 2026-11-27: only the `<task-notification>` block shapes are shared; the
  launch, turn-end, prompt and assistant-text shapes are measured in this hook alone. Parity is now
  byte-equality of the shared `blocks` and `header` defs plus comment-stripped selector code forms
  (D11).]
- D3 (Ruled by CTO agent). `stop-hook.sh` is not changed. Reason: inside a ralph loop every Stop is
  blocked and the prompt re-fed; the byte-pinned REMINDER (ADR-084 B3c) has unverified efficacy
  and no in-loop silent end has been measured. The hook header's residual names the in-loop blind
  spot (every later Stop of a chain carries `stop_hook_active=true`) and the loop's own silent
  exits (the 50-iteration cap and the stale-state timeout end with a stderr line only). Dissent
  recorded by the CTO: one-shot Step 8 governs labels and questions, not summary content, so a
  measured in-loop silent end would flip this ruling.
- D4. The false positive is fixed by vocabulary backed by the measured miss (`after you`, with a
  word boundary so "after your review" is not included) plus a conditional-mood allow arm
  (`would|could` + `take|need|cost|require`) that never applies when the sentence also carries a
  first-person commitment (`PROMISE_RE`). Reason: consistent with #11382 (widen only on a measured
  miss; judge per sentence); every broader estimate term let a real promise through.
- D5. The predicate is STRUCTURAL (advisor consult, accepted): block a woken turn that wrote no new
  text. A non-empty closing is not graded; the done / left / where facets are taught in the block
  reason. Reason: a closed vocabulary over free text blocks real summaries phrased another way and
  passes keyword soup; the reported defect is the absence of any new readable text.
- D6. Trigger narrowed to launched agents (advisor consult, accepted): a final notification counts
  only when its task-id matches an `async_launched` agent in the read window, and only when no
  operator prompt arrived after the last turn end. Background shells, monitors, `stopped` orphans,
  interim notifications and blocks with unknown ids never trigger.
- D7 (Ruled by CTO agent, with conditions). "No new text" needs two signals to agree: the
  transcript shows no assistant text after the last turn end, AND the payload's
  `last_assistant_message` is empty after fence stripping or equals (trimmed) the last assistant
  text before that turn end. Reason: the payload of a text-less woken turn could not be captured
  in this run (no `claude -p`, no settings edits), and it is not measured whether the current
  turn's text is in the transcript before the Stop hook runs (timestamps suggest it is: the text
  record precedes the hook summary by about 60 ms). Requiring both signals means neither unmeasured
  behaviour can cause a false block; the cost is a rare miss when the payload joins text blocks
  differently from the transcript (fail open). The trace records `nonew=empty|carried`. The CTO's
  second condition, a follow-up that captures a real payload from a live session and pins it as a
  fixture, is listed under Follow-ups for the coordinator to file (the token cannot create issues).
  [Amended in review, 2026-11-27, Ruled by CTO agent on the test-design seat's dissent: every
  counted finished-agent notification also resets `newtext` and sets `prev` to the last
  assistant text before it, so "new text" means text written after the LAST finished-agent
  notification. Without it, a pause written before a mid-turn notification passed as a closing:
  the reported defect. The trace prints `SOLEUR_BG_NONEW kind=empty|carried`.]
- D10 (Ruled by CTO agent, review). Record the precedent as ADR-331 ("a transcript-shape reader may
  block only where a shape change fails open"), with a one-line pointer in
  `monitor-supersede-guard.sh`; no separate off-switch for the arm (the web opt-out already
  covers it, and it blocks at most once per chain). The ordinal is provisional until merge.
- D11 (Ruled by CTO agent, review). Keep the two transcript readers separate (they differ by
  design: terminal status set, event bodies, queue-operation records); pin the shared defs
  byte-equal and list the intended differences in the suite.
- D12 (review). `hooks.json` gives this Stop hook `"timeout": 10`, like the other guards there;
  the hook fails open, and after the linear-trim fix the measured worst case is about 1 s.
- D8. Declined sharp-edges suggestions: a source-text census of every `exit` in the hook, and a
  per-regex "grep exit status is not 2" row. Reason: with one call site placed before every exit
  the census is moot, and a source-text census rots with unrelated edits; each new regex is pinned
  by a behavioural BLOCK/ALLOW twin that goes red if it stops compiling.
- D9. A cheap pre-filter skips the jq pass when the 4 MiB tail holds no `async_launched` record
  (Kieran): sessions that never launched a background agent pay one `grep -c`.

## Implementation Phases

### Phase 1: tests first (RED)

Add transcript-fixture rows to `plugins/soleur/test/unkept-promise-hook.test.sh` (see Test
Scenarios). The fixture directory is created with `mktemp -d` and removed by the suite's EXIT
trap. Run the suite and confirm the new BLOCK rows fail before the hook changes.

### Phase 2: the closing-summary arm (`unkept-promise-hook.sh`)

1. `bg_state`, run once:
   - read `.transcript_path` (string); require a regular readable file; pre-filter: the 4 MiB
     tail must contain `async_launched` (`grep -c -F`, never `grep -q` on a pipe);
   - one `jq -R -r` program (`BG_JQ`) turns each record into tokens: `P` (operator prompt), `E`
     (turn end), `A <base64 trimmed text>` (assistant text), `L <agentId>` (agent launch),
     `F <task-id>` (a block whose header status is completed|failed|killed|stopped, not interim),
     `T <task-id>` (header status completed|failed|killed, not interim);
   - the header is the block text before `<summary>`, `<result>`, `<event>`, `<note>`, `<usage>`;
   - `awk` reduces: on `E` remember the last `A` as `prev`, reset `woke`, `spoke`, `newtext`; `P`
     sets `spoke`; `A` sets `newtext`; `T <id>` sets `woke` only when `<id>` was launched earlier
     in the window; output `woken = woke && !spoke`, `newtext`, launched count, outstanding count
     (launched ids with no `F`), `prev`;
   - with `SOLEUR_HOOK_TRACE` set, print
     `SOLEUR_BG_STATE woken=W launched=N outstanding=M newtext=X` to stderr.
2. `bg_gate`, called ONCE, right after `last_assistant_message` is read and before any exit arm:
   - pass unless woken and `newtext=0`;
   - `empty`: the payload has no prose after fence stripping -> block;
   - `carried`: the trimmed payload equals `prev` -> block, unless an agent is still outstanding
     and the payload's last line is a `Paused:`/`Blocked:` label (P2);
   - otherwise pass (the payload carries text the transcript does not show; trust it);
   - trace `SOLEUR_BG_NONEW kind=empty|carried` when it blocks.
3. `bg_block`: prints `decision: block` with `BG_REASON` (what was done, what is left, where the
   results are; `Paused:` only for an agent you launched that is still running) and
   `systemMessage` "unkept-promise-hook: background agents finished with no closing summary".
4. Header: a `THE CLOSING-SUMMARY ARM` section and residuals 8 to 10 (in-loop blindness and the
   loop's own silent exits; undocumented record shapes, the 4 MiB window and the harness version
   2.1.332; a non-empty closing is not graded and a join mismatch fails open).

### Phase 3: the false-positive narrowing (`unkept-promise-hook.sh`)

1. `CONDITIONAL_RE` gains `after you\b`.
2. New per-sentence allow arm after the conditional and pending arms: `HYPOTHETICAL_RE`
   (`\b(would|could) (take|need|cost|require)\b`) allows the sentence only when `PROMISE_RE` does
   not match it (a gerund sentence in the conditional mood, "Implementing all ten would take about
   two days.", is allowed; "I'll implement it; it would take two days." still blocks).
3. The promise `REASON` gains one paragraph: if the turn only answered a question or gave an
   estimate, do not add a `Paused:`/`Blocked:` line.

## Files to Edit

- `plugins/soleur/hooks/unkept-promise-hook.sh` (mode stays 100755)
- `plugins/soleur/test/unkept-promise-hook.test.sh`

## Files to Create

- `knowledge-base/project/plans/2026-11-26-fix-closing-summary-after-background-agents-plan.md`
- `knowledge-base/project/specs/fix2-closing-summary-after-bg-agents/tasks.md`

## Open Code-Review Overlap

None. Checked 2026-11-26 with `gh api -X GET search/issues` (`is:open label:code-review`)
for `unkept-promise-hook`, `stop-hook.sh` and `plugins/soleur/README.md`: zero results each.

## User-Brand Impact

**If this lands broken, the user experiences:** either a run that ends silently after its
background agents finish (the defect persists), or one extra forced turn asking for a summary
when the run had already ended correctly.

**If this leaks, the user's data / workflow / money is exposed via:** nothing new. The hook reads
the session transcript the harness already wrote on the same machine, emits only fixed text, and
writes nothing.

**Brand-survival threshold:** none

- threshold: none, reason: an operator-CLI Stop hook that reads a local transcript and blocks a
  turn at most once; it touches no credentials, user data, payments or production surfaces.

## Guard Contract

### Guard 1 — closing-summary arm

**Property.** A turn woken by launched background agents finishing cannot end (on its first Stop)
with no new text, except a carried-over pause while an agent is still out.

**Assembly.** One call site, `bg_gate`, placed after `stop_hook_active` and the
`last_assistant_message` read and BEFORE every exit arm (empty message, no sentences, parked,
label, question, promise, fall-through), so no exit can skip it. One detection chokepoint,
`bg_state`, reading five record families (operator prompts and queued prompts, turn ends,
assistant text, launch tool results, notifications in user records and in queued-command
attachments).

**Mutation matrix.**

| # | Mutation | Expected red row |
|---|---|---|
| M1 | `bg_state` returns without reading the transcript (own dispatch) | S1 BLOCK, and the `SOLEUR_BG_STATE` column of every transcript ALLOW row |
| M2 | move the `bg_gate` call below the label exit | S2b "carried-over off-vocabulary Paused: line" BLOCK |
| M3 | drop the `carried` comparison | S2 BLOCK |
| M4 | read the status from the whole block instead of the header | S10 ALLOW |
| M5 | treat interim agent notifications as finished | S7 ALLOW |
| M6 | treat `stopped` as a trigger | S8 ALLOW |
| M7 | ignore the attachment (`queued_command`) notification shape | S9 BLOCK |
| M8 | drop the outstanding-agent exemption for a carried pause | S5 ALLOW |
| M9 | count only the first launch (a second agent after a compliant first) | S5 ALLOW (outstanding would read 0) |
| M10 | `T` accepted without a matching launch | S16 ALLOW |
| M11 | queued prompt attachment not read as `P` | S11 ALLOW |
| M12 | block on `newtext=0` alone (drop the payload agreement) | S3c "payload has new text the transcript lacks" ALLOW |
| M13 | pre-filter inverted or reading the wrong token | S1 BLOCK |

**Harness rows.** (a) A fixture helper that never sets `transcript_path` turns S1 to ALLOW and
drops every `SOLEUR_BG_STATE` value, so the suite goes red. (b) Must-PASS inputs that are not the
canonical: a summary in any wording; a terse new closing; a pause on CI; the operator spoke; a
missing transcript; a non-JSON transcript. (c) The summary block's `.reason` is asserted to carry
"what was done", "what is left", "where the results are" and "Paused:".

**Anchor.** The floors are literal thresholds in the suite and the guard-vacuity meta-suite
(`scripts/guard-vacuity-floor.test.sh`) mutates them; a weakening must edit the hook, the rows and
the floors in one visible diff, reviewed by `soleur:review`.

### Guard 2 — promise-arm narrowing (allow direction)

**Property.** A sentence whose future action waits on the operator (`after you`), or a
conditional-mood estimate with no first-person commitment, does not fire the promise arm; every
other existing BLOCK row still blocks.

**Assembly.** The per-sentence loop over `CLOSING` in the promise arm: `CONDITIONAL_RE`,
`PENDING_RE`, the new `HYPOTHETICAL_RE` arm, then `PROMISE_RE`/`GERUND_RE`.

**Mutation matrix.**

| # | Mutation | Expected red row |
|---|---|---|
| N1 | remove `after you` | the measured real closing ALLOW |
| N2 | drop the `\b` after `after you` | "I'll merge it after your review." BLOCK |
| N3 | remove the `PROMISE_RE` veto in the hypothetical arm | "I'll implement it; it would take two days." BLOCK |
| N4 | remove the hypothetical arm | "Implementing all ten would take about two days." ALLOW |
| N5 | widen the arm to bare modals or durations | Kieran's five promise rows BLOCK |

**Harness rows.** The existing 81 rows stay; each hypothetical ALLOW row has a BLOCK twin.

## Acceptance Criteria

- [ ] AC1: A transcript fixture of a turn paused for two launched background agents, followed by
  both completion notifications and a final message with no new text (empty, or the previous
  turn's message carried over), makes the hook print `decision: block`; its `.reason` contains
  "what was done", "what is left", "where the results are" and "Paused:".
- [ ] AC2: The same fixture with a final message that summarises the work passes (no output, rc 0)
  and the trace shows `woken=1`.
- [ ] AC3: Must-PASS rows, each asserting its `SOLEUR_BG_STATE` value where a transcript exists:
  operator spoke after the notification; interim agent notification; carried-over pause with an
  agent outstanding; `stopped` notification; unknown task-id; payload text the transcript lacks;
  missing or non-JSON transcript; `stop_hook_active=true`.
- [ ] AC4: A carried-over `Paused:` line whose wording names no agents blocks once every agent has
  reported (the reported symptom).
- [ ] AC5: The measured false positive ("After you set it, I'll check again ...") and the
  conditional-mood estimate pass; their twins and Kieran's five promise sentences still block.
- [ ] AC6: Every pre-existing row keeps its verdict:
  `git diff -U0 origin/main...HEAD -- plugins/soleur/test/unkept-promise-hook.test.sh | grep -E '^-' | grep -vE '^--- ' | grep -vE 'MIN_(SUT_RUNS|INVOCATIONS|EXPECT_ROWS|ASSERTIONS)=|trap '`
  prints nothing.
- [ ] AC7: `bash scripts/guard-vacuity-floor.test.sh` passes with the edited suite.
- [ ] AC8: `git ls-files -s plugins/soleur/hooks/unkept-promise-hook.sh` reports mode `100755`.
- [ ] AC9: The affected test gate (`bash scripts/test-all.sh`, default affected mode) passes.

## Domain Review

**Domains relevant:** none

No cross-domain implications detected — infrastructure/tooling change (an operator-CLI Stop hook
and its test).

## Observability

Skipped by rule: the edited files are under `plugins/soleur/hooks/` and `plugins/soleur/test/`,
not under the code paths Phase 2.9 lists, and no infrastructure surface is added. The arm's own
signal is its `systemMessage` (user-visible in the session) and the harness's
`stop_hook_summary` transcript record.

## Test Scenarios

Transcript fixtures are synthesized JSONL written by the suite into a `mktemp -d` directory
removed by the EXIT trap (synthetic ids `a000000000000000N`, no real paths or names). Base
fixture: an operator prompt, two agent launches, the turn "Paused: waiting for the two agents.",
a turn end.

1. S1: both notifications arrive, final message empty -> BLOCK (`nonew=empty`).
2. S1b: final message only a fenced block -> BLOCK.
3. S2: previous turn "Spawned both agents; I will report back when they finish.", both arrive,
   the payload carries that same text -> BLOCK (`nonew=carried`).
4. S2b: the carried-over text is an off-vocabulary pause ("Paused: the two review agents have not
   reported yet.") and both reported -> BLOCK.
5. S3: both arrive, a summary is written (assistant record after the notification) -> ALLOW.
6. S3c: the payload has new text but the transcript has no assistant record after the notification
   yet -> ALLOW.
7. S5: only the first agent reported, the carried pause is "Paused: waiting for the two agents."
   -> ALLOW (`outstanding=1`).
8. S6: operator prompt after the notification -> ALLOW (`woken=0`).
9. S7: interim notification only -> ALLOW. S8: `stopped` notification only -> ALLOW.
10. S9: mid-turn attachment notification -> BLOCK.
11. S10: `completed` only inside `<result>`, header status `running` -> ALLOW.
12. S11: queued operator prompt attachment after the notification -> ALLOW.
13. S12: missing transcript file, non-JSON transcript, no `transcript_path`, no `async_launched`
    in the tail -> ALLOW.
14. S13: `stop_hook_active=true` on S1 -> ALLOW.
15. S15: a woken turn that wrote a promise -> the promise arm's block, its own systemMessage.
16. S16: a completed notification whose task-id was never launched -> ALLOW.
17. S17: turn end written as `stop_hook_summary` only, and as `turn_duration` only -> BLOCK.
18. S18: a transcript larger than 4194304 bytes, the run in the tail -> BLOCK; launches before the
    cut -> ALLOW (fail quiet).
19. S19: summary block payload: reason carries the facet lines and `Paused:`, no markup, distinct
    systemMessage, rc 0.
20. Parity: both transcript readers name the selector literals `"task-notification"`,
    `"queued_command"` and `commandMode`.
21. False-positive rows (AC5), their twins, and the promise reason's new paragraph.

## Scope Check

### Ask Mapping

| # | User ask (verbatim) | Plan item | Status |
|---|---------------------|-----------|--------|
| 1 | "When a run ends after background agents complete, the final message summarises what was done, what is left, and where the results are." [issue] | Phase 2, Guard 1, AC1-AC4 | mapped |
| 2 | "`plugins/soleur/hooks/stop-hook.sh` and `plugins/soleur/hooks/unkept-promise-hook.sh` already handle related shapes (\"Paused:\", unkept promises): extend them, do not duplicate them." [issue] | Phase 2-3 in `unkept-promise-hook.sh`; D3 (Ruled by CTO agent) rules out a `stop-hook.sh` change | mapped |
| 3 | "A test shows that a run which pauses for background agents and then finishes ends with a summary." [issue] | Phase 1, S1-S5, AC1-AC2 | mapped |
| 4 | "the Stop hook forcing a \"Paused:\" line after a message that was only an estimate/answer (no commitment)" [brief] | Phase 3, Guard 2, AC5 | mapped |
| 5 | "stay consistent with it" (#11382) [brief] | D4; vocabulary widened only on the measured miss | mapped |

### Plan-Item Provenance

| Plan item | User words cited (verbatim quote) | Verdict |
|-----------|-----------------------------------|---------|
| `unkept-promise-hook.sh` closing-summary arm | asks 1-2 | asked |
| carried-over pause handling (P1, P2) | "A run's last visible message was \"Paused: waiting for the two agents…\"" | asked |
| promise-arm narrowing | ask 4 | asked |
| test rows | ask 3 | asked |

### Split Assessment

- Subsystems touched: 1 — `plugins/soleur/` (hook, test)
- Planned files: 2 edited, 2 created | Estimated changed lines: ~350
- Thresholds: >= 4 subsystem roots OR > 25 planned files OR > 800 estimated lines
- Recommendation: single PR

## Follow-ups (for the coordinator to file; the token cannot create issues)

- Capture a real Stop payload from a woken turn that wrote no text (a payload-logging Stop hook in a
  live session) and pin it as a fixture; if the payload is always empty, the `carried` comparison
  can be deleted (D7 condition, Ruled by CTO agent). Trigger: next session where the operator can
  run a live capture. User-visible consequence if skipped: none beyond the documented residual.

## Plan Review

Panel: DHH, Kieran, code-simplicity (eng), CTO (devex, named panel). All findings were
engineering findings classed Mechanical and applied; no Taste or User-Challenge item arose (the
README cut removes an item the plan had inferred, not operator-requested scope), so
`decision-challenges.md` was not written. Applied: one early call site (DHH, simplicity, Kieran);
stale-pause vocabulary cut (DHH, simplicity); estimate arm narrowed to conditional mood without a
first-person commitment (Kieran, CTO, DHH); only `after you` added (all three); README paragraph
cut (simplicity); `Paused:` offered in the summary reason only for a still-running agent (CTO);
transcript-reader parity row and the harness version in the header (CTO); `async_launched`
pre-filter (Kieran); residuals 8-10 and corrected forgery wording (Kieran). DHH's "use the
transcript alone" was adopted as one of two required signals rather than the only one (D7).

## Code Review (2026-11-27)

Panel at c7ed8f5b5 (tier none, class code; report-only seats): git-history, pattern-recognition,
architecture, security, code-quality, performance, test-design, structural enumeration; the
shellcheck receipt came from the scan gate (`ok engine=shellcheck files=2`). All findings were
pr-introduced and fixed inline in `5d16f81aa`, `a680f0800`, `d7084419f`:

- The conditional-mood arm let gerund announcements through ("Implementing ... now, which would
  take a minute.", a regression against `main`): now `^<gerund> [^;,:]* (would|could) (take|need|
  cost|require)` with the `PROMISE_RE` veto pinned by a row (3 seats).
- Forged notification blocks with a newline in the id injected reduction tokens (wake or hide):
  every id is held to `[A-Za-z0-9_-]+` (security).
- The trim regex was quadratic (34 s on one 100k-space run, past the hook timeout): linear trim,
  pinned by a timed row (security, performance).
- The carried-pause exemption judged the last LINE with a copied regex and no no-op exclusion, from
  an 8000-byte tail that could cut a fence: `is_stop_mark` on the final sentence of the whole
  message (pattern, architecture, code-quality).
- Parity rows were bare tokens satisfied by comments, and the comments over-claimed shared shapes:
  byte-equal defs + code forms; wording corrected (pattern, architecture, test-design).
- The harness accepted two JSON documents (a gate falling through to the promise arm read as one
  block): one-document check, `kind` asserted, carried-promise row (test-design).
- Missing fixtures: a woken turn that only ran tools; header-less statuses in `<result>`/`<note>`;
  compaction summary; legacy string prompt; trimming; old launch before the cut; `scanned=` in the
  trace (test-design).
- Stale pause after a mid-turn notification (D7 amended, Ruled by CTO agent); SendMessage resumes
  count as running again (structural enumeration).
- Residual 8/9/10 wording; residual intro; test file mode restored to 100755.
- Declined with reason: extracting a shared jq library (D11); removing the `|| exit 0` before
  `exit 0` (it is the hook's existing convention); a second pre-filter rewrite beyond the
  single awk pass.

Mutation battery after the fixes: 32 rows (`mutate2.py`), control green, file restored by hash;
the one survivor (N3) was a fixture gap, fixed by a new row.

Affected gate (`gate-or-skip.sh`, 284 of 773 selected): 274/792 passed, rc=1. Every red suite
(`cloudflare-readonly`, `destructive-command-guard-hook`, `destructive-command-guard-mutation`,
`operator-ack-guard`, `operator-script`, `launch-check/issues-guards`,
`hook-suite-dep-unresolved`) fails identically on a detached `origin/main` checkout in this
sandbox; `test-scratch-residue` passes on both when isolated (a contention red); the
`plugins/soleur` bun suite and `.github/scripts/test/run-all.sh` fail on sandbox-environment
causes (`hostname` missing, the opencode guard test sharing the destructive-command-guard
failure). That gate ran before the review commit, which also touched `hooks.json`,
`monitor-supersede-guard.sh` and the ADR directory (the selection grew from 284 to 327 suites);
the final-tree gate run at ship covers those.

## Sharp Edges

- A plan whose `## User-Brand Impact` section is empty, contains only placeholder text, or omits
  the threshold will fail `deepen-plan` Phase 4.6.
- The suite's floors are literals placed immediately above their own `if` (guard-vacuity slices
  them); re-measure from a green run, never from an expectation.
- Keep the hook's file mode 100755 (an earlier attempt on another branch dropped it to 644).
- `grep -q` reading a pipe under `pipefail` can report a match as a miss on large input; use
  `grep -c` or here-strings of bounded text, as the hook already does.
- Agent-written result text can forge a whole `<task-notification>` block (closing tag, then a new
  header). A forged block wakes the arm only if it names an id that was really launched in the
  window; the residual is written in the hook header.
