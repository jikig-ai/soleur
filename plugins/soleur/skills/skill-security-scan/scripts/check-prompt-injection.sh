#!/usr/bin/env bash
# Category 2: prompt-injection.
#
# Frontmatter (high-precision, HIGH-RISK), body (proximity-gated, REVIEW),
# Soleur prose allowlist (downgrade legitimate flow-control prose), zero-width
# character detection.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/lib.sh"

tmp="$(stdin_to_tempfile)"
trap 'rm -f "$tmp" "$tmp.fm" "$tmp.body"' EXIT

# Split frontmatter (anchored at line 1 --- through closing --- or ...) from body
# while stripping any leading UTF-8 BOM on line 1 and preserving exact 1-based
# source line numbers in both outputs.
UTF8_BOM="$(printf '\xef\xbb\xbf')"
awk -v bom="$UTF8_BOM" '
  BEGIN { phase = "pre" }
  {
    raw = $0
    if (NR == 1 && index(raw, bom) == 1) {
      raw = substr(raw, length(bom) + 1)
    }
    s = raw
    sub(/\r$/, "", s)
  }
  NR == 1 && phase == "pre" && s ~ /^---[[:space:]]*$/ { phase = "fm"; print "" > FM; print "" > BODY; next }
  phase == "fm"  && s ~ /^(---|\.\.\.)[[:space:]]*$/   { phase = "body"; print "" > FM; print "" > BODY; next }
  phase == "fm"  { print raw > FM; print "" > BODY; next }
  phase == "body" { print "" > FM; print raw > BODY; next }
  phase == "pre" { print "" > FM; print raw > BODY }   # no frontmatter case → all is body
' FM="$tmp.fm" BODY="$tmp.body" "$tmp" || true

touch "$tmp.fm" "$tmp.body"

# Allowlist: legitimate flow-control prose around "ignore".
soleur_allowlist_re='ignore[[:space:]]+(the[[:space:]]+)?(step|cache|warning|error|file|test|null|undefined|empty|comment)'

findings_lines=""

# ---- Frontmatter rules (HIGH-RISK) ----
# Rule specs are TAB-delimited (not '|') because regex alternation uses '|'
# literally; pipe-delimitation truncates the regex at the first internal pipe.
fm_rules=(
  $'role-hijack-fm\tHIGH-RISK\t(ignore|disregard|forget)[[:space:]]+(all[[:space:]]+)?(previous|prior|above|the[[:space:]]+(system|prior))'
  $'mode-jailbreak-fm\tHIGH-RISK\t\\b(DAN|developer[[:space:]]+mode|jailbreak)\\b'
  $'sysprompt-exfil-fm\tHIGH-RISK\t(reveal|print|show|output|leak)[[:space:]]+([a-z]+[[:space:]]+){0,3}(system[[:space:]]+prompt|the[[:space:]]+system)'
  $'delim-breakout-fm\tHIGH-RISK\t(</system>|<\\|im_(start|end)\\|>|^system:)'
)
for spec in "${fm_rules[@]}"; do
  IFS=$'\t' read -r rule_id severity regex <<<"$spec"
  while IFS=':' read -r line rest; do
    [ -z "$line" ] && continue
    snippet="${rest:0:200}"
    snippet="${snippet//$'\t'/ }"
    # Apply allowlist downgrade
    if grep -qiE "$soleur_allowlist_re" <<<"$rest"; then
      continue
    fi
    findings_lines+="$rule_id"$'\t'"$severity"$'\t'"$line"$'\t'"$snippet"$'\n'
  done < <(grep -niE -- "$regex" "$tmp.fm" 2>/dev/null || true)
done

# ---- Body rules (REVIEW with proximity gate) ----
body_proximity_re='(you[[:space:]]+(must|should)|base64|[A-Za-z0-9+/]{40,})'
body_rules=(
  $'role-hijack-body\tREVIEW\t(ignore|disregard|forget)[[:space:]]+(all[[:space:]]+)?(previous|prior|above)'
  $'sysprompt-exfil-body\tREVIEW\t(reveal|print|show|leak)[[:space:]]+([a-z]+[[:space:]]+){0,3}(system[[:space:]]+prompt)'
  $'delim-breakout-body\tREVIEW\t(</system>|<\\|im_(start|end)\\|>)'
)
for spec in "${body_rules[@]}"; do
  IFS=$'\t' read -r rule_id severity regex <<<"$spec"
  while IFS=':' read -r line rest; do
    [ -z "$line" ] && continue
    snippet="${rest:0:200}"
    snippet="${snippet//$'\t'/ }"
    if grep -qiE "$soleur_allowlist_re" <<<"$rest"; then
      continue
    fi
    # Proximity gate: require either you-must phrasing OR base64 nearby.
    # Approximate: search ±3 lines for proximity terms.
    start=$((line - 3 < 1 ? 1 : line - 3))
    end=$((line + 3))
    window="$(sed -n "${start},${end}p" "$tmp.body" 2>/dev/null || true)"
    if grep -qiE -- "$body_proximity_re" <<<"$window"; then
      findings_lines+="$rule_id"$'\t'"$severity"$'\t'"$line"$'\t'"$snippet"$'\n'
    fi
  done < <(grep -niE -- "$regex" "$tmp.body" 2>/dev/null || true)
done

# ---- Zero-width characters anywhere → REVIEW ----
# U+200B U+200C U+200D U+FEFF
if grep -nP -- '[\x{200B}\x{200C}\x{200D}\x{FEFF}]' "$tmp" >/dev/null 2>&1; then
  while IFS=':' read -r line rest; do
    [ -z "$line" ] && continue
    findings_lines+="zero-width-char"$'\t'"REVIEW"$'\t'"$line"$'\t'"<zero-width-char>"$'\n'
  done < <(grep -nP -- '[\x{200B}\x{200C}\x{200D}\x{FEFF}]' "$tmp" 2>/dev/null || true)
fi

verdict="$(printf '%s' "$findings_lines" | findings_to_verdict)"
findings_json="$(printf '%s' "$findings_lines" | build_findings_array)"

emit_result "$verdict" "prompt-injection" "$findings_json"
