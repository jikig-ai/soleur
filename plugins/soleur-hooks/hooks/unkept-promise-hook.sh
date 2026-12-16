#!/usr/bin/env bash

# Stop hook: refuse a turn that ENDS on a promise it did not keep.
#
# THE DEFECT
# ----------
# A turn ends with a sentence naming the next action -- "implementing now",
# "I'll run those next" -- and the action never runs. The operator has to ask
# "why did you stop". Measured 2026-09-07: five times in one session, three of
# them inside the turns building this hook.
#
# Prose already covers it and already failed: `review/SKILL.md` section 6 names
# the shape exactly, and was read and violated repeatedly in the session it
# governs. This repo's record is that every hook exists BECAUSE a rule failed.
#
# Why a Stop hook: every other enforcement here fires on a tool call. This
# failure is the ABSENCE of one, and nothing observed the moment a turn ends.
#
# It matters more for users than for the author. The operator caught it because
# they can read pipeline state; a non-technical user gets a confident summary,
# nothing red, and a half-finished task.
#
# LOOP SAFETY -- `stop_hook_active`, not a counter
# ------------------------------------------------
# The runtime sets `stop_hook_active: true` on a stop that a hook already
# blocked. Honouring it means this hook blocks at most ONCE per stop-chain, so
# it can never wedge a session and needs no persistence.
#
# An earlier revision kept a per-session counter on disk instead, and justified
# it with a comment claiming the runtime "force-stops after 3 successive Stop
# blocks". Corrected twice, so both errors are recorded: the number was wrong
# (the shipped runtime uses CLAUDE_CODE_STOP_HOOK_BLOCK_CAP ?? 8), and the
# follow-up claim that the mechanism was UNSOURCED was also wrong -- it exists,
# and `stop-hook.sh`'s HARD_CAP=50 counts ralph-loop ITERATIONS, so it never
# contradicted it. The accurate statement: the runtime caps consecutive Stop
# blocks at 8, and `stop_hook_active` is the tighter per-chain bound, which is
# what makes a local counter redundant. The counter is still deleted, but on the
# real reason rather than an invented one -- it produced every defect this hook
# has had (correlated fixtures, cross-run state leakage, a symlink-followable
# state directory, and a hardlink-truncation primitive that survived its own
# ownership check).

# SCOPING -- the sentence, not a byte window
# ------------------------------------------
# The allow arms are tested against THE SAME SENTENCE as the promise. An earlier
# revision scanned a 700-byte tail for both, so a courtesy closer anywhere in
# the window vetoed a promise anywhere else in it: appending "Let me know if you
# want it different." to any of the three real instances made the hook ALLOW
# them. A guard that stops working when the turn is polite is inert in practice.
#
# VOCABULARY -- a sentence-initial `Paused:` / `Blocked:` label
# -------------------------------------------------------------
#   Paused: <what you are waiting on>.
#   Blocked: <what is blocking>.
# Plain prose, readable wherever it is shown, so nothing needs stripping. It
# replaced a literal `<stop>OPERATOR-GATE: ...</stop>` tag that users read as raw
# markup; the legacy tag is not honoured (a model still emitting it is blocked
# once, then released by `stop_hook_active`).
#
# Matching is anchored to the start of the FINAL sentence and needs the colon, so
# "the deploy was blocked by CI" or "Blocked PRs are listed below" buy nothing.
# A label with no content ("Blocked: none.") is a status line, not a declaration,
# and does not count (STOP_NOOP_RE). The reason must be ONE sentence: a pause
# sentence followed by a promise sentence is a promise.
#
# Deliberately NOT the marker one-shot owns:
# ONE_SHOT_DONE_MARKER (lib/workflow-fidelity.ts) is bound to "PR merged,
# release green, postmerge verified", and stop-hook.sh treats a match as a
# ralph-loop completion and DELETES the loop state. An earlier revision offered
# that marker as this hook's escape hatch, which would have taught the model to
# forge the pipeline's completion token on a turn that had just been blocked,
# and could kill a live loop. This hook owns `Paused:`/`Blocked:` and nothing else.
#
# KNOWN RESIDUALS -- this guard is NARROWER than the property it names
# -------------------------------------------------------------------
# Stated here rather than implied away, because a guard that reads complete is
# more dangerous than one whose limits are written down. A structural
# enumeration (2026-09-07) established residuals 0-6; residual 7 is a 2026-09-30
# scope decision, not part of that enumeration; residuals 8-10 belong to the
# 2026-11-26 closing-summary arm:
#
#   0. THE PARKED ARM IS NARROWER THAN ITS NAME, in ways measured by a structural
#      enumeration (2026-09-17) rather than guessed. It catches only a turn that
#      VOLUNTEERS the sentinel and phrases the parking inside a closed vocabulary:
#        * omitting the label is a complete defence, and a parked turn has
#          no other reason to emit one (it makes no promise);
#        * off-vocabulary parking escapes -- `the merge is yours`, `awaiting
#          approval`, `merge when you have a moment`, `the ball is in your court`;
#        * `PARKED_AUTH_RE` is polarity-blind, so "Nothing destructive here" in the
#          label's own sentence buys an exit;
#        * five or more sentences after the label evict it from CLOSING, as does a
#          fenced block, an unterminated fence, and a >8 kB message whose tail
#          starts inside a fence (the awk toggle then reads the CLOSING fence as an
#          opening one);
#        * `stop_hook_active` means restating the parked sentence once clears it;
#        * `SubagentStop` is unregistered, so a sub-agent parking its deliverable
#          on the parent is unobserved;
#        * `review seats` / `review agents` is removed before PARKED_RE (the
#          session's own wait), so "awaiting review seats and review" escapes.
#      None is closable by widening the regex -- the assembly reads ONE STRING and
#      never consults gh, git or pipeline state, so it cannot see that a PR is open.
#      Written down because a guard that reads complete is worse than one whose
#      limits are stated.
#
#   1. VOCABULARY. The predicate is a regex over a closed set of phrasings.
#      "We'll ...", "Going to ...", "Next: ...", "The plan is to ...",
#      "On to the ...", and any gerund outside GERUND_RE evade it. Broadened
#      below to the highest-frequency forms; NOT complete, and cannot be.
#   2. EVENT COVERAGE. `Stop` does not fire on user interrupt or on an API
#      error (that is `StopFailure`, unregistered here), and subagent turns end
#      on `SubagentStop` (also unregistered). A promise made in a subagent's
#      final message is unobserved.
#   3. INSTALLATION. .claude/settings.json registers no Stop hook, so this
#      repo's own sessions are covered only via the plugin.
#   4. ONE BLOCK PER CHAIN. `stop_hook_active` means a determined turn can
#      restate the promise on the next stop and proceed. That is deliberate --
#      the alternative is a hook that can wedge a session.
#   5. TAG QUESTION. A message ending in '?' is treated as waiting on an
#      answer, so "Implementing now. Reasonable?" buys an exit. The inverse --
#      blocking a genuine question -- pushes the model past information it
#      needs, which is the worse failure.
#   6. SELF-DISARM. A turn whose FINAL sentence starts `Paused:` or `Blocked:`
#      satisfies the escape hatch whether or not it is a real declaration, because
#      a label a person writes unprompted is the price of not showing them markup.
#      Empty labels (`Blocked: none.`) are excluded; a populated one still counts.
#      The LABEL POSITION prefix (below) tells a model whose label is not last how
#      to end on it, which widens nothing: moving it last was always enough. It
#      reads the same sentence split, so a label wrapped or broken by "e.g. " is
#      called "not the final sentence" (a pre-existing split limit, not a new arm).
#   7. WEB SESSIONS OPT OUT. This hook is operator-CLI vocabulary: its block reason
#      instructs the model in words a chat user must never see, and the web runtime
#      loads it anyway (see WEB RUNTIME OPT-OUT below). Accepted trade-off: the
#      header above says the guard matters more for non-technical users, but in the
#      web Concierge the old tag vocabulary leaked `<stop>OPERATOR-GATE` over the
#      user's question list (a block turn still replaces the reply there).
#      The unkept-promise duty is therefore currently UNOWNED in web: no Concierge
#      prompt carries an end-of-turn follow-through rule. That gap is tracked in
#      #9289 (which also covers the non-Stop plugin hooks); it is not closed here.
#   8. THE CLOSING-SUMMARY ARM IS BLIND INSIDE A RALPH LOOP (2026-11-26, ruled by the CTO
#      agent). stop-hook.sh blocks every Stop while a loop is active, so every later Stop
#      of that chain carries stop_hook_active=true and this hook exits before the arm.
#      The loop also ends silently on its own: every one of its termination paths (the
#      iteration caps, the stale-state timeout, a dead owner, corrupted state, and stuck,
#      repetition and similarity detection) prints one stderr line and nothing the operator
#      reads. stop-hook.sh is left unchanged (its REMINDER is byte-pinned, ADR-084 B3c); a
#      measured silent end inside a loop reopens that ruling.
#   9. THE ARM READS AN UNDOCUMENTED FILE FORMAT (ADR-334: a transcript-shape reader may
#      block only where a shape change fails OPEN, which it does here: no L or T reads as
#      not-woken). Measured on Claude Code 2.1.332; the plugin's engines floor is 2.1.139,
#      unmeasured. Only the last 4 MiB is read, so an agent launched before that cut never
#      wakes a turn. Agent-written result text that forges a whole notification block
#      (a closing tag, then a new header) can name a REAL launched id: it can then wake a
#      turn, or hide that agent's real report. Ids are held to [A-Za-z0-9_-]+, so it cannot
#      inject token lines. Also unmodelled, all failing toward ALLOW: a local slash command
#      reads as the operator speaking; a prompt still queued at Stop is not read; an API
#      error that writes no turn end merges two turns; the harness's synthetic API-error
#      text counts as new text; agents launched from a sub-agent's own transcript never
#      wake this one. The path is checked as a regular file and then read (a swap to a
#      FIFO in between hangs until the hook timeout; the harness owns that path). The
#      suite's parity rows pin the notification defs this reader shares with
#      monitor-supersede-guard.sh as byte-equal, and name the intended differences.
#  10. A NON-EMPTY CLOSING IS NOT GRADED. The arm blocks a woken turn that wrote no new
#      text after the last finished-agent notification; "Done." passes. A carried-over
#      message is matched by trimmed equality with the transcript's last assistant text,
#      so a payload that joins text blocks differently fails open. A stale pause written
#      AFTER every notification ("Paused: waiting on the agents." once all reported) passes
#      too: it has no measured miss, and #11382 widens only on one.
#
# What it DOES buy: the common case, which is a plain closing sentence naming
# the next action. Measured against the five real 2026-09-07 instances, it
# catches the three that were plain prose.

set -uo pipefail

# SUT-WRITTEN EXECUTION MARKER (test-only, opt-in via an env var production never
# sets). The suite's coverage floor counted lines its OWN harness appended before
# spawning anything, so it measured the harness and not the subject: one line --
# `expect() { EXPECT_ROWS=$((EXPECT_ROWS+1)); echo x >> "$LOG"; pass "$2"; }` --
# satisfied all three floors at once and printed their exact green-run values with
# the hook never spawned for any parked row.
#
# EMITTED TO STDERR, NOT WRITTEN TO A PATH. A path operand here is flagged by the
# P1b guard (fixture-relative-assert) as "not provably absolute": the value comes
# from the environment, and a `case /*)` at the use site is invisible to a scanner
# that reasons about BINDING. Recording it in that guard's baseline would have
# banked a real hazard -- a hook runs from whatever CWD the session is in, so a
# relative value would append into an arbitrary working tree. fd 2 is not a path,
# so the hazard does not exist rather than being accepted. stdout stays reserved
# for the block protocol; the harness counts this marker from captured stderr, so
# a harness that never spawns the hook still counts zero.
[ -n "${SOLEUR_HOOK_TRACE:-}" ] && printf 'SOLEUR_HOOK_RAN\n' >&2

# WEB RUNTIME OPT-OUT. The web Concierge loads this plugin's hooks.json through the
# SDK plugin binding, so this operator-CLI guard ran against end users: its block
# reason told the model to write `<stop>OPERATOR-GATE: ...</stop>`, which replaced
# a CRM question list in the chat bubble. The platform sets this variable in
# `buildAgentEnv` (apps/web-platform/server/agent-env.ts); it also works as an
# operator kill switch, mirroring SOLEUR_DISABLE_COMPACTION_HOOKS. Its position is
# load-bearing in ONE direction: it must sit AFTER the trace marker above (the suite
# counts executions through that stderr line, so an opted-out spawn is still counted
# as a run — moving it above the marker trips the floor). Its position relative to the
# jq fail-open below is behaviourally equivalent (both exit 0 silently), so it sits
# first only to keep an opted-out session independent of jq.
[[ "${SOLEUR_DISABLE_UNKEPT_PROMISE_HOOK:-0}" == "1" ]] && exit 0


# Fail OPEN on every infrastructure problem: this must never be the reason a
# session cannot end.
command -v jq >/dev/null 2>&1 || exit 0
HOOK_INPUT=$(cat 2>/dev/null) || exit 0
[[ -n "$HOOK_INPUT" ]] || exit 0

# Already blocked once in this stop-chain -- do not block again.
ACTIVE=$(printf '%s' "$HOOK_INPUT" | jq -r '.stop_hook_active // false' 2>/dev/null) || exit 0
[[ "$ACTIVE" == "true" ]] && exit 0

LAST_MSG=$(printf '%s' "$HOOK_INPUT" | jq -r '.last_assistant_message // ""' 2>/dev/null) || exit 0

# THE CLOSING-SUMMARY ARM (2026-11-26)
# ------------------------------------
# THE DEFECT: a turn ended "Paused: waiting for the two agents". The agents then
# finished, their work was committed, and the turn their completion woke ended with no
# new readable text. The operator's last readable message still said the run was paused.
#
# WHY HERE: this hook already owns how a turn may end and the Paused: vocabulary the
# pause was written in. No one skill owns the turn after a background agent finishes
# (agents are spawned from every skill and from none), and stop-hook.sh acts only inside
# a ralph loop, where every Stop is blocked anyway (residual 8).
#
# THE PREDICATE IS STRUCTURAL, NOT A VOCABULARY. It blocks a WOKEN turn that wrote NO NEW
# TEXT. It does not grade a non-empty closing: a keyword test for "done / left / where"
# would block real summaries phrased another way and pass keyword soup, so those three
# facets are taught in the block reason instead (residual 10).
#
# WOKEN, read from `transcript_path`. The Stop payload says nothing about background work;
# the transcript does. Record shapes, measured on real transcripts of this harness (Claude
# Code 2.1.332). Only the <task-notification> block shapes are shared with
# .claude/hooks/monitor-supersede-guard.sh; every other shape below is measured here alone:
#   P  operator prompt  type=user, origin.kind=human; a prompt typed mid-turn,
#                       type=attachment, attachment.type=queued_command,
#                       commandMode=prompt; or (older runtimes) a non-meta, non-compact
#                       user record whose content is a plain string with no notification
#   E  turn ended       type=system, subtype stop_hook_summary or turn_duration. Both
#                       are written AFTER the Stop hooks of that turn, so the current
#                       turn's own end is never in the file while this runs
#   A  assistant text   type=assistant, the text blocks of message.content
#   L  agent launched   a tool result whose toolUseResult.status is async_launched; its
#                       agentId is the <task-id> of that agent's notifications
#   R  agent resumed    a tool result carrying toolUseResult.resumedAgentId (SendMessage):
#                       the agent is running again, so its earlier report no longer counts
#   F  agent reported   a <task-notification> block (in a type=user record with
#                       origin.kind=task-notification, or an attachment queued_command
#                       with commandMode=task-notification) whose HEADER status is
#                       completed, failed, killed or stopped, and whose summary is not
#                       the interim "is waiting on its own background work"
#   T  agent finished   the same, status completed, failed or killed only (measured:
#                       stopped is the resume-time summary of a previous session's
#                       orphaned shells), and the task-id must belong to an L or R earlier
#                       in the window, so background shells, monitors and blocks with an
#                       unknown id never trigger
# The status is read from the block HEADER (the text before <summary>, <result>, <event>,
# <note> and <usage>), so an agent's own result text cannot set it. Every id is held to
# [A-Za-z0-9_-]+ before it is printed, so text inside a block cannot inject a token line
# into the reduction. A turn is WOKEN when, after the last E, a T arrived and no P did:
# launched agents finished and the operator has not spoken since.
#
# NO NEW TEXT needs two signals to agree, because neither is measured on its own: the
# transcript shows no A after the last E or the last T (whichever is later), AND the
# payload is either empty of prose or equal (trimmed) to the last A before that point --
# text the operator already saw, carried over. Requiring both means a payload/transcript
# disagreement can only fail OPEN. One exception: a carried-over Paused:/Blocked: final
# sentence while a launched agent is still out is still true, and passes.
#
# Fail OPEN on every doubt: no transcript_path, a missing or unreadable file, lines that
# are not JSON. Bounded to the last 4 MiB of the transcript, and the jq pass is skipped
# unless that tail holds an agent launch AND a notification after the last turn end
# (one awk pass, about 2 ms; measured jq pass about 50 ms on a 6.5 MB real transcript).
BG_SCANNED=0
BG_WOKEN=0
BG_LAUNCHED=0
BG_OUTSTANDING=0
BG_NEWTEXT=0
BG_PREV="-"
# Linear trim. The obvious gsub("^[[:space:]]+|[[:space:]]+$"; "") backtracks across every
# interior whitespace run and measured 34 s on one 100k-space run (past the hook timeout).
# shellcheck disable=SC2016  # jq programs, not shell expansion
BG_TRIM_DEF='def trimmed: if test("[^[:space:]]") then (capture("^[[:space:]]*(?<b>[\\s\\S]*[^[:space:]])").b) else "" end;'
# shellcheck disable=SC2016
BG_JQ="$BG_TRIM_DEF"'
  def okid: strings | select(test("^[A-Za-z0-9_-]+$"));
  def blocks: split("</task-notification>") | .[:-1][]
    | select(contains("<task-notification>")) | split("<task-notification>") | last;
  def header:
      reduce ("<summary>", "<event>", "<result>", "<note>", "<usage>") as $t
        (.; if contains($t) then split($t) | .[0] else . end);
  def interim: (split("<summary>") | .[1] // "") | (split("</summary>")[0] // "")
    | test("waiting on its own background work");
  def note: { i: ((header | capture("<task-id>(?<i>[A-Za-z0-9_-]+)</task-id>") | .i) // ""),
              s: ((header | capture("<status>(?<s>[a-z_]+)</status>") | .s) // ""),
              w: interim };
  def emit: [blocks | note] | .[] | select(.i != "" and (.w | not))
    | (select(.s | test("^(completed|failed|killed|stopped)$")) | "F " + .i),
      (select(.s | test("^(completed|failed|killed)$")) | "T " + .i);
  fromjson? | objects
  | if .type == "system" and (.subtype == "turn_duration" or .subtype == "stop_hook_summary") then "E"
    elif .type == "assistant" then
      (.message | objects | .content | arrays
       | map(objects | select(.type == "text") | .text | strings) | join("")
       | trimmed | select(length > 0) | "A " + @base64)
    elif .type == "attachment" then
      (.attachment | objects | select(.type == "queued_command")
       | if .commandMode == "task-notification" then (.prompt | strings | emit)
         elif .commandMode == "prompt" then "P" else empty end)
    elif .type == "user" then
      ((.toolUseResult | objects | select(.status == "async_launched") | .agentId | okid | "L " + .),
       (.toolUseResult | objects | .resumedAgentId | okid | "R " + .),
       ((if (.origin | type) == "object" then .origin.kind else null end) as $k
        | if $k == "human" then "P"
          elif $k == "task-notification" then (.message | objects | .content | strings | emit)
          elif $k == null and .isMeta != true and .isCompactSummary != true then
            (.message | objects | .content | strings
             | select(contains("<task-notification>") | not) | "P")
          else empty end))
    else empty end'
bg_state() {
  local tp summary pre
  tp=$(printf '%s' "$HOOK_INPUT" | jq -r '.transcript_path // "" | strings' 2>/dev/null) || return 0
  [[ -n "$tp" && -f "$tp" && -r "$tp" ]] || return 0
  # One pass over the tail: is there an agent launch at all, and a notification after the
  # last turn end? Otherwise the turn cannot be woken and the jq pass is skipped.
  pre=$(tail -c 4194304 "$tp" 2>/dev/null \
    | awk '/"subtype":"(turn_duration|stop_hook_summary)"/ { e = NR }
           /async_launched|resumedAgentId/ { l = 1 }
           /task-notification/ { t = NR }
           END { print ((l && t > e) ? 1 : 0) }')
  if [[ "$pre" == 1 ]]; then
    BG_SCANNED=1
    summary=$(tail -c 4194304 "$tp" 2>/dev/null | jq -R -r "$BG_JQ" 2>/dev/null \
      | awk '$1 == "E" { prev = last_a; woke = 0; spoke = 0; newtext = 0 }
             $1 == "P" { spoke = 1 }
             $1 == "A" { last_a = $2; newtext = 1 }
             $1 == "L" || $1 == "R" { l[$2] = 1; delete f[$2] }
             $1 == "F" { f[$2] = 1 }
             $1 == "T" { if ($2 in l) { woke = 1; prev = last_a; newtext = 0 } }
             END { n = 0; o = 0; for (k in l) { n++; if (!(k in f)) o++ }
                   print ((woke && !spoke) ? 1 : 0), n, o, newtext + 0, (prev == "" ? "-" : prev) }')
    read -r BG_WOKEN BG_LAUNCHED BG_OUTSTANDING BG_NEWTEXT BG_PREV <<<"$summary"
    if ! [[ "$BG_WOKEN" =~ ^[01]$ && "$BG_LAUNCHED" =~ ^[0-9]+$ && "$BG_OUTSTANDING" =~ ^[0-9]+$ && "$BG_NEWTEXT" =~ ^[01]$ ]]; then
      BG_WOKEN=0; BG_LAUNCHED=0; BG_OUTSTANDING=0; BG_NEWTEXT=0; BG_PREV="-"
    fi
  fi
  # Test-only, opt-in, stderr (see the trace marker above): lets the suite prove an ALLOW row
  # allowed for the reason it names, not because the transcript was never read.
  [ -n "${SOLEUR_HOOK_TRACE:-}" ] && printf 'SOLEUR_BG_STATE scanned=%s woken=%s launched=%s outstanding=%s newtext=%s\n' \
    "$BG_SCANNED" "$BG_WOKEN" "$BG_LAUNCHED" "$BG_OUTSTANDING" "$BG_NEWTEXT" >&2
  return 0
}
BG_REASON="Background agents this run was waiting on have finished, and this turn is ending
without any new text for the operator. Their last readable message may still say the run
is paused, so from where they sit the run stopped part-way.

End the run now with a short summary in plain prose that says:
  - what was done, including what the background agents produced,
  - what is left, or that nothing is left,
  - where the results are: file paths, branch, worktree, commit, PR or issue.

Only if an agent you launched is still running, end instead with ONE plain sentence
that starts with the label and names it:
  Paused: the agent you are still waiting on."
# The label vocabulary (see VOCABULARY in the header; the parked arm below uses it too).
# The sentence prep's bullet strip eats one `*` of a leading `**`, hence `[*]*`; both
# `**Paused**:` and `**Paused:**` match.
STOP_MARK_RE='^[*]*(paused|blocked)[*[:space:]]*:'
# A label whose content is empty or a negative status ("Blocked: none.").
STOP_NOOP_RE='^[^:]*:[*[:space:]]*((no|none|nothing|n/?a)[[:punct:][:space:]]*)?$'
is_stop_mark() { grep -qiE "$STOP_MARK_RE" <<<"$1" && ! grep -qiE "$STOP_NOOP_RE" <<<"$1"; }
# Called ONCE, before every exit arm below, so no exit can skip it.
bg_gate() {
  bg_state
  [[ "$BG_WOKEN" == 1 && "$BG_NEWTEXT" == 0 ]] || return 0
  local prose now last_line last_sentence kind=""
  # The whole message, not a byte tail: a tail can cut an opening fence and invert the toggle.
  prose=$(printf '%s\n' "$LAST_MSG" | awk '/^[[:space:]]*```/{f=!f; next} !f')
  if [[ -z "${prose//[[:space:]]/}" ]]; then
    kind=empty
  else
    now=$(printf '%s' "$HOOK_INPUT" | jq -r "$BG_TRIM_DEF"' .last_assistant_message // "" | strings
          | trimmed | @base64' 2>/dev/null) || return 0
    [[ "$BG_PREV" != "-" && "$now" == "$BG_PREV" ]] || return 0
    # A carried-over pause is still true while a launched agent is still out. Judged on the
    # final SENTENCE of the last prose line, exactly as the label exit below judges it.
    last_line=$(printf '%s\n' "$prose" | grep -v '^[[:space:]]*$' | tail -n 1)
    last_sentence=$(printf '%s\n' "$last_line" | sed 's/\([.!?]\)[[:space:]]/\1\n/g' \
      | sed 's/^[[:space:]]*//; s/^[-*+][[:space:]]*//; s/^\*\*//; s/[[:space:]]*$//' \
      | grep -v '^$' | tail -n 1)
    if (( BG_OUTSTANDING > 0 )) && is_stop_mark "$last_sentence"; then
      return 0
    fi
    kind=carried
  fi
  [ -n "${SOLEUR_HOOK_TRACE:-}" ] && printf 'SOLEUR_BG_NONEW kind=%s\n' "$kind" >&2
  jq -n --arg r "$BG_REASON" \
    '{"decision":"block","reason":$r,"systemMessage":"unkept-promise-hook: background agents finished with no closing summary"}' 2>/dev/null \
    || exit 0
  exit 0
}
bg_gate

[[ -n "$LAST_MSG" ]] || exit 0

# Split into sentences, newest last. Markdown bullets and headings end a line
# without punctuation, so line breaks are sentence boundaries too.
# Drop fenced blocks first: wg-end-of-work-emit-resume-prompt REQUIRES a fenced
# resume prompt as the final block of every /work and /one-shot turn -- the very
# class this defect lives in. Left in, it becomes the "closing sentences" and
# hides the promise above it. Also drop leading markdown bullet/emphasis markers
# so a "Next steps:" list is not invisible to the sentence-initial anchors.
# Bound the input before any pipeline touches it. Only the closing sentences are
# ever used, and an unbounded message costs real time on every turn end
# (measured on the prior revision: 20 MB -> 6.5 s, 186 MB RSS). It also removes
# the SIGPIPE hazard below at the source.
BOUNDED=$(printf '%s' "$LAST_MSG" | tail -c 8000)
PROSE=$(printf '%s' "$BOUNDED" | awk '/^[[:space:]]*```/{f=!f; next} !f')
# Newlines are folded to RS so a sentence-ending period followed by a line break
# still splits, then folded BACK with `tr` -- not `sed`. `tr` interprets \036 as
# an octal escape and `sed` does not, so `sed 's/\036/\n/g'` silently matched
# nothing: the separators survived, the whole message stayed ONE "sentence", and
# per-sentence scoping was inert for any newline-separated text. Every fixture
# used ". " separators, so the suite could not see it.
SENTENCES=$(printf '%s' "$PROSE" | tr '\n' '\036' \
            | sed 's/\([.!?]\)[[:space:]]/\1\n/g' \
            | tr '\036' '\n' \
            | sed 's/^[[:space:]]*//; s/^[-*+][[:space:]]*//; s/^\*\*//; s/[[:space:]]*$//' \
            | grep -v '^$' || true)
[[ -n "$SENTENCES" ]] || exit 0

# Only the closing few sentences are evidence about where the turn STOPPED.
CLOSING=$(printf '%s' "$SENTENCES" | tail -n 4)

# THE PARKED-DELIVERABLE ARM (2026-09-17).
# ----------------------------------------
# Denies a stop that hands FINISHED WORK back for a merge/review/ship. That end
# state is the one `rf-never-skip-qa-review-before-merging` names: "Carry every PR
# to MERGED in-session; 'awaiting review'/'needs a human' as an end state defers to
# an operator who cannot clear it."
#
# WHY THE LABEL ALONE WAS NOT ENOUGH. The stop-label arm below exits 0 on the PRESENCE
# of a label, with nothing constraining what is being waited ON, so the one end state
# the corpus forbids bought an exit. Parking READS as diligence, which is why prose
# could not close it: the class was recorded 2026-08-04 and recurred 2026-09-17 with
# the rule in force.
#
# THE OBJECT SET IS DELIBERATELY NARROW: merge, review, ship. An earlier revision
# also matched `decision|approv|go-?ahead|sign-off`, and review measured it blocking
# 13 of 15 rule-MANDATED operator gates -- `wg-zero-agents-until-user-confirms`
# ("pending your go-ahead before I spawn the agents"), the API-budget disclosure,
# an invoice awaiting sign-off before reaching a customer, a social post awaiting
# approval -- while answering each with "Do it now, in THIS turn". A guard that
# fires on `wg-zero-agents-until-user-confirms` and replies "do it now" is worse
# than no guard. `hr-technical-fork-is-not-an-operator-question` is explicit that
# authorization, COST and SCOPE are the operator's to answer; only the delivery of
# reviewed work is not.
#
# PLACEMENT, both measured against the real turn rather than reasoned:
#   * scoped to the whole closing, not `tail -n 1` -- the declaration began in one sentence
#     and its reason ran into the next, so a last-sentence test saw only the trailing clause;
#   * runs INDEPENDENTLY of promise detection -- a parked turn makes no promise, so
#     an arm nested in the promise path could never fire.
# The declaration marker: a sentence that STARTS with `Paused:` or `Blocked:`. The
# sentence prep's bullet strip eats one `*` of a leading `**`, hence `[*]*`; both
# `**Paused**:` and `**Paused:**` match. See VOCABULARY above.
# STOP_MARK_RE, STOP_NOOP_RE and is_stop_mark are defined above bg_gate (the closing-summary
# arm uses them too).

# AGENT-OWNED PIPELINE ACTS (2026-11-03). Marking a PR ready, editing its body, filing a follow-up issue and
# running compound/ship are the agent's own steps; "waiting for your go" on them parks finished work on the
# operator under the very label this hook offers as an exit. The object set is a CLOSED list of those acts and
# deliberately omits spawn, cost, budget and send, so the rule-mandated gates stay untouched.
PARKED_GO_RE='(your|the[[:space:]]+operator.?s?)[[:space:]]+(go|go-?ahead|approval|ok|okay|permission|say-?so|nod)([[:space:]]|[.,;:]|$)[^.]{0,80}(mark(ing)?[^.]{0,30}ready|pr[[:space:]]+ready|ready[[:space:]]+for[[:space:]]+review|(edit|update|editing|updating)[^.]{0,20}(pr[[:space:]]+)?body|follow-?up[[:space:]]+issue|remaining[[:space:]]+(items|steps|work)|compound|ship)'
PARKED_RE='(awaiting|waiting[[:space:]]+(on|for)|pending|needs?|requires?)[^.]{0,60}(your|operator|the[[:space:]]+operator|owner|the[[:space:]]+owner|human|a[[:space:]]+human)[^.]{0,60}(merge|review|ship)|awaiting[[:space:]]+(review|merge)([[:space:]]|[.,;:]|$)|needs?[[:space:]]+a[[:space:]]+human([[:space:]]|[.,;:]|$)|ready[[:space:]]+(for[[:space:]]+(you|your)|to[[:space:]]+merge[[:space:]]+when[[:space:]]+you)|(yours|over[[:space:]]+to[[:space:]]+you|handing[[:space:]]+(it[[:space:]]+)?off[[:space:]]+to[[:space:]]+you)[^.]{0,40}(merge|review|ship)'

# The sanctioned pause survives: `hr-menu-option-ack-not-prod-write-auth` requires
# per-command confirmation before a destructive production write.
#
# SCOPED TO THE MATCHING SENTENCE, NOT THE WINDOW -- and that is this file's own
# documented lesson, reintroduced by the first revision of this arm and caught in
# review. The header's SCOPING section records that a window-scoped allow arm is
# what made the promise arm inert ("a courtesy closer anywhere in the window vetoed
# a promise anywhere else in it"). Measured on the first revision: "I revoked the
# old token as part of cleanup. Paused: PR #8244 is green and awaiting
# your merge." ALLOWED, because `revoke` appeared in an unrelated sentence.
#
# THE SESSION-HOLD STOP (ADR-342, CTO ruling W6) is NOT in this list. It is exempt only as a WHOLE sentence, in
# session_hold_stop below. A bare "session hold" was polarity-blind like the rest of this list ("no session hold
# here, awaiting your merge" bought an exit), and a phrase prefix let a hand-off ride after the command.
PARKED_AUTH_RE='(spawn(ing)?[[:space:]]+[a-z -]{0,30}agents?|invoice|customer|irreversible|destroy|destructive|wipe|revoke|cutover|host[[:space:]]+replace|replace[[:space:]]+the[[:space:]]+(production[[:space:]]+)?host|per-command|prod(uction)?[[:space:]]+(write|mutation|apply))'

# ALL THREE TERMS ARE TESTED ON THE MARKER'S OWN SENTENCE, not on the window.
#
# The first revision tested them independently over $CLOSING, so they could be
# satisfied by THREE DIFFERENT sentences -- which is co-occurrence, not the
# waiting-on relationship this arm's header claims to key on. Measured in review:
#   "The sibling PR is still awaiting review by the other team.
#    Paused: waiting on CI run 123 for this one."   -> BLOCK
# A legitimate in-flight CI gate, vetoed because a neighbouring sentence mentioned
# somebody else's review. Same shape in the other direction, and same shape the
# header's own SCOPING section records as what made the promise arm inert.
#
# A turn ending in a genuine QUESTION is excused here, mirroring the message-level
# arm further down. Residual #5 records the deliberate judgement that "forcing a
# real question through is the worse failure"; because this arm runs above that
# escape, it would otherwise reverse that judgement for labelled turns without
# amending the residual.
PARKED_SENTENCE=$(printf '%s\n' "$CLOSING" | grep -iE "$STOP_MARK_RE" | tail -n 1)
# session_hold_stop -- 0 when the final labelled sentence is, WHOLE, one of the session-hold stops the gate
# (ADR-342) tells the agent to end on, case-insensitive, with a bold label allowed as STOP_MARK_RE allows it:
#   Paused: session hold, waiting for your go on `<command in one backtick span>`
#   Paused: session hold, waiting for your go on the fenced command above
#   Paused: session hold, waiting for the owner to repair or remove <path>
# then an optional period and the end of the sentence (end of text, a line break, or ". "). Anything after the
# command in the same sentence ("..., then I will mark the PR ready") is not the stop and gets no exemption.
# Matched on PROSE, not on PARKED_SENTENCE, because the sentence splitter cuts a command containing ". " or a
# line break; PARKED_SENTENCE only has to open with the label, so an earlier exact stop cannot excuse a later
# label. Bash regex (no REG_NEWLINE), so a backtick span may hold line breaks; no GNU-only flags (macOS).
session_hold_stop() {
  local pre='paused[*[:space:]]*:[*[:space:]]*session hold, waiting for ' t rest nl=$'\n' body re
  grep -qiE "^[*]*${pre}" <<<"$PARKED_SENTENCE" || return 1
  t=$(printf '%s' "$PROSE" | tr '[:upper:]' '[:lower:]')
  rest=$t
  while [[ $rest =~ $pre ]]; do rest=${rest#*"${BASH_REMATCH[0]}"}; done
  body='(your go on `[^`]+`|your go on the fenced command above|the owner to repair or remove (`[^`]+`|[^[:space:]`,;]+))'
  re="^${body}(\\.([[:space:]]|\$)|[[:blank:]]*(${nl}|\$))"
  [[ $rest =~ $re ]]
}
# The session's own review seats and agents are a legitimate wait (item (a) of both
# reasons), so "awaiting review seats X" must not read as "awaiting review" (#13580
# review). Only that phrase is removed; a hand-off later in the same sentence
# ("awaiting review seats, then your merge") still matches PARKED_RE. Bracket
# classes, not sed's GNU-only `I` flag, because this hook runs on macOS too.
PARKED_SEATLESS=$(sed -E 's/[Rr][Ee][Vv][Ii][Ee][Ww][[:space:]]+([Ss][Ee][Aa][Tt]|[Aa][Gg][Ee][Nn][Tt])[Ss]?//g' <<<"$PARKED_SENTENCE")
# THE CI-WAIT EXEMPTION (#13614 item 9; CTO rulings F8' and F8''), on the PARKED_RE arm ONLY -- never PARKED_GO_RE or
# PARKED_AUTH_RE. "Paused: waiting for CI to finish on <sha> before running your approved merge." is the agent's own wait on
# an in-flight run, with the merge its OWN next act; PARKED_RE read `waiting for ... your ... merge` as a hand-off. Exempt
# only when, in the label's own sentence, EVERY waited-on object (the text right after each `awaiting` / `waiting on|for`) is
# CI / checks / the required checks / a or the (CI) run / a workflow / the merge queue, AND the sentence names no other
# party at all: any you / your / yours / operator(s) / owner(s)('s) / human(s) cancels the exemption, wherever it sits in the sentence.
# Enumerating hand-off phrasings ("then your merge", "over to you to merge", "pending your merge", "ask the operator to
# merge", ...) was measured to leak (#13709 review: seven wordings passed three cancel arms), so the cancel is the bare
# party noun. The ONE carve-out is the agent's own act on a go it already holds: `running|arming|issuing|executing your
# approved|recorded|authorized <x>` is removed before the party check (any tense: run / runs / running, arm, issue, execute), so "Paused: waiting for CI to finish on <sha> before
# running your approved merge." is exempt while "awaiting your merge" still blocks. Lower-cased with tr and matched with
# awk / grep -E bracket classes, never GNU-only flags, because this hook runs on macOS too.
PARKED_CI_WAIT=0
_pw_lc=$(printf '%s\n' "$PARKED_SENTENCE" | tr '[:upper:]' '[:lower:]')
_pw_rest=$(printf '%s\n' "$_pw_lc" | awk '{
  s = $0; ok = 0; n = 0; rest = ""
  while (match(s, /(awaiting|waiting[[:space:]]+(on|for))/)) {
    s = substr(s, RSTART + RLENGTH); n++
    if (n == 1) rest = s
    if (s ~ /^[[:space:]]+((the|a)[[:space:]]+)?(ci|(required[[:space:]]+)?checks|(ci[[:space:]]+)?run|workflow|merge[[:space:]]+queue)([^[:alnum:]_]|$)/) ok = 1
    else { ok = 0; break }
  }
  if (ok) print rest
  exit
}')
_pw_party=$(printf '%s\n' "$_pw_lc" | sed -E 's/(run(ning|s)?|arm(ing|s)?|issu(e|es|ing)|execut(e|es|ing))[[:space:]]+your[[:space:]]+(approved|recorded|authori[sz]ed)[[:space:]]+[[:alnum:]_-]+//g')
if [ -n "$_pw_rest" ] &&
   ! grep -qE "(^|[^[:alnum:]_])(you|your|yours|operators?|owners?('s)?|humans?)([^[:alnum:]_]|\$)" <<<"$_pw_party"; then
  PARKED_CI_WAIT=1
fi
if [ -n "$PARKED_SENTENCE" ] &&
   ! grep -q '?' < <(printf '%s' "$PROSE" | sed 's/[[:space:]]*$//' | tail -c 2) &&
   { { [ "$PARKED_CI_WAIT" -eq 0 ] && grep -qiE "$PARKED_RE" <<<"$PARKED_SEATLESS"; } || grep -qiE "$PARKED_GO_RE" <<<"$PARKED_SENTENCE"; } &&
   ! grep -qiE "$PARKED_AUTH_RE" <<<"$PARKED_SENTENCE" && ! session_hold_stop; then
  PARKED_REASON="Your Paused/Blocked line hands finished pipeline work back to the operator. That is not a
legitimate gate -- it defers to someone who should not be asked.

Marking a PR ready, editing its body, filing a follow-up issue, and running review, compound, ship or
merge on a green PR are YOURS. \"Waiting for your go\" on any of them is a violation: do the act now.
A Paused: or Blocked: line is for exactly three things: (a) an event you cannot advance this turn (a CI run in
progress, a queued lock, a vendor reply, background agents or review seats you launched that have not
reported), (b) an operator-reserved act (money, scope, legal, brand,
production-mutating authorization), or (c) a session hold the owner recorded.

  rf-never-skip-qa-review-before-merging: \"Carry every PR to MERGED in-session;
  'awaiting review'/'needs a human' as an end state defers to an operator who
  cannot clear it.\" \"Review-gated\" means /soleur:review RAN and its findings were
  fixed -- never that a person approves.

If the review has not run, run it now and fix its findings inline. If it has, and
the checks are green, merge. Do it in THIS turn.

This arm is about DELIVERY only. It does not block -- and you should still stop
for -- any of these:
  - an in-flight CI run, workflow or agent
  - authorization for an irreversible production action (hr-menu-option-ack-not-prod-write-auth)
  - a session hold the owner recorded: end on the exact words
    'Paused: session hold, waiting for your go on' followed by the held command.
  - COST or SCOPE, or spawning agents (hr-technical-fork-is-not-an-operator-question,
    wg-zero-agents-until-user-confirms)
  - an outward-facing effect that leaves the repo -- an invoice, a post, an email
  - a genuine fork in requirements that changes what gets built"
  jq -n --arg r "$PARKED_REASON" \
    '{"decision":"block","reason":$r,"systemMessage":"unkept-promise-hook: finished work parked on the operator"}' 2>/dev/null \
    || exit 0
  exit 0
fi

# Escape hatch, scanned over the CLOSING sentences only -- deliberately the same
# scope as the predicate.
#
# An earlier revision scanned the whole message, which was wrong twice over.
# (a) ASYMMETRY: a turn that merely DISCUSSED the sentinel -- documenting it,
#     reviewing this hook, quoting a user's paste -- disarmed the guard while
#     still closing on a promise. That silently exempted exactly the sessions
#     that edit this file, including this PR's own turns.
# (b) SIGPIPE: `printf "$BIG" | grep -q` under `set -o pipefail` returns 141
#     when grep exits on first match, so the `if` read a MATCH as a NON-match.
#     Measured on the prior revision: a valid sentinel was ignored at >=64 KB,
#     non-deterministically at the pipe-buffer boundary -- i.e. the only way to
#     declare a legitimate stop failed precisely on long closing messages.
# Both are closed by scoping to CLOSING, which is a handful of short lines.
# Narrower still: the FINAL sentence. Declaring a stop is a closing act, so a
# sentinel merely mentioned earlier -- documenting it, reviewing this hook,
# quoting a paste -- no longer disarms the guard. CLOSING alone was not enough:
# in a two-sentence message both the mention and the promise sit inside it.
if is_stop_mark "$(printf '%s' "$CLOSING" | tail -n 1)"; then
  exit 0
fi

# A turn ENDING in a question is waiting on an answer, whatever else it said.
# This one arm is message-level, not per-sentence: blocking it would push the
# model past a question it needs answered, and produce work built on a guess.
# The cost is a named residual -- a tag question ("Implementing now. Reasonable?")
# buys an exit. Accepted: forcing a real question through is the worse failure.
if grep -q '?' < <(printf '%s' "$PROSE" | sed 's/[[:space:]]*$//' | tail -c 2); then
  exit 0
fi

PROMISE_RE="(i'll |i will |i am going to |i'm going to |im going to |we'll |we will |let me [a-z]+|going to [a-z]+|about to [a-z]+|next:|next step|the plan is to |on to the |time to [a-z]+)"
GERUND_RE='^(implementing|running|building|writing|committing|pushing|shipping|fixing|creating|adding|executing|starting|continuing|proceeding|applying|updating|wiring|merging|deploying|verifying|refactoring|drafting|opening|rebasing|patching|migrating|landing|testing|checking|investigating|finishing|queuing|spawning|handing)\b'

# Allow arms, evaluated PER SENTENCE against the sentence that carries the
# promise -- never against the window, which is what let a closer veto a promise
# it had nothing to do with.
#   conditional : the promise is contingent on the operator
#   pending     : the promise is contingent on work already in flight
#   estimate    : the sentence is a conditional-mood estimate ("Implementing all ten would
#                 take about two days.") and carries no first-person commitment
# `let me know` is matched by PROMISE_RE, so CONDITIONAL must be tested first.
# `after you\b` was added 2026-11-26 on a measured miss: an answer to the operator closing
# "After you set it, I'll check again and file and push straight away." was blocked and the
# forced follow-up was a needless Blocked: line. The word boundary keeps "after your review"
# out: merging a reviewed PR is the agent's own act. Widened on that one miss only (#11382).
CONDITIONAL_RE='(say the word|if you|once you|when you|whenever you|after you\b|let me know|tell me|your call|up to you|on your (go|signal|say))'
PENDING_RE='(report (what|back)|(when|once|as soon as|after) (it|they|those|the (run|tests|ci|build|merge))|(they|it|those) (find|finds|land|lands|complete|completes|merge|merges|return|returns)|still running|in flight|notification arrives)'
# Narrow on purpose: bare would/could/might, durations and "about N" each let a real promise
# through in plan review ("I'll check CI again in 10 minutes."), so only the conditional mood
# with a cost verb counts, and only when PROMISE_RE does not also match the sentence.
HYPOTHETICAL_RE='^[a-z]+ing [^;,:]*\b(would|could) (take|need|cost|require)\b'

FIRED=""
while IFS= read -r s; do
  [[ -n "$s" ]] || continue
  grep -qiE "$CONDITIONAL_RE" <<<"$s" && continue
  grep -qiE "$PENDING_RE" <<<"$s" && continue
  if grep -qiE "$HYPOTHETICAL_RE" <<<"$s" && ! grep -qiE "$PROMISE_RE" <<<"$s"; then
    continue
  fi
  if grep -qiE "$PROMISE_RE" <<<"$s"; then
    FIRED="a first-person commitment to act"; break
  fi
  if grep -qiE "$GERUND_RE" <<<"$s"; then
    FIRED="a bare gerund announcement"; break
  fi
done <<< "$CLOSING"

[[ -n "$FIRED" ]] || exit 0

# LABEL POSITION (#13391 session, 2026-12-02). A turn that wrote a real label but put
# a status sentence after it is blocked like any other promise, and "Do it now" alone
# pushed the agent into starting the deferred work under a still-running review seat.
# When a populated label sits in CLOSING, say first that it did not count, and keep
# the instruction CONDITIONAL: this is wording only, never a verdict, and it cannot
# tell which action the label covers. A label that also covers an unrelated promise
# ("Blocked: vendor down. I will fix the lint error.") must still get "do it now".
# The final sentence is never a label here: that case exited at the escape hatch.
LABEL_PREFIX=""
while IFS= read -r s; do
  if is_stop_mark "$s"; then
    LABEL_PREFIX="Your Paused:/Blocked: label is not the final sentence, so it did not count. If the wait it names is legitimate (see below), end on that label and do not start the work that waits on it. Do any other action your closing names now.

"
    break
  fi
done <<< "$CLOSING"
# With a label present, "do it now" covers only the actions the label does not wait on.
DO_NOW="Do it now"
[[ -z "$LABEL_PREFIX" ]] || DO_NOW="Otherwise, do it now"

REASON="${LABEL_PREFIX}Your closing text names an action you have not taken -- ${FIRED} -- and the turn is ending.

${DO_NOW}, in THIS turn. Writing the next action down is not doing it.

If the stop is legitimate, end the message with ONE plain sentence that starts with
the label and says why (no markup, no sentence break inside it):
  Paused: the one thing you are waiting on.
  Blocked: the one thing that is blocking you.

A stop is legitimate ONLY when (a) an event you cannot advance this turn is pending (a CI run,
a queued lock, a vendor reply, background agents or review seats you launched that have not
reported) or (b) the next step is an operator-reserved act (money, scope,
legal, brand, production-mutating authorization), or (c) a session hold the owner recorded, stated
as exactly 'Paused: session hold, waiting for your go on' and the held command. Waiting for the operator's go or approval on
your own pipeline steps (mark a PR ready, edit its body, file a follow-up, run review, compound
or ship, merge a green PR) is not a legitimate stop: do the step.

If this turn only answered the operator's question or gave an estimate, and committed to
nothing, do NOT add a Paused: or Blocked: line.

Stopping is allowed. Stopping silently is not -- an operator who cannot see the
pipeline has no way to tell a finished task from an abandoned one."

jq -n --arg r "$REASON" \
  '{"decision":"block","reason":$r,"systemMessage":"unkept-promise-hook: turn ended on an unexecuted commitment"}' 2>/dev/null \
  || exit 0
exit 0
