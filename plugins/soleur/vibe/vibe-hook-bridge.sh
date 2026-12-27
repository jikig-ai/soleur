#!/usr/bin/env bash
# Mistral Vibe hook bridge — dispatches Vibe `session_start` and `pre_tool` events
# to Soleur's canonical hooks while preserving fail-closed PreToolUse guarantees (ADR-165, ADR-223).
set -euo pipefail
unset CDPATH

MODE="${1:-}"
SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
if [[ -d "${SCRIPT_DIR}/hooks" && ! -L "${SCRIPT_DIR}/hooks" ]]; then
  RESOLVED_PLUGIN_ROOT="$SCRIPT_DIR"
else
  RESOLVED_PLUGIN_ROOT="$(cd -P "${SCRIPT_DIR}/.." && pwd -P)"
fi

_ctx_lib="${RESOLVED_PLUGIN_ROOT}/scripts/lib/context-sanitize.sh"
if [[ -d "${RESOLVED_PLUGIN_ROOT}/scripts" && ! -L "${RESOLVED_PLUGIN_ROOT}/scripts" \
   && -d "${RESOLVED_PLUGIN_ROOT}/scripts/lib" && ! -L "${RESOLVED_PLUGIN_ROOT}/scripts/lib" \
   && -f "$_ctx_lib" && -r "$_ctx_lib" && ! -L "$_ctx_lib" ]]; then
  # shellcheck disable=SC1090,SC1091
  . "$_ctx_lib" 2>/dev/null || true
fi
unset _ctx_lib
if ! declare -F soleur_ctx_sanitize >/dev/null 2>&1; then
  soleur_ctx_sanitize() { LC_ALL=C tr -d '\000-\037\177'; }
fi

emit_deny() {
  local reason="${1:-Blocked by Soleur Vibe PreToolUse hook.}"
  if ! (command -v jq >/dev/null 2>&1 && jq -nc --arg reason "$reason" '{decision: "deny", reason: $reason}' 2>/dev/null); then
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

  local payload_cwd tool_name
  payload_cwd="$(printf '%s' "$raw_input" | jq -r 'if (.cwd | type) == "string" then .cwd else "" end')"
  tool_name="$(printf '%s' "$raw_input" | jq -r 'if (.tool_name | type) == "string" then .tool_name else "" end')"

  if [[ -z "$payload_cwd" || "$payload_cwd" != /* || ! -d "$payload_cwd" ]]; then
    emit_deny "BLOCKED: missing, relative, or unreadable cwd in Vibe PreToolUse payload."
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

  # Transform via stdin pipeline (never --arg command) so commands > 128 KiB do not hit
  # Linux MAX_ARG_STRLEN (E2BIG) and JSON-escaped NUL bytes (\u0000) survive intact.
  local normalized_payload
  if ! normalized_payload="$(printf '%s' "$raw_input" | jq -c '{
    hook_event_name: "PreToolUse",
    tool_name: "Bash",
    cwd: .cwd,
    session_id: (if (.session_id | type) == "string" then .session_id else "" end),
    tool_input: { command: .tool_input.command }
  }' 2>/dev/null)"; then
    emit_deny "BLOCKED: failed to normalize Vibe PreToolUse payload."
  fi

  export CLAUDE_PLUGIN_ROOT="$RESOLVED_PLUGIN_ROOT"
  export CLAUDE_PROJECT_DIR="$payload_cwd"

  local guards=(
    "${RESOLVED_PLUGIN_ROOT}/hooks/browser-snapshot-credential-guard.sh"
    "${RESOLVED_PLUGIN_ROOT}/hooks/destructive-command-guard.sh"
  )

  local guard guard_out guard_rc decision reason
  for guard in "${guards[@]}"; do
    if [[ ! -f "$guard" || -L "$guard" ]]; then
      emit_deny "BLOCKED: required Soleur guard missing or invalid at ${guard}."
    fi
    guard_rc=0
    guard_out="$(cd -- "$payload_cwd" && printf '%s' "$normalized_payload" | bash "$guard")" || guard_rc=$?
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
          emit_deny "BLOCKED on Mistral Vibe (Vibe pre_tool has no interactive approval prompt, so ask-level Soleur guards fail closed to deny — run the command directly in your own terminal if intended). ${reason}"
          ;;
        allow) ;;
        *)
          emit_deny "BLOCKED: unrecognized or missing permissionDecision '${decision}' from $(basename "$guard")."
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

  if [[ -z "$payload_cwd" || "$payload_cwd" != /* || ! -d "$payload_cwd" ]]; then
    exit 0
  fi

  export CLAUDE_PLUGIN_ROOT="$RESOLVED_PLUGIN_ROOT"
  export CLAUDE_PROJECT_DIR="$payload_cwd"

  local combined_context=""
  local system_notice=""

  # 1. Reuse-first canonical repo rules loader (verify no symlink along .claude/hooks/ path).
  local repo_loader="${payload_cwd}/.claude/hooks/session-rules-loader.sh"
  if [[ ! -L "${payload_cwd}/.claude" && ! -L "${payload_cwd}/.claude/hooks" && -f "$repo_loader" && ! -L "$repo_loader" ]]; then
    local loader_input loader_out loader_ctx
    loader_input="$(jq -nc --arg cwd "$payload_cwd" --arg sid "$session_id" --arg src "$source_kind" \
      '{hook_event_name: "SessionStart", source: $src, cwd: $cwd, session_id: $sid}' 2>/dev/null || true)"
    loader_out="$(cd -- "$payload_cwd" && printf '%s' "$loader_input" | bash "$repo_loader" 2>/dev/null || true)"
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
  if [[ -f "$bare_guard" && ! -L "$bare_guard" ]]; then
    local bare_input bare_out bare_ctx
    bare_input="$(jq -nc --arg cwd "$payload_cwd" '{hook_event_name: "SessionStart", cwd: $cwd}' 2>/dev/null || true)"
    bare_out="$(cd -- "$payload_cwd" && printf '%s' "$bare_input" | bash "$bare_guard" 2>/dev/null || true)"
    bare_ctx="$(printf '%s' "$bare_out" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null || true)"
    if [[ -n "$bare_ctx" ]]; then
      combined_context="${combined_context:+${combined_context}$'\n\n'}${bare_ctx}"
    fi
  fi

  # 2.5. Expose resolved plugin root to model context (Vibe bash tool calls do not export CLAUDE_PLUGIN_ROOT).
  local root_hint="Soleur Mistral Vibe plugin root (Vibe bash tool calls do not set CLAUDE_PLUGIN_ROOT — substitute this path or export CLAUDE_PLUGIN_ROOT before running canonical \${CLAUDE_PLUGIN_ROOT}/... scripts): ${RESOLVED_PLUGIN_ROOT}"
  combined_context="${combined_context:+${combined_context}$'\n\n'}${root_hint}"

  # 3. Adapter freshness check using the ALREADY-INSTALLED trusted installer script (never execute code from sourceRoot).
  local source_marker="${RESOLVED_PLUGIN_ROOT}/.soleur-vibe-source.json"
  local installed_installer="${RESOLVED_PLUGIN_ROOT}/scripts/install-vibe-adapter.ts"
  if [[ -f "$source_marker" && ! -L "$source_marker" && -f "$installed_installer" && ! -L "$installed_installer" ]] && command -v bun >/dev/null 2>&1; then
    local marker_kind source_root
    marker_kind="$(jq -r 'if (.kind | type) == "string" then .kind else "" end' "$source_marker" 2>/dev/null || true)"
    source_root="$(jq -r 'if (.sourceRoot | type) == "string" then .sourceRoot else "" end' "$source_marker" 2>/dev/null || true)"
    if [[ "$marker_kind" == "soleur-vibe-install" && "$source_root" == /* && -d "$source_root" && ! -L "$source_root" ]]; then
      local check_rc=0
      if command -v timeout >/dev/null 2>&1; then
        timeout 10 bun "$installed_installer" --check --target "$RESOLVED_PLUGIN_ROOT" --plugin-root "$source_root" >/dev/null 2>&1 || check_rc=$?
      else
        bun "$installed_installer" --check --target "$RESOLVED_PLUGIN_ROOT" --plugin-root "$source_root" >/dev/null 2>&1 || check_rc=$?
      fi
      if [[ "$check_rc" -ne 0 && "$check_rc" -ne 124 ]]; then
        local safe_src safe_target
        safe_src="$(printf '%s' "$source_root" | soleur_ctx_sanitize | LC_ALL=C tr -d '"`$')"
        safe_target="$(printf '%s' "$RESOLVED_PLUGIN_ROOT" | soleur_ctx_sanitize | LC_ALL=C tr -d '"`$')"
        system_notice="Soleur Vibe adapter is stale relative to ${safe_src}. Run: bun \"${safe_src}/scripts/install-vibe-adapter.ts\" --target \"${safe_target}\" then /reload-plugins (or restart Vibe)."
      fi
    fi
  fi

  if [[ -n "$combined_context" || -n "$system_notice" ]]; then
    printf '%s' "$combined_context" | jq -Rsc --arg msg "$system_notice" \
      '(if . != "" then {hook_specific_output: {additional_context: .}} else {} end)
       + (if $msg != "" then {system_message: $msg} else {} end)' 2>/dev/null || true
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
