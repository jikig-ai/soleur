#!/usr/bin/env bash
# Category 1: code-execution anti-patterns.
# Stdin = SKILL.md content. Stdout = JSON {verdict, category, findings}. Exit 0.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/lib.sh"

YAML="$SCRIPT_DIR/../references/rules/code-exec.yaml"

tmp="$(stdin_to_tempfile)"
trap 'rm -f "$tmp" "$tmp.code"' EXIT

# Extract fenced code block content only (skip prose). Format-only fences
# (json/yaml/toml/csv/text) are skipped per regex-patterns.md carve-out.
# Supports optional leading indentation, backtick (`) or tilde (~) fences of
# length >= 3, and nested fences (closer must use same char and length >= opener).
awk '
  {
    s = $0
    sub(/\r$/, "", s)
  }
  !in_block && s ~ /^[[:space:]]*(`{3,}|~{3,})/ {
    trimmed = s
    sub(/^[[:space:]]*/, "", trimmed)
    fchar = substr(trimmed, 1, 1)
    flen = 0
    while (substr(trimmed, flen + 1, 1) == fchar) flen++
    lang = substr(trimmed, flen + 1)
    gsub(/^[[:space:]]+|[[:space:]]+$/, "", lang)
    # Info string may contain extra tokens after language (e.g. "json title=...")
    sub(/[[:space:]].*$/, "", lang)
    lang = tolower(lang)
    # Backtick info strings cannot contain backticks per CommonMark (inline code, not a fence)
    if (fchar == "`" && index(substr(trimmed, flen + 1), "`") > 0) {
      print ""
      next
    }
    if (lang == "json" || lang == "yaml" || lang == "yml" || \
        lang == "toml" || lang == "csv" || lang == "text" || lang == "md") {
      skip = 1
    } else {
      skip = 0
    }
    in_block = 1
    open_char = fchar
    open_len = flen
    print ""  # preserve line numbers
    next
  }
  in_block {
    trimmed = s
    sub(/^[[:space:]]*/, "", trimmed)
    if (substr(trimmed, 1, 1) == open_char) {
      clen = 0
      while (substr(trimmed, clen + 1, 1) == open_char) clen++
      rest = substr(trimmed, clen + 1)
      if (clen >= open_len && rest ~ /^[[:space:]]*$/) {
        in_block = 0
        skip = 0
        open_char = ""
        open_len = 0
        print ""  # preserve line numbers
        next
      }
    }
    if (!skip) { print; next }
    print ""
    next
  }
  { print "" }  # non-code lines as empty so line numbers map to original
' "$tmp" > "$tmp.code"

findings="$(apply_yaml_rules "$YAML" "$tmp.code" || true)"

verdict="$(echo "$findings" | findings_to_verdict)"
findings_json="$(echo "$findings" | build_findings_array)"

emit_result "$verdict" "code-execution" "$findings_json"
