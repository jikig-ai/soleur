#!/usr/bin/env bash
# PreToolUse hook on `gh pr merge`. GitHub's issue-closing parser reads the PR
# title, the PR body AND the squash commit body, so a closing keyword in any of
# the three auto-closes on merge. Two checks, evaluated in this order:
#
#   1. follow-through label gate — denies a close of ANY form (standalone or
#      prose-embedded) when the target issue is OPEN and carries
#      `follow-through`. Closing such a tracker makes the daily sweeper skip it
#      (it evaluates only OPEN issues), so the soak it exists to enforce never
#      runs and nobody is told.
#   2. prose-embedded arm — denies a close-keyword that appears AFTER prose on
#      its line, for any issue. A standalone `Closes #N` on its own line stays
#      ALLOWED; that is the form every ordinary fix-PR uses.
#
# Escape hatches (each disarms exactly one thing):
#   SOLEUR_ACK_AUTOCLOSE=1            BOTH checks — read above corpus construction
#   SOLEUR_ACK_FOLLOWTHROUGH_CLOSE=1  the label gate only; prose arm stays armed
#
# This is one of five surfaces enforcing the same lifecycle, two of which deny
# on INVERSE readings of the `follow-through` label. The full map, and which is
# authoritative for which bypass class, lives in `.claude/hooks/README.md`
# §"Merge-boundary auto-close guard" — kept in one place so the two copies
# cannot drift.
#
# CONTRACT: an advisory scanner of agent-authored merges, NOT a boundary. It reads
# the command text of a `gh pr merge` this harness intercepts, never runs it, and
# it does not model the shell. Residuals of the text read: a merge spelled so the
# shared anchor (lib/gh-merge-anchor.sh) cannot see it — its header lists them,
# and ship-kb-archive-gate.sh's header says which of the two hooks misses what;
# every merge after the first in one command (only the first is scanned, announced; one hidden
# behind an unquoted `$(...)` prefix beside a plain one denies, reason=hidden_merge);
# a relative body file sent from a directory the command moves to (the payload
# cwd's same-named file is scanned instead, announced; see SCAN SURFACES); a PR
# argument carrying an unexpanded `$VAR` (the current branch's PR is scanned,
# announced); and a repository pointer (`gh -R o/r`, `GH_REPO=`), which is not
# followed — the PR is read from the payload cwd's repository, and
# ship-kb-archive-gate.sh denies a pointer it cannot prove is this checkout's.
# Known bypasses: merging from `main` (the branch guard exits first), the GitHub
# web UI, an admin merge, a CI-queued `--auto` merge that GitHub completes later
# (title, body and labels can all change in that window — and `--auto` is the
# workflow's MANDATED merge form, so this is the common case, not an edge), and
# the `OWNER/REPO#N` / full-issue-URL reference forms the
# canonical scanner does not recognise. `main` does carry server-side rulesets
# with required status checks, so a durable backstop CAN be added there; none
# covers this class today.
#
# Fail-open: any infrastructure error exits 0 (allow), with ONE exception: the
# read of the PR's commit list fails CLOSED (reason=commit_bodies_unreadable, or
# reason=commit_list_truncated at gh's 100-commit page cap), because those
# bodies are what the merge queue lands on main (see "SCAN SURFACES" below). A hook must never wedge a
# merge on its own bug — but every skipped arm reports itself, via a
# `systemMessage` the operator sees and an incident row the CI aggregator reads.
# Silence is how the PR-body arm stayed dead for 17 days at 8/8 green.
set -uo pipefail

_LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
# strip_command_bodies (blank quoted/heredoc bodies so a commit MESSAGE that
# documents "gh pr merge" is not mis-detected as a merge — same #4600/#5192
# canonical helper pre-merge-rebase.sh uses) + emit_incident.
if [[ -f "$_LIB_DIR/incidents.sh" ]]; then
  # shellcheck source=/dev/null
  source "$_LIB_DIR/incidents.sh"
else
  strip_command_bodies() { cat; }
fi
# A missing or out-of-date lib/incidents.sh leaves no command reader: the whole payload stands in
# (a stand-down may then fire on a cwd that names merge; noisier, never silent).
declare -F hook_payload_command >/dev/null 2>&1 || hook_payload_command() { printf '%s' "$1"; }
export SOLEUR_HOOK_NAME="pre-merge-auto-close-scan"

# _stand_down <command> <problem> <remedy>: exit 0 with the guards off, said where someone looks. A
# <command> that names no `merge` is not this hook's business and exits silently; the early paths
# pass hook_payload_command's read of the payload, so a cwd or transcript path naming merge does
# not count (#13387 R8-4). lib/incidents.sh's hook_stand_down prints a `systemMessage` (a fixed
# printf one when jq is gone) and writes a `degraded` row (#13387 R7-9); when that lib is missing
# or out of date, a fixed printf `systemMessage` says so. stderr alone is discarded on exit 0 (see
# NOTICES below).
_stand_down() {
  [[ "$1" == *merge* ]] || exit 0
  if declare -F hook_stand_down >/dev/null 2>&1; then
    hook_stand_down pre-merge-auto-close-scan pre-merge-auto-close-scan "$2" "$3"
  else
    printf '{"systemMessage":"[pre-merge-auto-close-scan] %s, and lib/incidents.sh missing or lacks hook_stand_down — guards did NOT run for this call"}\n' "$2"
  fi
  exit 0
}

# jq is load-bearing twice over: it parses the payload AND carries the deny
# verdict. Without it the hook cannot speak at all, so say so once, loudly,
# rather than dying wordlessly at the first use.
if ! command -v jq >/dev/null 2>&1; then
  _stand_down "$(hook_payload_command "$(cat)")" "jq unavailable, merge NOT scanned" "Remedy: install jq; do not merge until the hook runs."
fi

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
  _stand_down "$(hook_payload_command "$(cat)")" "lib/hook-input.sh helper missing" "Remedy: restore .claude/hooks/lib/hook-input.sh from main; do not merge until the hook runs."
fi

# _MERGE_RE, gh_merge_count and gh_merge_subst_copy: the command-position anchor shared with
# ship-kb-archive-gate.sh (#13387 R4-8, R5-2, R6-7). Sourced after lib/incidents.sh, whose
# SOLEUR_RTK_RE the prefix reads; its readiness is checked below, once the command names `merge`.
# shellcheck source=lib/gh-merge-anchor.sh
source "$_LIB_DIR/gh-merge-anchor.sh" 2>/dev/null || true

INPUT=$(cat)
__HI_RAW="$INPUT"
# ADR-156: hook stdin is model-controlled. A non-string field is surfaced,
# never coerced — this hook never ran eval, but `jq -r` renders an array
# across lines, which matches none of its guards, so the payload would have
# slipped every gate below (#7164). ADR-157: it asks instead.
if ! hook_parse_input "$__HI_RAW"; then
  hook_input_report "pre-merge-auto-close-scan"
  hook_input_should_ask && { hook_input_emit_ask "pre-merge-auto-close-scan"; exit 0; }
  exit 0
fi

CMD="$HOOK_CMD"
# strip_command_bodies reads stdin when called with no args (see lib/incidents.sh);
# the `||` fallback keeps the RAW command on perl failure so the scan
# OVER-detects rather than silently bypassing.
# shellcheck disable=SC2119  # stdin form is the intended call shape, not $1
SCAN=$(printf '%s' "$CMD" | strip_command_bodies || printf '%s' "$CMD")
# $SCAN_J is $SCAN with every line continuation deleted, as bash deletes one before word splitting:
# the lib's gh_merge_join, shared with ship-kb-archive-gate.sh (#13387 R8-2), so an escaped
# backslash `\\` before a newline and a comment's trailing backslash are no continuation. Quoted
# spans are already blank in $SCAN. It feeds the entry gate and MERGE_SEG, so `gh pr \<NL> merge`
# and `gh pr merge \<NL> 5` read as bash runs them. With no lib (stood down below) or on perl
# failure it is $SCAN unchanged.
SCAN_J=$(gh_merge_join "$SCAN" 2>/dev/null) || SCAN_J="$SCAN"
# Every merge either copy below can see spells `merge` unquoted, so $SCAN_J carries it: the cheap
# exit for the common non-merge command, before a second perl pass.
[[ "$SCAN_J" == *merge* ]] || exit 0

# gh_merge_anchor_ready (the lib's own check; undefined when the lib is missing) fails on a missing
# lib or a wrong source order. Then the hook stands down (_stand_down above): a `systemMessage`
# naming the remedy and a `degraded` incident row with no command text. Only a command naming
# `merge` gets here, so an ordinary Bash call never reports a dark merge guard. The `merge` test is
# on $SCAN_J, the quote-blanked text, so a commit message that names merge does not count; the
# archive gate tests its raw command (README §"Merge-boundary auto-close guard").
if ! declare -F gh_merge_anchor_ready >/dev/null 2>&1 || ! gh_merge_anchor_ready "${SOLEUR_RTK_RE:-RTK_UNPROVISIONED_10248}"; then
  _stand_down "$SCAN_J" "gh-merge-anchor lib missing or sourced before lib/incidents.sh" \
    "Remedy: restore .claude/hooks/lib/gh-merge-anchor.sh from main, or source it after lib/incidents.sh; do not merge until the hook runs."
fi

# $_SCAN_Q, the quote-token copy, is the command with heredoc bodies blanked (as in $SCAN) and each quoted span or
# backslash escape replaced by ONE hex-encoded token (\001<hex>\002). An unquoted backslash-newline
# is a line continuation and is deleted, as bash deletes it before word splitting
# (`--body-file \<NL> b.md` reads b.md, and `-F\<NL>b.md` reads `-Fb.md`); inside double quotes _d
# deletes it, inside single quotes it is text. Quoted text is opaque hex there, so text INSIDE a
# commit message still cannot forge a merge or an override, and only a flag VALUE (or the PR
# argument) is decoded back to its shell text.
# shellcheck disable=SC2016  # perl code, not shell expansion
_Q_ENC='s/(\\\n)|("(?:[^"\\]|\\.)*"|'\''[^'\'']*'\''|\\.)/defined($1) ? "" : "\x01".unpack("H*",$2)."\x02"/gse;'
# shellcheck disable=SC2016
_Q_DEC='s/\x01([0-9a-f]*)\x02/_d(pack("H*",$1))/ge;
  sub _d { my $s = shift;
    if ($s =~ s/^"(.*)"$/$1/s) { $s =~ s/\\\n//g; $s =~ s/\\([\\"\$`])/$1/g }
    elsif ($s =~ s/^'\''(.*)'\''$/$1/s) { }
    else { $s =~ s/^\\(.)/$1/s }
    return $s }'
_SCAN_Q=$(printf '%s' "$CMD" | perl -0777 -pe "${_incidents_heredoc_re:-}${_Q_ENC}" 2>/dev/null) || _SCAN_Q=""

# A `gh pr merge` in COMMAND position (lib/gh-merge-anchor.sh's _MERGE_RE): line start or a
# separator, then any run of keyword, assignment and launcher prefix words (the launcher's own
# arguments included, so `env -C sub gh pr merge` matches), then `gh`, its global flags
# (`gh -R o/r pr merge`), `pr merge`. The gate opens when ANY copy matches: $SCAN_J blanks a quoted
# assignment value to spaces (the anchor admits an empty value for it), and the quote-token copy
# $_SCAN_Q keeps it as one token. $_SCAN_N and $_SCAN_QN, the substitution copies, are those two
# with each unquoted `$(...)`/`$((...))` read as one placeholder word (gh_merge_subst_copy, #13387
# R5-2): `GH_TOKEN=$(gh auth token) gh pr merge 5` and `timeout $((60)) gh pr merge 5` match only
# there. With no `$(` in either plain copy they ARE the plain copies, so no perl runs (R6-8). The
# test reads the plain copies, not raw $CMD: both have line continuations joined, so
# `GH_TOKEN=$\<newline>(gh auth token)` is a `$(` as bash reads it (R7-7), and a quoted `"$(date)"`
# is blank or one token there, so it builds nothing. They only ever add: they open the gate, a
# merge only they see beside a merge the plain copies see denies (below), and their segment is read
# only when both plain segments are empty (R6-4). The gate and the counts use the lib's one
# terminator (gh_merge_has, gh_merge_count, R7-8).
_SUBST=0
# shellcheck disable=SC2016  # a literal `$(`, not an expansion
if [[ "$SCAN_J" == *'$('* || "$_SCAN_Q" == *'$('* ]]; then
  _SUBST=1
  _SCAN_N=$(printf '%s' "$SCAN_J" | gh_merge_subst_copy)
  _SCAN_QN=$(printf '%s' "$_SCAN_Q" | gh_merge_subst_copy)
else
  _SCAN_N="$SCAN_J"; _SCAN_QN="$_SCAN_Q"
fi
gh_merge_has "$SCAN_J" || gh_merge_has "$_SCAN_Q" \
  || { [[ "$_SUBST" == 1 ]] && { gh_merge_has "$_SCAN_N" || gh_merge_has "$_SCAN_QN"; }; } \
  || exit 0

# Notices accumulate and are reported on the allow path. stderr alone is NOT
# sufficient: Claude Code discards a PreToolUse hook's stderr on exit 0 (the
# repo's own `headless_or_stderr` in plugins/soleur/scripts/lib/session-state.sh exists for exactly
# this), so a stderr-only notice is invisible to both operator and agent —
# which would reinstate, inside this fix, the silent-degradation defect the fix
# exists to remove. `systemMessage` is the operator-visible exit-0 channel;
# `emit_incident` is the durable one the CI aggregator reads.
NOTICES=""
notice() {
  NOTICES="${NOTICES}${NOTICES:+$'\n'}pre-merge-auto-close-scan: $1"
  printf 'pre-merge-auto-close-scan: %s\n' "$1" >&2
  declare -f emit_incident >/dev/null && \
    emit_incident pre-merge-auto-close-scan degraded "$1" "$CMD" 2>/dev/null || true
}

# Every allow path that may carry a notice exits through here.
allow_exit() {
  [[ -n "$NOTICES" ]] && jq -n --arg m "$NOTICES" '{systemMessage:$m}' 2>/dev/null
  exit 0
}

WORK_DIR="$HOOK_CWD"
if [[ -z "$WORK_DIR" || ! -d "$WORK_DIR" ]]; then
  notice "SKIPPED — no usable cwd in the hook payload"
  allow_exit
fi
# Not a git repo: nothing to scan, and not a failure worth announcing.
git -C "$WORK_DIR" rev-parse --git-dir >/dev/null 2>&1 || exit 0

BRANCH=$(git -C "$WORK_DIR" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "")
# main/master and detached HEAD are documented bypasses, deliberately silent.
[[ -n "$BRANCH" && "$BRANCH" != "main" && "$BRANCH" != "master" && "$BRANCH" != "HEAD" ]] || exit 0

# Broad ack hatch. Announced: an env var inherited from a shell profile or an
# earlier session would otherwise leave the guard permanently dark with no
# signal at all — the exact 17-day shape.
if [[ "${SOLEUR_ACK_AUTOCLOSE:-}" == "1" ]]; then
  notice "BOTH checks disarmed by SOLEUR_ACK_AUTOCLOSE=1"
  allow_exit
fi

SCAN_FILE=$(mktemp 2>/dev/null) || { notice "SKIPPED — mktemp failed"; allow_exit; }
trap 'rm -f "$SCAN_FILE" "${GH_ERR:-}"' EXIT INT TERM
GH_ERR=$(mktemp 2>/dev/null) || { notice "SKIPPED — mktemp failed"; allow_exit; }

# ONE shared deadline per gh phase. Reset before the label-gate phase so local
# CPU work cannot silently spend the network budget (a large corpus would
# otherwise starve every label lookup and disarm the gate). Note the floor of 1
# is load-bearing, not cosmetic: `timeout 0` DISABLES the timeout, so an
# exhausted budget without the floor would mean an UNBOUNDED gh call on the
# merge path. Consequence: total time can exceed the nominal budget by the
# number of floored calls.
GH_DEADLINE=$(( SECONDS + 8 ))
gh_budget() { local r=$(( GH_DEADLINE - SECONDS )); (( r > 0 )) || r=1; printf '%s' "$r"; }

emit_deny() {
  local payload
  # Build first, then verify it parsed: if jq fails here the verdict is LOST and
  # exit 0 reads as allow — the one fail-open that would discard a deny the hook
  # had already reached.
  payload=$(jq -n --arg r "$1" \
    '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}' 2>/dev/null)
  if [[ -z "$payload" ]]; then
    printf 'pre-merge-auto-close-scan: DENY LOST — could not encode verdict. Reason follows:\n%s\n' "$1" >&2
    exit 2   # non-zero surfaces stderr to the agent; a lost deny must not read as allow
  fi
  declare -f emit_incident >/dev/null && \
    emit_incident pre-merge-auto-close-scan deny "${1:0:50}" "$CMD" 2>/dev/null || true
  printf '%s\n' "$payload"
  exit 0
}

# SCAN SURFACES (#13373). The --body-file override is scanned IN ADDITION to the branch commit
# bodies, NEVER instead of them (CTO Q7: scanning both is never less safe than either alone).
#
# Why not instead: `main` merges through a merge queue whose squash body is the concatenated
# branch commit list. Live settings, read 2026-12-02:
#   gh api repos/jikig-ai/soleur --jq .squash_merge_commit_message          -> "COMMIT_MESSAGES"
#   gh api graphql -f query='{repository(owner:"jikig-ai",name:"soleur"){mergeQueue(branch:"main")
#     {configuration{mergeMethod}}}}'                                          -> "SQUASH"
# So a per-PR --body-file may never reach main, and the commit bodies land there verbatim. The
# earlier "body file REPLACES the commit bodies" path cleared PR #13348 while one of its commit
# bodies still closed a P1 tracker. The settings are deliberately NOT read at hook time: the read
# costs the gh budget, and they can change between arming and the queue merge.
#
# The commit bodies are read from the PR BEING MERGED (`gh pr view <ref> --json commits`), never
# from `git log origin/main..HEAD`: the hook's cwd may hold another branch, a stale checkout or a
# rewritten history. A failed read, or a `commits` array that is missing or empty, DENIES
# (reason=commit_bodies_unreadable) — an unread surface is not a clean one. A commit whose body is
# empty is normal (messageHeadline is still scanned) and does not deny.
#
# The override values are read from the `gh pr merge` segment only (a chained `git commit -F msg`
# is not an override), and from the quote-token copy $_SCAN_Q, never from raw $CMD. $SCAN cannot
# carry them: it blanks every quoted span, so `--body-file "/p/sp ace/b.md"` or `-F '/p/b.md'` read
# from it is empty — or worse, the NEXT token. The merge segment is the first command-position
# `gh pr merge` on that copy, from its `gh` to the next separator, and _merge_seg rewrites its head
# to a bare `gh pr merge` (gh's global flags dropped). Spellings, as pflag reads them:
# `--body-file <p>`, `--body-file=<p>`, `-F <p>`, `-F<p>`, `-F=<p>` and a boolean bundle ending
# in F (`-sF <p>`, `-dsF<p>`); the same for `--subject`/`-t`. An unquoted leading `~/` is $HOME.
# Every value given is scanned (pflag keeps the last; scanning all is never less safe). `-` (stdin,
# already consumed), an unreadable path (one carrying an unexpanded `$VAR` names no file here), and
# an inline `--body` are announced; the commit bodies are scanned regardless, so none of them can
# clear anything.
#
# A RELATIVE path is always scanned at $WORK_DIR/<path> (the payload cwd, where gh runs unless the
# command moves it) when that file exists. This hook does not model the shell's directory: when
# ANY command text precedes the merge's `gh` (a `cd`, a subshell, `env -C`, a launcher, an
# assignment), gh may run elsewhere, so it also announces that and asks for an absolute path.
# Scanning a file gh may not send can only add a block, never clear one. The residual is the file
# gh does send from another directory: it is not read, and the notice says so.
#
# --subject/-t sets the squash commit SUBJECT, so its value is a closing surface too. It is
# scanned as text; an unexpanded `$`/backtick in it is announced (the literal is all we can read).
#
# GitHub's parser is NEGATION-BLIND. PR #7516 was blocked by one branch commit whose message
# paired a NEGATED close-keyword with a tracker number; the parser reads such a line as a close
# regardless of the negation, and this hook (like the canonical scanner) does not try to parse
# negation either — it flags the line. Because the commit bodies land on main (above), clearing
# one costs a message-only history rewrite plus `git push --force-with-lease`; both deny texts
# say so.
#
# The offending close-keyword literal of #7516 is described rather than pasted, here and in the
# README section: this guard's documentation gets quoted INTO PR bodies and commit messages, and
# there the literal is live. (File CONTENTS are safe — GitHub parses commit messages and PR
# bodies, not diffs.)
COMMIT_SURFACE="a commit message"
BODY_FILE_SURFACE="the --body-file message"
SUBJECT_SURFACE="the --subject value"
SCAN_SURFACES=()
# _merge_seg <text>: the first command-position merge segment, from its `gh` to the next separator
# or substitution/subshell close, printed as `gh pr merge<args>`. Exit 1 when nothing matched.
_merge_seg() {
  RE="${_MERGE_RE}(?=${_MERGE_END})(?<rest>[^;&|()\`\n]*)" perl -ne \
    'if (/$ENV{RE}/) { print "gh pr merge$+{rest}\n"; $f = 1; last } END { exit($f ? 0 : 1) }' \
    <<<"$1" 2>/dev/null
}
# How many merges each copy holds, counted once the gate is open (R6-8). A substitution copy keeps
# every merge its plain copy has (a body that merges is kept), so it never counts fewer.
_count() { local n; n=$(gh_merge_count "$1"); [[ "$n" =~ ^[0-9]+$ ]] || n=0; printf '%s' "$n"; }
_N_J=$(_count "$SCAN_J"); _N_Q=$(_count "$_SCAN_Q"); _N_N="$_N_J"; _N_QN="$_N_Q"
[[ "$_SUBST" == 1 ]] && { _N_N=$(_count "$_SCAN_N"); _N_QN=$(_count "$_SCAN_QN"); }
_N_PLAIN=$(( _N_J > _N_Q ? _N_J : _N_Q ))
_N_MERGES=$(( _N_N > _N_QN ? _N_N : _N_QN ))
# A merge only a substitution copy sees, beside one a plain copy sees (#13387 R6-4): the segment
# below is the plain copies' merge, and the hidden one's PR is never scanned — nor is it certain
# which of the two gh runs first. That is not a notice-and-allow case: deny. Each substitution copy
# is compared with its own plain copy, so a merge hidden from either reading is caught.
if (( _N_PLAIN >= 1 )) && (( _N_N > _N_J || _N_QN > _N_Q )); then
  emit_deny "BLOCKED (reason=hidden_merge): this command holds ${_N_MERGES} gh pr merge invocations, and one sits behind an unquoted \$(...) or \$((...)) prefix, where this hook cannot scan its PR's commit bodies, title and body.
Fix: merge one PR per command, and hoist the substitution into a variable on its own line first (TOKEN=\$(gh auth token), then GH_TOKEN=\"\$TOKEN\" gh pr merge <N>)."
fi
MERGE_SEG=$(_merge_seg "$SCAN_J")
MERGE_SEG_Q=$(_merge_seg "$_SCAN_Q")
# The substitution copies supply the segment only when BOTH plain segments are empty (a merge only
# they see, its prefix holding an unquoted `$(...)`), so a plain merge's segment is never replaced
# by another merge's (R6-4).
if [[ -z "$MERGE_SEG" && -z "$MERGE_SEG_Q" && "$_SUBST" == 1 ]]; then
  MERGE_SEG=$(_merge_seg "$_SCAN_N")
  MERGE_SEG_Q=$(_merge_seg "$_SCAN_QN")
fi
# No merge on the quote-token copy (perl failed, or a quoted prefix word like `"$W"` is one token
# there and no prefix word to the anchor): read $SCAN_J's segment. Quoted values are then blanks —
# announced as unreadable, never cleared.
[[ -n "$MERGE_SEG_Q" ]] || MERGE_SEG_Q="$MERGE_SEG"
[[ -n "$MERGE_SEG_Q" ]] || notice "could not isolate the gh pr merge segment — its overrides and PR argument were not read; scanned the current branch's PR"
# One merge per command is scanned: the first command-position one. A command holding more merges
# the rest with no scan of their PRs, so say so (#13387 R5-3). The count is the largest any copy
# sees.
(( _N_MERGES > 1 )) && \
  notice "this command holds ${_N_MERGES} gh pr merge invocations — only the first was scanned; the other PRs' commit bodies, title and body were NOT. Merge one PR per command."
# Command text before the merge's `gh` means gh may run in another directory (see SCAN SURFACES).
_LEAD_RE="^[[:space:]]*gh${_GH_GFLAGS}[[:space:]]+pr[[:space:]]+merge${_MERGE_END}"
_TEXT_BEFORE_GH=1
[[ "$SCAN_J" =~ $_LEAD_RE ]] && _TEXT_BEFORE_GH=0
# One line per override value: "F<TAB><token>" (body file), "T<TAB><token>" (subject), "B"
# (inline --body), and "P<TAB><token>" for the FIRST positional argument (the PR). Tokens stay
# encoded until _q_decode. Boolean shorthands of `gh pr merge`: d m r s h; value-taking: t b F A R
# (and the long author-email / match-head-commit / repo flags). Fields 1-3 are `gh pr merge`.
_OVR=$(awk '{
  for (i = 4; i <= NF; i++) {
    t = $i
    if (dd || t !~ /^-/ || t == "-") { if (!pos) { print "P\t" t; pos = 1 }; continue }
    if (t == "--") { dd = 1; continue }
    if (t == "--body-file" || t == "--subject") { if (i < NF) print (t == "--subject" ? "T" : "F") "\t" $(i+1); i++; continue }
    if (t ~ /^--body-file=/) { print "F\t" substr(t, 13); continue }
    if (t ~ /^--subject=/)   { print "T\t" substr(t, 11); continue }
    if (t == "--body" || t ~ /^--body=/) { print "B"; if (t == "--body") i++; continue }
    if (t ~ /^--(author-email|match-head-commit|repo)$/) { i++; continue }
    if (t ~ /^-[^-]/) {
      for (j = 2; j <= length(t); j++) {
        c = substr(t, j, 1)
        if (index("tbFAR", c)) {
          v = substr(t, j + 1); sub(/^=/, "", v)
          if (v == "" && j == length(t)) { v = (i < NF) ? $(i+1) : ""; i++ }
          if (c == "F") print "F\t" v
          else if (c == "t") print "T\t" v
          else if (c == "b") print "B"
          break
        }
        if (!index("dmrsh", c) || substr(t, j + 1, 1) == "=") break
      }
    }
  }
}' <<<"$MERGE_SEG_Q")
_q_decode() { printf '%s' "$1" | perl -0777 -pe "$_Q_DEC" 2>/dev/null || printf '%s' "$1"; }

BF_LINES=0
_bf_seen=0
while IFS=$'\t' read -r _k _tok; do
  [[ "$_k" == "F" ]] || continue
  _bf_seen=1
  _p=$(_q_decode "$_tok")
  # shellcheck disable=SC2088  # a literal `~/` prefix test on the ENCODED token: unquoted tilde
  if [[ "${_tok:0:2}" == '~/' ]]; then _p="${HOME:-}/${_p:2}"
  elif [[ -n "$_p" && "$_p" != "-" && "$_p" != /* ]]; then
    [[ "$_TEXT_BEFORE_GH" == 1 ]] && \
      notice "a relative --body-file path ($_p) follows other command text, so gh may run in another directory — scanned $WORK_DIR/$_p where it exists, not a same-named file elsewhere. Pass an absolute path to make the override verifiable."
    _p="$WORK_DIR/$_p"
  fi
  if [[ -n "$_p" && "$_p" != "-" && -f "$_p" && -r "$_p" ]] && cat "$_p" >>"$SCAN_FILE" 2>/dev/null; then
    # A file without a trailing newline would fuse its last line with the next surface's first.
    [[ -s "$SCAN_FILE" && -n "$(tail -c1 "$SCAN_FILE")" ]] && printf '\n' >>"$SCAN_FILE"
    SCAN_SURFACES+=("$BODY_FILE_SURFACE ($_p)")
  else
    notice "a --body-file override was present but unreadable from this hook (${_p:-empty path}) — scanned the branch commit bodies without it"
  fi
done <<<"$_OVR"
BF_LINES=$(wc -l < "$SCAN_FILE" 2>/dev/null | tr -d '[:space:]')
[[ "$BF_LINES" =~ ^[0-9]+$ ]] || BF_LINES=0
if [[ "$_bf_seen" == 0 ]] && { grep -q '^B' <<<"$_OVR" || grep -qE '(^|[[:space:]])(--body|-b)([[:space:]]|=|$)' <<<"$MERGE_SEG"; }; then
  notice "an inline --body override was present but its text is blanked before scanning — scanned the branch commit bodies without it. Use --body-file to make an override verifiable."
fi
while IFS=$'\t' read -r _k _tok; do
  [[ "$_k" == "T" ]] || continue
  _s=$(_q_decode "$_tok")
  [[ -n "$_s" ]] || continue
  [[ "$_s" == *'$'* || "$_s" == *'`'* ]] && \
    notice "the --subject value carries a shell expansion this hook cannot evaluate — scanned its literal text"
  printf '%s\n' "$_s" >>"$SCAN_FILE"
  [[ " ${SCAN_SURFACES[*]-} " == *"$SUBJECT_SURFACE"* ]] || SCAN_SURFACES+=("$SUBJECT_SURFACE")
done <<<"$_OVR"
SJ_LINES=$(wc -l < "$SCAN_FILE" 2>/dev/null | tr -d '[:space:]')
[[ "$SJ_LINES" =~ ^[0-9]+$ ]] || SJ_LINES="$BF_LINES"

# Prefer the PR named in the intercepted command over the current branch: `gh pr merge 1234` from
# an unrelated branch would otherwise scan the WRONG PR and apply that verdict to #1234. The PR is
# the first positional argument of the flag walk, wherever it sits (`gh pr merge --squash --auto
# 1234`), decoded: a number, a URL or a branch name, as gh accepts. An unexpanded `$VAR` or command
# substitution names no PR here, so the current branch's PR is scanned and that is announced.
PR_REF=""
_pr_tok=$(awk -F'\t' '$1 == "P" { print $2; exit }' <<<"$_OVR")
if [[ -n "$_pr_tok" ]]; then
  _r=$(_q_decode "$_pr_tok")
  if [[ "$_r" == *'$'* || "$_r" == *'`'* ]]; then
    notice "the PR argument ($_r) carries a shell expansion this hook cannot evaluate — scanned the current branch's PR ($BRANCH) instead"
  elif [[ -n "$_r" && "$_r" != -* && "$_r" != *[[:space:]]* ]]; then
    PR_REF="$_r"
  fi
fi
[[ -n "$PR_REF" ]] || PR_REF="$BRANCH"

commit_bodies_unreadable() {
  emit_deny "BLOCKED (reason=commit_bodies_unreadable): this hook could not read the commit list of the PR being merged ($1).

On this repository the merge queue builds the squash body from the branch commit messages, so those messages land on main whatever --body-file says — and GitHub closes any issue a closing keyword in them names. A merge whose commit bodies this hook cannot read is one it cannot clear.

Fix: make sure a PR exists for '$PR_REF' and that gh can reach GitHub ('gh auth status'), then re-run. If you have read every commit message of the PR yourself and none carries a closing keyword, re-run with SOLEUR_ACK_AUTOCLOSE=1 (that hatch disarms both checks of this hook)."
}

# Title AND body: GitHub pre-fills the squash commit SUBJECT from the PR title,
# so a title-borne `Closes #N` closes on merge. Both sibling surfaces (/ship
# Phase 6 and pr-quality-guards.yml's auto-close-scan job) already scan it. One
# call reads title, body AND the commit list. No --repo: gh resolves
# the repository from the working directory, which also handles SSH-alias
# remotes, insteadOf rewrites and GH_REPO. Hand-building the slug is what made
# this arm dead code — the sed kept the trailing `.git` on SSH remotes, gh
# answered `Could not resolve to a Repository`, and `|| true` swallowed it.
PR_JSON=$(mktemp 2>/dev/null) || commit_bodies_unreadable "mktemp failed"
trap 'rm -f "$SCAN_FILE" "${GH_ERR:-}" "${PR_JSON:-}"' EXIT INT TERM
if ! (cd "$WORK_DIR" && timeout "$(gh_budget)" gh pr view "$PR_REF" --json title,body,commits) \
     >"$PR_JSON" 2>"$GH_ERR"; then
  commit_bodies_unreadable "gh pr view failed: $(head -c 200 "$GH_ERR" 2>/dev/null | head -1)"
fi
if ! jq -e '(.commits | type) == "array" and (.commits | length) > 0' "$PR_JSON" >/dev/null 2>&1; then
  commit_bodies_unreadable "the PR's commits array is missing or empty"
fi
_n_commits=$(jq -r '.commits | length' "$PR_JSON" 2>/dev/null)
# `gh pr view --json commits` returns at most 100 commits, and a full page is indistinguishable
# from a truncated one: the commits past it would land on main unscanned. Deny rather than read
# the rest locally (a `git fetch origin pull/<n>/head` + `git log` cross-checked against a GraphQL
# totalCount costs a fetch and a second gh call on the merge path to serve PRs this size, which
# the workflow does not produce). Exactly 100 commits also denies; the remedy below clears it.
if [[ "$_n_commits" =~ ^[0-9]+$ ]] && (( _n_commits >= 100 )); then
  emit_deny "BLOCKED (reason=commit_list_truncated): gh returned ${_n_commits} commits for the PR being merged ('$PR_REF'), which is its page cap — the list may be truncated, and this hook cannot read the rest.

On this repository the merge queue builds the squash body from the branch commit messages, so every one of them lands on main — and GitHub closes any issue a closing keyword in them names. A commit this hook did not read is one it cannot clear.

Fix: squash the branch below 100 commits (e.g. git reset --soft origin/main && git commit, then git push --force-with-lease) and re-run. If you have read every commit message yourself (git log origin/main..<pr-head> --format=%B) and none carries a closing keyword, re-run with SOLEUR_ACK_AUTOCLOSE=1 (that hatch disarms both checks of this hook)."
fi
if ! jq -r '.commits[] | (.messageHeadline // ""), (.messageBody // "")' "$PR_JSON" >>"$SCAN_FILE" 2>/dev/null; then
  commit_bodies_unreadable "the PR's commit messages could not be decoded"
fi
SCAN_SURFACES+=("the branch commit bodies of the PR (${_n_commits} commit$([[ "$_n_commits" == 1 ]] || echo s))")
COMMIT_LINES=$(wc -l < "$SCAN_FILE" 2>/dev/null | tr -d '[:space:]')
[[ "$COMMIT_LINES" =~ ^[0-9]+$ ]] || COMMIT_LINES=0
if jq -r '(.title // ""), (.body // "")' "$PR_JSON" >>"$SCAN_FILE" 2>/dev/null; then
  SCAN_SURFACES+=("the PR title" "the PR body")
else
  notice "scanned WITHOUT the PR title and body (could not decode them) — commit surfaces only"
fi
SCANNED_LINE="Scanned surfaces: $(printf '%s, ' "${SCAN_SURFACES[@]}" | sed 's/, $//')."
[[ -s "$SCAN_FILE" ]] || allow_exit

# The canonical scanner single-sources GitHub's keyword set and locale pin.
# Resolve it from the repo toplevel, not the payload cwd: a `gh pr merge` issued
# from a subdirectory would otherwise miss it and exit 0 in silence.
REPO_TOP=$(git -C "$WORK_DIR" rev-parse --show-toplevel 2>/dev/null || echo "$WORK_DIR")
SCANNER="$REPO_TOP/plugins/soleur/skills/ship/scripts/auto-close-scan.sh"
if [[ ! -f "$SCANNER" ]]; then
  notice "SKIPPED — scanner not found at $SCANNER"
  allow_exit
fi

# Run the canonical scanner ONCE and derive BOTH arms from its output. The
# ordering is load-bearing: the label arm's target population is the STANDALONE
# `Closes #N`, which by construction yields an EMPTY prose arm — so a label gate
# placed after the prose arm's early exit could never fire on any input it
# exists for, while still passing every test. Exit only when BOTH are empty.
# (T3 pins this reachability as executable fact.)
if ! RAW=$(bash "$SCANNER" "$SCAN_FILE" 2>"$GH_ERR"); then
  notice "SKIPPED — scanner failed to run"
  allow_exit
fi
[[ -n "$RAW" ]] || allow_exit

DIRECTIVE='^[0-9]+:[[:space:]]*([-*>][[:space:]]*)*(close[sd]?|fix(es|ed)?|resolve[sd]?)[[:space:]]+(#[0-9]+|GH-[0-9]+)'
EMBEDDED=$(printf '%s\n' "$RAW" | grep -viE "$DIRECTIVE" || true)

# Extraction contract. The scanner emits `<line-number>:<matched-text>`, so:
#   (a) strip the `^N:` prefix FIRST, or a line number is read as an issue
#       number (`12:` yields issue 12);
#   (b) pair each number with ITS OWN preceding keyword — a bare `#N` scrape
#       denies over an issue the PR declined to close;
#   (c) require a word boundary before the keyword, or `prefixes #4242` matches
#       as `fixes #4242` and denies over an unrelated issue;
#   (d) match globally per line, since a line-leading directive launders every
#       later close on that line past the prose filter.
# One awk pass, not a per-line fork chain: a max-size PR body of close keywords
# is ~6.5k matches, and three forks per match put a four-minute stall on the
# merge path (bulk-close PRs from the drain skills reach this in practice).
# Surface is attributed from the line number so the deny says WHICH text to
# scrub — the whole lesson of #6775 was that the keyword lived in two places.
REFERENCED=$(printf '%s\n' "$RAW" | awk -v bf="$BF_LINES" -v sj="$SJ_LINES" -v cl="$COMMIT_LINES" -v csurf="$COMMIT_SURFACE" -v bsurf="$BODY_FILE_SURFACE" -v ssurf="$SUBJECT_SURFACE" '
{
  n = $0; sub(/:.*/, "", n)
  text = substr($0, index($0, ":") + 1)
  if (n !~ /^[0-9]+$/)      surface = csurf
  else if (n+0 <= bf+0)     surface = bsurf
  else if (n+0 <= sj+0)     surface = ssurf
  else if (n+0 <= cl+0)     surface = csurf
  else if (n+0 == cl+1)     surface = "the PR title"
  else                      surface = "the PR body"
  low = tolower(text)
  while (match(low, /(^|[^a-z0-9_])(close[sd]?|fix(es|ed)?|resolve[sd]?)[ \t]+(#|gh-)[0-9]+/)) {
    m = substr(low, RSTART, RLENGTH)
    sub(/^.*[^0-9]/, "", m)
    print m "\t" surface
    low = substr(low, RSTART + RLENGTH)
  }
}' | sort -u)

[[ -n "$EMBEDDED" || -n "$REFERENCED" ]] || allow_exit


# --- follow-through label gate ------------------------------------------------
# A standalone `Closes #N` is allowed BY DESIGN — it is the form every ordinary
# fix-PR uses. But when #N is an OPEN issue carrying `follow-through`, closing it
# at merge makes the daily sweeper skip the tracker and the soak silently never
# runs. The hatch is SCOPED, deliberately not the broad SOLEUR_ACK_AUTOCLOSE:
# that one is read above corpus construction and would disarm the prose arm too.
if [[ -n "$REFERENCED" ]]; then
  if [[ "${SOLEUR_ACK_FOLLOWTHROUGH_CLOSE:-}" == "1" ]]; then
    notice "follow-through label gate disarmed by SOLEUR_ACK_FOLLOWTHROUGH_CLOSE=1"
  else
    GH_DEADLINE=$(( SECONDS + 8 ))   # network budget, unspent by the local work above
    PROTECTED=""
    UNCHECKED=""
    checked=0
    while IFS= read -r n; do
      [[ "$n" =~ ^[0-9]+$ ]] || continue
      # Bounded fan-out, but NOT all-or-nothing: skipping the whole gate above a
      # threshold fails open on exactly the bulk-close PRs the drain skills
      # produce, which are the likeliest to sweep up a tracker. Two independent
      # bounds, and note the iteration order is numeric-sorted rather than
      # document order — so a low cap does not check "the first few referenced",
      # it checks an arbitrary subset, which is why the cap is set well above the
      # observed maximum (2 close-refs across the last 400 commits on main).
      if (( checked >= 10 )) || (( SECONDS >= GH_DEADLINE )); then
        UNCHECKED="${UNCHECKED}${UNCHECKED:+ }#$n"
        continue
      fi
      checked=$((checked+1))
      # Per-issue lookup, never a paginating list call: `gh issue list` caps at
      # 30 by default and a full page is indistinguishable from a truncated one,
      # which would silently exempt the OLDEST trackers. state+labels in ONE call.
      meta=$( (cd "$WORK_DIR" && timeout "$(gh_budget)" gh issue view "$n" --json state,labels --jq '.state + "|" + ([.labels[].name]|join(","))') 2>/dev/null ) || meta="__ERR__"
      if [[ "$meta" == "__ERR__" || -z "$meta" ]]; then
        notice "follow-through label gate SKIPPED for #$n — gh issue view failed"
        continue
      fi
      # A CLOSED tracker cannot be closed again by this merge, and the harm the
      # gate prevents is already realised — denying there is a pure false positive.
      [[ "${meta%%|*}" == "OPEN" ]] || continue
      [[ ",${meta#*|}," == *",follow-through,"* ]] || continue
      # `paste -sd', '` would use the delimiter set cyclically — only the comma
      # for two items, giving "message,the". Join with a real ", ".
      surfaces=$(printf '%s\n' "$REFERENCED" | awk -F'\t' -v k="$n" '$1==k{print $2}' | sort -u | paste -sd, - | sed 's/,/, /g')
      PROTECTED="${PROTECTED}  #$n — referenced from ${surfaces}"$'\n'
    done <<< "$(printf '%s\n' "$REFERENCED" | cut -f1 | sort -u)"

    [[ -n "$UNCHECKED" ]] && notice "follow-through label gate could not vouch for $UNCHECKED (fan-out cap or time budget reached) — those issues were NOT checked"

    if [[ -n "$PROTECTED" ]]; then
      emit_deny "BLOCKED (follow-through tracker): this merge would auto-close an OPEN issue labelled 'follow-through':

$(printf '%s' "$PROTECTED")

Those issues are protected because closing one makes the daily sweeper skip it — the sweeper only evaluates OPEN issues — so the soak verification the tracker exists to enforce silently never runs. GitHub's parser reads the PR title, the PR body AND the squash commit body, so the keyword may have to be removed from more than one of them.

Fix: change the closing keyword to a non-closing reference ('Ref #N', 'Tracks #N') in each surface named above. 'Ref #N' deliberately keeps the tracker in the soak gate's scope — that is intended, not a new problem. For a surface that is 'a commit message': the merge queue builds the squash body from the branch commit messages, so they reach main whatever --body-file says, and this hook scans them alongside any --body-file. Fix them with a message-only history rewrite (tree unchanged) — e.g. git filter-branch -f --msg-filter \"sed 's/Closes #N/Ref #N/'\" origin/main..HEAD, then check 'git diff <old-head> HEAD' is empty — and force-push the feature branch (git push --force-with-lease). GitHub's parser is negation-blind: a commit line that pairs a negated close-keyword with #N still closes #N, so clearing one from a commit message takes that message rewrite plus git push --force-with-lease — no --body-file or PR edit removes it. For 'the PR title' or 'the PR body', edit the PR (gh pr edit). For 'the --body-file message' or 'the --subject value', change the file or the flag value in the merge command.

$SCANNED_LINE

If this PR genuinely resolves the tracker, re-run with SOLEUR_ACK_FOLLOWTHROUGH_CLOSE=1 — that hatch is scoped to THIS check and leaves the prose-embedded guard armed.

Not to be confused with ship-soak-followthrough-gate.sh, which denies the INVERSE case — a tracker that is MISSING sweeper enrollment — and is overridden by SOLEUR_SKIP_SOAK_FOLLOWTHROUGH_GATE=1."
    fi
  fi
fi

# --- prose-embedded arm (preserved for ALL issues, labelled or not) -----------
[[ -n "$EMBEDDED" ]] || allow_exit

# Attribute each match to its surface. The raw scanner prefix is a line number
# into a temp file this hook deletes on exit, so quoting it verbatim would hand
# the reader an offset that indexes nothing.
EMBEDDED_RENDERED=$(printf '%s\n' "$EMBEDDED" | awk -v bf="$BF_LINES" -v sj="$SJ_LINES" -v cl="$COMMIT_LINES" -v csurf="$COMMIT_SURFACE" -v bsurf="$BODY_FILE_SURFACE" -v ssurf="$SUBJECT_SURFACE" '
{
  n = $0; sub(/:.*/, "", n)
  text = substr($0, index($0, ":") + 1)
  if (n !~ /^[0-9]+$/)      surface = csurf
  else if (n+0 <= bf+0)     surface = bsurf
  else if (n+0 <= sj+0)     surface = ssurf
  else if (n+0 <= cl+0)     surface = csurf
  else if (n+0 == cl+1)     surface = "the PR title"
  else                      surface = "the PR body"
  printf "  %s: %s\n", surface, text
}')

emit_deny "BLOCKED: a commit/PR body has a prose-embedded auto-close keyword that will auto-close an issue on merge (GitHub's parser is markdown- and position-blind):

$EMBEDDED_RENDERED

Fix: reword the sentence to remove the close-keyword + #N adjacency — e.g. 'auto-resolves issue #N' or 'the sweeper will close issue #N' (no bare 'close(s)/fix(es)/resolve(s) #N'). A standalone 'Closes #N' line is fine and is NOT flagged. Where the sentence is in 'a commit message', a --body-file does not remove it (the merge queue lands the branch commit messages on main): reword it with a message-only history rewrite (tree unchanged, e.g. git filter-branch -f --msg-filter over origin/main..HEAD) and force-push the feature branch (git push --force-with-lease). GitHub's parser is negation-blind: a sentence that pairs a negated close-keyword with #N still closes #N, so a negation is not a fix — in a commit message, clearing it takes a message rewrite plus git push --force-with-lease.

$SCANNED_LINE

If this close is genuinely intended, re-run with SOLEUR_ACK_AUTOCLOSE=1 — but note that hatch is NOT scoped to this message: it disarms the follow-through tracker gate in this hook as well. To keep that gate armed, reword instead."
