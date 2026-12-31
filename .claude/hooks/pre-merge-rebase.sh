#!/usr/bin/env bash
# ADR-328: re-arm text points at review-evidence-comment.md#arm-check; main/master carve-out tracked in #8791.
# PreToolUse hook: review evidence gate + auto-sync against origin/main before gh pr merge.
#
# pre-merge:review-evidence-gate — blocks gh pr merge when no review evidence exists on the branch.
# Review evidence is detected via three signals (any one suffices):
# (1) todos/ files tagged "code-review" (legacy, pre-#1329)
# (2) a commit matching "refactor: add code review findings" (legacy, pre-#1329)
# (3) GitHub issues with "code-review" label referencing the branch's PR (current, post-#1329)
# No escape hatch — run /review before merging.
#
# Signals 1-2 read the commits of the PR BEING MERGED, resolved from GitHub
# (`gh pr view <N>`), not whatever HEAD the session is anchored on (#8778). See
# the "PR-head evidence range" block below for the four states.
#
# A help invocation (`gh pr merge --help`/`-h`, every invocation, unquoted) merges nothing: exit 0 before the
# review gate and the sync (#9454). The session-hold gate runs before that exit and lets a help invocation through.
# The help bit, the selector and the -R proof come from the shared tokenizer (lib/sh-tok.pl) with perl; without
# perl the pre-tokenizer awk reads apply, so the three agree with perl and the awk reads apply without it.
#
# Session-hold gate (ADR-342; see its block below): on every Bash and Monitor command, a `gh pr merge|ready` run,
# a GraphQL merge/arm/enqueue/ready mutation or a `pulls/<n>/merge` call against a held PR is refused until the
# owner's typed go. It is registered for Monitor in .claude/settings.json and stops there; the rest of this hook
# is Bash only.
#
# Auto-sync: merges origin/main into the feature branch to ensure it is current before merge,
# only when the session cwd is PR N's own checkout (state O) or the PR could not be
# resolved (state L); from any other checkout it is skipped and reported (#8778).
# The sync is skipped when the PR is already in the merge queue (#9454: a push would dequeue it); a
# failed or unparseable queue read falls through to the sync, never to a block. It is also skipped for an
# ARMED PR that GitHub reports BEHIND or UNKNOWN on a merge-queue repo but that is not in the queue yet (#9869:
# the queue makes it current, a resync push restarts every required check for nothing): the verdict is
# `sync-pr-behind.sh <N> --queue-wait`, the script's one copy of that predicate; an unreadable answer falls
# through to the sync with a named note (cause=queue_wait_unreadable), never to a block.
# It is also skipped in state L when origin no longer has the branch (#13974: `ls-remote` rc 2 after a
# squash-merge deleted it), or cannot confirm it has it (any rc but 0 and 2: CTO ruling G1), so the
# sync's push cannot recreate a deleted branch.
# The sync itself is also conditional (#9401): when the incoming origin/main delta shares
# NO file with the branch's diff it is skipped (`delta disjoint` in additionalContext) so a
# green head SHA is not invalidated; a diff that cannot be computed falls through to the
# sync. Repository pointers (`-R`/`--repo`/`GH_REPO`/`GH_HOST`) that prove same-repo against
# this checkout's origin are stripped before the PR number is parsed; anything else keeps
# the legacy unresolved state. Note: filename says "rebase" for historical reasons;
# strategy is merge (not rebase).
#
# Corresponding prose rules:
#   constitution.md "Before creating a PR or merging, merge latest origin/main into the feature branch"
#   pre-merge:review-evidence-gate — blocks gh pr merge without review evidence (self-documented in this script)
#
# Error handling: the sync and review gates fail open on infrastructure errors (network, non-git context)
# and closed on logical errors (conflicts, dirty tree, push failure, missing review evidence). The
# session-hold gate is the exception: while a hold exists it refuses when it cannot parse the command,
# resolve a PR head, or finish within its 30 s budget.

set -eo pipefail
# -u (nounset) omitted: hook failure paths must return JSON, not crash silently.

# shellcheck source=lib/incidents.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/incidents.sh"

# Shared context-sanitize lib (#10395). When it is unreadable the same-name
# fallback carries this site's pre-change strip set (C0+DEL) — never weaker
# than today.
_ctx_lib="$(dirname "${BASH_SOURCE[0]}")/lib/context-sanitize.sh"
# shellcheck source=/dev/null
[[ -r "$_ctx_lib" ]] && . "$_ctx_lib" || true
declare -F soleur_ctx_sanitize >/dev/null 2>&1 \
  || soleur_ctx_sanitize() { LC_ALL=C tr -d '\000-\037\177'; }

# shellcheck source=../../plugins/soleur/scripts/lib/session-state.sh
# headless_or_stderr routes warns to a log file under $GIT_COMMON_DIR/
# soleur-session-state/logs/$PPID.log when stderr is not a TTY and
# CLAUDECODE is set (running under `claude --bg`). Otherwise echoes to
# stderr as before. Tolerate missing helper for legacy worktrees.
_SS_LIB="$(dirname "${BASH_SOURCE[0]}")/../../plugins/soleur/scripts/lib/session-state.sh"
if [[ -f "$_SS_LIB" ]]; then
  # shellcheck source=/dev/null
  source "$_SS_LIB"
else
  headless_or_stderr() { echo "[$1] $2" >&2; }
fi
export SOLEUR_HOOK_NAME="pre-merge-rebase"
# The merge-queue read helper, as an ABSOLUTE path resolved now: it is used after `cd "$WORK_DIR"`, where a path
# built from a relative BASH_SOURCE would resolve against the wrong directory.
# Non-fatal: under `set -e` a failing `cd` (no plugins/ dir, a plugin-less checkout copy) inside the assignment would
# kill the hook with rc 1 before ANY gate ran. An empty path is the helper_missing cause below instead.
_QS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../plugins/soleur/scripts" 2>/dev/null && pwd -P)" || _QS_DIR=""
_QS_SH=""; [[ -z "$_QS_DIR" ]] || _QS_SH="$_QS_DIR/sync-pr-behind.sh"

# shellcheck source=lib/hook-input.sh
# FAIL-HARD (no `|| true`): a fail-soft source leaves hook_parse_input undefined
# and the hook dies at the call, letting the tool proceed (#7164 defect 2).
source "$(dirname "${BASH_SOURCE[0]}")/lib/hook-input.sh"

# The source above is fail-hard, but 12 of the 20 hooks run `set -uo pipefail`
# WITHOUT -e. There a missing helper makes hook_parse_input return 127, `!`
# inverts that to true, the response functions are 127 too, and the hook reaches
# `exit 0` — a clean pass-through with no row and no prompt, which is defect 2
# reintroduced by a broken deploy. Assert it explicitly instead of relying on -e.
if ! declare -f hook_parse_input >/dev/null 2>&1; then
  echo "[pre-merge-rebase] hook-input helper missing — guards did NOT run for this call" >&2
  exit 0
fi

INPUT=$(cat)
__HI_RAW="$INPUT"
# ADR-156: hook stdin is model-controlled. A non-string field is surfaced,
# never coerced — this hook never ran eval, but `jq -r` renders an array
# across lines, which matches none of its guards, so the payload would have
# slipped every gate below (#7164). ADR-157: it asks instead.
if ! hook_parse_input "$__HI_RAW"; then
  hook_input_report "pre-merge-rebase"
  hook_input_should_ask && { hook_input_emit_ask "pre-merge-rebase"; exit 0; }
  exit 0
fi

# `|| true`: under `set -eo pipefail`, jq exits 5 on malformed/empty stdin and
# would otherwise abort the script before the fail-open guards below — breaking
# the header's "fail-open on infrastructure errors" invariant. Degrade to "" so
# a malformed payload yields no merge-detection and a clean exit 0 (#4600).
CMD="$HOOK_CMD"

# _deny_json <reason-jq-expr> [jq --arg ...] — the ONE place this hook builds a deny (F4). Every refusal
# ends with lib/incidents.sh merge_disarm_hint's sentence when $CMD carries `--disable-auto`, so a refused
# piped, chained or `$PR` disarm learns the bare form from whichever deny refused it (review evidence,
# dirty tree, merge or push failure, session hold), not only the dirty-tree one (r13707 P1). The reason expression reads
# the caller's --arg names; a hint failure costs the hint, never the deny. T-D5 asserts no
# permissionDecisionReason exists outside this body. An optional `--tail <jq-expr>` right after the
# reason goes AFTER the hint, so a refusal whose last sentence is an instruction to stop (the session
# hold's "Then end your turn with exactly: Paused: ...") keeps that sentence last.
_deny_json() {
  local expr="$1" tail='""'
  shift
  if [[ "${1:-}" == --tail ]]; then tail="$2"; shift 2; fi
  jq -n "$@" --arg disarm_hint "$(merge_disarm_hint "$CMD" 2>/dev/null || true)" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: (('"$expr"') + $disarm_hint + ('"$tail"'))
    }
  }'
}

# Strip commit-message bodies before merge-detection so a commit whose message
# documents "gh pr merge" (e.g. `git commit -m "do not hand-roll gh pr merge"`)
# is not mistaken for a merge (#4600). perl -0777 slurps the whole (possibly
# multi-line) command; the /gs substitutions blank, in order:
#   1. heredoc bodies — `<<[-]['"]?DELIM['"]? … \nDELIM` (covers `git commit
#      -F - <<EOF … EOF`). Only the body between the opening line and the
#      closing delimiter is blanked; the markers and anything AFTER the closing
#      delimiter (where a real chained `gh pr merge` could live) are preserved.
#   2. double- and single-quoted spans (escape-aware) — covers `-m "…"` and the
#      `-m "$(cat <<EOF … EOF)"` shape where the heredoc sits inside the quote.
# Both leave the command structure OUTSIDE quotes/heredocs intact, where a real
# chained `gh pr merge` lives. Sibling precedent: follow-through-directive-
# gate.sh:72 ("sed -E can't do non-greedy across newlines" — same
# multiline-quoted-body class). On strip-tool failure, fall back to the raw
# $CMD so we fail TOWARD firing (over-detect), never toward a silent
# merge-bypass.
# The perl one-liner that used to live inline here is now the shared
# strip_command_bodies helper in lib/incidents.sh (#5192) — same canonical
# regex, one tested copy consumed by every phrase-detecting gate.
SCAN=$(strip_command_bodies "$CMD")

# --- Session-hold gate (#13602 items 10/11; ADR-342; CTO rulings R1-R6 of the #13709 review) ----------
# SCOPE: this stops an ORDINARY MISTAKEN merge or ready of a held PR (a pre-merge mistake guard). The hold
# record and the transcript are agent-writable files, so a deliberate bypass is out of scope.
# RESIDUALS (CTO R6, verbatim in ADR-342): The gate refuses a command that would run `gh pr merge|ready`, a
# GraphQL merge, arm, enqueue or ready mutation, or a `pulls/<n>/merge` call against a held PR: the words
# appear outside quotes, or in a quoted string or heredoc handed to `bash|sh|zsh -c`, `eval`, `xargs`,
# `watch`, or a `python|node|perl` `-c`/`-e` or heredoc. Quoted text given to any other command is a mention
# and passes. Out of scope, because the record and transcript are agent-writable and these shapes are
# deliberate: a quoted subcommand word; a command stored in a variable or a script file and run later; an
# executor not on that list; the REST branch-merge endpoint `repos/<o>/<r>/merges`; a PR in another
# repository (holds are per repository); and a go reused after a new push unless the command carries
# `--match-head-commit`.
# A hold record (`record_hold`, plugins/soleur/scripts/lib/session-state.sh) says the owner merges a branch
# only on their own typed go. The gate runs on EVERY Bash/Monitor command, ahead of the help and disarm
# pass-throughs and the merge anchor below, because it must see the spellings that anchor misses.
#  1. Prefilter: a linear `tr -d` of quotes, backslashes and backticks, then `merge|ready|enqueue` anywhere.
#  2. `_sh_tok gate` (the ONE shell-word tokenizer, lib/sh-tok.pl): joins backslash-newline (a plain newline stays a
#     command separator), finds candidates on the quote-stripped text, then reads the command as shell words.
#     A run is `pr merge|ready` as two words (gh's `-R/--repo <o/r>` may sit between them), a `pulls/<n>/merge`
#     path or a GraphQL mutation outside quotes, the same inside `$(...)`/backticks, or inside quoted text or a
#     heredoc that a listed executor runs. A gh api/curl call's quoted words and heredoc request body count too.
#     The executor is judged per segment (`;` `&&` `||` `|` newline, subshell): only that segment's quoted text is
#     code, plus every earlier stage of a pipeline (a group, subshell or block is one stage) whose later stage runs
#     stdin as code: a shell or interpreter with no script operand, inline code that reads stdin and runs it, or
#     xargs/parallel running a shell, an interpreter or gh (`... | tee f | bash`). Shell code an executor runs is
#     read like the top level (its own commands' quoted text is a mention); interpreter code is not shell, so
#     every quoted string in it is code. The tokenizer runs inside the gate's budget; running out is unparseable,
#     and a non-zero perl exit is its own cause ("the gate's tokenizer failed"). Without perl there is no
#     tokenizer: a `pr merge|ready`, `pulls/<n>/merge` or `PullRequest` match while a hold exists is refused.
#     A help invocation (`--help`/`-h` as a standalone unquoted word in operand position) runs nothing and is
#     not a run. A word that cannot be parsed is a run with an unknown head. The other exemptions are a
#     disarm-only command and a whole-command `gh pr ready --undo [<N>]` (both de-escalate).
#  3. Which holds apply: the session's current branch (whenever there is a run), a target-less merge's
#     branch (the session's, or `git -C <dir> branch --show-current` after a literal `cd <dir>`), and every
#     PR head `gh pr view` resolves (a literal number, `#N`, URL or branch). A head that cannot be resolved (a
#     `$N`, xargs-fed, GraphQL, a merge after `git switch|checkout`, a gh failure) fires the gate whenever ANY
#     hold exists. Lookups stop once the verdict is known, repeats are skipped, and the whole gate has one
#     30 s budget (each lookup bounded by timeout, gtimeout, else a bash watchdog): running out of it refuses.
#     From a cwd outside any repository, holds are looked up in the repository this hook belongs to, and in any
#     literal `cd` target. A refusal of one trailing merge shows it pinned with `--match-head-commit <oid>`
#     (one bounded `gh pr view` when the held head was found locally); its JSON is reused by the review gate.
#  4. Allowed only when the owner's LATEST message (a human `user` record or a human queued_command prompt
#     typed mid-turn, never a sidechain, notification or subagent hand-back) is `go` (optionally followed by
#     `,` `.` `!` or `:`) and then ONLY this exact command (trimmed): bare, as one backtick span, or as one
#     fenced block. A later "stop" therefore wins over an earlier go. A pass sets _SH_PASSED, which skips the
#     sync below so a go'd `--match-head-commit <sha>` stays valid (R4).
_SH_PASSED=0
_SH_SUGGEST=""
_SH_QRE="[\"'\\\\\`]"
_SH_QCH="\"'\\\\\`"
_SH_PRE='[Mm][Ee][Rr][Gg][Ee]|[Rr][Ee][Aa][Dd][Yy]|[Ee][Nn][Qq][Uu][Ee][Uu][Ee]'
_SH_NOPERL_RE='pr([[:space:]]+(-R|--repo)([[:space:]]+|=)[^[:space:]]+|[[:space:]]+-R[^[:space:]]+)*[[:space:]]+(merge|ready)|pulls/[^/[:space:]]+/merge|PullRequest'
_SH_DEADLINE_MS=30000
# Test seam: SOLEUR_HOLD_GATE_DEADLINE_S may only SHORTEN the budget (1-29 s), never lengthen or disable it.
if [[ "${SOLEUR_HOLD_GATE_DEADLINE_S:-}" =~ ^[1-9]$|^[12][0-9]$ ]]; then _SH_DEADLINE_MS=$((SOLEUR_HOLD_GATE_DEADLINE_S * 1000)); fi
_sh_now_ms() { if [[ -n "${EPOCHREALTIME:-}" ]]; then local u="${EPOCHREALTIME//[!0-9]/}"; echo $((10#$u / 1000)); else echo $((SECONDS * 1000)); fi; }

# _sh_tok <mode> — the ONE gh-pr-merge/ready tokenizer (Q1), lib/sh-tok.pl. Shell words with quotes respected (a
# quoted word resolves as its literal text); `#` starts a comment; one classifier for the arguments: the selector
# (first operand not a flag or a flag's value), the -R/--repo operand, and the help bit. Modes:
#   gate  — the whole command (stdin) -> one record per run, fields split by \x1f (an empty field survives
#           `read`): INV verb sel repo unresolved dir last mhc comment | API sel repo unresolved dir | GQL | BAD.
#           Nothing is printed when the command has no candidate. `comment` is the trailing `# ...` of a last merge.
#   args  — one argument residue per line -> "selector<TAB>repo<TAB>help" (the help pass-through and the
#           review/sync selector).
#   strip — each residue without its -R/--repo tokens (`_strip_repo_flags`).
#   repos — "R<TAB><operand>" per -R/--repo sighting, "F" for one without an operand (`_repo_flag_operands`).
# Without perl the callers use the pre-tokenizer awk reads; a non-zero exit WITH perl is reported, never silent.
_SH_TOK_PL="$(cd "$(dirname "${BASH_SOURCE[0]}")/lib" 2>/dev/null && pwd -P)/sh-tok.pl" || _SH_TOK_PL=""
_SH_PERL=0; command -v perl >/dev/null 2>&1 && _SH_PERL=1
_sh_tok() {
  perl "$_SH_TOK_PL" "$1" 2>/dev/null
}
# _sh_tok_warn <mode> <rc> — a tokenizer failure with perl present, reported to stderr / the headless log.
_sh_tok_warn() {
  headless_or_stderr "pre-merge-rebase" "the gate's tokenizer failed (perl $_SH_TOK_PL $1 exited $2)"
}
# The session-state CLI as an absolute path, for the hints in the refusal (the agent may be in any directory).
_SH_SS="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../plugins/soleur/scripts/lib" 2>/dev/null && pwd -P)/session-state.sh" \
  || _SH_SS="plugins/soleur/scripts/lib/session-state.sh"

_sh_deny() {  # <cause> <held-branches> <record> [nogo]
  local r t="" c="${_SH_SUGGEST:-$_SH_CMDT}"
  local clr=" A hold whose PR merged after the record, or closed after it with its branch deleted from the remote, is lifted by: bash $_SH_SS clear_hold <branch>."
  r="session hold: $1. Held branch(es): ${2:-none resolved}; record: ${3:-none}"
  r+=" (inspect: bash $_SH_SS read_hold <branch>)."
  # Everything after the reason goes in the tail ($t), which _deny_json places after the disarm hint, so
  # the "Then end your turn with exactly: Paused: ..." sentence stays the last one.
  if [[ -n "${4:-}" ]]; then
    # rc 2: no go lifts an unreadable record, and once it is repaired or removed the command is judged afresh.
    t=" Show the owner this refusal. Then end your turn with exactly: Paused: session hold, waiting for the owner to repair or remove ${3:-the record}."
  elif [[ "${#c}" -gt 4000 ]]; then
    t=" The command is too long to authorize; run the merge as its own command, and move a long body into \`--body-file <path>\`.$clr"
  else
    t="$clr Show the owner this exact command and wait for their message that starts with \`go\` and holds nothing but the command (bare, in backticks, or in a fenced block):"
    t+=$'\n```\n'"$c"$'\n```\n'
    if [[ "$c" == *$'\n'* ]]; then
      t+="Then end your turn with exactly: Paused: session hold, waiting for your go on the fenced command above."
    else
      t+="Then end your turn with exactly: Paused: session hold, waiting for your go on \`$c\`."
    fi
  fi
  emit_incident "hr-menu-option-ack-not-prod-write-auth" deny "Destructive shared-prod writes" "$CMD"
  _deny_json '$r' --tail '$t' --arg r "$r" --arg t "$t"
  exit 0
}
# _sh_check <branch> <dir> — 0 when <dir>'s repository holds <branch> (appends `held`, sets `rec`), 1 when it
# does not. An unreadable record (read_hold rc 2) is refused at once: no go can lift it (W5).
_sh_check() {
  local rc=0 p
  (cd "$2" 2>/dev/null && read_hold "$1" >/dev/null 2>&1) || rc=$?
  case "$rc" in
    0) held+=("$1"); rec=$(cd "$2" && hold_path "$1" 2>/dev/null) || rec=""; return 0 ;;
    1) return 1 ;;
  esac
  p=$(cd "$2" && hold_path "$1" 2>/dev/null) || p=""
  _sh_deny "the hold record for $1 cannot be read; a go cannot lift this; the owner repairs or removes ${p:-the record}" "$1" "$p" nogo
}
# _sh_absdir <dir-field> — the tokenizer's cd state as an absolute directory; 1 when unknown.
_sh_absdir() {
  local x="$1"
  [[ -n "$x" && "$x" != "?" ]] || return 1
  [[ "$x" == /* ]] || { [[ -n "$HOOK_CWD" && -d "$HOOK_CWD" ]] || return 1; x="$HOOK_CWD/$x"; }
  (cd "$x" 2>/dev/null && pwd -P)
}
# _sh_bounded <seconds> <cmd...> — run <cmd>, killed after <seconds> (TERM, then KILL 2 s later), for a host with
# neither timeout nor gtimeout. Its children are signalled first: a killed parent must not leave one holding the
# caller's `$(...)` pipe open. A finished <cmd> stops the watchdog, whose trap also stops its own sleep. Called
# at the end of a pipeline (the tokenizer), the background <cmd> keeps that pipe as its stdin.
_sh_bounded() {
  local s="$1" p w rc=0; shift
  "$@" & p=$!
  (
    sleep "$s" & z=$!
    trap 'kill "$z"; exit 0' TERM
    wait "$z"; trap - TERM
    pkill -TERM -P "$p"; kill -TERM "$p"; sleep 2; pkill -KILL -P "$p"; kill -KILL "$p"
  ) >/dev/null 2>&1 &
  w=$!
  wait "$p" || rc=$?
  kill "$w" >/dev/null 2>&1 || true
  return "$rc"
}
# _sh_left_s — what is left of the gate's budget as `<s>.<ms>` for timeout/_sh_bounded (at most 10 s per lookup when
# capped); 1 when nothing is left.
_sh_left_s() {
  local left=$((_SH_DEADLINE_MS - ($(_sh_now_ms) - _SH_T0)))
  [[ "$left" -gt 0 ]] || return 1
  [[ -z "${1:-}" || "$left" -le "$1" ]] || left="$1"
  printf '%s.%03d' $((left / 1000)) $((left % 1000))
}
_SH_UNDO_RE='^[[:space:]]*gh[[:space:]]+pr[[:space:]]+ready[[:space:]]+(--undo|--undo[[:space:]]+#?[0-9]+|#?[0-9]+[[:space:]]+--undo)[[:space:]]*$'
_SH_PRJSON=""
_SH_PRNUM=""
_sh_gate() {
  local view recs base="" cur="" rec="" why tp msg kind a b c d e f g h x y z json head dur dup hb
  local psel prepo pdir ocmt="" hnames="" hsrc="" phead=""
  local -a heads=() held=() sels=() hdirs=() seen=() to=()
  local unres=0 runs=0 merges=0 late=0 anyhold=0 noperl=0 tokfail=0 trc=0 tlcur=0 oid="" one="" us=$'\x1f'
  _SH_T0=$(_sh_now_ms)
  # 1. Prefilter (every Bash/Monitor call pays only this): linear, and a fork only when a quote is present.
  if [[ "$CMD" =~ $_SH_QRE ]]; then view=$(printf '%s' "$CMD" | LC_ALL=C tr -d "$_SH_QCH"); else view="$CMD"; fi
  [[ "$view" =~ $_SH_PRE ]] || return 0
  # The per-call bound: timeout, else gtimeout, else the bash watchdog _sh_bounded (stock macOS has neither).
  if command -v timeout >/dev/null 2>&1; then to=(timeout -k 2); elif command -v gtimeout >/dev/null 2>&1; then to=(gtimeout -k 2)
  else to=(_sh_bounded); fi
  # 2. Runs, read by the tokenizer inside the gate's budget: running out of it is an unparseable command (BAD, a run
  # with an unknown head); any other non-zero exit is its own cause, TOKFAIL. Without perl there is no tokenizer:
  # only a `pr merge|ready`, `pulls/<n>/merge` or `PullRequest` match on the normalised text is a run.
  if [[ "$_SH_PERL" != 1 ]]; then
    [[ "$view" =~ $_SH_NOPERL_RE ]] || return 0
    recs="NOPERL"
  else
    dur=$(_sh_left_s) || dur="1.000"
    recs=$(printf '%s' "$CMD" | "${to[@]}" "$dur" perl "$_SH_TOK_PL" gate 2>/dev/null) || trc=$?
    if [[ "$trc" != 0 ]]; then
      if _sh_left_s >/dev/null; then recs="TOKFAIL"; _sh_tok_warn gate "$trc"; else recs="BAD"; fi
    fi
  fi
  [[ -n "$recs" ]] || return 0
  # Two de-escalations pass: a disarm-only command, and `gh pr ready --undo [<N>]` as the whole command.
  merge_disarm_only "$CMD" && return 0
  [[ ! "$CMD" =~ $_SH_UNDO_RE ]] || return 0
  declare -F read_hold >/dev/null 2>&1 && declare -F hold_path >/dev/null 2>&1 || return 0
  if [[ -n "$HOOK_CWD" && -d "$HOOK_CWD" ]] && git -C "$HOOK_CWD" rev-parse --git-dir >/dev/null 2>&1; then
    base="$HOOK_CWD"; cur=$(git -C "$HOOK_CWD" branch --show-current 2>/dev/null || true)
    [[ -z "$cur" ]] || heads+=("$cur"$'\t'"$base")
  else
    # N6: a cwd outside any repository looks up holds in the repository this hook belongs to.
    base=$(git -C "$(dirname "${BASH_SOURCE[0]}")" rev-parse --show-toplevel 2>/dev/null || true)
  fi
  [[ -z "$base" ]] || hdirs+=("$base")
  while IFS="$us" read -r kind a b c d e f g h; do
    [[ -n "$kind" ]] || continue
    runs=$((runs + 1))
    case "$kind" in
      INV) # verb sel repo unresolved dir last mhc comment
           [[ "$a" != merge ]] || merges=$((merges + 1))
           x=$(_sh_absdir "$e") || x=""
           if [[ -n "$x" ]] && git -C "$x" rev-parse --git-dir >/dev/null 2>&1; then hdirs+=("$x"); else x=""; fi
           if [[ "$d" == 1 ]]; then
             unres=1
           elif [[ -z "$b" ]]; then
             # Target-less: the branch checked out where it runs (the session's cwd, or a literal `cd` target).
             if [[ -z "$e" && -n "$cur" ]]; then tlcur=1
             elif [[ -n "$x" ]] && head=$(git -C "$x" branch --show-current 2>/dev/null) && [[ -n "$head" ]]; then
               heads+=("$head"$'\t'"$x")
             else
               unres=1
             fi
           else
             [[ ! "$b" =~ /pull/([0-9]+) ]] || b="${BASH_REMATCH[1]}"
             sels+=("${b#\#}$us$c$us${x:-$base}")
           fi
           [[ "$a" != merge || "$f" != 1 || "$g" == 1 ]] || { one="${b#\#}$us$c$us${x:-$base}"; ocmt="$h"; } ;;
      API) # sel repo unresolved dir
           x=$(_sh_absdir "$d") || x=""
           if [[ -n "$x" ]] && git -C "$x" rev-parse --git-dir >/dev/null 2>&1; then hdirs+=("$x"); else x=""; fi
           if [[ "$c" == 1 ]]; then unres=1; else sels+=("$a$us$b$us${x:-$base}"); fi ;;
      NOPERL) unres=1; noperl=1 ;;
      TOKFAIL) unres=1; tokfail=1 ;;
      *)   unres=1 ;;
    esac
  done <<<"$recs"
  # 3. No hold record in any repository this command can touch: nothing to gate, and no network call. The
  # records found are named in an unresolved refusal (each record's own `branch=` line).
  for x in ${hdirs[@]+"${hdirs[@]}"}; do
    y=$(cd "$x" && hold_path probe 2>/dev/null) || continue
    for z in "${y%/*}"/*.hold; do
      [[ -f "$z" ]] || continue
      anyhold=1
      hb=$(grep -m1 '^branch=' "$z" 2>/dev/null | cut -d= -f2- | LC_ALL=C tr -d '\000-\037\177') || hb=""
      hb="${hb:-${z##*/}}"
      [[ " $hnames " == *" $hb "* ]] || hnames+="${hnames:+, }$hb"
    done
  done
  [[ "$anyhold" == 1 ]] || return 0
  _SH_CMDT="${CMD#"${CMD%%[![:space:]]*}"}"; _SH_CMDT="${_SH_CMDT%"${_SH_CMDT##*[![:space:]]}"}"
  # 4. Held heads. Local ones first (no network), then each distinct selector through gh, one at a time
  # inside the gate's budget; stop as soon as the verdict is known (P3').
  for x in ${heads[@]+"${heads[@]}"}; do
    if _sh_check "${x%%$'\t'*}" "${x#*$'\t'}"; then [[ -z "$cur" || "$x" != "$cur"$'\t'"$base" ]] || hsrc=cur; break; fi
  done
  if [[ "${#held[@]}" -eq 0 && "$unres" == 0 ]]; then
    for x in ${sels[@]+"${sels[@]}"}; do
      dup=0; for y in ${seen[@]+"${seen[@]}"}; do [[ "$y" != "$x" ]] || dup=1; done
      [[ "$dup" == 0 ]] || continue
      seen+=("$x")
      IFS="$us" read -r a b d <<<"$x"
      [[ -n "$a" && "$a" != -* && -n "$d" ]] || { unres=1; break; }
      dur=$(_sh_left_s 10000) || { late=1; break; }
      json=$(cd "$d" && "${to[@]}" "$dur" gh pr view "$a" ${b:+-R "$b"} \
               --json headRefName,headRefOid,isCrossRepository,state 2>/dev/null) || json=""
      head=$(jq -r '.headRefName // "" | strings' <<<"$json" 2>/dev/null || true)
      if [[ -z "$head" ]]; then
        if _sh_left_s >/dev/null; then unres=1; else late=1; fi
        break
      fi
      # The review gate below reads the same PR from the session cwd: it reuses this answer (one call, not two).
      if [[ -z "$b" && "$d" == "$HOOK_CWD" && "$a" =~ ^[0-9]+$ ]]; then _SH_PRJSON="$json"; _SH_PRNUM="$a"; fi
      if _sh_check "$head" "$d"; then
        [[ "$one" != "$x" ]] || { oid=$(jq -r '.headRefOid // "" | strings' <<<"$json" 2>/dev/null || true); phead="$head"; }
        break
      fi
    done
  fi
  [[ "${#held[@]}" -gt 0 || "$unres" == 1 || "$late" == 1 ]] || return 0
  # N9 when the held head was found locally (no lookup yet): one bounded `gh pr view` of the single trailing merge's
  # PR (its selector, or the branch a target-less merge runs on), for the pin and for the cause below.
  if [[ "${#held[@]}" -gt 0 && -z "$oid" && "$runs" == 1 && "$merges" == 1 && -n "$one" ]]; then
    IFS="$us" read -r psel prepo pdir <<<"$one"
    [[ -n "$psel" ]] || psel=$(git -C "$pdir" branch --show-current 2>/dev/null || true)
    if [[ -n "$psel" && "$psel" != -* ]] && dur=$(_sh_left_s 10000); then
      json=$(cd "$pdir" && "${to[@]}" "$dur" gh pr view "$psel" ${prepo:+-R "$prepo"} \
               --json headRefName,headRefOid,isCrossRepository,state 2>/dev/null) || json=""
      oid=$(jq -r '.headRefOid // "" | strings' <<<"$json" 2>/dev/null || true)
      phead=$(jq -r '.headRefName // "" | strings' <<<"$json" 2>/dev/null || true)
      if [[ -n "$phead" && -z "$prepo" && "$pdir" == "$HOOK_CWD" && "$psel" =~ ^[0-9]+$ ]]; then
        _SH_PRJSON="$json"; _SH_PRNUM="$psel"
      fi
    fi
  fi
  why="this command merges or readies a held PR"
  if [[ "$noperl" == 1 ]]; then
    why="a hold exists in this repository and perl is not installed, so the gate cannot tell a run from a mention"
  elif [[ "$tokfail" == 1 ]]; then
    why="a hold exists in this repository and the gate's tokenizer failed (perl exited $trc), so it cannot tell a run from a mention; report it, the hook's lib/sh-tok.pl needs fixing"
  elif [[ "${#held[@]}" -eq 0 && "$late" == 1 ]]; then
    why="a hold exists in this repository and the gate's $((_SH_DEADLINE_MS / 1000)) s budget ran out before every PR head resolved"
  elif [[ "${#held[@]}" -eq 0 ]]; then
    why="a hold exists in this repository and this command's PR head cannot be resolved (holds found: ${hnames:-none}). Re-run with a literal PR number (\`gh pr merge <N> …\`), or a target-less merge from the PR's own checkout; an unheld PR then passes with no go"
  elif [[ "$hsrc" == cur && "$tlcur" == 0 && "$phead" != "$cur" ]]; then
    # Held through the session's own branch, while the command names another (or an unresolved) PR.
    why="this session's branch $cur is held; any merge or ready run from it needs the go"
  fi
  # N9: for one merge that ends the command, show it pinned to the head the owner is approving; the pin goes
  # before a trailing `# comment`, never into it.
  if [[ "$runs" == 1 && "$merges" == 1 && "$oid" =~ ^[0-9a-f]{40}$ ]]; then
    if [[ -z "$ocmt" ]]; then
      _SH_SUGGEST="$_SH_CMDT --match-head-commit $oid"
    elif [[ "$_SH_CMDT" == *"$ocmt" ]]; then
      x="${_SH_CMDT%"$ocmt"}"; x="${x%"${x##*[![:space:]]}"}"
      _SH_SUGGEST="$x --match-head-commit $oid $ocmt"
    fi
  fi
  tp=$(jq -r '.transcript_path // "" | strings' <<<"$__HI_RAW" 2>/dev/null || true)
  [[ -n "$tp" && -f "$tp" && -r "$tp" ]] || _sh_deny "$why, and no readable transcript_path to find the owner's go" "${held[*]}" "$rec"
  # The latest owner message. 4 MiB of tail holds many turns; the latest owner record is near the end.
  # shellcheck disable=SC2016  # jq program, not shell expansion
  msg=$(tail -c 4194304 "$tp" 2>/dev/null | jq -R -r '
      def txt: if type == "string" then . elif type == "array"
               then (map(objects | select(.type == "text") | .text | strings) | join("\n")) else "" end;
      fromjson? | objects | select(.isSidechain != true)
      | if .type == "user" and (.origin | type) == "object" and .origin.kind == "human"
           and .isMeta != true and .isCompactSummary != true
        then ((.message | objects | .content) // "") | txt
        elif .type == "attachment" and (.attachment | type) == "object"
           and .attachment.type == "queued_command" and .attachment.commandMode == "prompt"
           and (.attachment.origin | type) == "object" and .attachment.origin.kind == "human"
        then (.attachment.prompt // "") | txt
        else empty end
      | tojson' 2>/dev/null | tail -n 1 | jq -r '. // ""' 2>/dev/null) \
    || _sh_deny "$why, and the transcript could not be parsed" "${held[*]}" "$rec"
  # N8/W3: `go` (optionally `,` `.` `!` `:`, which a backtick may follow directly: go:`cmd`), then ONLY the
  # command: bare, one backtick span, or one fenced block.
  # shellcheck disable=SC2016  # jq program
  if jq -n -e --arg m "$msg" --arg c "$_SH_CMDT" '
       def trim: gsub("^\\s+|\\s+$"; "");
       ($m | sub("^\\s*[Gg][Oo][,.!:]?"; "") | trim) as $r
       | ($m | test("^\\s*go([,.!:]?(\\s|$)|[,.!:]`)"; "i"))
         and (($r == $c)
           or ([$r | capture("^`(?<x>[^`\\n]+)`[.!]?$")] | map(.x | trim) | any(. == $c))
           or ([$r | capture("^```[^\\n]*\\n(?<x>[\\s\\S]*?)\\n?```[.!]?$")] | map(.x)
               | map(select(test("```") | not) | trim) | any(. == $c)))' >/dev/null 2>&1; then
    _SH_PASSED=1
    return 0
  fi
  _sh_deny "$why, and the owner's latest message is not a go holding only this exact command" "${held[*]}" "$rec"
}
_sh_gate
# Registered for Monitor too (R1), for the gate ONLY: a Monitor command never runs the sync or review gates below.
[[ "${HOOK_TOOL_NAME:-}" != "Monitor" ]] || exit 0

# Early exit: only intercept gh pr merge commands.
# Word boundary (\s|$) prevents false positives on hypothetical merge-* subcommands.
# Chain operator pattern from guardrails.sh catches chained commands.
# Runs against $SCAN (quote-stripped), not $CMD, per the #4600 fix above.
# #10248 landed: ${SOLEUR_BOUNDARY_PFX:-} between the boundary and `gh` is the
# shared wrapper-prefix fragment (plugins/soleur/scripts/lib/wrapper-boundary.sh),
# loaded once via lib/incidents.sh — keep the interpolation, do NOT restate atoms
# per-site; the census test derives every anchored site and fails on hand-rolled
# copies.
if ! grep -qE '(^|&&|\|\||;|\s--\s)\s*('"${SOLEUR_BOUNDARY_PFX:-}"'[[:space:]]+)*gh\s+pr\s+merge(\s|$)' <<<"$SCAN"; then
  exit 0
fi
# One line per REAL `gh pr merge` invocation (the detector's own anchor), carrying its argument text.
# `|| true`: a no-match grep exits 1 under pipefail and would abort the hook (fail-open).
_merge_args() {
  grep -oE '(^|&&|\|\||;|[[:space:]]--[[:space:]])[[:space:]]*('"${SOLEUR_BOUNDARY_PFX:-}"'[[:space:]]+)*gh[[:space:]]+pr[[:space:]]+merge([[:space:]][^;&|]*)?' <<<"$1" \
    | sed -E 's/^(&&|\|\||;|[[:space:]]--[[:space:]])?[[:space:]]*('"${SOLEUR_BOUNDARY_PFX:-}"'[[:space:]]+)*gh[[:space:]]+pr[[:space:]]+merge//' || true
  # The strip replays the grep's own prefix shape (boundary + wrapper atoms),
  # never `^[^g]*` — an env-assignment's `g` (`X=g rtk gh pr merge 5`) would
  # strand it; and never `.*`, which would skip to the LAST `gh pr merge` in
  # the segment (`… 4243 # gh pr merge 4242`).
}
_scan_args=$(_merge_args "$SCAN")

# Help pass-through (#9454): `gh pr merge --help` / `-h` merges nothing, so when EVERY invocation in the
# quote-stripped $SCAN carries an argument token exactly `--help` or `-h`, exit 0 now — no sync, no push, no
# review-evidence deny. Quoted text is blanked in $SCAN, so `--body "--help"` is not a help form; a single real
# merge anywhere (`gh pr merge --help && gh pr merge 5`) keeps the hook running. No invocation parsed → no skip.
# The help bit comes from the shared tokenizer (`_sh_tok args`, the session-hold gate's own classifier, Q1): a
# trailing shell comment is cut first (`gh pr merge 5 # -h` is a real merge), and the token after a
# value-taking flag (or a bundle ending in one, `-st`) or a bare redirection operator is its value, never a
# help flag: `--squash --subject --help` and `-st --help` merge with subject "--help"; `> --help` is a file.
# A tokenizer failure is "not help" (reported, never silent), so the hook keeps running. Without perl the
# pre-tokenizer awk read applies (the same rules on whitespace words), so a help call still exits here (#9454).
if [[ -n "$_scan_args" && "$_SH_PERL" != 1 ]]; then
  if awk '{ sub(/[[:space:]]#.*$/, ""); n = split($0, t, /[[:space:]]+/); h = 0; sk = 0
            for (i = 1; i <= n; i++) { x = t[i]; if (x == "") continue
              if (sk) { sk = 0; continue }
              if (x ~ /^(--subject|--body|--body-file|--match-head-commit|--author-email|--repo)$/) { sk = 1; continue }
              if (x ~ /^-[A-Za-z]*[tbFAR]$/) { sk = 1; continue }
              if (x ~ /^[0-9]*(<|<<<|>|>>|>[|]|&>|&>>|<>)$/) { sk = 1; continue }
              if (x == "--help" || x == "-h") h = 1 }
            if (!h) bad = 1 } END { exit bad }' <<<"$_scan_args"; then
    exit 0
  fi
elif [[ -n "$_scan_args" ]]; then
  _hrc=0; _help_rows=$(_sh_tok args <<<"$_scan_args") || _hrc=$?
  [[ "$_hrc" == 0 ]] || _sh_tok_warn args "$_hrc"
  if [[ "$_hrc" == 0 && -n "$_help_rows" && "$(cut -f3 <<<"$_help_rows" | sort -u)" == "1" ]]; then
    exit 0
  fi
fi
# Disarm pass-through (#13441): `gh pr merge <N> --disable-auto` merges nothing, and review-evidence-comment.md
# requires it BEFORE a CI-fix push, so a dirty tree or a missing review must not refuse it. Judged on the RAW
# $CMD (never $SCAN, whose blanked quotes would hide a quoted flag or `"$(...)"`), and only when the WHOLE
# command is disarms (lib/incidents.sh merge_disarm_only); anything else keeps the hook running.
if merge_disarm_only "$CMD"; then
  exit 0
fi
# Note: the `\s--\s` alternative catches the with_lock wrapped form
# (`bash session-state.sh with_lock merge-main 600 -- gh pr merge ...`)
# so the wrapped form does NOT bypass the review-evidence gate, the
# uncommitted-changes check, or the origin/main auto-sync.

# Working directory from hook input. `.cwd` is the SESSION's anchored directory,
# not where an in-command `cd` lands — a root-anchored subagent running
# `cd <worktree> && gh pr merge N` still reports the root here (#8778). So it
# locates a git repository and the sync target; it does not decide WHICH commits
# the review gate reads — the PR-head resolver below does.
WORK_DIR="$HOOK_CWD"
if [[ -z "$WORK_DIR" ]] || [[ ! -d "$WORK_DIR" ]]; then
  exit 0
fi

# Verify we are in a git repository
if ! git -C "$WORK_DIR" rev-parse --git-dir >/dev/null 2>&1; then
  exit 0
fi


# Resolve current branch for main/master skip and detached HEAD handling
CURRENT_BRANCH=$(git -C "$WORK_DIR" rev-parse --abbrev-ref HEAD 2>/dev/null)

# Skip if already on main/master -- nothing to sync (the agent is merging a PR
# *into* main, not from it). This also skips the review gate for a session
# anchored on main, the same cwd-dependence #8778 fixes elsewhere; kept because
# the soleur:schedule template merges bot PRs from a main checkout (#8791).
if [[ "$CURRENT_BRANCH" == "main" ]] || [[ "$CURRENT_BRANCH" == "master" ]]; then
  exit 0
fi

# Refresh origin/main BEFORE the review-evidence gate (#6724).
#
# Both local signals below are scoped with `origin/main..<evidence tip>`, so they are only
# as accurate as the locally-cached origin/main ref. A stale ref silently widens
# that range and lets commits already on main count as this branch's own review
# evidence — which re-opens the vacuity the scoping exists to close. This hook
# in particular merges origin/main in and pushes, so on a second merge attempt
# the cached ref is guaranteed to be behind unless it is refreshed here.
#
# This deliberately does NOT exit on failure. The sync logic further down fails
# open on a network error, which is correct for syncing; but if the fetch kept
# that behaviour at this position, any network failure would return 0 BEFORE the
# gate ran, turning "unplug the network" into a universal gate bypass. The
# outcome is recorded and acted on after the gate instead.
FETCH_OK=1
if ! git -C "$WORK_DIR" fetch --no-tags origin main >/dev/null 2>&1; then
  FETCH_OK=0
fi

# PR-head evidence range (#8778). The gate must read the commits GitHub will
# merge, not the session's HEAD (`.cwd` is the session anchor, not where an
# in-command `cd` lands). States (the #8778 plan's L/O/P/N table):
#   L legacy — the merge target is not ONE bare PR number in this repository
#              (see "Which PR is being merged" below), or gh did not answer with
#              a 40-hex head oid: today's `origin/main..HEAD` in the session cwd.
#   O own    — the cwd IS PR N's branch and descends from its head: keep
#              `origin/main..HEAD`, so a trailer commit not yet pushed still counts
#              (ship-unpushed-commits-gate.sh denies a merge that leaves it
#              unpushed; this state leans on that sibling, see its T11 ordering).
#   P PR     — otherwise, when the head commit is local (after fetching
#              refs/pull/<N>/head if needed): `origin/main..<oid>`.
#   N none   — the head cannot be fetched, the PR is not OPEN, or it comes from a
#              fork (its author wrote every commit in the range, so a trailer
#              there is self-asserted): Signals 1-2 are skipped and only Signal 3
#              (a code-review-labelled issue, which needs triage rights) can allow.
EVIDENCE_TIP="HEAD"
RANGE_SOURCE="session cwd $WORK_DIR"
PR_HEAD_NUMBER=""
PR_HEAD_OID=""
PR_HEAD_REF=""
_state=""
OWN_CHECKOUT=0
SAME_BRANCH=0

# Which PR is being merged. Every REAL `gh pr merge` invocation is parsed with
# the detector's own anchor, in BOTH $SCAN (quoted text blanked) and $CMD (raw):
# a number must survive quote-stripping unchanged (`877"9"` strips to `877`), and
# text that merely mentions `gh pr merge 1` (an `echo`, a comment) is not an
# invocation. The resolver runs only when every invocation's first argument is
# the SAME bare PR number and nothing points gh at another repository;
# otherwise the reason is carried into the deny text. `|| true` on each capture:
# a no-match grep exits 1 under pipefail and would abort the hook (fail-open).
# `_merge_args` and `_scan_args` are defined above, at the help-form pass-through.
_cmd_args=$(_merge_args "$CMD")

# Same-repository -R/--repo/GH_REPO/GH_HOST normalisation (#9401). A `gh pr
# merge` scoped to THIS repository resolves the PR head exactly as the flagless
# form does — every drain/one-shot reference emits `gh pr merge -R <repo> <N>`,
# which the unconditional refusal below used to pin in state L forever, so the
# gate then graded the SESSION's HEAD rather than the PR's commits.
#
# The proof is symmetric: every repo-pointer operand sighted on EITHER the
# quote-stripped or the raw side is normalised to (host, owner/repo) and
# compared against the session checkout's `origin`. Only when every operand
# proves same-repo are the flag tokens stripped from BOTH arg residues, so the
# bare-number and scan/cmd-agreement arms below see equal text. Any foreign,
# malformed or unverifiable operand leaves the residues untouched and the
# original deny arm fires unchanged. An origin whose URL is not a parseable
# remote (a local-path checkout) proves nothing → refused, as today. A quoted
# operand arrives blanked on the $SCAN side, so the two sides disagree on the
# proof and the pointer stays refused — also as today.

# _repo_url_parts <url-or-operand> → "host<TAB>owner/repo" lowercased, or a
# blank pair when unparseable. Covers https://h/o/r(.git), ssh://[u@]h[:p]/o/r,
# scp-style [u@]h:o/r, a HOST/o/r operand, and a bare o/r (empty host).
_repo_url_parts() {
  local u="$1" host="" slug="" rest=""
  case "$u" in
    *://*)  rest="${u#*://}"
            [[ "$rest" == */* ]] || { printf '\t\n'; return; }
            host="${rest%%/*}"; slug="${rest#*/}" ;;
    *:*/*)  host="${u%%:*}"; slug="${u#*:}" ;;   # scp-style [user@]host:o/r
    */*/*)  host="${u%%/*}"; slug="${u#*/}" ;;   # HOST/OWNER/REPO operand
    */*)    slug="$u" ;;                         # bare OWNER/REPO
    *)      printf '\t\n'; return ;;
  esac
  host="${host##*@}"; host="${host%%:*}"
  slug="${slug%/}"; slug="${slug%.git}"
  [[ -n "$slug" && "$slug" == */* && "$slug" != */*/* ]] || { host=""; slug=""; }
  # tr, not ${x,,} — bash 4 case-folding is a parse error on stock macOS bash
  # 3.2 (repo convention; the failure would silently dead-code the -R arm).
  printf '%s\t%s\n' "$host" "$slug" | tr '[:upper:]' '[:lower:]'
}

# _repo_flag_operands — one "R<tab><operand>" line per -R/--repo sighting in a
# `_merge_args` residue, "F" for a flag form that names no operand. With perl it is
# the shared tokenizer's `repos` view (`_sh_tok`, Q1): the same word split and flag
# grammar as the session-hold gate and `_strip_repo_flags`, so they agree with perl;
# without perl the pre-tokenizer awk read below applies. Other copies of the -R
# grammar: the sighting regex (the `_REPO_PTR` grep below), lib/incidents.sh
# merge_disarm_only, and the awk reads here; drift there fails closed (an unproven
# form is denied). A tokenizer failure prints nothing, and the `$(…; :)` gathers
# that call this discard its status (an env operand alone can still prove same-repo),
# so the refusal is the caller's: its `_strip_repo_flags` call site (and any `repos`
# probe beside it) denies on it.
_repo_flag_operands() {
  local rc=0
  if [[ "$_SH_PERL" == 1 ]]; then _sh_tok repos || { rc=$?; _sh_tok_warn repos "$rc"; return "$rc"; }; return 0; fi
  awk '{
    for (i = 1; i <= NF; i++) {
      t = $i
      if (t == "-R" || t == "--repo") {
        if (i < NF) { print "R\t" $(i+1); i++ } else { print "F" }
      } else if (t ~ /^--repo=/) {
        print "R\t" substr(t, 8)   # empty operand parses to nothing → refuse
      } else if (t ~ /^-[A-Za-z]*R$/) {            # bundled short form: -dR, -sR
        if (i < NF) { print "R\t" $(i+1); i++ } else { print "F" }
      } else if (t ~ /^-[A-Za-z]*R./) {            # attached operand: -Ro/r
        print "R\t" substr(t, index(t, "R") + 1)
      }
    }
  }'
}

# _repo_env_operands <text> — "R<tab><v>" per GH_REPO=, "H<tab><v>" per
# GH_HOST= assignment, the same anchored shapes the deny arm scans for.
_repo_env_operands() {
  local _t=$'\t'
  # The value ends at whitespace OR a command separator — an unquoted `;`/`&`/`|`
  # belongs to the shell, not the assignment (`export GH_REPO=o/r; gh pr merge`).
  # NOTE: this scans the RAW command too, so a quoted `GH_REPO=` mention (text
  # that never executes) fails the same-repo proof → deny. Fail-closed, low
  # rate — the pre-change posture for any env sighting was also deny.
  grep -oE '(^|[^A-Za-z0-9_])GH_(REPO|HOST)=[^[:space:];&|]*' <<<"$1" \
    | sed -E "s/^[^A-Za-z0-9_]?GH_REPO=/R${_t}/; s/^[^A-Za-z0-9_]?GH_HOST=/H${_t}/" || true
}

# _repo_pointers_same_repo — 0 iff EVERY repo-pointer operand in both arg
# residues and both raw/scan texts resolves to this checkout's origin repo.
# Reads ambient state ($_scan_args, $_cmd_args, $SCAN, $CMD, $WORK_DIR) — the
# caller must set those before invoking.
# Hostless operands (o/r, HOST/owner/repo handled above) resolve against
# GH_HOST= when set — gh's documented override — else gh's default github.com.
_repo_pointers_same_repo() {
  local _oparts _ohost _oslug _ops _gh_host _bad=0
  # Ambient env counts as operands: gh honors GH_HOST/GH_REPO exported in the
  # session env even when the command text carries none, so a hostless -R or a
  # flagless merge is steered by them. Seeding the proof from them keeps both
  # directions honest (a foreign ambient host → deny; a matching ambient host
  # lets a hostless operand prove same-repo on a GHE checkout).
  _gh_host="${GH_HOST:-}"
  # config --get, NOT remote get-url: get-url resolves url.insteadOf rewrites,
  # collapsing distinct configured URLs onto their rewrite targets — the raw
  # configured URL is what identifies the repository gh would act on.
  _oparts=$(_repo_url_parts "$(git -C "$WORK_DIR" config --get remote.origin.url 2>/dev/null || true)")
  _ohost="${_oparts%%$'\t'*}"; _oslug="${_oparts#*$'\t'}"
  [[ -n "$_oslug" ]] || return 1   # local-path or unparseable origin proves nothing
  _ops=$({ _repo_flag_operands <<<"$_scan_args"; _repo_flag_operands <<<"$_cmd_args"
          _repo_env_operands "$SCAN"; _repo_env_operands "$CMD"
          [[ -n "${GH_REPO:-}" ]] && printf 'R\t%s\n' "$GH_REPO"
          [[ -n "${GH_HOST:-}" ]] && printf 'H\t%s\n' "$GH_HOST"; :; } ) || _ops=""
  [[ -n "$_ops" ]] || return 1
  local _k _op _h _pp _ph _ps
  while IFS=$'\t' read -r _k _op; do
    [[ "$_k" == "H" ]] || continue
    _h="${_op#*://}"; _h="${_h%%/*}"; _h="${_h%%:*}"
    _h=$(printf '%s' "$_h" | tr '[:upper:]' '[:lower:]')
    [[ -n "$_h" && "$_h" == "$_ohost" ]] || _bad=1
    _gh_host="$_h"
  done <<<"$_ops"
  while IFS=$'\t' read -r _k _op; do
    case "$_k" in
      H) : ;;   # judged above
      F) _bad=1 ;;   # a flag without its operand cannot be verified
      R) _pp=$(_repo_url_parts "$_op"); _ph="${_pp%%$'\t'*}"; _ps="${_pp#*$'\t'}"
         if [[ -z "$_ps" || "$_ps" != "$_oslug" ]] \
            || [[ -n "$_ph" && "$_ph" != "$_ohost" ]] \
            || [[ -z "$_ph" && "${_gh_host:-github.com}" != "$_ohost" ]]; then
           _bad=1
         fi ;;
    esac
  done <<<"$_ops"
  [[ "$_bad" == "0" ]]
}

# _strip_repo_flags — drop every -R/--repo token(+operand) from a `_merge_args`
# residue. Runs ONLY after _repo_pointers_same_repo proved every operand
# same-repo; a residue it cannot clean must never reach the checks below. The
# shared tokenizer's `strip` view (`_sh_tok`, Q1) with perl, else the pre-tokenizer
# awk read. On a tokenizer failure the refusal is the call site's: it must never
# hand the uncleaned residue to the checks below.
_strip_repo_flags() {
  local rc=0
  if [[ "$_SH_PERL" == 1 ]]; then _sh_tok strip || { rc=$?; _sh_tok_warn strip "$rc"; return "$rc"; }; return 0; fi
  awk '{
    out = ""
    for (i = 1; i <= NF; i++) {
      t = $i
      if (t == "-R" || t == "--repo" || t ~ /^-[A-Za-z]*R$/) { i++; continue }
      if (t ~ /^--repo=/ || t ~ /^-[A-Za-z]*R./) continue
      out = out (out == "" ? "" : " ") t
    }
    print out
  }'
}

_REPO_PTR=0
_REPO_SAME=0
# Sighting regex — a -R grammar copy outside the shared tokenizer (see _repo_flag_operands).
if grep -qE '(^|[[:space:]])(--repo([[:space:]=]|$)|-[A-Za-z]*R)' <<<"$_scan_args
$_cmd_args" \
   || grep -qE '(^|[^A-Za-z0-9_])GH_(REPO|HOST)=' <<<"$SCAN
$CMD"; then
  _REPO_PTR=1
  _repo_pointers_same_repo && _REPO_SAME=1
fi
if [[ "$_REPO_SAME" == "1" ]]; then
  # A strip failure leaves `-R`, whose selector is `-` (or no line): the bare-number check below refuses it.
  _scan_args=$(_strip_repo_flags <<<"$_scan_args") || _scan_args="-R"
  _cmd_args=$(_strip_repo_flags <<<"$_cmd_args") || _cmd_args="-R"
fi

# The selector of each invocation from the shared tokenizer (`_sh_tok args`, Q1), the gate's own classifier: the
# first operand that is not a flag or a flag's value, so `--squash 4242` and `4242 --squash` resolve alike. A
# trailing `# ...` is a shell comment, so `gh pr merge #4242` names no selector (gh merges the cwd's branch: state
# L). "-" marks none; a tokenizer failure leaves no line, which no check below accepts (state L). Without perl
# there is no tokenizer: each residue's first word is the selector, as before the shared tokenizer (fix round 3).
if [[ "$_SH_PERL" == 1 ]]; then
  _tok_scan=$(_sh_tok args <<<"$_scan_args" | cut -f1 | sed 's/^$/-/' || true)
  _tok_cmd=$(_sh_tok args <<<"$_cmd_args" | cut -f1 | sed 's/^$/-/' || true)
else
  _tok_scan=$(awk '{ print ($1 == "" ? "-" : $1) }' <<<"$_scan_args" || true)
  _tok_cmd=$(awk '{ print ($1 == "" ? "-" : $1) }' <<<"$_cmd_args" || true)
fi
_pr_nums=$(sed 's/^#//' <<<"$_tok_scan" | grep -E '^[0-9]+$' | sort -u || true)
MERGE_TARGET_WHY=""
if [[ "$_tok_scan" != "$_tok_cmd" ]]; then
  MERGE_TARGET_WHY="the gh pr merge invocations differ once quoted text is removed"
elif grep -qvE '^#?[0-9]+$' <<<"$_tok_scan"; then
  MERGE_TARGET_WHY="a gh pr merge invocation does not name a bare PR number; name one PR number as its only operand"
elif [[ "$(grep -c . <<<"$_pr_nums" || true)" != "1" ]]; then
  MERGE_TARGET_WHY="more than one PR number; merge one PR per command"
elif [[ "$_REPO_PTR" == "1" && "$_REPO_SAME" != "1" ]]; then
  MERGE_TARGET_WHY="the command points gh at another repository or one the hook cannot prove is this checkout's origin (-R/--repo, GH_REPO or GH_HOST); drop the pointer and re-issue"
else
  _origin=$(git -C "$WORK_DIR" remote get-url origin 2>/dev/null || true)
  while IFS= read -r _dir; do
    [[ -n "$_dir" ]] || continue
    [[ "$_dir" == /* ]] || _dir="$WORK_DIR/$_dir"
    [[ -d "$_dir" ]] || continue
    _dir_origin=$(git -C "$_dir" remote get-url origin 2>/dev/null || true)
    if [[ -n "$_dir_origin" && "$_dir_origin" != "$_origin" ]]; then
      MERGE_TARGET_WHY="the command cd's into a checkout of another repository"
    fi
  done < <(grep -oE '(^|&&|\|\||;)[[:space:]]*(cd|pushd)[[:space:]]+[^;&|[:space:]]+' <<<"$SCAN" | awk '{ print $NF }' || true)
fi

if [[ -z "$MERGE_TARGET_WHY" ]]; then
  PR_HEAD_NUMBER="$_pr_nums"
  # timeout -> gtimeout -> unbounded (stock macOS has neither; a bare `timeout`
  # would exit 127 there and pin every Mac in L). The guarded expansion keeps an
  # empty array safe if -u is ever enabled (git-commit-secret-scan.sh precedent).
  _to=()
  if command -v timeout >/dev/null 2>&1; then _to=(timeout -k 2 10)
  elif command -v gtimeout >/dev/null 2>&1; then _to=(gtimeout -k 2 10); fi
  # From inside $WORK_DIR with no --repo: gh resolves the repository from the
  # checkout's own remotes (the pre-merge-auto-close-scan.sh precedent, #6775).
  # The session-hold gate already read this PR from this cwd (same fields): reuse that answer, no second call.
  if [[ -n "$_SH_PRJSON" && "$_SH_PRNUM" == "$PR_HEAD_NUMBER" ]]; then
    _pr_json="$_SH_PRJSON"
  else
    _pr_json=$(cd "$WORK_DIR" && ${_to[@]+"${_to[@]}"} gh pr view "$PR_HEAD_NUMBER" \
                 --json headRefName,headRefOid,isCrossRepository,state 2>/dev/null) || _pr_json=""
  fi
  # One parse; "-" sentinels because tab is IFS whitespace and an empty field
  # would shift every later one left.
  IFS=$'\t' read -r _oid _ref _xrepo _state < <(jq -r \
    '[(.headRefOid // "-"), (.headRefName // "-"), ((.isCrossRepository // false) | tostring), (.state // "-")] | @tsv' \
    <<<"$_pr_json" 2>/dev/null || true) || true
  # Validated before it reaches any git argv: a branch name or `--flag` must never
  # become a revision. headRefName never reaches git at all.
  if [[ "$_oid" =~ ^[0-9a-f]{40}$ ]]; then
    PR_HEAD_OID="$_oid"
    [[ "$_ref" == "-" ]] || PR_HEAD_REF="$_ref"
    [[ -n "$PR_HEAD_REF" && "$CURRENT_BRANCH" == "$PR_HEAD_REF" ]] && SAME_BRANCH=1
    if [[ "$_state" != "OPEN" ]]; then
      EVIDENCE_TIP=""
      RANGE_SOURCE="PR #${PR_HEAD_NUMBER} is ${_state}, not OPEN; its commits are not this merge's evidence"
    elif [[ "$_xrepo" == "true" ]]; then
      EVIDENCE_TIP=""
      RANGE_SOURCE="PR #${PR_HEAD_NUMBER} is from a fork; commits its author wrote are not review evidence, only a code-review-labelled issue counts"
    else
      _have=0
      git -C "$WORK_DIR" cat-file -e "${_oid}^{commit}" 2>/dev/null && _have=1
      if [[ "$_have" == "0" ]]; then
        # refs/pull/<N>/head, not refs/heads/<name>: it needs no branch name in a
        # git argv. Objects and FETCH_HEAD only; no branch ref moves.
        ${_to[@]+"${_to[@]}"} git -C "$WORK_DIR" fetch --no-tags --quiet origin \
          "refs/pull/${PR_HEAD_NUMBER}/head" >/dev/null 2>&1 || true
        git -C "$WORK_DIR" cat-file -e "${_oid}^{commit}" 2>/dev/null && _have=1
      fi
      if [[ "$SAME_BRANCH" == "1" && "$_have" == "1" ]] \
         && git -C "$WORK_DIR" merge-base --is-ancestor "$_oid" HEAD 2>/dev/null; then
        OWN_CHECKOUT=1
        RANGE_SOURCE="PR #${PR_HEAD_NUMBER}'s own checkout $WORK_DIR"
      elif [[ "$_have" == "1" ]]; then
        EVIDENCE_TIP="$_oid"
        RANGE_SOURCE="PR #${PR_HEAD_NUMBER} head per GitHub"
      else
        EVIDENCE_TIP=""
        RANGE_SOURCE="PR #${PR_HEAD_NUMBER} head ${_oid:0:12} not fetchable, so its commits were NOT evaluated; run: git fetch origin pull/${PR_HEAD_NUMBER}/head and re-issue (if that fetch fails, the network is the blocker, not review)"
      fi
    fi
  else
    RANGE_SOURCE+="; PR #${PR_HEAD_NUMBER} head not resolved (gh pr view gave no valid head oid: retry if it timed out, otherwise check gh auth status / gh pr view ${PR_HEAD_NUMBER})"
  fi
else
  RANGE_SOURCE+="; PR head not resolved: ${MERGE_TARGET_WHY}"
fi

# pre-merge:review-evidence-gate — Review evidence gate.
# Block gh pr merge when no review evidence exists on the branch.
# Signals 1-2 are local; Signal 3 requires network (gh API).
# Fires before the detached-HEAD exit because gh pr merge acts on a PR number:
# the resolver above reads that PR's head, so no branch checkout is needed
# (except in state L, which reads the session cwd's HEAD).

# Check 1 (legacy): todo files tagged "code-review" INTRODUCED BY THIS BRANCH.
#
# This was `grep -rl "code-review" "$WORK_DIR/todos/"` — a repo-global grep, and
# therefore structurally unfailable (#6724). todos/ is a tracked directory that
# lives on main, so a single long-lived review todo anywhere in it satisfied the
# gate for EVERY branch, forever, including branches where review never ran. The
# gate could not deny anything for as long as that file existed.
#
# `-G'code-review'` selects commits whose DIFF adds or removes a line matching
# the pattern, so this asks "did THIS BRANCH introduce review evidence?".
#
# The obvious formulation — list the paths the branch touched, then grep those
# paths — is still vacuous, just more narrowly. `git log --name-only` yields
# paths, and grep then reads whatever those paths contain IN THE CURRENT
# CHECKOUT. So a branch that merely TOUCHES a pre-existing main-side todo (a
# `resolve-todo-parallel` sweep, marking one done, a reformat) lists that path,
# grep matches the `code-review` tag that came from main, and the gate passes
# with no review having run. Matching on the diff instead of on the working
# tree closes that; it is the same class of residual the repo-global grep had.
# `-G` alone is still not enough: it matches lines ADDED **or REMOVED**, so a
# sweep that merely deletes a completed review todo (`git rm todos/...`) would
# count as evidence. So each candidate path must ALSO still carry the tag in
# evidence tip's blob — evidence that was introduced and is still there.
REVIEW_TODOS=""
REVIEW_COMMIT=""
# Never hand git an empty tip: `origin/main..` means `origin/main..HEAD`, which is
# state N's false ALLOW re-entering through the back door.
if [[ -n "$EVIDENCE_TIP" ]]; then
while IFS= read -r _todo; do
  [[ -n "$_todo" ]] || continue
  # grep -c, not grep -q: -c reads all input and never early-closes the pipe,
  # so the producer cannot take SIGPIPE and be misread as "no match" (#6992).
  if [ "$(git -C "$WORK_DIR" show "$EVIDENCE_TIP:$_todo" 2>/dev/null | grep -c "code-review" || true)" -gt 0 ]; then
    REVIEW_TODOS="$_todo"
    break
  fi
done < <(git -C "$WORK_DIR" log "origin/main..$EVIDENCE_TIP" -G'code-review' \
           --name-only --format= -- todos/ 2>/dev/null | sort -u)

# Check 2: review commit, or the machine-emitted review trailer.
#
# The `Reviewed-By-Soleur:` trailer is the durable signal, emitted by
# plugins/soleur/skills/review/scripts/emit-review-trailer.sh. It exists because
# a zero-finding review legitimately produces no artifacts and no commit, so the
# message-pattern signals below cannot fire for it — the gate would deny exactly
# the branches that were clean (#6724).
#
# The two message patterns are retained as legacy fallbacks for branches
# reviewed before the trailer existed: "refactor: add code review findings" and
# the "review: <summary> (P<N>)" fix-inline convention (with an OPTIONAL
# conventional-commit scope -- this repo writes `review(6178): ...`, which a
# bare `review: ` regex misses, reading as "review never ran"; PR #6933) from
# rf-review-finding-default-fix-inline (post-#2374).
REVIEW_COMMIT=$(git -C "$WORK_DIR" log "origin/main..$EVIDENCE_TIP" --oneline 2>/dev/null \
  | grep -E "^[a-f0-9]+ (refactor: add code review findings|review(\([^)]*\))?: )" || true)
if [[ -z "$REVIEW_COMMIT" ]]; then
  REVIEW_COMMIT=$(git -C "$WORK_DIR" log "origin/main..$EVIDENCE_TIP" \
    --format='%(trailers:key=Reviewed-By-Soleur,valueonly)' 2>/dev/null \
    | grep '[^[:space:]]' || true)
fi
fi

# Check 3 (current): GitHub issues with "code-review" label referencing this PR.
# Coupled to review-todo-structure.md issue body template ("**Source:** PR #<number>").
# Fail open if gh is unavailable or network fails (Signal 3 is additive, not required).
REVIEW_ISSUES=""
if [[ -z "$REVIEW_TODOS" ]] && [[ -z "$REVIEW_COMMIT" ]]; then
  # Only run the network check if local signals found nothing.
  # The PR number is the resolver's parse above (#8778), so Signals 1-2 and
  # Signal 3 read the same PR. #7409's repeated locked/unlocked arms name the SAME
  # number and resolve to one (an unbounded extraction made the search phrase
  # "PR #N\nN" and denied a PR that had evidence). When the target could not be
  # tied to one PR of this repository, Signal 3 is skipped rather than guessed,
  # except for a merge naming no number at all (legacy branch lookup).
  PR_NUMBER="$PR_HEAD_NUMBER"
  if [[ -z "$PR_NUMBER" && -z "$_pr_nums" ]] \
     && ! grep -qE '(^|[[:space:]])(--repo([[:space:]=]|$)|-[A-Za-z]*R)' <<<"$_scan_args"; then
    # No PR number in command args -- fall back to branch-based lookup
    PR_NUMBER=$(gh pr list --repo "$(git -C "$WORK_DIR" remote get-url origin 2>/dev/null | sed 's|.*github.com[:/]||;s|\.git$||')" \
      --head "$CURRENT_BRANCH" --state open --json number --jq '.[0].number // empty' 2>/dev/null || true)
  fi
  if [[ -n "$PR_NUMBER" ]]; then
    # Wrap the phrase in literal quotes so GitHub search treats "PR #N" as an
    # exact phrase (otherwise `#123` tokenizes loosely and matches unrelated
    # issues that happen to reference the PR prefix — confirmed in soleur/#2186
    # session when search "PR #123" returned issues that never mentioned 123).
    REVIEW_ISSUES=$(gh issue list --label code-review --state all --search "\"PR #${PR_NUMBER}\"" \
      --limit 1 --json number --jq '.[0].number // empty' 2>/dev/null || true)
  fi
fi

# A stale origin/main makes BOTH local signals untrustworthy in the UNSAFE
# direction, so they are discarded rather than merely warned about (#6724).
#
# Hoisting the fetch above the gate stopped a network failure from
# short-circuiting the gate, but recording FETCH_OK without acting on it left a
# verified bypass: with origin/main stale, `origin/main..HEAD` widens to include
# commits already on main, and this hook MERGES origin/main on every successful
# run — so after one pass a branch inherits main's whole `review:` history.
# Measured: a branch with zero review evidence of its own PASSES the gate in
# that state. This PR makes it strictly worse, because emit-review-trailer.sh
# guarantees main's history is dense with `review:` subjects and trailers.
#
# Signal 3 is unaffected (it queries the remote by PR number, not the local
# range), so a fetch failure degrades to Signal-3-only rather than to a bypass.
# The same widening applies to any evidence tip, not only HEAD.
if [[ "$FETCH_OK" != "1" ]]; then
  REVIEW_TODOS=""
  REVIEW_COMMIT=""
fi

if [[ -z "$REVIEW_TODOS" ]] && [[ -z "$REVIEW_COMMIT" ]] && [[ -z "$REVIEW_ISSUES" ]]; then
  emit_incident "rf-never-skip-qa-review-before-merging" deny \
    "Never skip QA/review before merging. Full pipeline:" "$CMD"
  # The range actually read, derived from the tip so the label cannot drift from it.
  _range="origin/main..${EVIDENCE_TIP:0:12}"
  [[ -n "$EVIDENCE_TIP" && "$FETCH_OK" == "1" ]] || _range="none (local signals skipped)"
  _notes=""
  [[ "$FETCH_OK" == "1" ]] || _notes+=" origin/main could not be fetched, so the local signals were discarded: run git fetch origin main and re-issue."
  # Where to fix it. A subagent's cwd resets per call, so name the PR's checkout.
  _where=""
  if [[ -n "$PR_HEAD_REF" && "$OWN_CHECKOUT" != "1" ]]; then
    _wt=$(git -C "$WORK_DIR" worktree list --porcelain 2>/dev/null \
      | awk -v b="branch refs/heads/$PR_HEAD_REF" '/^worktree /{w=substr($0,10)} $0==b{print w; exit}' || true)
    if [[ -n "$_wt" ]]; then
      _where=" Run the trailer script and the push from PR #$PR_HEAD_NUMBER's checkout: cd $_wt first (the gate reads the PR head as pushed, so an unpushed trailer there does not count)."
    else
      _where=" Run the trailer script and the push from a checkout of PR #$PR_HEAD_NUMBER's branch ($PR_HEAD_REF); the gate reads the PR head as pushed."
    fi
  fi
  # A PR that is not OPEN cannot be merged again: the review, trailer, push and re-issue advice would add
  # commits to, or recreate, a finished branch, so it is replaced (#13974 review F5). MERGED has nothing
  # left to land; CLOSED may hold unmerged work, which goes on a NEW branch and PR (CTO rulings F4, G7).
  _tail=" Run the trailer script as its own command, then git push, then re-issue gh pr merge: a chained \`emit-review-trailer.sh && gh pr merge\` is denied because this hook evaluates the whole command before any of it runs."
  _advice=" If review has NOT run: run /soleur:review. If it HAS run (or found nothing, which emits no artifacts): bash plugins/soleur/skills/review/scripts/emit-review-trailer.sh --findings <n>."
  if [[ -n "${_state:-}" && "$_state" != "-" && "$_state" != "OPEN" ]]; then
    # _notes too: its fetch-failure "and re-issue" would contradict the tail (CTO ruling G7).
    _where=""; _advice=""; _notes=""
    if [[ "$_state" == "CLOSED" ]]; then
      _tail=" PR #$PR_HEAD_NUMBER is CLOSED without merging: do not push its branch and do not re-issue gh pr merge for it. Push the work under a NEW branch name and open a new PR."
    else
      _tail=" PR #$PR_HEAD_NUMBER is $_state, so there is nothing left to merge: do not push its branch (if origin deleted it, a push recreates it) and do not re-issue gh pr merge for it. Run post-merge steps, or the merge of another PR, from a fresh worktree on origin/main."
    fi
  fi
  _deny_json '"BLOCKED: No review evidence for commits in " + $range + " (" + $source + ")." + $notes + $advice + $where + " Signals checked: todos/ tagged code-review introduced by the PR, a review: commit or Reviewed-By-Soleur: trailer, a code-review-labelled issue citing this PR. Note the scope is the PR only — evidence already on main does not count." + $tail + " A code-review issue filed only to satisfy this gate is not review."' \
    --arg range "$_range" --arg source "$RANGE_SOURCE" --arg notes "$_notes" --arg where "$_where" --arg tail "$_tail" --arg advice "$_advice"
  exit 0
fi

# Sync only the PR's own checkout (#8778). When GitHub answered and the cwd is not
# PR N's branch at or ahead of its head (state P or N), the dirty-tree check,
# `git merge origin/main` and `git push` would act on a branch that is not being
# merged. Placed BEFORE the detached-HEAD exit so a root-anchored session is told
# too. Reported through additionalContext, which the agent sees; stderr it does not.
if [[ -n "$PR_HEAD_OID" && "$OWN_CHECKOUT" != "1" ]]; then
  if [[ "$SAME_BRANCH" == "1" ]]; then
    _skip="is PR #$PR_HEAD_NUMBER's branch but is not at or ahead of its pushed head ${PR_HEAD_OID:0:12} (behind or diverged; pull before relying on local state)"
  else
    _skip="is not PR #$PR_HEAD_NUMBER's checkout (${PR_HEAD_REF:-?} @ ${PR_HEAD_OID:0:12})"
  fi
  jq -n --arg m "Pre-merge hook: $WORK_DIR ($CURRENT_BRANCH) $_skip; skipped the uncommitted-changes check and the origin/main auto-sync. GitHub merges the PR head as pushed; if it rejects the PR as not up to date, run gh pr update-branch $PR_HEAD_NUMBER." \
    '{hookSpecificOutput: {hookEventName: "PreToolUse", additionalContext: $m}}'
  exit 0
fi

# Check for detached HEAD -- auto-sync needs a branch to push
if [[ "$CURRENT_BRANCH" == "HEAD" ]]; then
  headless_or_stderr warn "Detached HEAD state. Skipping auto-sync."
  exit 0
fi

# Deleted-remote-branch skip (#13974 review A2). After a squash-merge deletes
# origin/<branch>, a target-less merge from the merged branch's checkout (state L)
# still finds main past its merge-base, so the sync below would merge origin/main
# and `git push origin HEAD`, recreating the deleted branch on origin. Ask origin
# for the branch by its full refname (`refs/heads/` keeps it out of flag position):
# rc 2 (no such ref) skips the sync and says why; rc 0 (present) keeps the sync;
# any other answer (a timeout, a read failure) also skips it, with its own note
# (CTO ruling G1): a push that recreates a deleted branch costs more than one
# skipped sync, and a failed origin/main fetch skips the sync the same way.
# Bounded at 20 s like the queue-wait read below. State L only: an OPEN PR's own checkout (state O) proves its head
# branch exists, so it is never asked. The branch counts as pushed when the stale
# tracking ref refs/remotes/origin/<b> still exists OR the branch's configured
# upstream is exactly that ref (branch.<b>.remote origin + branch.<b>.merge
# refs/heads/<b>: `git push -u` writes them, and `git fetch --prune`, which
# cleanup-merged runs, deletes the tracking ref but leaves the config; CTO ruling
# F5). `for-each-ref %(upstream)` reads the config without needing the ref. Residual: a branch pushed without -u and then pruned looks never-pushed and
# keeps today's sync. A never-pushed branch is not asked: it has no PR a target-less
# merge can act on, and the existing rows pin its sync. The rc-2 exit sits before the
# uncommitted-changes check, so a gone branch is reported as gone, not as dirty; the
# inconclusive skip is emitted after it, so a live branch with a dirty tree is still
# denied when origin cannot answer (#13974 panel 2, A1).
_gone_unconfirmed=0
if [[ -z "$PR_HEAD_OID" ]] && {
  git -C "$WORK_DIR" rev-parse --verify -q "refs/remotes/origin/$CURRENT_BRANCH" >/dev/null 2>&1 \
    || [[ "$(git -C "$WORK_DIR" for-each-ref --format='%(upstream)' "refs/heads/$CURRENT_BRANCH" 2>/dev/null)" == "refs/remotes/origin/$CURRENT_BRANCH" ]]
}; then
  _gone_rc=0
  _gone_to=()
  if command -v timeout >/dev/null 2>&1; then _gone_to=(timeout -k 2 20)
  elif command -v gtimeout >/dev/null 2>&1; then _gone_to=(gtimeout -k 2 20); fi
  GIT_TERMINAL_PROMPT=0 ${_gone_to[@]+"${_gone_to[@]}"} git -C "$WORK_DIR" ls-remote --exit-code origin "refs/heads/$CURRENT_BRANCH" >/dev/null 2>&1 || _gone_rc=$?
  if [[ "$_gone_rc" -eq 2 ]]; then
    jq -n --arg branch "$CURRENT_BRANCH" '{
      hookSpecificOutput: {
        hookEventName: "PreToolUse",
        additionalContext: ("Pre-merge hook: origin/" + $branch + " no longer exists (the PR merged or its branch was deleted); skipped the origin/main sync so no push recreates it. Run post-merge steps from a fresh worktree on origin/main. If the PR was closed without merging, push the work under a NEW branch name and open a new PR.")
      }
    }'
    exit 0
  fi
  [[ "$_gone_rc" -eq 0 ]] || _gone_unconfirmed=1
fi

# Check for uncommitted changes (tracked files only -- untracked files
# cannot conflict with merge and should not block it).
# Skip if not inside a work tree (bare repo context): git diff --quiet HEAD
# returns 128 and git diff --cached --quiet returns 1 (empty index vs HEAD),
# both false positives. Fail open in bare repo setups (#1386).
if [[ "$(git -C "$WORK_DIR" rev-parse --is-inside-work-tree 2>/dev/null)" == "true" ]]; then
  if ! git -C "$WORK_DIR" diff --quiet HEAD 2>/dev/null || \
     ! git -C "$WORK_DIR" diff --cached --quiet 2>/dev/null; then
    emit_incident "hr-when-a-command-exits-non-zero-or-prints" deny \
      "When a command exits non-zero or prints a warning" "$CMD"
    _deny_json '"BLOCKED: Uncommitted changes detected. Commit before merging."'
    exit 0
  fi
fi

# The inconclusive deleted-branch probe (any rc but 0 and 2, above): skip the sync, after the
# uncommitted-changes check so a dirty tree on a live branch is still denied.
if [[ "$_gone_unconfirmed" == "1" ]]; then
  jq -n --arg branch "$CURRENT_BRANCH" '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      additionalContext: ("Pre-merge hook: origin could not confirm origin/" + $branch + " exists (the probe timed out or failed); skipped the origin/main sync so no push can recreate a deleted branch. The merge itself is not blocked; if the PR already merged, run post-merge steps from a fresh worktree on origin/main.")
    }
  }'
  exit 0
fi

# The fetch itself now happens above the review-evidence gate (#6724) so that a
# network failure cannot short-circuit the gate. Its outcome is consumed here,
# preserving the original fail-open-on-network-error behaviour for SYNCING only.
if [[ "$FETCH_OK" != "1" ]]; then
  headless_or_stderr warn "Could not fetch origin/main (network error). Proceeding with merge."
  exit 0
fi

# Check if sync is needed by comparing merge-base with origin/main tip
MERGE_BASE=$(git -C "$WORK_DIR" merge-base HEAD origin/main 2>/dev/null) || true
REMOTE_MAIN=$(git -C "$WORK_DIR" rev-parse origin/main 2>/dev/null) || true

if [[ -z "$MERGE_BASE" ]] || [[ -z "$REMOTE_MAIN" ]]; then
  # Could not determine relationship -- fail open
  headless_or_stderr warn "Could not determine branch relationship with main. Proceeding with merge."
  exit 0
fi

if [[ "$MERGE_BASE" == "$REMOTE_MAIN" ]]; then
  # Already up-to-date, no sync needed
  headless_or_stderr info "Branch already up-to-date with origin/main."
  exit 0
fi

# Held-and-go'd skip (#13709 review R4). The owner's go named a command for the head as it is now; a sync
# would push a new head, restart the required checks and fail a go'd `--match-head-commit <sha>`.
if [[ "$_SH_PASSED" == "1" ]]; then
  jq -n '{hookSpecificOutput: {hookEventName: "PreToolUse",
    additionalContext: "Pre-merge hook: this held merge carries the owner'"'"'s go; skipped the origin/main sync so the head they approved stays the head that merges. If GitHub rejects it as not up to date (a base with no merge queue), sync the branch, push, then show the owner the new command with the new --match-head-commit."}}'
  exit 0
fi

# Merge-queue skip (#9454). A push to a queued PR dequeues it, and the queue builds its own
# candidate against the projected main, so syncing origin/main in and pushing is pure loss once
# the PR is queued. The read is `plugins/soleur/scripts/sync-pr-behind.sh <N> --queue-state`, the one
# copy of the query and verdict (queue_gate in the same script runs it too). It applies to every `gh pr merge` form the
# parser above resolves to ONE PR number (PR_HEAD_NUMBER: number after any flags that follow it,
# `#N`, -R/--repo/GH_REPO same-repo pointers in any position, a chained `cd <dir> &&`); a form it
# cannot resolve is state L and never reaches here.
# ONLY a positive "queued" skips: a failed, timed-out or unparseable read falls THROUGH to the
# sync below (today's behavior) so the read can never block a merge nor read as queued, but it is
# never silent: ONE warn line names the cause class (timeout | gh_error | unparseable |
# helper_missing). A PR that is not yet queued (including on a queue-enabled repo) syncs as before.
_Q_NOTE=""
if [[ -n "$PR_HEAD_NUMBER" ]]; then
  _q_state=""; _q_cause=""
  if [[ -r "$_QS_SH" ]]; then
    # STDOUT only: the helper's verdict is its first stdout line. Its stderr (a locale or profile warning, a
    # `timeout` notice) must never be parsed as the verdict — merged in, a `bash: warning: setlocale` line
    # made a queued PR read as "not queued" and the sync pushed to it.
    _q_rc=0
    _q_out=$(cd "$WORK_DIR" && bash "$_QS_SH" "$PR_HEAD_NUMBER" --queue-state 2>/dev/null) || _q_rc=$?
    # The verdict is the FIRST line that matches `<verdict> `, not the first line: stdout noise ahead of it (a profile
    # banner, a BASH_ENV echo) must not turn a queued PR into an "unparseable" read that falls through to the push.
    _q_first=$(sed -n -E '/^(queued|not_queued|dequeued) /{p;q;}' <<<"$_q_out" || true)
    if [[ "$_q_rc" -eq 0 && "$_q_first" =~ ^(queued|not_queued|dequeued)\  ]]; then
      _q_state="${BASH_REMATCH[1]}"
    else
      _q_cause=$(sed -n 's/.*cause=\([a-z_]*\).*/\1/p' <<<"$_q_out" | head -1 || true)
      _q_cause="${_q_cause:-gh_error}"
    fi
  else
    _q_cause="helper_missing"
  fi
  if [[ -n "$_q_cause" ]]; then
    headless_or_stderr warn "merge-queue read failed (cause=$_q_cause) for PR #$PR_HEAD_NUMBER — proceeding with the origin/main sync; if the PR is already queued, the push dequeues it"
    # stderr never reaches the model on an exit-0 hook: carry the same warning in additionalContext (appended
    # to whichever JSON the sync / disjoint-delta path emits below, and to the merge-conflict and push-failure deny
    # reasons, which are likewise the only text the model reads on those exits).
    _Q_NOTE=" Merge-queue state unreadable (cause=$_q_cause) for PR #$PR_HEAD_NUMBER, so the origin/main sync ran as if it were not queued; if it was queued, that push dequeued it. Re-check: bash plugins/soleur/scripts/sync-pr-behind.sh $PR_HEAD_NUMBER --queue-state; a result of dequeued: plugins/soleur/skills/ship/references/merge-queue-dequeue.md."
  fi
  if [[ "$_q_state" == "queued" ]]; then
    headless_or_stderr info "PR #$PR_HEAD_NUMBER is in the merge queue — origin/main sync skipped (a push would dequeue it)"
    jq -n --arg n "$PR_HEAD_NUMBER" '{
      hookSpecificOutput: {
        hookEventName: "PreToolUse",
        additionalContext: ("Pre-merge hook: PR #" + $n + " is already in the merge queue; skipped the origin/main sync (a push would dequeue it, and the queue builds its own candidate against the projected main). Keep polling for MERGED or removal from the queue.")
      }
    }'
    exit 0
  fi

  # Armed-BEHIND skip (#9869). Between `gh pr merge --auto` and the enqueue a PR is OPEN, armed, BEHIND (or UNKNOWN: recompute lag)
  # and NOT in the queue, so the queued skip above cannot see it, and the sync below pushes a commit that restarts every required
  # check for nothing: on a merge-queue repo the queue makes the PR current itself. Asked ONLY when this hook's own --queue-state read
  # said `not_queued OPEN armed` (an UNARMED PR still syncs: the first arm's pre-sync is what this hook exists for), and answered by
  # `sync-pr-behind.sh <N> --queue-wait`, the one copy of the predicate (OPEN, BEHIND/UNKNOWN never DIRTY, armed, a merge_queue rule on
  # the PR's own base branch; an unusable or queue-less non-main base answers queue_wait too: the hook CANNOT tell `wait` from that
  # refusal, since both print queue_wait, and a third stdout token would fall through to the sync below). Two bounded reads
  # (PR_QUEUE_ATTEMPTS=1, PR_QUEUE_TIMEOUT 5 s each) inside a 20 s outer wrapper: shorter than the reads would
  # fail OPEN into the push this exists to prevent. The verdict is read from STDOUT only (2>/dev/null) and accepted only when the rc is 0
  # and exactly one line of the CR-stripped output is exactly `queue_wait` or `proceed`; anything else (a non-zero rc incl. 124, an OLD
  # script that exits 2, no line, a forged queue_wait followed by proceed, a suffix) is unreadable and falls THROUGH to today's sync with a
  # named note on every exit path (_Q_NOTE), never a block. A PR that GitHub never enqueues, or that stays UNKNOWN, makes this skip quiet
  # and bounded: the Phase 7 fence's queue-wait expiry fallback performs the sync. `--admin` takes the skip too (consistent with the
  # queued skip), so its context says an --admin merge bypasses the queue and lands the head as pushed.
  if [[ "$_q_state" == "not_queued" && -r "$_QS_SH" ]]; then
    _q_v=""; _q_st=""; _q_am=""; _q_rm=""
    read -r _q_v _q_st _q_am _q_rm <<<"$_q_first" || true
    if [[ "$_q_st" == "OPEN" && "$_q_am" == "armed" ]]; then
      _to20=()
      if command -v timeout >/dev/null 2>&1; then _to20=(timeout -k 2 20)
      elif command -v gtimeout >/dev/null 2>&1; then _to20=(gtimeout -k 2 20); fi
      _qw_rc=0
      _qw_out=$(cd "$WORK_DIR" && PR_QUEUE_ATTEMPTS=1 PR_QUEUE_TIMEOUT=5 ${_to20[@]+"${_to20[@]}"} bash "$_QS_SH" "$PR_HEAD_NUMBER" --queue-wait 2>/dev/null) || _qw_rc=$?
      _qw_clean=$(printf '%s\n' "$_qw_out" | tr -d '\r' || true)
      _qw_verdict=""
      if [[ "$_qw_rc" -eq 0 && "$(grep -cxE 'queue_wait|proceed' <<<"$_qw_clean" || true)" == "1" ]]; then
        _qw_verdict=$(grep -xE 'queue_wait|proceed' <<<"$_qw_clean" || true)
      fi
      if [[ "$_qw_verdict" == "queue_wait" ]]; then
        headless_or_stderr info "PR #$PR_HEAD_NUMBER is BEHIND with auto-merge armed on a merge-queue repo — origin/main sync skipped (the queue makes it current; or, for a base that is not main and has no queue, a refusal: see the hook context)"
        jq -n --arg n "$PR_HEAD_NUMBER" '{
          hookSpecificOutput: {
            hookEventName: "PreToolUse",
            additionalContext: ("Pre-merge hook: PR #" + $n + " is BEHIND with auto-merge armed (GitHub merge state BEHIND or UNKNOWN) and is not in the queue yet; skipped the origin/main sync. This skip is ALSO a refusal when the PR\u0027s base branch has no merge queue or is not a supported branch name (both print the same answer, so this hook cannot tell them apart; read the base with gh pr view " + $n + " --json baseRefName): this hook and the Phase 7 poll\u0027s fallback only merge origin/main, which is wrong for a PR on another base. For such a PR whose base has no merge queue, sync by hand against its own base (git fetch origin <base> && git merge origin/<base>, then push); if that base has a merge queue of its own, the queue makes the PR current and no sync is needed. Either way do NOT disarm and re-arm: disarming makes the next check find the PR disarmed, and this hook then merges origin/main. If the PR is based on main (a merge-queue repo): no sync is needed, the queue makes the PR current itself and a resync push restarts every required check for nothing. Red required check? Push the fix itself, not a resync. Green and never enqueued? Follow plugins/soleur/skills/ship/references/merge-queue-dequeue.md (\u0027Armed and green but never enqueued\u0027). For a main-based PR keep polling for MERGED: the Phase 7 poll\u0027s expiry fallback is the sanctioned sync, and only for a main-based PR, if you truly need a hand sync, disarm first (gh pr merge " + $n + " --disable-auto), sync, then re-arm. A --admin merge bypasses the queue and lands the head as pushed, so a not-up-to-date refusal there is real: gate it with plugins/soleur/scripts/admin-merge-ready.sh.")
          }
        }'
        exit 0
      elif [[ "$_qw_verdict" != "proceed" ]]; then
        headless_or_stderr warn "merge-queue wait check failed (cause=queue_wait_unreadable) for PR #$PR_HEAD_NUMBER — proceeding with the origin/main sync; if the PR is waiting on the queue, the push restarts its required checks"
        _Q_NOTE="${_Q_NOTE} Merge-queue wait check unreadable (cause=queue_wait_unreadable) for PR #$PR_HEAD_NUMBER, so the origin/main sync ran as if the PR were not waiting on the queue; if it was, that push restarted its required checks, and if the PR is not based on main that merge of origin/main was the wrong base (gh pr view $PR_HEAD_NUMBER --json baseRefName). Re-check: bash plugins/soleur/scripts/sync-pr-behind.sh $PR_HEAD_NUMBER --queue-wait."
      fi
    fi
  fi
fi

# Disjoint-delta skip (#9401). The sync below exists to satisfy the ruleset's
# up-to-date ancestry check; when the incoming main delta shares NO file with
# this branch's diff, landing it is content-free for the PR's purposes but
# still mints a new head SHA — which restarts the required-check set and
# invalidates a green head, the stale-green livelock measured on #9339 while
# `main` was moving hourly and CI took ~25 minutes. A provably disjoint
# incoming delta is therefore announced and skipped: an --admin merge lands
# the certified head unmodified (a plain admin-merge-ready.sh <N> <G> grades G
# directly — the disjoint path needs no carryover flag), while a non-admin merge gets
# GitHub's own not-up-to-date refusal — exactly what an absent hook leaves.
#
# Failure direction is preserved: any error computing either file set (a
# corrupt ref, a missing object) falls THROUGH to the sync below, so the
# pre-#9401 behaviour survives whenever the disjointness proof cannot run.
# --no-renames so a main-side rename of a PR-touched path lists its OLD name
# (delete+add) instead of only the destination — a rename+modify would
# otherwise read disjoint. --name-only reports post-image names under default
# rename detection. --ignore-submodules=none so a gitlink hidden by a
# .gitmodules `ignore = all` still lists (a shared submodule bump is an overlap).
_PR_FILES=""
_INCOMING_FILES=""
if _PR_FILES=$(git -C "$WORK_DIR" diff --name-only --no-renames --ignore-submodules=none "$MERGE_BASE" HEAD 2>/dev/null) \
   && _INCOMING_FILES=$(git -C "$WORK_DIR" diff --name-only --no-renames --ignore-submodules=none "$MERGE_BASE" "$REMOTE_MAIN" 2>/dev/null); then
  # Fixed-string whole-line membership: no sorting, no locale hazard, -q
  # early-exit. rc is captured because ! alone conflates grep error (rc>=2 →
  # must fall through to the sync) with clean no-match (rc=1 → disjoint). A
  # one-sided-empty set still prints a blank pattern line that cannot match a
  # filename → disjoint; both-empty matches the blank line → sync (harmless).
  _dj_rc=0
  grep -Fxqf <(printf '%s\n' "$_PR_FILES") \
             <(printf '%s\n' "$_INCOMING_FILES") || _dj_rc=$?
  if [[ "$_dj_rc" == 1 ]]; then
    headless_or_stderr info "origin/main advanced only on files disjoint from this branch — sync skipped (delta disjoint)"
    jq -n --arg branch "$CURRENT_BRANCH" --arg qnote "$_Q_NOTE" \
          --arg incoming "$(printf '%s\n' "$_INCOMING_FILES" | grep -c . || true)" \
          --arg prfiles "$(printf '%s\n' "$_PR_FILES" | grep -c . || true)" '{
      hookSpecificOutput: {
        hookEventName: "PreToolUse",
        additionalContext: ("Pre-merge hook: origin/main moved " + $incoming + " file(s), all disjoint from " + $branch + "\u0027s " + $prfiles + " changed file(s) (delta disjoint) — no sync merge, the head SHA stays put. Under the merge queue an out-of-date branch enqueues fine (`gh pr merge --squash --auto`; the queue builds its own candidate), so do not update-branch, push or --admin a queued PR. Without the queue a non-admin merge may still fail GitHub\u0027s not-up-to-date check: run `gh pr update-branch`, or gate an --admin merge with plugins/soleur/scripts/admin-merge-ready.sh to land the verified head unmodified — the admin path does not exist for a workflow-editing PR." + $qnote)
      }
    }'
    exit 0
  fi
fi

# Serialize against concurrent main-sync attempts (sibling sessions
# pre-flighting `gh pr merge --auto` from a different worktree). Lock name
# is `rebase-main` per plan §Implementation Phases for the hook surface,
# even though the strategy here is `git merge` (see top-of-file comment on
# the historical filename).
acquire_lock rebase-main 60 || headless_or_stderr warn "rebase-main lock contended; proceeding without serialization"
# Release on any exit path below (merge failure, push failure, success).
trap 'release_lock rebase-main 2>/dev/null || true' EXIT

# Attempt merge
if ! git -C "$WORK_DIR" merge origin/main >/dev/null 2>&1; then
  # Merge failed -- capture conflicts BEFORE aborting (abort clears conflict state)
  CONFLICT_FILES=$(git -C "$WORK_DIR" diff --name-only --diff-filter=U 2>/dev/null \
    | head -5 | tr '\n' ', ' | sed 's/,$//')
  git -C "$WORK_DIR" merge --abort 2>/dev/null || true

  # REGENERABLE-ARTIFACT RETRY (ADR-235). model.likec4.json is the one generated file still
  # committed -- the web-platform C4 viewer fetches it from GitHub as a committed blob on the
  # request path (app/api/kb/c4/project/route.ts; no build step) -- so concurrent .c4 edits
  # conflict on it. The resolver completes the merge and regenerates it
  # from the MERGED sources; anything else it refuses, leaving the tree byte-identical, so the
  # deny below is unchanged for every other conflict.
  #
  # AFTER the abort, deliberately: the resolver requires a clean tree and no merge in
  # progress, and it is a precondition rather than a nicety -- running it on the conflicted
  # tree would make it refuse, which reads identically to "not regenerable".
  #
  # It does not take the rebase-main lock: this hook already holds it (acquired above) and the
  # resolver is documented as taking none, so there is no re-entrancy here.
  REGEN_RESOLVER="$WORK_DIR/plugins/soleur/scripts/resolve-regenerable-conflicts.sh"
  REGEN_ERR=""
  REGEN_OK=0
  if [[ -f "$REGEN_RESOLVER" ]]; then
    # CAPTURE stderr, never discard it. This was `>/dev/null 2>&1`, which falsified the
    # resolver's central design contract -- "the distinction lives in stderr, prefixed
    # `not applicable:` or `regen failed:`, where a human reads it" -- at the one call site
    # that is genuinely UNATTENDED (a PreToolUse hook on `gh pr merge`). The operator got
    # only "Merge of origin/main failed." with no way to tell a refusal from a failure.
    if REGEN_ERR="$( cd "$WORK_DIR" && bash "$REGEN_RESOLVER" origin/main 2>&1 >/dev/null )"; then
      REGEN_OK=1
    fi
  fi
  if [[ "$REGEN_OK" -eq 1 ]]; then
    headless_or_stderr info "regenerable conflict resolved — merge committed, continuing"
  else
    [[ -n "$REGEN_ERR" ]] && headless_or_stderr info "regen-on-conflict declined: $REGEN_ERR"
    # The resolver's refusal is the diagnosis; carry its last [regen-on-conflict] line into the
    # deny reason, which is the only text an agent sees (stderr of a PreToolUse hook is not).
    REGEN_WHY="$(printf '%s\n' "$REGEN_ERR" | grep '^\[regen-on-conflict\]' | grep -v '\] regenerating ' | tail -1 | soleur_ctx_sanitize | cut -c1-400)" || REGEN_WHY=""
    emit_incident "hr-when-a-command-exits-non-zero-or-prints" deny \
      "When a command exits non-zero or prints a warning" "$CMD"
    _deny_json '"BLOCKED: Merge of origin/main failed. Conflicting files: " + $files + ". " + (if $why != "" then $why + " " else "" end) + "Resolve conflicts manually before merging; regenerate a generated artifact rather than hand-merging it (merge-pr SKILL.md 3.2b)." + $qnote' \
      --arg files "${CONFLICT_FILES:-unknown}" --arg why "$REGEN_WHY" --arg qnote "$_Q_NOTE"
    exit 0
  fi
fi

# Merge succeeded -- push to update the remote branch.
# Regular push (not force-push) since merge does not rewrite history.
if ! PUSH_OUTPUT=$(git -C "$WORK_DIR" push origin HEAD 2>&1); then
  emit_incident "hr-when-a-command-exits-non-zero-or-prints" deny \
    "When a command exits non-zero or prints a warning" "$CMD"
  _deny_json '"BLOCKED: Merge succeeded but push failed. Push manually before merging. Error: " + $output + $qnote' \
    --arg output "$PUSH_OUTPUT" --arg qnote "$_Q_NOTE"
  exit 0
fi

# Return success with context so the agent knows what happened
jq -n --arg branch "$CURRENT_BRANCH" --arg qnote "$_Q_NOTE" '{
  hookSpecificOutput: {
    hookEventName: "PreToolUse",
    additionalContext: ("Pre-merge hook: merged origin/main into " + $branch + " and pushed. Branch is now current." + $qnote)
  }
}'
exit 0
