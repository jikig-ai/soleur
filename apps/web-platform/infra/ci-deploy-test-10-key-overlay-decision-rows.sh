# shellcheck shell=bash
set -euo pipefail
# 7.st: the row machinery itself, both directions (test-design F10). A mutation that lands but is
# harmless must NOT score as a kill; an empty site list must not score; a known killer must score.
TOTAL=$((TOTAL + 1))
_st_bad=""
_gak_row_core iso ci 'github_app_key_present() {' $'# guard7 self-test: a harmless landed edit\ngithub_app_key_present() {' && _st_bad="$_st_bad [a harmless mutation scored as a kill]"
_gak_row_core iso "" 'github_app_key_present() {' $'github_app_key_present() {\n  return 0' && _st_bad="$_st_bad [an empty site list scored as a kill]"
_gak_row_core iso ci '_gak_raw=$(DOPPLER_TOKEN="$GITHUB_APP_DOPPLER_TOKEN" timeout' '_gak_raw=$(timeout' || _st_bad="$_st_bad [a known killer did not score:$GAK_ROW_BAD]"
if [[ -z "$_st_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.st row machinery — a harmless mutant and an empty site list FAIL a row; a known killer PASSes"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.st row machinery —$_st_bad"; fi

# 7.0 precondition: every token-present row is vacuous unless the isolated project was read exactly
# once, with the APP token. Asserted on the iso control (both sites) and driven RED by handing the
# fetch the ambient prd token instead.
TOTAL=$((TOTAL + 1))
_g0_bad=""
for _s in $GAK_BOTH; do gak_ctrl "$_s" iso || _g0_bad="$_g0_bad [$_s: ${GAK_CTRL[$_s/iso]}]"; done
if [[ -z "$_g0_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.0 precondition — one '--project soleur-github-app --config prd' call made with the app token, on both sites"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.0 precondition —$_g0_bad"; fi
gak_row 7.0m "the isolated fetch runs under the ambient prd token instead of the app token" iso "$GAK_BOTH" \
  '_gak_raw=$(DOPPLER_TOKEN="$GITHUB_APP_DOPPLER_TOKEN" timeout' '_gak_raw=$(timeout'
gak_row 7.1 "overlay appends the isolated line but keeps the prd line" iso "$GAK_BOTH" \
  "_gak_rest=\$(grep -vE '^GITHUB_APP_PRIVATE_KEY=' \"\$1\")" '_gak_rest=$(cat "$1")'
gak_row 7.1b "prd holds the key line twice and the overlay drops only the first" twice "$GAK_BOTH" \
  "_gak_rest=\$(grep -vE '^GITHUB_APP_PRIVATE_KEY=' \"\$1\")" "_gak_rest=\$(sed '0,/^GITHUB_APP_PRIVATE_KEY=/{//d}' \"\$1\")"
# (The redirect is spliced in from $_g_gt so this line is not itself a redirect to a scanner.)
_g_gt='>'
gak_row 7.1c "the overlay keeps only the key lines of the prd env (the container loses DATABASE_URL & co)" iso "$GAK_BOTH" \
  "printf '%s\\n%s\\n' \"\$_gak_rest\" \"\$_gak_line\" $_g_gt \"\$_gak_tmp\"" \
  "printf '%s\\n%s\\n' \"\$(printf '%s\\n' \"\$_gak_rest\" | grep '^GITHUB_APP_PRIVATE_KEY=')\" \"\$_gak_line\" $_g_gt \"\$_gak_tmp\""
# (Rows 7.2 / 7.2c / 7.2e retired with the overlay's bulk-download → single-name-get narrowing: the
# untrusted multi-line body they mutated no longer exists — `secrets get GITHUB_APP_PRIVATE_KEY` returns
# one value by construction (a duplicated name is not a representable Doppler shape, which is why the mock
# serves -m1), production builds `_gak_dl` as exactly one line itself, and every newline of the raw value
# is python-encoded to a literal `\n` before the line is built, so neither a `_RETIRED` sibling nor a
# second key line nor a crafted `INJECTED=` newline can ride in through the read. The anchor mutations are
# vacuous against a production-constructed single line, and the apptwo fixture is unreachable. The surviving
# injection tripwire is behavioral: the iso fixture key carries REAL newlines (the mock's gsub), so any
# regression that drops the encoding splays the PEM across env lines, breaks vref=match, and turns the
# 7.p2/iso controls RED.)
gak_row 7.2d "the one-key-line rule dropped: an isolated body with NO key line strips the prd key" appempty "$GAK_BOTH" \
  'if [ "$_gak_rc" -ne 0 ] || [ "$_gak_n" -ne 1 ]; then' 'if [ "$_gak_rc" -ne 0 ]; then'
gak_row 7.2b "overlay fetches --project soleur instead of soleur-github-app" iso "$GAK_BOTH" \
  '--project soleur-github-app --config prd' '--project soleur --config prd'
gak_row 7.3 "token present, isolated fetch fails, prd holds no key: the presence check is neutered" missing "$GAK_BOTH" \
  'github_app_key_present() {' $'github_app_key_present() {\n  return 0'
gak_row 7.4 "the key is EVICTED_SEE_ADR_241 and the presence check accepts it" evicted "$GAK_BOTH" \
  "! grep -qxE 'GITHUB_APP_PRIVATE_KEY=(EVICTED_SEE_ADR_241)?' \"\$1\"" "! grep -qxE 'GITHUB_APP_PRIVATE_KEY=' \"\$1\""
_g5_call=$'    GAK_OVERLAY_RC=0\n    overlay_github_app_key "$ENV_FILE" "$GITHUB_APP_KEY_REF" || GAK_OVERLAY_RC=$?\n'
# 7.5: reorder — the overlay MOVED ahead of the prd download, onto a file of its own (two edits: the
# early call is added, the late one removed). NON-crashing (test-design F11): the deploy still runs
# end to end, and the property check reds it on the prd key the container ends up holding.
TOTAL=$((TOTAL + 1))
_g5m="$(mktemp)"; gak_mut "$DEPLOY_SCRIPT" "$_g5m" $'    ENV_FILE=$(resolve_env_file)\n' $'    _g5_early=$(mktemp); overlay_github_app_key "$_g5_early" "$GITHUB_APP_KEY_REF" || true; rm -f "$_g5_early"\n    ENV_FILE=$(resolve_env_file)\n'
gak_mut "$_g5m" "$_g5m" "$_g5_call" $'    GAK_OVERLAY_RC=0\n'
_g5rc=0
if cmp -s "$DEPLOY_SCRIPT" "$_g5m" || grep -qF 'overlay_github_app_key "$ENV_FILE" "$GITHUB_APP_KEY_REF" || GAK_OVERLAY_RC' "$_g5m"; then
  FAIL=$((FAIL + 1)); echo "  FAIL: 7.5 the overlay MOVE (early call + late call removed) did not land"
else
  gak_eval ci iso "$_g5m" || _g5rc=$?
  if (( _g5rc == 1 )); then PASS=$((PASS + 1)); echo "  PASS: 7.5 overlay MOVED before the prd download (late call removed) — mutant ci=RED ($GAK_WHY)"
  else FAIL=$((FAIL + 1)); echo "  FAIL: 7.5 overlay moved before the prd download — rc=$_g5rc ($GAK_WHY)"; fi
fi
rm -f "$_g5m"
gak_row 7.5b "boot: the overlay runs after the first docker run" iso boot \
  '[ "$rc" = 0 ] && github_app_key_boot_finish' '[ "$rc" = 0 ] && { ( sleep 1; github_app_key_boot_finish ) >/dev/null 2>/dev/null & exit 0; }'
sleep 2  # let 7.5b's deferred overlay finish before its sandbox is gone

# 7.6 / 7.6b / 7.6c / 7.6d are static: the shared block, its sentinels and each file's own emitter.
_gak_static() {  # <ci-file> <boot-file>
  local f n b1 b2 beg='# >>> github-app-key-overlay >>>' end=$'# <<\x3c github-app-key-overlay <<<'  # \x3c keeps a heredoc-opener shape out of the line (guard-vacuity-floor)
  for f in "$1" "$2"; do
    [[ "$(grep -cxF "$beg" "$f")" == 1 && "$(grep -cxF "$end" "$f")" == 1 ]] \
      || { GAK_WHY="${f##*/}: $(grep -cxF "$beg" "$f") begin / $(grep -cxF "$end" "$f") end sentinels (want 1/1)"; return 1; }
  done
  b1="$(mktemp)"; b2="$(mktemp)"
  sed -n "\\|^$beg\$|,\\|^$end\$|p" "$1" > "$b1"; sed -n "\\|^$beg\$|,\\|^$end\$|p" "$2" > "$b2"
  # The emitter must be CALLED from code, not merely named in a comment (test-design F14): comment
  # lines are stripped and the call shape (a classification and a level) is required.
  if ! grep -qx 'overlay_github_app_key() {' "$b1" || ! grep -qx 'github_app_key_present() {' "$b1" \
     || ! grep -v '^[[:space:]]*#' "$b1" | grep -cE >/dev/null '^[[:space:]]+github_app_key_emit [a-z_]+ (info|warning|error)'; then
    GAK_WHY="the ci-deploy block does not define the overlay/presence functions or never calls the emitter"; rm -f "$b1" "$b2"; return 1
  fi
  if ! cmp -s "$b1" "$b2"; then GAK_WHY="the two blocks differ ($(cmp "$b1" "$b2" 2>&1 | head -1))"; rm -f "$b1" "$b2"; return 1; fi
  rm -f "$b1" "$b2"
  for f in "$1" "$2"; do
    n="$(sed "\\|^$beg\$|,\\|^$end\$|d" "$f" | grep -cx 'github_app_key_emit() {' || true)"
    [[ "$n" == 1 ]] || { GAK_WHY="${f##*/} defines github_app_key_emit $n time(s) outside the block (want 1)"; return 1; }
  done
  # The boot emitter must live in the same baked helper as the block it serves.
  # Captured, not piped into `grep -q`: an early grep exit SIGPIPEs awk and pipefail reads it as a miss.
  n="$(awk "/cat > \/usr\/local\/bin\/soleur-doppler-download <[<]'DDLEOF'/{f=1;next} f&&/^DDLEOF\$/{f=0} f{print}" "$2" | grep -cx 'github_app_key_emit() {' || true)"
  [[ "$n" == 1 ]] || { GAK_WHY="the boot emitter is not inside soleur-doppler-download ($n)"; return 1; }
}
TOTAL=$((TOTAL + 1))
if _gak_static "$DEPLOY_SCRIPT" "$GAK_BOOT"; then PASS=$((PASS + 1)); echo "  PASS: 7.6-control the sentinel-bounded overlay block is byte-identical in both files; each file defines its own emitter"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.6-control $GAK_WHY"; fi
# gak_static_row <id> <label> <which ci|boot|both> <old> <new> [all]
gak_static_row() {
  local id="$1" label="$2" which="$3" c b
  TOTAL=$((TOTAL + 1)); c="$(mktemp)"; b="$(mktemp)"; cp "$DEPLOY_SCRIPT" "$c"; cp "$GAK_BOOT" "$b"
  if [[ "$which" == ci || "$which" == both ]]; then gak_mut "$c" "$c" "$4" "$5" "${6:-}"; fi
  if [[ "$which" == boot || "$which" == both ]]; then gak_mut "$b" "$b" "$4" "$5" "${6:-}"; fi
  if cmp -s "$c" "$DEPLOY_SCRIPT" && cmp -s "$b" "$GAK_BOOT"; then
    FAIL=$((FAIL + 1)); echo "  FAIL: $id $label — mutation did NOT land"
  elif _gak_static "$c" "$b"; then
    FAIL=$((FAIL + 1)); echo "  FAIL: $id $label — mutant stayed GREEN"
  else
    PASS=$((PASS + 1)); echo "  PASS: $id $label — mutant RED ($GAK_WHY)"
  fi
  rm -f "$c" "$b"
}
gak_static_row 7.6 "the boot block differs from the ci-deploy block by one byte" boot 'timeout -k 5 20 doppler' 'timeout -k 5 21 doppler'
gak_static_row 7.6b "sentinel markers removed from BOTH files (7.6 would compare empty to empty)" both '# >>> github-app-key-overlay >>>' '# --- github-app-key-overlay ---' all
gak_static_row 7.6b-dup "sentinel markers duplicated in one file" ci $'# <<\x3c github-app-key-overlay <<<\n' $'# <<\x3c github-app-key-overlay <<<\n# >>> github-app-key-overlay >>>\n# <<\x3c github-app-key-overlay <<<\n'
gak_static_row 7.6c "the boot file lacks its own definition of the emitter the shared block calls" boot 'github_app_key_emit() {' 'github_app_key_emit_unused() {'
gak_static_row 7.6c-ci "ci-deploy.sh lacks its own definition of the emitter the shared block calls" ci 'github_app_key_emit() {' 'github_app_key_emit_unused() {'
gak_static_row 7.6d "every emitter CALL commented out, its text kept (a comment naming the emitter must not satisfy 7.6)" both 'github_app_key_emit ' ': # github_app_key_emit ' all
gak_row 7.7 "the app read token is written into the container env-file" iso "$GAK_BOTH" \
  $'  GITHUB_APP_KEY_SOURCE=isolated\n' $'  GITHUB_APP_KEY_SOURCE=isolated\n  printf \'X_TOKEN=%s\\n\' "$GITHUB_APP_DOPPLER_TOKEN" >> "$1"\n'
gak_row 7.7b "the app read token is exported into the process env the docker CLI sees" iso ci \
  'export DOPPLER_TOKEN SENTRY_INGEST_DOMAIN SENTRY_PROJECT_ID SENTRY_PUBLIC_KEY' 'export DOPPLER_TOKEN SENTRY_INGEST_DOMAIN SENTRY_PROJECT_ID SENTRY_PUBLIC_KEY GITHUB_APP_DOPPLER_TOKEN'
gak_row 7.7c "the app read token is handed to the canary on the probe exec's argv" iso ci \
  'github-app-key-probe "$GITHUB_APP_KEY_PROBE_MJS" 2>/dev/null)' 'github-app-key-probe "$GITHUB_APP_KEY_PROBE_MJS" "$GITHUB_APP_DOPPLER_TOKEN" 2>/dev/null)'
gak_row 7.7d "the key is passed on the HOST docker exec argv (-e) instead of read in-container" iso ci \
  'out="$(docker exec soleur-web-platform-canary /bin/sh' 'out="$(docker exec -e "$(grep ^GITHUB_APP_PRIVATE_KEY= "$ENV_FILE")" soleur-web-platform-canary /bin/sh'
gak_row 7.7e "the app read token lands in the overlay's log/Sentry detail" iso "$GAK_BOTH" \
  'github_app_key_emit ok info "len=${#_gak_line} attempts=$_gak_try"' 'github_app_key_emit ok info "len=${#_gak_line} attempts=$_gak_try t=$GITHUB_APP_DOPPLER_TOKEN"'
gak_row 7.7f "the app read token lands in the detail base64-encoded" iso "$GAK_BOTH" \
  'github_app_key_emit ok info "len=${#_gak_line} attempts=$_gak_try"' 'github_app_key_emit ok info "len=${#_gak_line} attempts=$_gak_try t=$(printf %s "$GITHUB_APP_DOPPLER_TOKEN" | base64 | tr -d "\n")"'
gak_row 7.7g "boot: the read token is exported to the helper's children (systemd-run, soleur-boot-emit)" iso boot \
  '      if [ "$_k" = GITHUB_APP_DOPPLER_TOKEN ] && [ -n "$_v" ]; then GITHUB_APP_DOPPLER_TOKEN=$_v; fi' '      if [ "$_k" = GITHUB_APP_DOPPLER_TOKEN ] && [ -n "$_v" ]; then GITHUB_APP_DOPPLER_TOKEN=$_v; export GITHUB_APP_DOPPLER_TOKEN; fi'
# 7.8: the overlay moved INTO resolve_env_file's $(…) subshell — the env-file still gets the key,
# so only deploy state (never `isolated`) can see it. Two edits, applied as one row.
TOTAL=$((TOTAL + 1))
_g8m="$(mktemp)"
gak_mut "$DEPLOY_SCRIPT" "$_g8m" $'  echo "$doppler_output" > "$tmpenv"\n' $'  echo "$doppler_output" > "$tmpenv"\n  overlay_github_app_key "$tmpenv" "$GITHUB_APP_KEY_REF" || true\n'
gak_mut "$_g8m" "$_g8m" "$_g5_call" $'    GAK_OVERLAY_RC=0\n'
_g8rc=0
if cmp -s "$DEPLOY_SCRIPT" "$_g8m" || ! grep -q 'overlay_github_app_key "$tmpenv"' "$_g8m" || grep -qF 'overlay_github_app_key "$ENV_FILE" "$GITHUB_APP_KEY_REF" || GAK_OVERLAY_RC' "$_g8m"; then
  FAIL=$((FAIL + 1)); echo "  FAIL: 7.8 the move into resolve_env_file did not land"
elif ! gak_ctrl ci iso; then
  FAIL=$((FAIL + 1)); echo "  FAIL: 7.8 unmutated control not green: ${GAK_CTRL[ci/iso]}"
else
  gak_eval ci iso "$_g8m" || _g8rc=$?
  if (( _g8rc == 1 )); then PASS=$((PASS + 1)); echo "  PASS: 7.8 overlay moved inside resolve_env_file (subshell) — mutant ci=RED ($GAK_WHY)"
  else FAIL=$((FAIL + 1)); echo "  FAIL: 7.8 overlay inside the resolve_env_file subshell — rc=$_g8rc ($GAK_WHY)"; fi
fi
rm -f "$_g8m"
gak_row 7.9 "probe says rejected (401) and the canary promotes anyway" rejected ci \
  $'  CANARY_FAIL_REASON="canary_github_app_key_rejected"\n  return 1' $'  CANARY_FAIL_REASON="canary_github_app_key_rejected"\n  return 0'
gak_row 7.9-boot "boot: probe says rejected and the check reports ok" rejected boot \
  'no_app_id|unparseable_key|http_401|http_404|wrong_app|http_other) S=rejected; L=error ;;' 'no_app_id|unparseable_key|http_401|http_404|wrong_app|http_other) S=ok; L=info ;;'
gak_row 7.9r "the probe's rejected sub-reason is dropped (ci state/Sentry detail)" rejected ci \
  'GITHUB_APP_KEY_PROBE_REASON="${BASH_REMATCH[2]:-unspecified}"' 'GITHUB_APP_KEY_PROBE_REASON=unspecified'
gak_row 7.9r-boot "boot: the probe's rejected sub-reason is dropped from the detail" rejected boot \
  '"${R:+ reason=$R}"' '""'
# 7.10: the slug/id rule itself lives in the probe (test/github-app-key-probe.test.ts: "200 with
# another App's slug ⇒ rejected"); the host half is that ANY verdict line is parsed, not assumed ok.
gak_row 7.10 "a 200 for another App (probe verdict rejected) is parsed as ok" rejected ci \
  'GITHUB_APP_KEY_PROBE=rejected
    GITHUB_APP_KEY_PROBE_REASON="${BASH_REMATCH[2]:-unspecified}"' 'GITHUB_APP_KEY_PROBE=ok
    GITHUB_APP_KEY_PROBE_REASON="${BASH_REMATCH[2]:-unspecified}"'
gak_row 7.11 "the probe runs in soleur-web-platform instead of the canary" iso ci \
  'out="$(docker exec soleur-web-platform-canary /bin/sh' 'out="$(docker exec soleur-web-platform /bin/sh'
_g11_check=$'    # #8609 (plan §3.3): the GitHub App key check is the last gate before promotion.\n    if [[ "$CANARY_HEALTHY" == "true" ]] && ! github_app_key_canary_check; then\n      CANARY_HEALTHY=false\n    fi\n'
TOTAL=$((TOTAL + 1))
_g11m="$(mktemp)"
gak_mut "$DEPLOY_SCRIPT" "$_g11m" "$_g11_check" ''
gak_mut "$_g11m" "$_g11m" $'        write_seccomp_profile_hash\n' $'        write_seccomp_profile_hash\n        github_app_key_canary_check || true\n'
_g11rc=0
if cmp -s "$DEPLOY_SCRIPT" "$_g11m" || grep -qF 'CANARY_HEALTHY" == "true" ]] && ! github_app_key_canary_check' "$_g11m"; then
  FAIL=$((FAIL + 1)); echo "  FAIL: 7.11b the move after promotion did not land"
else
  gak_eval ci iso "$_g11m" || _g11rc=$?
  if (( _g11rc == 1 )); then PASS=$((PASS + 1)); echo "  PASS: 7.11b the probe moved after promotion (docker order) — mutant ci=RED ($GAK_WHY)"
  else FAIL=$((FAIL + 1)); echo "  FAIL: 7.11b the probe after promotion — rc=$_g11rc ($GAK_WHY)"; fi
fi
rm -f "$_g11m"
gak_row 7.12 "the probe exits 1 with no verdict and is treated as 'script absent'" noverdict ci \
  'elif (( rc == 127 )); then' 'elif (( rc != 0 )); then'
gak_row 7.12-boot "boot: no verdict with rc 1 is reported as probe_absent" noverdict boot \
  'if [ "$UP" = 1 ] && [ "$RC" = 127 ]; then' 'if [ "$UP" = 1 ] && [ "$RC" != 0 ]; then'
gak_row 7.14 "token present, image unverified (bare tag): the signed-image gate is neutered" unverified "$GAK_BOTH" \
  '  if [ "$_gak_ref_ok" -ne 1 ]; then' '  if false; then'
gak_row 7.14b "WARN-mode cosign FAILURE (digest ref, rc 3) is treated as verified" cosignfail ci \
  'if (( VERIFY_RC == 0 )); then' 'if (( VERIFY_RC == 0 || VERIFY_RC == 3 )); then'
gak_row 7.14c "the digest-shape gate accepts any non-empty ref again (a matching tag ref gets the key)" tagref boot \
  "*) if printf '%s\\n' \"\$2\" | grep -cxE '([A-Za-z0-9._:/-]+@)?sha256:[0-9a-f]{64}' >/dev/null; then _gak_ref_ok=1; fi ;;" "*) _gak_ref_ok=1 ;;"

# (b) the key decision's signing identity: main of jikig-ai/soleur or soleur-ai/soleur only (verifier-side pin, #13471).
gak_row 7.b1 "the workflow-REF pin is dropped: a branch run calling reusable-release.yml@main gets the key" sigbranch ci \
  $'           --certificate-github-workflow-ref="$COSIGN_WORKFLOW_REF" \\\n' ''
gak_row 7.b2 "the workflow-REPOSITORY pin is dropped: a fork run calling this repo's reusable workflow gets the key" sigfork ci \
  $'           --certificate-github-workflow-repository="$_wf_repo" \\\n' ''
gak_row 7.b3 "the tag arm is back and the ref pin is gone: a pushed v* tag's release gets the key" sigtag ci \
  "readonly COSIGN_IDENTITY_REGEXP='^https://github\\.com/(jikig-ai|soleur-ai)/soleur/\\.github/workflows/reusable-release\\.yml@refs/heads/main\$'
readonly COSIGN_WORKFLOW_REF=\"refs/heads/main\"" \
  "readonly COSIGN_IDENTITY_REGEXP='^https://github\\.com/(jikig-ai|soleur-ai)/soleur/\\.github/workflows/reusable-release\\.yml@(refs/heads/main|refs/tags/v[0-9].+)\$'
readonly COSIGN_WORKFLOW_REF=\"\""
# 7.b4 static: the identity the key decision uses, pinned literally (a drift in any of the pins
# reads RED here before a behavioural row could miss it).
_gak_identity_ok() {  # <ci-file>
  local f="$1" call
  grep -qxF "readonly COSIGN_IDENTITY_REGEXP='^https://github\\.com/(jikig-ai|soleur-ai)/soleur/\\.github/workflows/reusable-release\\.yml@refs/heads/main\$'" "$f" \
    || { GAK_WHY="COSIGN_IDENTITY_REGEXP is not the dual-org main-only literal"; return 1; }
  grep -qxF 'readonly COSIGN_WORKFLOW_REF="refs/heads/main"' "$f" || { GAK_WHY="COSIGN_WORKFLOW_REF is not refs/heads/main"; return 1; }
  grep -qxF 'readonly -a COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur")' "$f" || { GAK_WHY="COSIGN_WORKFLOW_REPOSITORIES is not exact (jikig-ai/soleur soleur-ai/soleur)"; return 1; }
  grep -qxF 'readonly -a ALLOWED_IMAGE_ORGS=("jikig-ai" "soleur-ai")' "$f" || { GAK_WHY="ALLOWED_IMAGE_ORGS is not exact (jikig-ai soleur-ai)"; return 1; }
  call="$(awk '/^verify_image_signature\(\) \{/,/^\}/' "$f")"
  [[ "$(grep -cF -- '--certificate-github-workflow-ref="$COSIGN_WORKFLOW_REF"' <<<"$call")" == 1 \
     && "$(grep -cF -- '--certificate-github-workflow-repository="$_wf_repo"' <<<"$call")" == 1 ]] \
    || { GAK_WHY="the verify argv does not carry both workflow pins exactly once"; return 1; }
}
TOTAL=$((TOTAL + 1))
_b4_bad=""
_gak_identity_ok "$DEPLOY_SCRIPT" || _b4_bad="$_b4_bad [control: $GAK_WHY]"
_b4m="$(mktemp)"
_b4_old=(
  "readonly COSIGN_IDENTITY_REGEXP='^https://github\\.com/(jikig-ai|soleur-ai)/soleur/\\.github/workflows/reusable-release\\.yml@refs/heads/main\$'"
  'readonly -a COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur")'
  '           --certificate-github-workflow-ref="$COSIGN_WORKFLOW_REF" \'
  'readonly -a ALLOWED_IMAGE_ORGS=("jikig-ai" "soleur-ai")'
)
_b4_new=(
  "readonly COSIGN_IDENTITY_REGEXP='^https://github\\.com/(jikig-ai|soleur-ai)/soleur/\\.github/workflows/reusable-release\\.yml@(refs/heads/main|refs/tags/v[0-9].+)\$'"
  'readonly -a COSIGN_WORKFLOW_REPOSITORIES=("jikig-ai/soleur" "soleur-ai/soleur" "evil-fork/soleur")'
  '           --certificate-github-workflow-ref="" \'
  'readonly -a ALLOWED_IMAGE_ORGS=("jikig-ai" "soleur-ai" "evil-fork")'
)
for _i in 0 1 2 3; do
  gak_mut "$DEPLOY_SCRIPT" "$_b4m" "${_b4_old[$_i]}" "${_b4_new[$_i]}"
  if cmp -s "$DEPLOY_SCRIPT" "$_b4m"; then _b4_bad="$_b4_bad [mutant $_i did not land]"
  elif _gak_identity_ok "$_b4m"; then _b4_bad="$_b4_bad [mutant $_i stayed GREEN]"; fi
done
rm -f "$_b4m"
if [[ -z "$_b4_bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: 7.b4 the key identity is pinned literally (dual-org main-only SAN, workflow ref + 2-repo array + 2-org allowlist); 4 mutants RED"
else FAIL=$((FAIL + 1)); echo "  FAIL: 7.b4 key identity pin —$_b4_bad"; fi

# 7.b5 positive dual-org test (#13471): soleur-ai/soleur signed image on refs/heads/main verifies under both legacy and empirical Cosign v3.1.1 stderr formats
TOTAL=$((TOTAL + 1))
_b5_dir="$(mktemp -d)"
mkdir -p "$_b5_dir/bin" "$_b5_dir/deploy-cfg"
create_docker_mock "$_b5_dir/bin"
create_mock_logger "$_b5_dir/bin"
printf '{"auths":{}}\n' > "$_b5_dir/deploy-cfg/config.json"
_b5_bad=""
for _v3_mode in 0 1; do
  _b5_out="$(IMAGE_VERIFY_MODE=enforce MOCK_COSIGN_IDENTITY_SIM=1 MOCK_COSIGN_V3_STDERR="$_v3_mode" \
    MOCK_COSIGN_SAN_REPO=soleur-ai/soleur MOCK_COSIGN_WF_REPO=soleur-ai/soleur \
    MOCK_ZOT_CONFIGURED=0 MOCK_GHCR_CONFIGURED=1 \
    DEPLOY_DOCKER_CONFIG_DIR="$_b5_dir/deploy-cfg" DOCKER_CONFIG="$_b5_dir/deploy-cfg" \
    PATH="$_b5_dir/bin:$TEST_PATH_BASE" bash -c '
      set -euo pipefail
      . <(awk "/^_cosign_anon_cleanup\(\) \{/,/^\}/" "$1")
      . <(awk "/^verify_image_signature\(\) \{/,/^\}/" "$1")
      . <(grep -E "^readonly (-a )?COSIGN_(IMAGE|IDENTITY_REGEXP|OIDC_ISSUER|WORKFLOW_REF|WORKFLOW_REPOSITORIES)=" "$1")
      LOG_TAG=ci-deploy; ZOT_REGISTRY_URL=""; GHCR_DOCKER_CONFIG="$DOCKER_CONFIG/config.json"
      COSIGN_TRUSTED_ROOT_HOST=/nonexistent/tr.json
      cosign_verify_event() { :; }
      verify_image_signature "ghcr.io/soleur-ai/soleur-web-platform:v1.2.3"
    ' _ "$DEPLOY_SCRIPT" 2>&1)" && _b5_rc=0 || _b5_rc=$?
  if [[ "$_b5_rc" != "0" || "$_b5_out" != "ghcr.io/soleur-ai/soleur-web-platform@sha256:"* ]]; then
    _b5_bad="$_b5_bad [v3=$_v3_mode rc=$_b5_rc out=$_b5_out]"
  fi
done
rm -rf "$_b5_dir"
if [[ -z "$_b5_bad" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: 7.b5 soleur-ai/soleur signed image on refs/heads/main verifies rc=0 under enforce (legacy + Cosign v3.1.1 stderr, #13471)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: 7.b5 soleur-ai/soleur verify failed —$_b5_bad"
fi

# 7.b6 runtime ALLOWED_IMAGE_ORGS admission test (#13471): exercises the live loop in ci-deploy.sh
TOTAL=$((TOTAL + 1))
_b6_bad=""
_b6_check() {
  local want_rc="$1" img="$2" out="" rc=0
  out="$(bash -c '
    set -euo pipefail
    declare -A ALLOWED_IMAGES=([web-platform]="ghcr.io/jikig-ai/soleur-web-platform")
    . <(grep -m1 -E "^readonly -a ALLOWED_IMAGE_ORGS=" "$1")
    LOG_TAG=ci-deploy; COMPONENT="web-platform"; IMAGE="$2"
    logger() { :; }
    final_write_state() { printf "STATE:%s:%s\n" "$1" "$2"; }
    eval "$(awk "/# Validate image matches exact expected value/,/final_write_state 1 \"image_mismatch\"/{print} /final_write_state 1 \"image_mismatch\"/{getline; print; getline; print; exit}" "$1")"
    printf "ACCEPTED:%s\n" "$IMAGE"
  ' _ "$DEPLOY_SCRIPT" "$img" 2>&1)" && rc=0 || rc=$?
  if [[ "$rc" != "$want_rc" ]]; then
    _b6_bad="$_b6_bad [$img: want rc=$want_rc got rc=$rc out=$out]"
  elif [[ "$want_rc" == "1" && "$out" != *"STATE:1:image_mismatch"* ]]; then
    _b6_bad="$_b6_bad [$img: missing image_mismatch sentinel, got $out]"
  elif [[ "$want_rc" == "0" && "$out" != *"ACCEPTED:$img"* ]]; then
    _b6_bad="$_b6_bad [$img: missing ACCEPTED marker, got $out]"
  fi
}
_b6_check 0 "ghcr.io/jikig-ai/soleur-web-platform"
_b6_check 0 "ghcr.io/soleur-ai/soleur-web-platform"
_b6_check 1 "ghcr.io/evil-fork/soleur-web-platform"
_b6_check 1 "ghcr.io/soleur-ai/other-image"
if [[ -z "$_b6_bad" ]]; then
  PASS=$((PASS + 1)); echo "  PASS: 7.b6 runtime ALLOWED_IMAGE_ORGS loop accepts jikig-ai + soleur-ai and rejects foreign org/image with image_mismatch (#13471)"
else
  FAIL=$((FAIL + 1)); echo "  FAIL: 7.b6 runtime ALLOWED_IMAGE_ORGS —$_b6_bad"
fi

# (c) boot: the key only for the digest ci-deploy last verified.
gak_row 7.c1 "boot: no verified-digest record, and the Terraform-pinned image gets the key anyway" norec boot \
  $'  GAK_VREF=\n  GAK_VCHK=absent\n' $'  GAK_VREF=$GAK_REF\n  GAK_VCHK=absent\n'
gak_row 7.c2 "boot: the record names ANOTHER digest, and the image gets the key anyway" recmismatch boot \
  '[ "${GAK_REF##*@}" = "${GAK_REC##*@}" ]' '[ -n "${GAK_REC##*@}" ]'
gak_row 7.c3 "ci: the verified digest is not recorded for the boot path" iso ci \
  $'        record_github_app_key_verified_ref "$VERIFIED_REF"\n' ''
gak_row 7.c4 "ci: an UNVERIFIED (WARN fail-open) digest is recorded as verified" cosignfail ci \
  $'      elif (( VERIFY_RC != 3 )); then' $'      else record_github_app_key_verified_ref "$VERIFIED_REF"; fi\n      if (( VERIFY_RC != 0 && VERIFY_RC != 3 )); then'
