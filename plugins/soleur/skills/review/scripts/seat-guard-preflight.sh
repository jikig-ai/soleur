#!/usr/bin/env bash
# seat-guard-preflight.sh — does the session's LOADED plugin root register the ADR-339 review-seat guard?
#
# Usage: seat-guard-preflight.sh --loaded-root <path>
#
# The lead runs this before any review seat spawn batch (ja-lc-02; CTO rulings T1, D2, D5). It passes
# the session's loaded plugin root (${CLAUDE_PLUGIN_ROOT}, substituted when the skill loads, so it
# names the copy the hooks came from). Which COPY of this script runs (D2): in this repository
# (decided by `git remote get-url origin` naming jikig-ai/soleur) the lead pipes origin/main's blob to
# `bash -s -- --loaded-root …`; elsewhere it runs the loaded copy. The worktree copy never runs: it
# is code under review, and the lead holds gh and Doppler.
#
# Output: exactly one stdout line, and every line carries loaded=<path>:
#   SEAT_GUARD_DISABLED reason=kill-switch loaded=<p>                              exit 0
#   SEAT_GUARD_INACTIVE reason=no-loaded-root loaded=                              exit 1
#   SEAT_GUARD_INACTIVE reason=no-jq loaded=<p>                                    exit 1
#   SEAT_GUARD_INACTIVE reason=unreadable-hooks-json loaded=<p>                    exit 1
#   SEAT_GUARD_INACTIVE reason=unregistered loaded=<p>                             exit 1
#   SEAT_GUARD_INACTIVE reason=missing-script loaded=<p>                           exit 1
#   SEAT_GUARD_INACTIVE reason=stale-root missing=<b1,…,b5> loaded=<p>             exit 1
#   SEAT_GUARD_ACTIVE loaded=<p> reference=origin-main|none                        exit 0
# Exit 2 only on an internal or usage error (no verdict line).
#
# Checks, first failure wins:
#   - SOLEUR_DISABLE_REVIEW_SEAT_GUARD=1 (exactly 1, as the guard reads it) -> DISABLED. The lead still
#     runs the canary probe (D5): this script reads its own call's env, which a prefix can fake.
#   - An empty --loaded-root (the substitution did not happen) -> no-loaded-root.
#   - No jq -> no-jq: the guard itself needs jq and perl (review-seat-guard.sh DEPENDENCIES), so a host
#     without jq has no working guard either.
#   - <loaded-root>/hooks/hooks.json missing or not valid JSON -> unreadable-hooks-json.
#   - No PreToolUse command whose script basename is review-seat-guard.sh under a matcher that admits
#     Bash -> unregistered. A PostToolUse-only or a Write|Edit registration does not count, nor a
#     command that names the guard only as text (the executed word is something else: `echo …`,
#     `true # …`, `bash -c "…" …`).
#   - Registered, but <loaded-root>/hooks/review-seat-guard.sh is absent or zero-byte -> missing-script.
#   - Reference = `git show origin/main:plugins/soleur/hooks/hooks.json` from the current directory
#     (origin/main, never the worktree file, so a branch that adds a hook does not fail its own
#     review). Any (event, script basename) pair the reference registers and the loaded root lacks
#     -> stale-root, naming the first five basenames. Basenames, so ${CLAUDE_PLUGIN_ROOT} and
#     ${SOLEUR_PLUGIN_ROOT} spellings compare equal. ANY failure of that read (no remote, no such
#     path on a customer's origin/main, a master/trunk default, not a git repo, an unparseable blob)
#     skips the comparison and reads reference=none; it never reads as INACTIVE.
#
# REMAINING BLIND SPOT, stated: this script reads FILES. A root pulled after session start compares
# equal here while the session still runs the old hook set (Claude Code registers plugin hooks when
# the session loads the plugin). The canary probe seat is the run-time check; never proceed on this
# line alone.
#
# Read-only. No network, no gh, no writes. Layer 7 (operator's or customer's self-hosted CLI): the
# verdict is the stdout line in the session transcript.
set -uo pipefail

LOADED_ROOT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --loaded-root)
      if [[ $# -lt 2 ]]; then LOADED_ROOT=""; shift; else LOADED_ROOT="$2"; shift 2; fi ;;
    --loaded-root=*) LOADED_ROOT="${1#--loaded-root=}"; shift ;;
    -h|--help)
      sed -n '2,22p' "${BASH_SOURCE[0]}" 2>/dev/null | sed 's/^# \{0,1\}//'
      exit 0 ;;
    *)
      printf 'seat-guard-preflight: unknown argument %s (usage: --loaded-root <path>)\n' "$1" >&2
      exit 2 ;;
  esac
done
# Strip one trailing slash so loaded=<p> echoes the root the caller named, not a variant.
[[ "$LOADED_ROOT" == */ && "$LOADED_ROOT" != "/" ]] && LOADED_ROOT="${LOADED_ROOT%/}"

inactive() { # <reason-and-detail>
  printf 'SEAT_GUARD_INACTIVE %s loaded=%s\n' "$1" "$LOADED_ROOT"
  exit 1
}

if [[ "${SOLEUR_DISABLE_REVIEW_SEAT_GUARD-}" == "1" ]]; then
  printf 'SEAT_GUARD_DISABLED reason=kill-switch loaded=%s\n' "$LOADED_ROOT"
  exit 0
fi

[[ -n "$LOADED_ROOT" ]] || inactive "reason=no-loaded-root"

if ! command -v jq >/dev/null 2>&1; then
  printf 'seat-guard-preflight: jq not found on PATH; the review-seat guard needs it too. install jq, then /reload-plugins.\n' >&2
  inactive "reason=no-jq"
fi

HOOKS_JSON="$LOADED_ROOT/hooks/hooks.json"

# (event, basename) pairs, one "event<TAB>basename" per line, from a hooks.json document on stdin.
# Every event, every entry, every hooks[].command. The basename is the last path component of the
# first word that names a script file (.sh/.bash/.py/.js/.mjs/.cjs/.ts), quotes stripped; failing
# that, of the first word that is not an interpreter.
# shellcheck disable=SC2016  # jq program, not shell
PAIRS_JQ='
  def script_base:
    [ splits("[[:space:]]+") | gsub("[\"\\x27]"; "") | select(length > 0) ] as $w
    | ( [ $w[] | select(test("\\.(sh|bash|py|js|mjs|cjs|ts)$")) ] | first )
      // ( [ $w[] | select(test("^(bash|sh|env|python3?|node|bun)$") | not) ] | first )
      // ""
    | split("/") | last;
  .hooks // {} | to_entries[]
  | .key as $ev
  | (.value // [])[]?
  | (.hooks // [])[]?
  | select(type == "object" and (.command | type) == "string")
  | "\($ev)\t\(.command | script_base)"
'

# Does a PreToolUse entry whose matcher admits Bash carry a command with basename review-seat-guard.sh?
# Matcher semantics (Claude Code): empty or "*" matches every tool; a value of only word characters
# and "|" is an exact-name list; anything else is a regex. An invalid regex admits nothing.
# shellcheck disable=SC2016  # jq program, not shell
GUARD_JQ='
  def script_base:
    [ splits("[[:space:]]+") | gsub("[\"\\x27]"; "") | select(length > 0) ] as $w
    | ( [ $w[] | select(test("\\.(sh|bash|py|js|mjs|cjs|ts)$")) ] | first )
      // ( [ $w[] | select(test("^(bash|sh|env|python3?|node|bun)$") | not) ] | first )
      // ""
    | split("/") | last;
  # The word the command EXECUTES: the first word that is neither an interpreter nor an option.
  # So `echo review-seat-guard.sh`, `true # …/review-seat-guard.sh` and
  # `bash -c "exit 0" review-seat-guard.sh` name the guard as text only and do not count (SS-03).
  def exec_base:
    [ splits("[[:space:]]+") | gsub("[\"\\x27]"; "") | select(length > 0) ] as $w
    | ( [ $w[] | select(test("^(bash|sh|env|python3?|node|bun)$|^-") | not) ] | first ) // ""
    | split("/") | last;
  def admits_bash:
    (.matcher // "") as $m
    | if ($m | type) != "string" then false
      elif $m == "" or $m == "*" then true
      elif ($m | test("^[A-Za-z0-9_|]+$")) then ($m | split("|") | index("Bash")) != null
      else (try ("Bash" | test($m)) catch false)
      end;
  [ (.hooks.PreToolUse // [])[]?
    | select(type == "object" and admits_bash)
    | (.hooks // [])[]?
    | select(type == "object" and (.command | type) == "string")
    | .command | exec_base
    | select(. == "review-seat-guard.sh") ]
  | length > 0
'

[[ -f "$HOOKS_JSON" ]] || inactive "reason=unreadable-hooks-json"
if ! LOADED_PAIRS="$(jq -r "$PAIRS_JQ" < "$HOOKS_JSON" 2>/dev/null)"; then
  inactive "reason=unreadable-hooks-json"
fi
if ! REGISTERED="$(jq -r "$GUARD_JQ" < "$HOOKS_JSON" 2>/dev/null)"; then
  inactive "reason=unreadable-hooks-json"
fi
[[ "$REGISTERED" == "true" ]] || inactive "reason=unregistered"
# -s, not -f: a zero-byte guard script runs and allows everything.
[[ -s "$LOADED_ROOT/hooks/review-seat-guard.sh" ]] || inactive "reason=missing-script"

# Reference: origin/main's hooks.json, read from the current directory. Any failure -> none.
REFERENCE="none"
if REF_DOC="$(git show origin/main:plugins/soleur/hooks/hooks.json 2>/dev/null)" \
  && REF_PAIRS="$(jq -r "$PAIRS_JQ" <<<"$REF_DOC" 2>/dev/null)"; then
  REFERENCE="origin-main"
  missing=""
  seen=","
  n=0
  while IFS= read -r pair; do
    [[ -n "$pair" ]] || continue
    if ! grep -qxF -- "$pair" <<<"$LOADED_PAIRS"; then
      base="${pair#*$'\t'}"
      case "$seen" in *",$base,"*) continue ;; esac
      seen="$seen$base,"
      n=$((n + 1))
      if (( n <= 5 )); then missing="${missing:+$missing,}$base"; fi
    fi
  done <<<"$REF_PAIRS"
  if (( n > 0 )); then
    inactive "reason=stale-root missing=$missing"
  fi
fi

printf 'SEAT_GUARD_ACTIVE loaded=%s reference=%s\n' "$LOADED_ROOT" "$REFERENCE"
exit 0
