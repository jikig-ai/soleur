#!/usr/bin/env bash
# Mistral Vibe hook bridge — dispatches Vibe `session_start` and `pre_tool` events
# to Soleur's canonical hooks while preserving fail-closed PreToolUse guarantees (ADR-165, ADR-223).
set -euo pipefail

MODE="${1:-}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RESOLVED_PLUGIN_ROOT="${PLUGIN_ROOT:-}"
if [[ -z "$RESOLVED_PLUGIN_ROOT" ]]; then
  if [[ -d "${SCRIPT_DIR}/hooks" ]]; then
    RESOLVED_PLUGIN_ROOT="$SCRIPT_DIR"
  else
    RESOLVED_PLUGIN_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
  fi
fi

emit_deny() {
  local reason="${1:-Blocked by Soleur Vibe PreToolUse hook.}"
  if command -v jq >/dev/null 2>&1; then
    jq -n --arg reason "$reason" '{decision: "deny", reason: $reason}'
  else
    printf '{"decision":"deny","reason":"Blocked by Soleur Vibe PreToolUse hook (jq unavailable)."}\n'
  fi
  exit 0
}

handle_pre_tool() {
  local raw_input
  raw_input="$(cat || true)"

  if ! command -v jq >/dev/null 2>&1; then
    emit_deny "BLOCKED: jq is required to evaluate Soleur PreToolUse guards fail-closed."
  fi

  if [[ -z "$raw_input" ]] || ! printf '%s' "$raw_input" | jq -e 'type == "object"' >/dev/null 2>&1; then
    emit_deny "BLOCKED: malformed or non-object JSON payload received by Soleur Vibe PreToolUse bridge."
  fi

  local payload_cwd tool_name session_id command_str
  payload_cwd="$(printf '%s' "$raw_input" | jq -r 'if (.cwd | type) == "string" then .cwd else "" end')"
  tool_name="$(printf '%s' "$raw_input" | jq -r 'if (.tool_name | type) == "string" then .tool_name else "" end')"
  session_id="$(printf '%s' "$raw_input" | jq -r 'if (.session_id | type) == "string" then .session_id else "" end')"

  if [[ -z "$payload_cwd" || ! -d "$payload_cwd" ]]; then
    emit_deny "BLOCKED: missing or unreadable cwd in Vibe PreToolUse payload."
  fi

  case "$tool_name" in
    bash|file_system.bash|Bash) ;;
    *)
      emit_deny "BLOCKED: unexpected tool_name '${tool_name}' dispatched to Bash PreToolUse bridge."
      ;;
  esac

  if ! printf '%s' "$raw_input" | jq -e '(.tool_input | type) == "object" and (.tool_input.command | type) == "string"' >/dev/null 2>&1; then
    emit_deny "BLOCKED: missing string tool_input.command in Vibe PreToolUse payload."
  fi
  command_str="$(printf '%s' "$raw_input" | jq -r '.tool_input.command')"

  local normalized_payload
  normalized_payload="$(jq -n \
    --arg cwd "$payload_cwd" \
    --arg session_id "$session_id" \
    --arg command "$command_str" \
    '{
      hook_event_name: "PreToolUse",
      tool_name: "Bash",
      cwd: $cwd,
      session_id: $session_id,
      tool_input: { command: $command }
    }')"

  export CLAUDE_PLUGIN_ROOT="$RESOLVED_PLUGIN_ROOT"
  export CLAUDE_PROJECT_DIR="$payload_cwd"

  local guards=(
    "${RESOLVED_PLUGIN_ROOT}/hooks/browser-snapshot-credential-guard.sh"
    "${RESOLVED_PLUGIN_ROOT}/hooks/destructive-command-guard.sh"
  )

  local guard guard_out guard_rc decision reason
  for guard in "${guards[@]}"; do
    if [[ ! -f "$guard" ]]; then
      emit_deny "BLOCKED: required Soleur guard missing at ${guard}."
    fi
    guard_rc=0
    guard_out="$(cd "$payload_cwd" && printf '%s' "$normalized_payload" | bash "$guard")" || guard_rc=$?
    if [[ "$guard_rc" -ne 0 ]]; then
      emit_deny "BLOCKED: Soleur guard $(basename "$guard") failed with exit ${guard_rc} (fail-closed)."
    fi
    if [[ -n "$guard_out" ]]; then
      if ! printf '%s' "$guard_out" | jq -e 'type == "object"' >/dev/null 2>&1; then
        emit_deny "BLOCKED: Soleur guard $(basename "$guard") emitted non-JSON output (fail-closed)."
      fi
      decision="$(printf '%s' "$guard_out" | jq -r '.hookSpecificOutput.permissionDecision // ""')"
      reason="$(printf '%s' "$guard_out" | jq -r '.hookSpecificOutput.permissionDecisionReason // .systemMessage // ""')"
      case "$decision" in
        deny)
          emit_deny "${reason:-Blocked by $(basename "$guard").}"
          ;;
        ask)
          # Mistral Vibe pre_tool is 2-state (continue|deny); promote ask -> deny (ADR-165, ADR-223 downgraded).
          emit_deny "${reason:-Requires explicit approval (blocked because Vibe pre_tool has no ask state).}"
          ;;
        ""|allow) ;;
        *)
          emit_deny "BLOCKED: unrecognized permissionDecision '${decision}' from $(basename "$guard")."
          ;;
      esac
    fi
  done

  exit 0
}

handle_session_start() {
  local raw_input
  raw_input="$(cat || true)"

  if ! command -v jq >/dev/null 2>&1; then
    exit 0
  fi

  local payload_cwd session_id source_kind
  payload_cwd="$(printf '%s' "$raw_input" | jq -r 'if (.cwd | type) == "string" then .cwd else "" end' 2>/dev/null || true)"
  session_id="$(printf '%s' "$raw_input" | jq -r 'if (.session_id | type) == "string" then .session_id else "" end' 2>/dev/null || true)"
  source_kind="$(printf '%s' "$raw_input" | jq -r 'if (.source | type) == "string" then .source else "startup" end' 2>/dev/null || true)"

  if [[ -z "$payload_cwd" || ! -d "$payload_cwd" ]]; then
    exit 0
  fi

  local combined_context=""
  local system_notice=""

  # 1. Reuse-first canonical repo rules loader (non-symlink regular file only).
  local repo_loader="${payload_cwd}/.claude/hooks/session-rules-loader.sh"
  if [[ -f "$repo_loader" && ! -L "$repo_loader" ]]; then
    local loader_input loader_out loader_ctx
    loader_input="$(jq -n --arg cwd "$payload_cwd" --arg sid "$session_id" --arg src "$source_kind" \
      '{hook_event_name: "SessionStart", source: $src, cwd: $cwd, session_id: $sid}')"
    loader_out="$(cd "$payload_cwd" && printf '%s' "$loader_input" | bash "$repo_loader" 2>/dev/null || true)"
    loader_ctx="$(printf '%s' "$loader_out" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null || true)"
    if [[ -n "$loader_ctx" ]]; then
      combined_context="$loader_ctx"
    fi
  elif [[ -f "${payload_cwd}/AGENTS.rules.md" && ! -L "${payload_cwd}/AGENTS.rules.md" ]]; then
    # Direct-read fallback: strip leading YAML frontmatter.
    combined_context="$(awk '
      NR == 1 && /^---[[:space:]]*$/ { in_fm = 1; next }
      in_fm && /^---[[:space:]]*$/ { in_fm = 0; next }
      !in_fm { print }
    ' "${payload_cwd}/AGENTS.rules.md" 2>/dev/null || true)"
  fi

  # 2. Bare-root CWD guard (delegated when available).
  local bare_guard="${RESOLVED_PLUGIN_ROOT}/hooks/bare-root-cwd-guard.sh"
  if [[ -f "$bare_guard" ]]; then
    local bare_input bare_out bare_ctx
    bare_input="$(jq -n --arg cwd "$payload_cwd" '{hook_event_name: "SessionStart", cwd: $cwd}')"
    bare_out="$(cd "$payload_cwd" && printf '%s' "$bare_input" | bash "$bare_guard" 2>/dev/null || true)"
    bare_ctx="$(printf '%s' "$bare_out" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null || true)"
    if [[ -n "$bare_ctx" ]]; then
      combined_context="${combined_context:+${combined_context}$'\n\n'}${bare_ctx}"
    fi
  fi

  # 3. Adapter freshness check against recorded source checkout provenance (.soleur-vibe-source.json).
  local source_marker="${RESOLVED_PLUGIN_ROOT}/.soleur-vibe-source.json"
  if [[ -f "$source_marker" && ! -L "$source_marker" ]] && command -v bun >/dev/null 2>&1; then
    local source_root
    source_root="$(jq -r '.sourceRoot // ""' "$source_marker" 2>/dev/null || true)"
    if [[ -n "$source_root" && -f "${source_root}/scripts/install-vibe-adapter.ts" ]]; then
      if ! bun "${source_root}/scripts/install-vibe-adapter.ts" --check --target "$RESOLVED_PLUGIN_ROOT" --plugin-root "$source_root" >/dev/null 2>&1; then
        system_notice="Soleur Vibe adapter is stale relative to ${source_root}. Run: bun \"${source_root}/scripts/install-vibe-adapter.ts\" and /reload."
      fi
    fi
  fi

  if [[ -n "$combined_context" || -n "$system_notice" ]]; then
    jq -n \
      --arg ctx "$combined_context" \
      --arg msg "$system_notice" \
      '(if $ctx != "" then {hook_specific_output: {additional_context: $ctx}} else {} end)
       + (if $msg != "" then {system_message: $msg} else {} end)'
  fi
  exit 0
}

case "$MODE" in
  pre-tool)
    handle_pre_tool
    ;;
  session-start)
    handle_session_start
    ;;
  *)
    emit_deny "BLOCKED: unknown vibe-hook-bridge mode '${MODE}'."
    ;;
esac
