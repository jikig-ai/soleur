#!/usr/bin/env bash
# filing-dry-run.sh — ask the filing hooks what they would decide for a
# `gh issue create`, without running gh (ja-nc-03; CTO rulings F6, T5, D8).
#
# Usage:
#   filing-dry-run.sh [--hooks-dir <path>] issue create <gh issue create args...>
#   filing-dry-run.sh --list-hooks
#
# Pass the argv WITHOUT a leading `gh`: the script prepends it, so this script's
# own Bash text never contains the filing and is not itself gated as one.
#
# What it does: builds the command `gh issue create <argv>` with printf %q (so a
# path with a space survives), wraps it in a synthesized PreToolUse(Bash)
# envelope (tool_name, tool_input.command, cwd = the repo root, hook_event_name)
# and pipes it to exactly three hooks, each run directly from
# "$CLAUDE_PROJECT_DIR"/.claude/hooks/ (never through eval):
#   guardrails.sh, follow-through-directive-gate.sh, background-poll-prefer-monitor.sh
# Not pre-merge-rebase.sh (it fetches, merges and pushes) and not
# ship-operator-step-gate.sh (it reads the network and names `issue create`
# only in remediation text). A drift test in filing-dry-run.test.sh pins this
# list against .claude/settings.json and the hook sources.
#
# Containment: gh, curl, doppler and ssh are stubbed first on PATH (a stub
# exits 97 and does nothing), GH_CONFIG_DIR is a fresh temp dir, GH_TOKEN and
# GITHUB_TOKEN are empty, and INCIDENTS_REPO_ROOT points at a temp dir, so a
# hook's incident row never reaches the real ledger. Everything temp is
# removed on exit.
#
# Output: one line on stdout.
#   FILING_DRYRUN verdict=allow
#   FILING_DRYRUN verdict=deny|ask|defer hook=<basename> rule=<id|unknown> reason=<first 300 chars>
#   FILING_DRYRUN verdict=error reason=<code>           (its own error)
# The worst decision wins (deny over ask over defer over allow); on a tie the
# first hook in list order is named. rule= is read from the temp incidents
# ledger of the named hook when it wrote a row (deny envelopes carry no id).
#
# Exit: 0 allow, 1 deny, 3 ask or defer, 2 its own error. It never runs gh.
#
# --hooks-dir <path> is the test seam for the fold rows: it changes only which
# hook files this pre-check runs, never what the real hooks enforce.

set -uo pipefail

FILING_HOOKS=(guardrails.sh follow-through-directive-gate.sh background-poll-prefer-monitor.sh)

out_error() { printf 'FILING_DRYRUN verdict=error reason=%s\n' "$1"; exit 2; }

if [[ "${1:-}" == "--list-hooks" ]]; then
  printf '%s\n' "${FILING_HOOKS[@]}"
  exit 0
fi

HOOKS_DIR=""
if [[ "${1:-}" == "--hooks-dir" ]]; then
  [[ $# -ge 2 && -n "$2" ]] || out_error "usage"
  HOOKS_DIR="$2"
  shift 2
fi
if [[ -z "$HOOKS_DIR" ]]; then
  if [[ -n "${CLAUDE_PROJECT_DIR:-}" ]]; then
    HOOKS_DIR="$CLAUDE_PROJECT_DIR/.claude/hooks"
  else
    HOOKS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd)" || out_error "no-hooks-dir"
  fi
fi

# Scope: exactly `issue create …` (no leading gh).
[[ "${1:-}" == "issue" && "${2:-}" == "create" ]] || out_error "not-issue-create"

# One statement: printf %q quotes every word, so the built text is always one
# command, but an argv word that IS a shell operator means the caller's real
# filing would be a different (compound) command. Refuse it.
for a in "$@"; do
  case "$a" in
    '&&'|'||'|';'|';;'|'|'|'|&'|'&'|'('|')') out_error "not-one-statement" ;;
  esac
done

command -v jq >/dev/null 2>&1 || out_error "no-jq"

for h in "${FILING_HOOKS[@]}"; do
  [[ -x "$HOOKS_DIR/$h" ]] || out_error "hook-missing:$h"
done

TMP_ROOT="$(mktemp -d)" || out_error "no-tmpdir"
trap 'rm -rf "$TMP_ROOT"' EXIT

# Stub every network/credential binary first on PATH.
mkdir -p "$TMP_ROOT/bin" "$TMP_ROOT/gh-config" || out_error "no-tmpdir"
for b in gh curl doppler ssh; do
  printf '#!/bin/sh\nexit 97\n' > "$TMP_ROOT/bin/$b" && chmod +x "$TMP_ROOT/bin/$b" || out_error "stub-write"
done
STUB_PATH="$TMP_ROOT/bin:$PATH"

printf -v QARGS '%q ' "$@"
CMD="gh ${QARGS% }"

CWD="$(git rev-parse --show-toplevel 2>/dev/null)" || CWD=""
[[ -n "$CWD" ]] || CWD="$PWD"

ENVELOPE="$(jq -nc --arg c "$CMD" --arg d "$CWD" \
  '{tool_name:"Bash", tool_input:{command:$c}, cwd:$d, hook_event_name:"PreToolUse", session_id:"filing-dry-run"}')" \
  || out_error "envelope"

rank() { case "$1" in deny) echo 3 ;; ask) echo 2 ;; defer) echo 1 ;; *) echo 0 ;; esac; }

WORST="allow"; W_HOOK=""; W_REASON=""; W_INC=""
i=0
for h in "${FILING_HOOKS[@]}"; do
  i=$((i + 1))
  inc="$TMP_ROOT/inc.$i"
  mkdir -p "$inc" || out_error "no-tmpdir"
  rc=0
  out="$(printf '%s' "$ENVELOPE" | env PATH="$STUB_PATH" GH_CONFIG_DIR="$TMP_ROOT/gh-config" \
    GH_TOKEN= GITHUB_TOKEN= GH_ENTERPRISE_TOKEN= INCIDENTS_REPO_ROOT="$inc" \
    "$HOOKS_DIR/$h" 2>"$inc/stderr")" || rc=$?
  dec="allow"; reason=""
  if [[ "$rc" == 2 ]]; then
    # A hook exit 2 blocks the call in Claude Code; its stderr is the reason.
    dec="deny"; reason="$(head -c 600 "$inc/stderr")"
  elif [[ "$rc" != 0 ]]; then
    out_error "hook-crashed:$h:rc=$rc"
  elif [[ -n "${out//[[:space:]]/}" && "$out" != "{}" ]]; then
    dec="$(jq -r '.hookSpecificOutput.permissionDecision // "allow"' <<<"$out" 2>/dev/null)" || out_error "unparseable-output:$h"
    reason="$(jq -r '.hookSpecificOutput.permissionDecisionReason // ""' <<<"$out" 2>/dev/null)"
    case "$dec" in allow|deny|ask|defer) ;; *) out_error "unknown-decision:$h" ;; esac
  fi
  if (( $(rank "$dec") > $(rank "$WORST") )); then
    WORST="$dec"; W_HOOK="$h"; W_REASON="$reason"; W_INC="$inc"
  fi
done

if [[ "$WORST" == "allow" ]]; then
  printf 'FILING_DRYRUN verdict=allow\n'
  exit 0
fi

RULE=""
if [[ -f "$W_INC/.claude/.rule-incidents.jsonl" ]]; then
  RULE="$(jq -rs '[.[] | select(type == "object" and (.rule_id // "") != "")] | last | .rule_id // ""' \
    "$W_INC/.claude/.rule-incidents.jsonl" 2>/dev/null)" || RULE=""
fi
[[ -n "$RULE" ]] || RULE="unknown"
# One line: control bytes (newlines included) and the Unicode line/paragraph
# separators U+2028/U+2029 (UTF-8 E2 80 A8 / E2 80 A9) and NEL U+0085 (UTF-8
# C2 85), all written as byte escapes (cq-regex-unicode-separators-escape-only),
# become spaces, then cut to 300.
W_REASON="${W_REASON//$'\xe2\x80\xa8'/ }"
W_REASON="${W_REASON//$'\xe2\x80\xa9'/ }"
W_REASON="${W_REASON//$'\xc2\x85'/ }"
W_REASON="$(printf '%s' "$W_REASON" | LC_ALL=C tr '\000-\037\177' ' ')"
printf 'FILING_DRYRUN verdict=%s hook=%s rule=%s reason=%s\n' "$WORST" "$W_HOOK" "$RULE" "${W_REASON:0:300}"
[[ "$WORST" == "deny" ]] && exit 1
exit 3
