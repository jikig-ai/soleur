#!/usr/bin/env bash
# Rule-incident telemetry helpers for PreToolUse hooks.
#
# Emits one JSON line per deny or bypass to a single flock-guarded file at
# <repo-root>/.claude/.rule-incidents.jsonl. Called BEFORE the hook's
# `jq -n '{hookSpecificOutput: ...}' && exit 0` response so the hook contract
# with Claude Code is unchanged (see ADR-2 in
# knowledge-base/project/plans/2026-04-14-feat-rule-utility-scoring-plan.md).
#
# Source from a hook via:
#   source "$(dirname "${BASH_SOURCE[0]}")/lib/incidents.sh"
#
# Fire-and-forget: never blocks the hook (all jq invocations on external input
# wrapped in `2>/dev/null || true`, per learning 2026-03-18).

# headless_or_stderr is provided by lib/session-state.sh; route warns to a
# log file under `claude --bg`. Fall back to stderr for legacy worktrees.
# shellcheck source=../../../plugins/soleur/scripts/lib/session-state.sh
source "$(dirname "${BASH_SOURCE[0]}")/../../../plugins/soleur/scripts/lib/session-state.sh" 2>/dev/null || true
if ! declare -f headless_or_stderr >/dev/null; then
  headless_or_stderr() { echo "[$1] $2" >&2; }
fi

# Shared wrapper-boundary prefix fragment (#10248): every boundary-anchored
# gated-command gate interpolates ${SOLEUR_BOUNDARY_PFX:-} — sourced here once
# so all hook consumers get it transitively across the .claude/hooks ->
# plugins/soleur/scripts/lib tree boundary (same reach the session-state
# source above already uses). Fail-soft: a missing/corrupt lib leaves the
# `:-` defaults empty at consumption sites, which is identical pre-#10248
# matching, and emits one WARN — never a hard error, never a new hole.
# unset-first: an inherited env value must not masquerade as the loaded
# fragment after a failed source (the LOADED sentinel is what is asserted).
unset SOLEUR_ENV_ASN_RE SOLEUR_LAUNCHER_RE SOLEUR_RTK_RE SOLEUR_BOUNDARY_PFX SOLEUR_BOUNDARY_PFX_LOADED
_incidents_wb="$(dirname "${BASH_SOURCE[0]}")/../../../plugins/soleur/scripts/lib/wrapper-boundary.sh"
if [[ -f "$_incidents_wb" ]]; then
  # shellcheck source=/dev/null
  source "$_incidents_wb" 2>/dev/null || true
fi
if [[ "${SOLEUR_BOUNDARY_PFX_LOADED:-0}" != 1 ]]; then
  # A lib that died partway through can leave fragment vars live — drop them so
  # the warn's "pre-#10248 matching" claim and the actual expansion agree.
  unset SOLEUR_ENV_ASN_RE SOLEUR_LAUNCHER_RE SOLEUR_RTK_RE SOLEUR_BOUNDARY_PFX
  headless_or_stderr warn "wrapper-boundary.sh unavailable at $_incidents_wb — boundary gates run pre-#10248 matching (no rtk-prefix tolerance)"
fi
unset _incidents_wb

# --- Repo-root resolution --------------------------------------------------
# BASH_SOURCE[0] is the path to THIS file regardless of how it was sourced.
# From .claude/hooks/lib/incidents.sh, the repo root is three dirs up.
# Tests set INCIDENTS_REPO_ROOT to redirect writes off the operator's real
# .claude/.rule-incidents.jsonl; the aggregator uses the same env var.
#
# `cd -P` + `pwd -P` canonicalizes through symlinks (physical path). The
# Python emitter in security_reminder_hook.py uses os.path.realpath — both
# sides must land on the same inode for `flock -x` to interlock. A
# symlinked `.claude/` in the operator's project would otherwise produce
# two disjoint locks on two different inodes and reintroduce the torn
# writes this module exists to prevent.
_incidents_repo_root() {
  if [[ -n "${INCIDENTS_REPO_ROOT:-}" ]]; then
    echo "$INCIDENTS_REPO_ROOT"
    return 0  # never bare: from a trap handler bash 5.2 returns the TRIGGERING command's status (dropped ERR-trap rows)
  fi
  (cd -P "$(dirname "${BASH_SOURCE[0]}")/../../.." 2>/dev/null && pwd -P)
}

# Locate the shared rule-metrics constants (SCHEMA_VERSION). Sourced with
# graceful fallback so an isolated hook still emits a complete line if the
# constants file is missing from a test fixture.
# shellcheck source=/dev/null
_incidents_constants="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." 2>/dev/null && pwd)/scripts/lib/rule-metrics-constants.sh"
if [[ -f "$_incidents_constants" ]]; then
  # shellcheck source=/dev/null
  source "$_incidents_constants"
fi
: "${SCHEMA_VERSION:=1}"
unset _incidents_constants

# Source the shared log rotator. Idempotent (function definitions only); the
# fail-soft guard mirrors the constants source above. `2>/dev/null || true`
# matches the leaf-hook callers so a malformed helper never leaks stderr to
# Claude Code's hook stdout/stderr capture.
# shellcheck source=/dev/null
_incidents_rotator="$(dirname "${BASH_SOURCE[0]}")/log-rotation.sh"
if [[ -f "$_incidents_rotator" ]]; then
  # shellcheck source=/dev/null
  source "$_incidents_rotator" 2>/dev/null || true
fi
unset _incidents_rotator

# --- Telemetry-drop sentinels ---------------------------------------------
# In-band sentinel-line schema for cross-sink drop accounting (issue #3509).
#
# Schema:
#   {"schema":1,"hook_event":"<PreToolUse|PostToolUse>","error":"<class>","ts":"<iso8601>"}
#
# Three covered classes:
#   jq_fail        — a jq invocation failed mid-emit (malformed input, OOM,
#                    transient binary failure). Caller MUST emit before its
#                    own `exit 0` / `return 0` so a single drop is countable.
#   flock_timeout  — `flock -w <s>` returned non-zero on the data sink. Only
#                    `agent-token-tee.sh` has a timeout site; the other two
#                    hooks use indefinite `flock -x` and never emit this
#                    class. Counts under sustained contention are a STRICT
#                    LOWER BOUND — the same lock that blocked the data write
#                    can drop the sentinel write too (see no-recursion below).
#   rotation_fail  — `rotate_if_needed` returned non-zero (archive write
#                    failed mid-copy; active file preserved). Caller wraps
#                    the call in an explicit guard:
#                      if ! rotate_if_needed "$file"; then
#                        _emit_drop_sentinel "$file" "$EVENT" rotation_fail
#                      fi
#
# Out-of-scope (issue #3523, deferred):
#   fs_error  — mkdir/touch failure or write-fail post-flock acquisition.
#               Undetectable in-band: the sentinel write to the same disk
#               fails for the same reason as the data write. Tracked as a
#               separate out-of-band monitor.
#
# Discriminator: `error` key presence. Data lines do not carry `error`;
# sentinel lines do. This is intentionally field-additive on schema v1 so
# old aggregators that pre-date this feature stay fail-soft.
#
# No-recursion contract: the helper has exactly one failure mode (silently
# drop the sentinel). Three guarantees keep it from emitting a sentinel
# about itself:
#   1. Pre-formatted JSON string (no jq invocation here) elides jq_fail.
#   2. Non-blocking `flock -n` elides flock-contention recursion — under
#      sustained contention sentinels themselves drop, by design.
#   3. All I/O is wrapped in `2>/dev/null || true` so disk failures vanish
#      silently.
#
# Aggregator filter contract:
#   - scripts/rule-metrics-aggregate.sh   — tightens valid_stream filter
#                                           to `select(.rule_id != null)`
#                                           BEFORE the reduce; sentinels
#                                           never enter `valid_lines`.
#   - scripts/skill-freshness-aggregate.sh — existing `.skill != null`
#                                            filter already excludes
#                                            sentinels from data.
#   - plugins/soleur/skills/compound/scripts/token-efficiency-report.sh
#                                          — existing `.session_id == $s`
#                                            filter already excludes
#                                            sentinels from envelope-sum.
# Each aggregator additionally adds a separate jq pass that counts
# sentinels by `.error` and exposes `summary.drops_<class>_count`.
#
# Compound Phase 3.5 contract:
#   The Deviation Analyst prose reads `.rule-incidents.jsonl` and filters to
#   `event_type ∈ {deny, bypass}`. Sentinels carry no `event_type` so the
#   prose-implicit filter excludes them; the explicit "ignore lines with
#   `error` set" instruction in compound's SKILL.md makes this contractual.
#
# Caller responsibility: pass a canonicalized absolute path (`cd -P + pwd -P`
# resolved by the caller). The helper does NOT re-resolve. Different inode =
# different lock = race.
_emit_drop_sentinel() {
  local active="${1:-}" hook_event="${2:-}" class="${3:-}"
  [[ -z "$active" || -z "$hook_event" || -z "$class" ]] && return 0
  # Belt-and-suspenders input shape gate: even though every in-tree caller
  # passes a hard-coded literal, a typo or future caller drift could embed
  # a `"` / `\` / newline and silently corrupt every downstream JSONL row.
  # Allow-listing the safe character set bounds the blast radius to "drop
  # the sentinel" rather than "poison the stream".
  [[ "$hook_event" =~ ^[A-Za-z_]+$ ]] || return 0
  [[ "$class" =~ ^[a-z_]+$ ]] || return 0
  local ts
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)" || ts="1970-01-01T00:00:00Z"
  # Pre-formatted JSON. Class is from a known-safe enum (caller responsibility,
  # also enforced by the regex above).
  # No jq. Single-line. Lands well under 4 KiB even with large hook_event values.
  local sentinel="{\"schema\":1,\"hook_event\":\"${hook_event}\",\"error\":\"${class}\",\"ts\":\"${ts}\"}"
  # Best-effort append. Non-blocking flock; on contention or fs error, drop
  # silently (see no-recursion contract above).
  ( flock -n 9 || exit 0; printf '%s\n' "$sentinel" >&9 ) 9>>"$active" 2>/dev/null || true
  return 0
}

# --- emit_incident <rule_id> <event_type> <prefix> [command_snippet] [hook_event] [kind] -------
# See `_emit_drop_sentinel` above for the sentinel-line discriminator and
# aggregator-filter contract. emit_incident itself emits a sentinel via the
# helper on `jq_fail` (line-build failure) and `rotation_fail` (rotator
# returned non-zero); the existing per-`$$` rate-limited stderr warn for
# write failures is preserved for operator visibility.
#
# kind (slot 6) — additive-optional discriminator added 2026-05-15 for F2
# prod-write-defer-gate.sh (would_defer, defer_requested, bypass,
# hook_self_fault, and for a subagent caller deny_subagent with
# event_type=deny / would_deny_subagent with event_type=applied — ja-wf-02).
# Defaults to "rule_event" so existing 3-5-arg callers
# stay shape-compatible. NOT a SCHEMA_VERSION bump — v1 readers ignore
# unknown fields; aggregators using `(.kind // "rule_event")` see legacy
# rows correctly. The Python sibling
# (security_reminder_hook.py) emits no kind field; consumers must treat
# null-kind as "rule_event".
# agent_id / agent_type (slots 7-8) — additive-optional, sent only by the
# deny_subagent row (AN-01) so the lead can tie a deny to a seat. The caller
# charset-checks both. Empty slot 7 = no fields added: every other row is
# byte-shaped as before.
# event_type ∈ {deny, bypass, applied, warn}
#   deny    — PreToolUse hook blocked an operation (prevents a violation).
#   bypass  — user bypassed the rule with a known escape hatch (LEFTHOOK=0, etc.).
#   applied — a skill/agent explicitly invoked the rule's enforcement path
#             (e.g., ship Phase 5.5 reached its conditional gates).
#   warn    — advisory hook surfaced a concern without blocking (docs-cli-verify).
#
# Synthetic rule_id namespace convention:
#   Callers MAY use a `<prefix>-*` rule_id when the rule_id describes a
#   measurement (not an AGENTS.md rule) AND the aggregator's orphan-gate
#   has been extended to exempt that prefix. Currently reserved:
#     `te-*` — token-efficiency telemetry (issue #3494, compound Phase 1.6).
#   See scripts/rule-metrics-aggregate.sh's orphan-detection block for the
#   exclusion pattern. Adding a new synthetic prefix requires a parallel
#   exclusion line + tests in scripts/rule-metrics-aggregate.test.sh.
# Aggregator counting semantics (scripts/rule-metrics-aggregate.sh):
#   hit_count    = deny
#   bypass_count = bypass
#   applied_count = applied
#   warn_count    = warn
#   fire_count    = deny + bypass + applied + warn (any recognized event)
#   prevented_errors = max(hit_count - bypass_count, 0) — unchanged by new types.
# Python emitter sibling: .claude/hooks/security_reminder_hook.py defines its
# own emit_incident() mirroring this contract; keep SCHEMA_VERSION in sync.
# prefix: first ~50 chars of the rule text (redundant — aggregator uses
#         rule_id as the primary join key — but keeps forensic context if
#         AGENTS.md is ever rebased with new ids).
emit_incident() {
  local rule_id="${1:-}" event="${2:-}" prefix="${3:-}" cmd="${4:-}" hook_event="${5:-PreToolUse}" kind="${6:-rule_event}"
  local agent_id="${7:-}" agent_type="${8:-}"
  [[ -z "$rule_id" || -z "$event" ]] && return 0

  # Cap cmd length so a single JSONL line stays well under a 4KB kernel
  # write boundary even under O_APPEND. Long PR bodies or multi-line
  # heredoc commands can push a raw command_snippet past 10KB.
  cmd="${cmd:0:1024}"

  local repo_root file ts
  repo_root="$(_incidents_repo_root)" || return 0
  file="$repo_root/.claude/.rule-incidents.jsonl"
  ts="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

  # Create parent dir (first run) and file (needed by flock on the file itself).
  mkdir -p "$(dirname "$file")" 2>/dev/null || return 0
  [[ -f "$file" ]] || : > "$file" 2>/dev/null || return 0

  # Rotate before writing. The helper holds its own flock briefly; ordering
  # (rotate → release → write) avoids nested-flock semantics. On
  # archive-write failure (return 1) emit a rotation_fail sentinel and
  # proceed — telemetry never blocks the calling hook.
  if declare -F rotate_if_needed >/dev/null 2>&1; then
    if ! rotate_if_needed "$file" 2>/dev/null; then
      _emit_drop_sentinel "$file" "$hook_event" "rotation_fail"
    fi
  fi

  # flock on the file itself; jq -nc emits single-line JSON. On line-build
  # failure emit a jq_fail sentinel before returning silently.
  local line
  line=$(jq -nc \
    --arg ts "$ts" \
    --arg r "$rule_id" \
    --arg e "$event" \
    --arg p "$prefix" \
    --arg c "$cmd" \
    --arg k "$kind" \
    --arg aid "$agent_id" \
    --arg aty "$agent_type" \
    --argjson s "$SCHEMA_VERSION" \
    '{schema:$s, timestamp:$ts, rule_id:$r, event_type:$e, rule_text_prefix:$p, command_snippet:$c, kind:$k}
     + (if $aid == "" then {} else {agent_id:$aid, agent_type:$aty} end)' \
    2>/dev/null) || {
      _emit_drop_sentinel "$file" "$hook_event" "jq_fail"
      return 0
    }

  local write_ok=1
  (
    flock -x 9
    printf '%s\n' "$line" >&9
  ) 9>>"$file" 2>/dev/null || write_ok=0

  if [[ "$write_ok" == "0" ]]; then
    # One stderr line per hook process. $$ scopes the marker to this shell —
    # we want one warn per hook fork, not once globally.
    local marker="/tmp/rule-incidents-warned-$$"
    if [[ ! -f "$marker" ]]; then
      SOLEUR_HOOK_NAME="rule-incidents" headless_or_stderr warn "failed to write $file (permissions? disk?)"
      : > "$marker" 2>/dev/null || true
    fi
  fi
}

# --- detect_bypass <tool> <command> ---------------------------------------
# Echoes the rule_id of the bypassed rule when the command uses a bypass
# flag. Empty output means no bypass detected.
#
# Scope (telemetry-only, not block — anchored on bash-adjacent context to
# skip substrings embedded in echoed strings, heredoc bodies, PR body text):
#   --no-verify              → cq-never-skip-hooks  (skip pre-commit/commit-msg)
#   -c core.hooksPath=…      → cq-never-skip-hooks  (redirect hooks dir to /dev/null etc.)
#   HUSKY=0                  → cq-never-skip-hooks  (disable Husky)
#   --no-gpg-sign            → cq-never-skip-hooks  (bypass commit signing)
#   -c commit.gpgsign=false  → cq-never-skip-hooks  (bypass signing via inline config)
#   LEFTHOOK=0               → cq-when-lefthook-hangs-in-a-worktree-60s
# Deferred: --force on main, --amend after a prior deny.
#
# core.hooksPath / HUSKY / --no-gpg-sign / commit.gpgsign added 2026-05-12
# after a session-state anticipatory bypass was self-corrected; see
# 2026-05-12-anticipatory-hook-bypass-and-leader-substrate-cross-check.md.
detect_bypass() {
  local cmd="${2:-}"
  # --no-verify: only recognize when it's a flag to a git invocation in the
  # command. Matches "git ... --no-verify" and "git -C foo commit --no-verify"
  # but not 'echo "avoid --no-verify"' or 'gh pr create --body "don\'t --no-verify"'.
  if [[ "$cmd" =~ (^|[[:space:]]|\&\&|\|\||\;)[[:space:]]*git[[:space:]].*--no-verify ]]; then
    echo "cq-never-skip-hooks"
    return
  fi
  # -c core.hooksPath=…: redirects hook directory (commonly to /dev/null).
  # Recognize only as a flag to git, not in echoed text. Any value matched.
  if [[ "$cmd" =~ (^|[[:space:]]|\&\&|\|\||\;)[[:space:]]*git[[:space:]].*-c[[:space:]]+core\.hooksPath= ]]; then
    echo "cq-never-skip-hooks"
    return
  fi
  # -c commit.gpgsign=false: disables signing for this invocation.
  if [[ "$cmd" =~ (^|[[:space:]]|\&\&|\|\||\;)[[:space:]]*git[[:space:]].*-c[[:space:]]+commit\.gpgsign=false ]]; then
    echo "cq-never-skip-hooks"
    return
  fi
  # --no-gpg-sign: git flag to bypass commit signing.
  if [[ "$cmd" =~ (^|[[:space:]]|\&\&|\|\||\;)[[:space:]]*git[[:space:]].*--no-gpg-sign ]]; then
    echo "cq-never-skip-hooks"
    return
  fi
  # HUSKY=0: disable Husky pre-commit hooks. Recognize as env-assign-before-
  # command position (standard form) or after a chain operator. Not in echoed text.
  if [[ "$cmd" =~ (^|\&\&|\|\||\;)[[:space:]]*HUSKY=0[[:space:]] ]]; then
    echo "cq-never-skip-hooks"
    return
  fi
  # LEFTHOOK=0: recognize only when it's an environment prefix at the start
  # of the command (standard env-assign-before-command position) or after a
  # chain operator. Not `echo "LEFTHOOK=0 is bad"`.
  if [[ "$cmd" =~ (^|\&\&|\|\||\;)[[:space:]]*LEFTHOOK=0[[:space:]] ]]; then
    echo "cq-when-lefthook-hangs-in-a-worktree-60s"
    return
  fi
}

# --- resolve_command_cwd <command> <hook_input_json> ----------------------
# Echoes the most likely CWD for a Bash tool_input.command, falling through
# (a) `cd <dir> && ...` prefix, (b) `git -C <dir>` flag, (c) hook's `.cwd`
# field. Empty output means no CWD could be resolved.
#
# Consumers: guardrails:block-commit-on-main, guardrails:block-conflict-markers.
# The stash-block guard intentionally does NOT call this — AGENTS.md forbids
# git stash unconditionally, so CWD detection is not needed there.
resolve_command_cwd() {
  local cmd="${1:-}" input="${2:-}" dir=""
  if grep -qE '^\s*cd\s+' <<<"$cmd"; then
    dir=$(echo "$cmd" | sed -nE 's/^\s*cd\s+"?([^"&;]+)"?.*/\1/p' | xargs)
  elif grep -qoE 'git\s+-C\s+\S+' <<<"$cmd"; then
    dir=$(echo "$cmd" | grep -oE 'git\s+-C\s+\S+' | head -1 | sed -nE 's/git\s+-C\s+(\S+)/\1/p')
  fi
  if [[ -z "$dir" || ! -d "$dir" ]]; then
    dir=$(echo "$input" | jq -r '.cwd // ""' 2>/dev/null || echo "")
  fi
  # Devin envelopes carry no .cwd (EC§5); hook PWD is the project root and
  # the *_PROJECT_DIR envs are set under all Devin dispatch paths (EC§4).
  if [[ -z "$dir" || ! -d "$dir" ]]; then
    dir="${DEVIN_PROJECT_DIR:-${CLAUDE_PROJECT_DIR:-}}"
  fi
  echo "$dir"
}

# --- strip_command_bodies <command> ---------------------------------------
# Blanks git-commit message bodies (quoted `-m`/`-F` values) and heredoc
# bodies from a command string BEFORE a phrase-detection grep, so a commit
# whose MESSAGE merely documents a trigger phrase (`gh issue create`,
# `gh pr merge`, `git stash`) is not mistaken for the real command (#5192).
#
# Body is the canonical perl -0777 pipeline extracted VERBATIM from
# pre-merge-rebase.sh:64-65 (the #4600 implementation; do NOT re-derive — the
# regex encodes heredoc-marker preservation + escape-aware quote-strip). It
# slurps the whole (possibly multi-line) command and, in order:
#   1. heredoc bodies — `<<[-]['"]?DELIM['"]? … \nDELIM` — blanking only the
#      body between the opening line and the closing delimiter; the markers AND
#      everything AFTER the closing delimiter (where a real chained trigger
#      command can live) are preserved ($5).
#   2. double- and single-quoted spans (escape-aware) — covers `-m "…"`.
# Everything OUTSIDE quotes/heredocs is left intact, where a real chained
# trigger command lives.
#
# Fail-toward-firing: on perl failure (absent/error) returns the raw command
# verbatim (`|| printf`) so the caller OVER-detects, never silently bypasses.
# DENY-DIRECTION ONLY: never derive an ALLOW / pass-through decision from this
# output. It blanks quoted spans, `"$(...)"` and heredoc bodies that bash still
# EXECUTES, so an allowlist over it passes `'--squash'` or `"$(real merge)"`.
# Judge the raw command there, as merge_disarm_only does (#13484).
# Reads $1 if given, else stdin.
#
# The heredoc substitution (step 1) is ONE shared perl fragment, consumed by
# both strip_command_bodies and strip_heredocs below, so the two cannot drift.
# shellcheck disable=SC2016  # $1$2$3$5 are perl backreferences, never shell expansions
# `(?<!<)<<(?!<)`: a here-STRING (`<<<word`) is not a heredoc — without the
# lookarounds its last two `<` matched as `<<word` and blanked everything up to
# the next line starting with that word (#8074 review).
_incidents_heredoc_re='s/((?<!<)<<(?!<)-?\s*["'\'']?)(\w+)(["'\'']?)(.*?)(\n[ \t]*\2\b)/$1$2$3$5/gs;'
strip_command_bodies() {
  local cmd
  if [[ $# -gt 0 ]]; then cmd="$1"; else cmd="$(cat)"; fi
  printf '%s' "$cmd" | perl -0777 -pe \
    "${_incidents_heredoc_re}"' s/"(?:[^"\\]|\\.)*"/ /gs; s/'\''(?:[^'\''\\]|\\.)*'\''/ /gs;' 2>/dev/null || printf '%s' "$cmd"
}

# --- strip_heredocs <command> ---------------------------------------------
# Step 1 of strip_command_bodies ONLY: blank heredoc bodies, keep every quoted
# span intact. For a caller that TOKENIZES the command afterwards (`xargs -n1`
# in guardrails.sh) rather than phrase-grepping it: xargs honours shell
# quoting, so the quotes must survive for `--milestone "Post-MVP / Later"` to
# stay one token -- but a heredoc BODY is prose, not shell, and an apostrophe
# in it ("Soleur's") aborts xargs on an unmatched quote before the real flags
# are read (FR7, learning 2026-09-11 §Session Errors 3a).
# Same fail-toward-firing contract as strip_command_bodies: on perl failure
# the raw command is returned and the tokenizer decides (it fails closed).
strip_heredocs() {
  local cmd
  if [[ $# -gt 0 ]]; then cmd="$1"; else cmd="$(cat)"; fi
  printf '%s' "$cmd" | perl -0777 -pe "${_incidents_heredoc_re}" 2>/dev/null || printf '%s' "$cmd"
}

# --- hook_stand_down <hook> <rule-id> <problem> <remedy> --------------------
# A hook standing down (exits 0 with its guards off) in a way someone sees (#13387 R6-7, R7-9):
#   - `[<hook>] <problem> — guards did NOT run for this call. <remedy>` on stderr AND as a
#     `systemMessage` on stdout (Claude Code discards a PreToolUse hook's stderr on exit 0);
#   - a `degraded` incident row under <rule-id> with an EMPTY command field: the raw command can
#     carry tokens, and the row only has to say that the guard was dark.
# When jq cannot build the message, a printf JSON line stands in, carrying <hook> and <problem>
# with every character outside a plain set dropped (so it stays valid JSON), and the stand-down
# is never silent. It lives here, not in the lib whose absence it reports (lib/gh-merge-anchor.sh), because
# hooks source this file first; each caller keeps a printf fallback for an out-of-date copy of this
# file that lacks it. Placed below detect_bypass: the boundary-prefix census exempts
# detect_bypass lines above by line number. The caller exits 0.
hook_stand_down() {
  local hook="${1:-hook}" rule_id="${2:-}" problem="${3:-}" remedy="${4:-}" msg
  msg="[${hook}] ${problem} — guards did NOT run for this call.${remedy:+ ${remedy}}"
  printf '%s\n' "$msg" >&2
  if [[ -n "$rule_id" ]]; then emit_incident "$rule_id" degraded "$problem" "" 2>/dev/null || true; fi
  jq -n --arg m "$msg" '{systemMessage:$m}' 2>/dev/null \
    || printf '{"systemMessage":"[%s] %s — guards did NOT run for this call"}\n' \
      "${hook//[^A-Za-z0-9_-]/}" "${problem//[^A-Za-z0-9 _.,:\/()-]/}"
  return 0
}

# --- hook_payload_command <raw-payload> ------------------------------------
# The Bash command of a raw PreToolUse payload, for a stand-down's `merge` test when the payload
# cannot go through lib/hook-input.sh (#13387 R8-4): jq where it runs (a non-string command is
# printed as its JSON text), else the first `"command":"…"` field's JSON text as it stands (escapes
# not decoded, which is enough to find `merge`). Never cwd, transcript_path or description: a
# worktree path or a description that names merge is not a merge. Prints nothing when there is no
# command field.
hook_payload_command() {
  local re='"command"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.)*)"'
  if command -v jq >/dev/null 2>&1 \
      && jq -r '.tool_input.command // "" | if type == "string" then . else tojson end' <<<"$1" 2>/dev/null; then
    return 0
  fi
  [[ "$1" =~ $re ]] && printf '%s' "${BASH_REMATCH[1]}"
  return 0
}

# --- merge_disarm_only <raw-command> ---------------------------------------
# Returns 0 only when the WHOLE raw command is nothing but `gh pr merge` disarms,
# 1 otherwise. Disarming merges nothing, and review-evidence-comment.md requires it
# BEFORE a CI-fix push, so the merge gates (pre-merge-rebase.sh, ship-unpushed-
# commits-gate.sh) must not refuse it on a dirty tree or unpushed commits (#13441).
# Judged on the RAW command, never the strip_command_bodies scan: the scan blanks
# quoted spans, so `'--subject' --disable-auto` or `"--squash"` would vanish from
# what is judged while bash still hands them to gh. Hence, before tokenising:
#   - any quote, backslash, `$` or backtick -> 1 (a real disarm never needs one,
#     and none of them can then hide a flag, a substitution or a line join);
#   - any byte outside printable ASCII, tab and newline -> 1 (awk's whitespace is
#     wider than bash's blanks: `\f#` is a comment to awk and a word to bash).
# Then split on newline / `;` / `&&` / `||` and require EVERY non-empty segment to
# be `[GH_REPO|GH_HOST|GH_PROMPT_DISABLED|NO_COLOR=value|command|env|nice|sudo|rtk]...
# gh pr merge` (a hand-written list, deliberately NARROWER than SOLEUR_BOUNDARY_PFX: no xargs,
# no rtk subwords, no other env names; a spelling it lacks keeps the gate live) + tokens whose sole flag is
# `--disable-auto` (the FLAG: `--subject --disable-auto` is a merge with a subject),
# optionally `-R/--repo <owner/repo>`,
# the rest PR targets or a `>/dev/null` / `2>&1` redirection, all from a charset
# with no `&|()<>{}!` beyond those redirections. A real merge beside a disarm behind
# `&`, `|`, `( )`, `if`, `xargs`, `eval`, `bash -c`, `$(...)` or `gh api .../merge`
# is invisible to the callers' boundary detectors, which is why the whole command,
# not each detected invocation, is judged. Any other segment (even `git status`)
# keeps the caller's gate live: the fail-closed direction.
merge_disarm_only() {
  local raw="$1"
  # Linear-time prechecks only: a `${raw//…}` or `*…*` glob is quadratic in bash, and a hook that runs past
  # its timeout does not block the tool. One tr pass deletes every allowed byte (tab, newline, printable
  # ASCII minus " $ ' \ `); anything left is a quote, substitution, escape or non-printable byte.
  [[ -z "$(printf '%s' "$raw" | LC_ALL=C tr -d '\t\n\040\041\043\045\046\050-\133\135-\137\141-\176')" ]] || return 1
  [[ "$raw" =~ [^[:space:]] ]] || return 1
  LC_ALL=C awk '
    function chk(seg,   t, n, i, x, dis, skip, g) {
      n = split(seg, t, /[ \t]+/); dis = 0; skip = 0; g = 0
      for (i = 1; i <= n; i++) {
        x = t[i]; if (x == "") continue
        if (g < 3) {
          if (g == 0 && (x ~ /^(GH_REPO|GH_HOST|GH_PROMPT_DISABLED|NO_COLOR)=[A-Za-z0-9:\/._-]*$/ || x == "command" || x == "env" || x == "nice" || x == "sudo" || x == "rtk")) continue
          if (x == (g == 0 ? "gh" : (g == 1 ? "pr" : "merge"))) { g++; continue }
          return 0
        }
        if (skip) { if (x !~ /^[A-Za-z0-9._\/-]+$/) return 0; skip = 0; continue }
        if (x == "-R" || x == "--repo") { skip = 1; continue }
        if (x == "--disable-auto") { dis = 1; continue }
        if (x ~ /^--repo=[A-Za-z0-9._\/-]+$/) continue
        if (x ~ /^-/) return 0
        if (x ~ /^[0-9]*>(\/dev\/null|&[12])$/ || x ~ /^[A-Za-z0-9#:\/._+-]+$/) continue
        return 0
      }
      return (g == 3 && dis && !skip)
    }
    { line = $0; sub(/(^|[ \t])#.*$/, "", line); gsub(/&&|\|\|/, ";", line)
      m = split(line, segs, ";")
      for (j = 1; j <= m; j++) {
        if (segs[j] ~ /^[ \t]*$/) continue
        seen = 1; if (!chk(segs[j])) bad = 1
      } }
    END { exit (bad || !seen) }' <<<"$raw"
}

# --- merge_disarm_hint <raw-command> -----------------------------------------
# The one copy of the sentence a merge gate appends when it REFUSES a command that
# carries `--disable-auto` (merge_disarm_only returned 1): a piped, chained or
# `$PR` disarm. Without it the deny reads "commit/push before merging" and an agent
# commits and pushes with auto-merge still armed (r13707 P1). Prints the sentence
# with a leading space, or nothing. The raw token, never a parsed PR number (the
# literal `<N>`); a herestring `grep -qF`, never a pipe or a `*…*` glob (quadratic
# here). Callers: the `_deny_json` helper of pre-merge-rebase.sh and of
# ship-unpushed-commits-gate.sh, the one place each hook builds a deny, as
# `--arg disarm_hint "$(merge_disarm_hint "$CMD" 2>/dev/null || true)"`, so a failure
# here costs the hint, never the deny it decorates. Placed below merge_disarm_only so
# nothing above detect_bypass moves (the boundary-prefix census counts lines).
merge_disarm_hint() {
  grep -qF -- '--disable-auto' <<<"${1-}" 2>/dev/null || return 0
  # shellcheck disable=SC2016  # the backticks and `$` are literal text in the message
  printf '%s' ' A disarm passes this gate only as a command of its own: `gh pr merge <N> --disable-auto` with a literal PR number (no `$`), optionally `-R owner/repo`, `>/dev/null`, `2>&1`. No pipe, no quotes, no other command on the line. Run that alone first; do not commit or push to get past this.'
}
