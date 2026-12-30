# shellcheck shell=bash
set -euo pipefail
# 7.13: dispatch, PER ROW (test-design F2) — every gak_row declared on both sites produced a RED
# verdict on both. Proven able to go RED by feeding the checker a row that lost its boot half.
_gak_dispatch_gaps() {  # <assoc-decl-name> <assoc-red-name> → prints the ids missing a declared site
  local -n _decl="$1" _red="$2"; local id s
  for id in "${!_decl[@]}"; do
    for s in ${_decl[$id]}; do [[ " ${_red[$id]:-} " == *" $s=RED "* ]] || printf '%s:%s ' "$id" "$s"; done
  done
}
declare -A _g13_decl=([x]="ci boot") _g13_red=([x]=" ci=RED")
TOTAL=$((TOTAL + 1))
_g13_gaps="$(_gak_dispatch_gaps GAK_ROW_DECL GAK_ROW_RED)"
_g13_both=0; for _id in "${!GAK_ROW_DECL[@]}"; do [[ "${GAK_ROW_DECL[$_id]}" == "$GAK_BOTH" ]] && _g13_both=$((_g13_both + 1)); done
if [[ -z "$_g13_gaps" && "$_g13_both" -gt 0 && -n "$(_gak_dispatch_gaps _g13_decl _g13_red)" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: 7.13 dispatch — each of the $_g13_both both-site rows produced a RED verdict on ci AND boot; a row missing its boot half reads RED"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: 7.13 dispatch gaps: [${_g13_gaps}] (both-site rows: $_g13_both)"
fi

assert_fixture_dir "$GAK_FIX" # set by fragment 09
rm -rf "$GAK_FIX"
unset GAK_PRD_KEY GAK_ISO_KEY GAK_RETIRED_KEY GAK_ISO_MARK GAK_PRD_MARK
