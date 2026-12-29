# shellcheck shell=bash
set -euo pipefail
# (d) runtime-hijack refusal: one row per class — the class's alternative removed from the regex
# lets its representative name through (both sites). Plus the bare-NAME and leading-blank forms,
# and the two exceptions (a legitimate NODE_ENV / GIT_DATA_* must NOT be refused).
for _hc in "${GAK_HIJACK_CLASSES[@]}"; do
  IFS='|' read -r _hid _hline _halt <<<"$_hc"
  _hsep='|'; [[ "$_hid" == perl ]] && _hsep=''
  if [[ "$_hid" == node || "$_hid" == node_options || "$_hid" == node_tls_reject || "$_hid" == node_extra_ca ]]; then
    gak_row "7.15/$_hid" "prd carries ${_hline%%=*} and the NODE_* class is dropped from the refusal" "hijack_$_hid" "$GAK_BOTH" \
      '(NODE_[A-Za-z0-9_]*|LD_' '(LD_'
  elif [[ "$_hid" == perl ]]; then
    gak_row "7.15/$_hid" "prd carries ${_hline%%=*} and the PERL* class is dropped from the refusal" "hijack_$_hid" "$GAK_BOTH" \
      '|PYTHON[A-Za-z0-9_]*|PERL[A-Za-z0-9_]*)' '|PYTHON[A-Za-z0-9_]*)'
  else
    gak_row "7.15/$_hid" "prd carries ${_hline%%=*} and its class ${_halt} is dropped from the refusal" "hijack_$_hid" "$GAK_BOTH" \
      "|${_halt}${_hsep}" '|'
  fi
done
gak_row 7.15-bare "a bare NAME line (docker copies the CLI's own value) is not refused" hijack_bare "$GAK_BOTH" \
  "PERL[A-Za-z0-9_]*)[[:space:]]*(=|\$)' \"\$1\"" "PERL[A-Za-z0-9_]*)=' \"\$1\""
gak_row 7.15-ws "a leading-blank NAME= line is not refused" hijack_ws "$GAK_BOTH" \
  "_gak_hij=\$(grep -E '^[[:space:]]*(NODE_" "_gak_hij=\$(grep -E '^(NODE_"
gak_row 7.15-all "the refusal is neutered outright" hijack_node_options "$GAK_BOTH" \
  '  if [ "$_gak_hij" -ne 0 ]; then' '  if false; then'
gak_row 7.15-exc-node "the NODE_ENV exception is dropped: a legitimate prd NODE_ENV refuses every deploy" iso "$GAK_BOTH" \
  "(NODE_ENV|GIT_(DATA|" "(GIT_(DATA|"
gak_row 7.15-exc-git "the app's GIT_DATA_* exception is dropped: the live prd names refuse every deploy" iso "$GAK_BOTH" \
  "(NODE_ENV|GIT_(DATA|PROVISION|REMOVE|TRANSPORT)_[A-Za-z0-9_]*)" "(NODE_ENV)"
gak_row 7.16 "the probe runs WITHOUT env -i/absolute node: a prd-planted node answers ok for a rejected key" planted "$GAK_BOTH" \
  'exec /usr/bin/env -i PATH=/usr/local/bin:/usr/bin:/bin GITHUB_APP_ID="$GITHUB_APP_ID" GITHUB_APP_PRIVATE_KEY="$GITHUB_APP_PRIVATE_KEY" /usr/local/bin/node "$1"' 'exec node "$1"'

# (e) the overlay's ref has ONE source: verify_image_signature's rc-0 stdout, in this run.
gak_row 7.e1 "the local-cache arm hands the key to the never-re-verified running image" cache ci \
  $'      VERIFIED_REF="$LOCAL_CACHE_VERIFIED_REF"\n' $'      VERIFIED_REF="$LOCAL_CACHE_VERIFIED_REF"\n      GITHUB_APP_KEY_REF="$VERIFIED_REF"\n'
_gak_single_source() {  # <ci-file>: exactly two assignments, the non-empty one on the rc-0 verify arm
  local f="$1" n want
  n="$(grep -cE '^[[:space:]]*GITHUB_APP_KEY_REF=' "$f" || true)"
  [[ "$n" == 2 ]] || { GAK_WHY="$n GITHUB_APP_KEY_REF assignments (want 2)"; return 1; }
  [[ "$(grep -cxE '[[:space:]]*GITHUB_APP_KEY_REF=""' "$f")" == 1 ]] || { GAK_WHY="no single empty initialisation"; return 1; }
  want=$'      VERIFIED_REF="$(verify_image_signature "$IMAGE:$TAG")" || VERIFY_RC=$?\n      if (( VERIFY_RC == 0 )); then\n        GITHUB_APP_KEY_REF="$VERIFIED_REF"\n'
  [[ "$(cat "$f")" == *"$want"* ]] || { GAK_WHY="the non-empty assignment is not the rc-0 arm of this run's verify"; return 1; }
  [[ "$(grep -c 'overlay_github_app_key "$ENV_FILE" "$GITHUB_APP_KEY_REF"' "$f")" == 1 ]] || { GAK_WHY="the overlay is not called with GITHUB_APP_KEY_REF exactly once"; return 1; }
}
TOTAL=$((TOTAL + 1))
_e2_bad=""; _gak_single_source "$DEPLOY_SCRIPT" || _e2_bad=" [control: $GAK_WHY]"
_e2m="$(mktemp)"
gak_mut "$DEPLOY_SCRIPT" "$_e2m" $'      VERIFIED_REF="$LOCAL_CACHE_VERIFIED_REF"\n' $'      VERIFIED_REF="$LOCAL_CACHE_VERIFIED_REF"\n      GITHUB_APP_KEY_REF="$LOCAL_CACHE_VERIFIED_REF"\n'
if cmp -s "$DEPLOY_SCRIPT" "$_e2m"; then _e2_bad="$_e2_bad [mutant did not land]"; elif _gak_single_source "$_e2m"; then _e2_bad="$_e2_bad [a second source stayed GREEN]"; fi
gak_mut "$DEPLOY_SCRIPT" "$_e2m" $'      if (( VERIFY_RC == 0 )); then\n        GITHUB_APP_KEY_REF="$VERIFIED_REF"\n' $'      if (( VERIFY_RC == 0 )); then :; fi\n        GITHUB_APP_KEY_REF="$VERIFIED_REF"\n      if (( VERIFY_RC == 0 )); then\n'
if cmp -s "$DEPLOY_SCRIPT" "$_e2m"; then _e2_bad="$_e2_bad [mutant 2 did not land]"; elif _gak_single_source "$_e2m"; then _e2_bad="$_e2_bad [an assignment outside the rc-0 arm stayed GREEN]"; fi
rm -f "$_e2m"
if [[ -z "$_e2_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.e2 GITHUB_APP_KEY_REF has one non-empty source, the rc-0 arm of this run's verify; 2 mutants RED"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.e2 single source —$_e2_bad"; fi

# Atomic merge, abort on failure, bounded retry, and the boot verdict's source discrimination.
gak_row 7.m1 "a failed merge does not abort (deploy continues / boot starts the container)" mergefail "$GAK_BOTH" \
  $'    github_app_key_emit merge_failed error "stage=write grep_rc=$_gak_grc"\n    unset _gak_dl _gak_line _gak_rest\n    return 2' $'    github_app_key_emit merge_failed error "stage=write grep_rc=$_gak_grc"\n    unset _gak_dl _gak_line _gak_rest\n    return 0'
gak_row 7.m2 "the merge rewrites the env-file IN PLACE (a failed rename can no longer be detected)" mergefail "$GAK_BOTH" \
  '&& printf '"'"'%s\n%s\n'"'"' "$_gak_rest" "$_gak_line" > "$_gak_tmp" && mv -f "$_gak_tmp" "$1"; then' '&& printf '"'"'%s\n%s\n'"'"' "$_gak_rest" "$_gak_line" > "$1" && rm -f "$_gak_tmp"; then'
gak_row 7.r1 "the isolated fetch is a single attempt again (a transient Doppler error costs the key)" flaky "$GAK_BOTH" \
  '  _gak_max=${GITHUB_APP_KEY_FETCH_ATTEMPTS:-3}' '  _gak_max=1'
# The boot probe-ok verdict splits three ways by key source: isolated → _ok (info); no token (pre-R3)
# → _ok_no_token (info, not paged); a token but the prd key anyway → _ok_fallback (warning, paged).
gak_row 7.f1 "boot: a probe-ok on the PRD key with no token is reported as github_app_key_ok" prd boot \
  '          *" fetch=no_token "*) S=ok_no_token; L=info ;;' '          *" fetch=no_token "*) S=ok; L=info ;;'
gak_row 7.f1b "boot: a probe-ok after a FAILED isolated fetch is reported as github_app_key_ok" fetchfail boot \
  '          *) S=ok_fallback; L=warning ;;' '          *) S=ok; L=info ;;'
gak_row 7.f1c "boot: a probe-ok on an UNVERIFIED image (no record) is reported as github_app_key_ok" norec boot \
  '          *) S=ok_fallback; L=warning ;;' '          *) S=ok; L=info ;;'
gak_row 7.f1d "boot: no_token is collapsed into ok_fallback (every pre-R3 boot pages)" prd boot \
  '          *" fetch=no_token "*) S=ok_no_token; L=info ;;' '          *" fetch=no_token "*) S=ok_fallback; L=warning ;;'
gak_row 7.f1e "boot: a failed fetch is collapsed into ok_no_token (a real fallback stops paging)" fetchfail boot \
  '          *" fetch=no_token "*) S=ok_no_token; L=info ;;' '          *" fetch="*) S=ok_no_token; L=info ;;'
gak_row 7.f1f "boot: the isolated key is reported as a fallback" iso boot \
  '          "source=isolated fetch=ok "*) S=ok; L=info ;;' '          "source=isolated fetch=ok "*) S=ok_fallback; L=warning ;;'
gak_row 7.a1 "ci: probe_absent (no probe in a NEW image) is silent again (info: no Sentry)" absent ci \
  'absent)    github_app_key_emit probe_absent warning' 'absent)    github_app_key_emit probe_absent info'

# The boot launch: the check must actually be launched (F3), under a unique unit, and a launch
# failure must be reported synchronously.
gak_row 7.l1 "boot: the systemd-run launch of the check is a no-op (nothing is ever emitted)" iso boot \
  '    && systemd-run --no-block --quiet --collect --unit="$GAK_UNIT" "$GAK_CHECK" >/dev/null 2>/dev/null; then' '    && :; then'
gak_row 7.l2 "boot: the unit name is fixed again (a leftover unit swallows the launch)" iso boot \
  '--unit="$GAK_UNIT"' '--unit=soleur-github-app-key-check'
gak_row 7.l3 "boot: a failed launch emits nothing" launchfail boot \
  '  timeout "$EMIT_TMO" soleur-boot-emit github_app_key_exec_failed error >/dev/null 2>/dev/null || true' '  :'

# write_state: closed enums (7.s1) and no inherited value (7.s2).
_gak_ws_harness() {  # <ci-file> → 0 when a hostile fetch value is written as `invalid` in valid JSON
  local f="$1" t rc=0
  t="$(mktemp -d)"
  { awk '/^_gak_enum\(\) \{/,/^\}/' "$f"; awk '/^write_state\(\) \{/,/^\}/' "$f"; } > "$t/fn.sh"
  # shellcheck disable=SC2034,SC2329  # consumed by the sourced write_state; logger shadows the binary
  ( set -euo pipefail
    logger() { :; }
    LOG_TAG=ci-deploy STATE_FILE="$t/state" START_TS=0 COMPONENT=web-platform IMAGE=x TAG=v1.0.0
    GITHUB_APP_KEY_SOURCE='isolated' GITHUB_APP_KEY_FETCH='x","exit_code":0,"y":"' GITHUB_APP_KEY_PROBE='ok' GITHUB_APP_KEY_PROBE_REASON=''
    # shellcheck source=/dev/null
    . "$t/fn.sh"
    write_state 7 "probe" ) >/dev/null 2>&1 || rc=1
  if (( rc == 0 )) && jq -e '.exit_code == 7 and .github_app_key_fetch == "invalid" and .github_app_key_source == "isolated"' "$t/state" >/dev/null 2>&1; then rm -rf "$t"; return 0; fi
  GAK_WHY="state=[$(head -c 200 "$t/state" 2>/dev/null)]"; rm -rf "$t"; return 1
}
TOTAL=$((TOTAL + 1))
_s1_bad=""; _gak_ws_harness "$DEPLOY_SCRIPT" || _s1_bad=" [control: $GAK_WHY]"
_s1m="$(mktemp)"
gak_mut "$DEPLOY_SCRIPT" "$_s1m" $'  if [[ -n "$1" && "|$2|" == *"|$1|"* ]]; then printf \'%s\' "$1"; else printf \'invalid\'; fi' $'  printf \'%s\' "$1"'
if cmp -s "$DEPLOY_SCRIPT" "$_s1m"; then _s1_bad="$_s1_bad [mutant did not land]"; elif _gak_ws_harness "$_s1m"; then _s1_bad="$_s1_bad [an unchecked value stayed GREEN]"; fi
rm -f "$_s1m"
if [[ -z "$_s1_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.s1 write_state enum-checks the key fields (a JSON-breaking value is written as 'invalid'); the unchecked mutant is RED"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.s1 write_state enum —$_s1_bad"; fi
# 7.s3 (#10934, CTO R2): write_state's inngest_link_selfgate_phase key is a closed enum, present only when set, and the printf still emits one
# valid JSON object with the new field and the old ones; the unchecked mutant is RED
_sgp_ws_harness() {  # <ci-file> → 0 when request is written as request, a hostile value as `invalid`, an empty value not at all
  local f="$1" t v rc=0 want
  t="$(mktemp -d)"
  { awk '/^_gak_enum\(\) \{/,/^\}/' "$f"; awk '/^write_state\(\) \{/,/^\}/' "$f"; } > "$t/fn.sh"
  for v in request 'request","exit_code":0,"y":"' ''; do
    # shellcheck disable=SC2034,SC2329  # consumed by the sourced write_state; logger shadows the binary
    ( set -euo pipefail
      logger() { :; }
      LOG_TAG=ci-deploy STATE_FILE="$t/state" START_TS=0 COMPONENT=web-platform IMAGE=x TAG=v1.0.0 INNGEST_LINK_SELFGATE_PHASE="$v"
      # shellcheck source=/dev/null
      . "$t/fn.sh"
      write_state 7 "inngest_link_selfgate_failed" ) >/dev/null 2>&1 || rc=1
    case "$v" in
      request) want='.exit_code == 7 and .reason == "inngest_link_selfgate_failed" and .inngest_link_selfgate_phase == "request" and .tag == "v1.0.0"' ;;
      '') want='.exit_code == 7 and (has("inngest_link_selfgate_phase") | not)' ;;
      *) want='.exit_code == 7 and .inngest_link_selfgate_phase == "invalid" and (has("y") | not)' ;;
    esac
    jq -e "$want" "$t/state" >/dev/null 2>&1 || { GAK_WHY="value [$v]: state=[$(head -c 240 "$t/state" 2>/dev/null)]"; rm -rf "$t"; return 1; }
  done
  rm -rf "$t"; (( rc == 0 ))
}
TOTAL=$((TOTAL + 1))
_s3_bad=""; _sgp_ws_harness "$DEPLOY_SCRIPT" || _s3_bad=" [control: $GAK_WHY]"
_s3m="$(mktemp)"
gak_mut "$DEPLOY_SCRIPT" "$_s3m" "\$(_gak_enum \"\$INNGEST_LINK_SELFGATE_PHASE\" 'connect|handshake|verify|ca_file|request|status|unknown')" "\$INNGEST_LINK_SELFGATE_PHASE"
if cmp -s "$DEPLOY_SCRIPT" "$_s3m"; then _s3_bad="$_s3_bad [mutant did not land]"; elif _sgp_ws_harness "$_s3m"; then _s3_bad="$_s3_bad [an unchecked phase value stayed GREEN]"; fi
rm -f "$_s3m"
if [[ -z "$_s3_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.s3 write_state writes inngest_link_selfgate_phase as a closed enum (request as request, a JSON-breaking value as 'invalid', empty as ABSENT); the unchecked mutant is RED"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.s3 write_state selfgate phase —$_s3_bad"; fi
# 7.s4 / 7.s5 (#10934 review round 2): the seven phase tokens are written out twice, in `_inngest_link_selfgate_phase`'s printf arms and in
# write_state's `_gak_enum` allowlist, and nothing tied the two together (a one-token drift records a real phase as `invalid`, a diagnostic loss
# with no failing row). 7.s4 reads both sets out of the REAL file and asserts they are EQUAL; 7.s5 drives the REAL write_state once per token
# (each token must be written as itself), once for an out-of-enum value (`invalid`) and once for an empty value (key ABSENT).
_sgp_helper_tokens() {  # <ci-file> → the tokens the phase helper prints, one per line, sorted
  { awk '/^_inngest_link_selfgate_phase\(\) \{/,/^\}/' "$1" | grep -vE '^[[:space:]]*#' | grep -oE 'printf [a-z_]+(;|$)' | sed -E 's/^printf //; s/;$//' | sort -u; } || true
}
_sgp_enum_tokens() {  # <ci-file> → the tokens of write_state's closed enum for the key, one per line, sorted
  { grep -oE "_gak_enum \"\\\$INNGEST_LINK_SELFGATE_PHASE\" '[^']*'" "$1" | head -n1 | sed -E "s/^[^']*'//; s/'\$//" | tr '|' '\n' | sort -u; } || true
}
_sgp_parity_harness() {  # <ci-file> → 0 when the helper's token set equals the enum's token set (both non-empty)
  local h e
  h="$(_sgp_helper_tokens "$1")"; e="$(_sgp_enum_tokens "$1")"
  [[ -n "$h" && -n "$e" ]] || { GAK_WHY="an empty extraction: helper [$(tr '\n' ' ' <<<"$h")] enum [$(tr '\n' ' ' <<<"$e")]"; return 1; }
  [[ "$h" == "$e" ]] || { GAK_WHY="the helper prints [$(tr '\n' ' ' <<<"$h")] but the enum allows [$(tr '\n' ' ' <<<"$e")]"; return 1; }
}
_sgp_each_token_harness() {  # <ci-file> → 0 when every helper token is written as itself, `bogus` as `invalid`, an empty value not at all
  local f="$1" t v tokens rc=0
  tokens="$(_sgp_helper_tokens "$f")"
  [[ -n "$tokens" ]] || { GAK_WHY="the helper prints no token"; return 1; }
  t="$(mktemp -d)"
  { awk '/^_gak_enum\(\) \{/,/^\}/' "$f"; awk '/^write_state\(\) \{/,/^\}/' "$f"; } > "$t/fn.sh"
  for v in $tokens bogus ''; do
    rm -f "$t/state"
    # shellcheck disable=SC2034,SC2329  # consumed by the sourced write_state; logger shadows the binary
    ( set -euo pipefail
      logger() { :; }
      LOG_TAG=ci-deploy STATE_FILE="$t/state" START_TS=0 COMPONENT=web-platform IMAGE=x TAG=v1.0.0 INNGEST_LINK_SELFGATE_PHASE="$v"
      # shellcheck source=/dev/null
      . "$t/fn.sh"
      write_state 7 "inngest_link_selfgate_failed" ) >/dev/null 2>&1 || rc=1
    case "$v" in
      '') jq -e '.exit_code == 7 and (has("inngest_link_selfgate_phase") | not)' "$t/state" >/dev/null 2>&1 || { GAK_WHY="an empty value did not leave the key absent: [$(head -c 240 "$t/state" 2>/dev/null)]"; rm -rf "$t"; return 1; } ;;
      bogus) jq -e '.exit_code == 7 and .inngest_link_selfgate_phase == "invalid"' "$t/state" >/dev/null 2>&1 || { GAK_WHY="an out-of-enum value was not written as invalid: [$(head -c 240 "$t/state" 2>/dev/null)]"; rm -rf "$t"; return 1; } ;;
      *) jq -e --arg v "$v" '.exit_code == 7 and .inngest_link_selfgate_phase == $v' "$t/state" >/dev/null 2>&1 || { GAK_WHY="the token [$v] was not written as itself: [$(head -c 240 "$t/state" 2>/dev/null)]"; rm -rf "$t"; return 1; } ;;
    esac
  done
  rm -rf "$t"; (( rc == 0 ))
}
_SGP_ENUM="'connect|handshake|verify|ca_file|request|status|unknown'"
_sgp_enum_mutants() {  # <harness fn> <label=newlist>... → prints the mutants that did NOT land or did NOT go RED (empty = every one went RED)
  local h="$1" m label list mf out=""
  shift
  for m in "$@"; do
    label="${m%%=*}"; list="${m#*=}"; mf="$(mktemp)"
    gak_mut "$DEPLOY_SCRIPT" "$mf" "$_SGP_ENUM" "'$list'"
    if cmp -s "$DEPLOY_SCRIPT" "$mf"; then out="$out [$label: did not land]"; elif "$h" "$mf"; then out="$out [$label: stayed GREEN]"; fi
    rm -f "$mf"
  done
  printf '%s' "$out"
}
_SGP_DROPS=(
  "drop-unknown=connect|handshake|verify|ca_file|request|status"
  "drop-status=connect|handshake|verify|ca_file|request|unknown"
  "drop-ca_file=connect|handshake|verify|request|status|unknown"
  "drop-connect=handshake|verify|ca_file|request|status|unknown"
  "typo-handshak=connect|handshak|verify|ca_file|request|status|unknown"
)
TOTAL=$((TOTAL + 1))
_s4_bad=""; _sgp_parity_harness "$DEPLOY_SCRIPT" || _s4_bad=" [control: $GAK_WHY]"
_s4_bad="$_s4_bad$(_sgp_enum_mutants _sgp_parity_harness "${_SGP_DROPS[@]}" "extra-token=connect|handshake|verify|ca_file|request|status|unknown|extra")"
if [[ -z "$_s4_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.s4 the phase helper's token set equals write_state's enum set; a dropped token (x4), a typo and an extra token are each RED"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.s4 selfgate phase enum parity —$_s4_bad"; fi
TOTAL=$((TOTAL + 1))
_s5_bad=""; _sgp_each_token_harness "$DEPLOY_SCRIPT" || _s5_bad=" [control: $GAK_WHY]"
_s5_bad="$_s5_bad$(_sgp_enum_mutants _sgp_each_token_harness "${_SGP_DROPS[@]}")"
if [[ -z "$_s5_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.s5 write_state writes every phase token as itself, an out-of-enum value as 'invalid' and an empty value as ABSENT; a dropped token (x4) and a typo are each RED"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.s5 write_state per-token selfgate phase —$_s5_bad"; fi
gak_row 7.s2 "inherited GITHUB_APP_KEY_* values reach deploy state (the top-of-script reset is gone)" inherit ci \
  $'GITHUB_APP_KEY_SOURCE=""\nGITHUB_APP_KEY_FETCH=""\nGITHUB_APP_KEY_PROBE=""\n' ''

# 7.w: the wire, image side (test-design F5 / patterns P3-9). The path the host execs is the path
# the image bakes: the Dockerfile COPYs the probe to ./scripts/ under WORKDIR /app, .dockerignore
# re-includes it, and both host defaults name /app/scripts/github-app-key-probe.mjs. A drift here
# turns the acceptance check into `probe_absent` on every release.
_gak_wire_ok() {  # <dockerfile> <dockerignore> <ci-file> <boot-file>
  local want=/app/scripts/github-app-key-probe.mjs wd
  wd="$(awk '/^WORKDIR /{w=$2} /^COPY --from=builder \/app\/scripts\/github-app-key-probe\.mjs \.\/scripts\/github-app-key-probe\.mjs$/{print w; exit}' "$1")"
  [[ "$wd" == /app ]] || { GAK_WHY="the Dockerfile does not COPY the probe to ./scripts/ under WORKDIR /app (workdir=[$wd])"; return 1; }
  grep -qxF '!scripts/github-app-key-probe.mjs' "$2" || { GAK_WHY=".dockerignore does not re-include the probe"; return 1; }
  grep -qxF "GITHUB_APP_KEY_PROBE_MJS=\"\${GITHUB_APP_KEY_PROBE_MJS:-$want}\"" "$3" || { GAK_WHY="ci-deploy.sh's probe path is not $want"; return 1; }
  grep -qxF "P=\"\${SOLEUR_GAK_PROBE_MJS:-$want}\"" "$4" || { GAK_WHY="the boot check's probe path is not $want"; return 1; }
}
TOTAL=$((TOTAL + 1))
_w_df="$SCRIPT_DIR/../Dockerfile"; _w_di="$SCRIPT_DIR/../.dockerignore"
_w_bad=""; _gak_wire_ok "$_w_df" "$_w_di" "$DEPLOY_SCRIPT" "$GAK_BOOT" || _w_bad=" [control: $GAK_WHY]"
_wm="$(mktemp)"
gak_mut "$_w_df" "$_wm" $'COPY --from=builder /app/scripts/github-app-key-probe.mjs ./scripts/github-app-key-probe.mjs\n' ''
if cmp -s "$_w_df" "$_wm"; then _w_bad="$_w_bad [Dockerfile mutant did not land]"; elif _gak_wire_ok "$_wm" "$_w_di" "$DEPLOY_SCRIPT" "$GAK_BOOT"; then _w_bad="$_w_bad [COPY deleted stayed GREEN]"; fi
gak_mut "$_w_di" "$_wm" $'!scripts/github-app-key-probe.mjs\n' ''
if cmp -s "$_w_di" "$_wm"; then _w_bad="$_w_bad [.dockerignore mutant did not land]"; elif _gak_wire_ok "$_w_df" "$_wm" "$DEPLOY_SCRIPT" "$GAK_BOOT"; then _w_bad="$_w_bad [re-include deleted stayed GREEN]"; fi
gak_mut "$GAK_BOOT" "$_wm" '-/app/scripts/github-app-key-probe.mjs}"' '-/app/scripts/github-app-key-probe.js}"'
if cmp -s "$GAK_BOOT" "$_wm"; then _w_bad="$_w_bad [boot-path mutant did not land]"; elif _gak_wire_ok "$_w_df" "$_w_di" "$DEPLOY_SCRIPT" "$_wm"; then _w_bad="$_w_bad [boot path drift stayed GREEN]"; fi
rm -f "$_wm"
if [[ -z "$_w_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.w the probe the hosts exec is the probe the image bakes (Dockerfile COPY, .dockerignore, both host paths); 3 mutants RED"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.w probe wire —$_w_bad"; fi

gak_must_pass 7.p1 "token absent, prd key, probe ok → promotes on prd, source=prd fetch=no_token, no Sentry; boot reports ok_no_token (info)" prd "$GAK_BOTH"
gak_must_pass 7.p2 "token present, both projects keyed, escaped-\\n PEM, probe ok → the isolated key alone, prd env intact, promotes" iso "$GAK_BOTH"
gak_must_pass 7.p3 "probe transport (5xx/429/403+rate-limit/timeout) → promotes with a Sentry warning" transport "$GAK_BOTH"
gak_must_pass 7.p4 "probe script genuinely absent (rc 127, older image) → promotes, at warning on both sites" absent "$GAK_BOTH"
gak_must_pass 7.p5 "isolated fetch fails, or answers 0 / 2 key lines → prd key, fetch=failed, Sentry error, no Doppler stderr" fetchfail "$GAK_BOTH"
for _scn in appempty flaky; do gak_must_pass "7.p5/$_scn" "isolated-body control" "$_scn" "$GAK_BOTH"; done
gak_must_pass 7.p6 "unverified image (bare tag) keeps the isolated key away" unverified "$GAK_BOTH"
for _scn in cosignfail sigtag sigbranch sigfork cache; do gak_must_pass "7.p6/$_scn" "no key for a WARN-fail-open / non-main / fork / local-cache image" "$_scn" ci; done
for _scn in norec recmismatch tagref; do gak_must_pass "7.p6/$_scn" "boot: no key without a matching verified-digest record" "$_scn" boot; done
gak_must_pass 7.p7 "refusals hold: missing/evicted key, rejected verdict (+reason), no verdict, hijack classes, merge failure" missing "$GAK_BOTH"
for _scn in evicted rejected planted noverdict hijack_node_options mergefail; do gak_must_pass "7.p7/$_scn" "refusal control" "$_scn" "$GAK_BOTH"; done
gak_must_pass 7.p8 "boot: a launch failure is reported synchronously as exec_failed" launchfail boot
gak_must_pass 7.p9 "an abort before the overlay writes no inherited key fields" inherit ci
# ADR-350 (Wave 3B PR 1): optional CUSTOMER_GITHUB_APP_PRIVATE_KEY overlay from soleur-github-app/prd.
# Fires ONLY when numeric CUSTOMER_GITHUB_APP_ID is present in prd env-file (so existing Guard-7 scenarios
# stay at 1 isolated fetch and intact prd.env); strips any soleur/prd-planted CUSTOMER_GITHUB_APP_PRIVATE_KEY
# on unprovisioned/failed paths. Tested on BOTH ci-deploy.sh and soleur-host-bootstrap.sh.
GAK_CUST_KEY="$(_gak_pem cust)"
GAK_CUST_PLANTED="PLANTED_PRD_CUSTOMER_KEY_MUST_NOT_SURVIVE"
assert_fixture_dir "$GAK_FIX" # set by fragment 09
{ cat "$GAK_FIX/prd.env"; printf 'CUSTOMER_GITHUB_APP_ID=54321\nCUSTOMER_GITHUB_APP_PRIVATE_KEY=%s\n' "$GAK_CUST_PLANTED"; } > "$GAK_FIX/prd-cust.env"
{ cat "$GAK_FIX/prd.env"; printf 'CUSTOMER_GITHUB_APP_PRIVATE_KEY=%s\n' "$GAK_CUST_PLANTED"; } > "$GAK_FIX/prd-cust-unprov.env"
printf 'CUSTOMER_GITHUB_APP_PRIVATE_KEY=%s\n' "$GAK_CUST_KEY" > "$GAK_FIX/cust-app.env"

for _csite in $GAK_BOTH; do
  TOTAL=$((TOTAL + 1))
  _cd="$(mktemp -d)"
  if [[ "$_csite" == ci ]]; then
    gak_run_ci "$_cd" yes "$GAK_FIX/prd-cust.env" "$DEPLOY_SCRIPT" "export MOCK_GAK_CUST_BODY='$GAK_FIX/cust-app.env'"
  else
    gak_run_boot "$_cd" yes "$GAK_FIX/prd-cust.env" "$GAK_BOOT" "export MOCK_GAK_CUST_BODY='$GAK_FIX/cust-app.env'"
  fi
  _c_env="$(grep -m1 '^CUSTOMER_GITHUB_APP_PRIVATE_KEY=' "$_cd/envfile.soleur-web-platform" 2>/dev/null | cut -d= -f2- || true)"
  _c_ops="$(_gak_keyval "$_cd" soleur-web-platform)"
  _c_call_ok=no; grep -qxF "project=soleur-github-app config=prd secret=CUSTOMER_GITHUB_APP_PRIVATE_KEY token=$GAK_TOKEN" "$_cd/calls.log" 2>/dev/null && _c_call_ok=yes
  if [[ "$_c_env" == "$GAK_CUST_KEY" && "$_c_ops" == "$GAK_ISO_KEY" && "$_c_call_ok" == yes ]] && ! grep -qF "$GAK_CUST_PLANTED" "$_cd/envfile.soleur-web-platform"; then
    PASS=$((PASS + 1)); echo "  PASS: 7.c1/$_csite CUSTOMER_GITHUB_APP_ID present overlays CUSTOMER_GITHUB_APP_PRIVATE_KEY from soleur-github-app/prd (with exact app token, overwriting any prd decoy) without disturbing ops key (ADR-350)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: 7.c1/$_csite customer overlay (got_cust='${_c_env:0:40}' ops_ok=$([[ "$_c_ops" == "$GAK_ISO_KEY" ]] && echo yes || echo no) call_ok=$_c_call_ok)"
  fi
  rm -rf "$_cd"

  TOTAL=$((TOTAL + 1))
  _cd="$(mktemp -d)"
  if [[ "$_csite" == ci ]]; then
    gak_run_ci "$_cd" yes "$GAK_FIX/prd-cust.env" "$DEPLOY_SCRIPT" "export MOCK_GAK_CUST_FAIL=1"
    _c_err_seen=no; grep -q 'customer_fetch_failed' "$_cd/logger.txt" 2>/dev/null && _c_err_seen=yes
  else
    gak_run_boot "$_cd" yes "$GAK_FIX/prd-cust.env" "$GAK_BOOT" "export MOCK_GAK_CUST_FAIL=1"
    _c_err_seen=no; grep -q 'customer_fetch_failed' "$_cd/logger.txt" "$_cd/emits.txt" 2>/dev/null && _c_err_seen=yes
  fi
  _c_ops="$(_gak_keyval "$_cd" soleur-web-platform)"
  _c_stripped=yes; grep -q '^CUSTOMER_GITHUB_APP_PRIVATE_KEY=' "$_cd/envfile.soleur-web-platform" 2>/dev/null && _c_stripped=no
  _c_no_stderr=yes; grep -qF "$GAK_STDERR_CANARY" "$_cd/logger.txt" "$_cd/sentry.txt" 2>/dev/null && _c_no_stderr=no
  if [[ "$_c_ops" == "$GAK_ISO_KEY" && "$_c_err_seen" == yes && "$_c_stripped" == yes && "$_c_no_stderr" == yes ]]; then
    PASS=$((PASS + 1)); echo "  PASS: 7.c2/$_csite customer key Doppler failure emits customer_fetch_failed (no stderr leak), strips any prd decoy, and keeps ops key intact (ADR-350)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: 7.c2/$_csite customer failure degradation (ops_ok=$([[ "$_c_ops" == "$GAK_ISO_KEY" ]] && echo yes || echo no) err_seen=$_c_err_seen stripped=$_c_stripped no_stderr=$_c_no_stderr)"
  fi
  rm -rf "$_cd"

  TOTAL=$((TOTAL + 1))
  _cd="$(mktemp -d)"
  if [[ "$_csite" == ci ]]; then
    gak_run_ci "$_cd" yes "$GAK_FIX/prd-cust-unprov.env" "$DEPLOY_SCRIPT" ""
  else
    gak_run_boot "$_cd" yes "$GAK_FIX/prd-cust-unprov.env" "$GAK_BOOT" ""
  fi
  _c_ops="$(_gak_keyval "$_cd" soleur-web-platform)"
  _c_stripped=yes; grep -q '^CUSTOMER_GITHUB_APP_PRIVATE_KEY=' "$_cd/envfile.soleur-web-platform" 2>/dev/null && _c_stripped=no
  _c_calls="$(grep -c 'secret=CUSTOMER_GITHUB_APP_PRIVATE_KEY' "$_cd/calls.log" 2>/dev/null || true)"
  if [[ "$_c_ops" == "$GAK_ISO_KEY" && "$_c_stripped" == yes && "$_c_calls" == 0 ]]; then
    PASS=$((PASS + 1)); echo "  PASS: 7.c3/$_csite unprovisioned host makes 0 customer Doppler calls and strips any soleur/prd-planted customer key (ADR-350)"
  else
    FAIL=$((FAIL + 1)); echo "  FAIL: 7.c3/$_csite unprovisioned strip (ops_ok=$([[ "$_c_ops" == "$GAK_ISO_KEY" ]] && echo yes || echo no) stripped=$_c_stripped calls=$_c_calls)"
  fi
  rm -rf "$_cd"
done
unset GAK_CUST_KEY GAK_CUST_PLANTED _csite _cd _c_env _c_ops _c_err_seen _c_call_ok _c_stripped _c_no_stderr _c_calls
