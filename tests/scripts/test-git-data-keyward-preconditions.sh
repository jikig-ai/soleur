#!/usr/bin/env bash
# Tests for scripts/lib/git-data-keyward-preconditions.sh (keyward slice B-2, #13890; plan §5, Guard 3,
# Test Scenario 7; rulings T4 as amended by C1, T5, C8, S9, D3) and its two call sites in
# apply-web-platform-infra.yml.
#
# Hermetic. `curl`, `git`, `doppler` and `gh` are PATH stubs that record their argv (and curl its
# stdin config and body); curl answers per URL class from a per-test spec ("<rc>|<http_code>|<body>",
# one line per call, the last repeats; a body of `@<path>` serves that file). The library runs in a
# child `bash -eo pipefail`, the shell a workflow step uses, against a synthesized repo tree. Every
# value is synthesized (cq-test-fixtures-synthesized-only).
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LIB="$REPO_ROOT/scripts/lib/git-data-keyward-preconditions.sh"
WF="$REPO_ROOT/.github/workflows/apply-web-platform-infra.yml"
pass=0; fail=0
_report() {
  if [[ "$2" == "ok" ]]; then pass=$((pass + 1)); echo "[ok] $1"
  else fail=$((fail + 1)); echo "[FAIL] $1 ${3:-}" >&2; fi
}
# Canonical copy of plugins/soleur/test/test-helpers.sh's guard (the fixture-dir-operand-assert suite
# pins every tracked copy byte-identical). It guards the fixture writes below.
assert_fixture_dir() {
  case "${1-}" in
    "") printf 'FATAL: fixture dir is EMPTY; git -C "" would operate on %s\n' "$PWD" >&2; exit 2 ;;
    */../*|*/..) printf 'FATAL: fixture dir %s contains ..; refusing\n' "$1" >&2; exit 2 ;;
    /proc/*|/sys/*|/dev/*) printf 'FATAL: fixture dir %s is a synthetic-fs path; refusing\n' "$1" >&2; exit 2 ;;
    /|//|/.) printf 'FATAL: fixture dir resolves to the filesystem root; refusing\n' >&2; exit 2 ;;
    /*) : ;;
    *)  printf 'FATAL: fixture dir %s is RELATIVE; refusing\n' "$1" >&2; exit 2 ;;
  esac
}
_report "instrument self-test (pass arm)" ok
_report "instrument self-test (fail arm)" bad "expected — unwound below"
(( pass == 1 && fail == 1 )) || { echo "FAIL: instrument self-test" >&2; exit 1; }
pass=0; fail=0
[[ -r "$LIB" ]] || { echo "FAIL: library not readable at $LIB" >&2; exit 1; }

SB="$(mktemp -d -t kwpretest.XXXXXXXX)"
trap 'rm -rf "$SB"' EXIT
export TMPDIR="$SB"
mkdir -p "$SB/bin"

# ── stubs ────────────────────────────────────────────────────────────────────────────────────────
cat > "$SB/bin/curl" <<'STUB'
#!/usr/bin/env bash
args=("$@"); url=""; out=""; wfmt=""; cfg=0; data=""
for ((i = 0; i < ${#args[@]}; i++)); do
  a="${args[i]}"
  case "$a" in
    -o) out="${args[i+1]}" ;;
    -w) wfmt="${args[i+1]}" ;;
    --config|-K) [[ "${args[i+1]}" == "-" ]] && cfg=1 ;;
    -d|--data|--data-raw|--data-binary) data="${args[i+1]}" ;;
    https://*|http://*) url="$a" ;;
  esac
done
stdin=""; (( cfg )) && stdin="$(cat)"
case "$url" in
  *window-open*) key=window ;;
  */health) key=health ;;
  *sentry.io/api/0/organizations/*/workflows/*) key=rules ;;
  *api.hetzner.cloud/v1/primary_ips*) key=ip ;;
  *releases/download/*) key="asset_${url##*/}" ;;
  */store/) key=sentry_store ;;
  *betterstackdata.com*) key=bs_ingest ;;
  *) key=unknown ;;
esac
{ printf 'KEY=%s\nURL=%s\nARGS=%s\nSTDIN=%s\nDATA=%s\n----\n' "$key" "$url" "$*" "$stdin" "$data"; } >> "${CURL_LOG:?}"
spec="$FIX/$key"
if [[ ! -f "$spec" ]]; then exit 7; fi
n=$(( $(cat "$spec.n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$spec.n"
total=$(wc -l < "$spec"); (( n > total )) && n=$total
line="$(sed -n "${n}p" "$spec")"
rc="${line%%|*}"; rest="${line#*|}"; code="${rest%%|*}"; body="${rest#*|}"
if [[ "$body" == @* ]]; then bodyfile="${body#@}"; else bodyfile=""; fi
emit() { if [[ -n "$bodyfile" ]]; then cat "$bodyfile"; else printf '%b' "$body"; fi; }
if [[ -n "$out" ]]; then emit > "$out"; else emit; fi
[[ "$wfmt" == *http_code* ]] && printf '%s' "$code"
exit "$rc"
STUB
cat > "$SB/bin/git" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${GIT_LOG:?}"
case "$*" in
  *"cat-file -e "*":apps/web-platform/server/git-data-availability.ts"*) exit "${GIT_FILE_RC:-0}" ;;
  *"cat-file -e "*) exit "${GIT_COMMIT_RC:-0}" ;;
  *fetch*) exit "${GIT_FETCH_RC:-0}" ;;
  *"merge-base --is-ancestor"*) exit "${GIT_ANCESTOR_RC:-0}" ;;
esac
exit 0
STUB
cat > "$SB/bin/doppler" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${DOPPLER_LOG:?}"
[[ "${DOPPLER_FAIL:-0}" == 1 ]] && exit 1
if [[ "$1 $2" == "secrets get" ]]; then
  v="DOPPLER_SECRET_$3"; printf '%s' "${!v:-}"; exit 0
fi
exit 0
STUB
cat > "$SB/bin/gh" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${GH_LOG:?}"
for ((i = 1; i <= $#; i++)); do [[ "${!i}" == "--body-file" ]] && { j=$((i + 1)); cat "${!j}" >> "${GH_LOG:?}"; }; done
exit "${GH_RC:-0}"
STUB
chmod +x "$SB/bin/"*

# ── synthesized repo tree ────────────────────────────────────────────────────────────────────────
ROOT="$SB/root"; INFRA="$ROOT/apps/web-platform/infra"
mkdir -p "$INFRA/modules/git-data-userdata" "$ROOT/apps/keyward/host" "$SB/assets"
printf '#!/bin/sh\necho liveness\n' > "$INFRA/git-data-liveness.sh"
printf '[Unit]\nDescription=liveness\n' > "$INFRA/git-data-liveness.service"
printf '[Timer]\nOnCalendar=*:0/5\n' > "$INFRA/git-data-liveness.timer"
printf '1\n' > "$INFRA/modules/git-data-userdata/asset-generation"
printf 'variable "git_data_server_type" {\n  description = "x"\n  type        = string\n  default     = "cpx22"\n}\n' > "$INFRA/variables.tf"
printf 'synthetic-amd64-binary\n' > "$SB/assets/keyward-host-linux-amd64"
printf 'synthetic-arm64-binary\n' > "$SB/assets/keyward-host-linux-arm64"
PIN="$ROOT/apps/keyward/host/keyward-host.sha256"
write_pin() {
  { (cd "$SB/assets" && sha256sum keyward-host-linux-amd64 keyward-host-linux-arm64)
    printf 'recipient_sha256 %s\n' "$(printf 'r' | sha256sum | cut -d' ' -f1)"; } > "$PIN"
}
write_pin
printf '1\n' > "$ROOT/apps/keyward/host/release-generation"
for f in git-data-liveness.sh git-data-liveness.service git-data-liveness.timer; do cp "$INFRA/$f" "$SB/assets/$f"; done

SHA=0123456789abcdef0123456789abcdef01234567
IP=203.0.113.7
WINDOW_URL='https://keyward.soleur-keyward.workers.dev/v1/window-open?label=prd'
RULES_OK='[{"id":"77","name":"git-data-unavailable","enabled":true},{"id":"78","name":"other","enabled":true}]'

# fixtures <dir> — the all-green fixture set; a test then overrides single files.
fixtures() {
  local d="$1"; assert_fixture_dir "$d" || exit 2
  rm -rf "$d"; mkdir -p "$d"
  printf '0|200|{"version":"1.2.3","build_sha":"%s"}\n' "$SHA" > "$d/health"
  printf '0|200|%s\n' "$RULES_OK" > "$d/rules"
  printf '0|200|{"primary_ips":[{"id":9,"name":"soleur-git-data-ipv4","ip":"%s"}]}\n' "$IP" > "$d/ip"
  printf '0|200|{"open":true,"label":"prd"}\n' > "$d/window"
  local f; for f in git-data-liveness.sh git-data-liveness.service git-data-liveness.timer keyward-host-linux-amd64; do
    printf '0|200|@%s\n' "$SB/assets/$f" > "$d/asset_$f"
  done
  printf '0|200|{"id":"e1"}\n' > "$d/sentry_store"
  printf '0|202|\n' > "$d/bs_ingest"
}

# run_pre <fixdir> <script> [VAR=val...] -> rc; output in $SB/out
run_pre() {
  local d="$1" script="$2" rc=0; shift 2
  : > "$SB/curl.log"; : > "$SB/git.log"; : > "$SB/doppler.log"; : > "$SB/gh.log"; : > "$SB/summary"
  env -i PATH="$SB/bin:/usr/bin:/bin" HOME="$SB" TMPDIR="$SB" FIX="$d" CURL_LOG="$SB/curl.log" GIT_LOG="$SB/git.log" \
      DOPPLER_LOG="$SB/doppler.log" GH_LOG="$SB/gh.log" GITHUB_STEP_SUMMARY="$SB/summary" \
      GITHUB_WORKSPACE="$ROOT" GITHUB_SHA="$SHA" GITHUB_ACTOR=synthetic-actor GITHUB_RUN_ID=4242 \
      GITHUB_SERVER_URL=https://github.com GITHUB_REPOSITORY=jikig-ai/soleur \
      HCLOUD_TOKEN=synthetichcloudtoken SENTRY_ACTIONS_RO_TOKEN=syntheticsentrytoken SENTRY_API_HOST=jikigai-eu.sentry.io \
      DOPPLER_TOKEN=dp.st.synthetic GH_TOKEN=ghs_synthetic KW_PRE_POLL_MAX=2 KW_PRE_POLL_INTERVAL_S=0 \
      DOPPLER_SECRET_SENTRY_DSN='https://0123456789abcdef0123456789abcdef@o1.ingest.de.sentry.io/4242' \
      DOPPLER_SECRET_GIT_DATA_BETTERSTACK_LOGS_TOKEN=syntheticbstoken \
      LIB="$LIB" "$@" \
      bash --noprofile --norc -eo pipefail -c ". \"\$LIB\"; $script" > "$SB/out" 2>&1 || rc=$?
  printf '%s' "$rc"
}
have()   { if grep -qF -- "$2" "$SB/out"; then _report "$1" ok; else _report "$1" bad "missing: $2 | got: $(tr '\n' ' ' < "$SB/out" | cut -c1-500)"; fi; }
havent() { if grep -qF -- "$2" "$SB/out"; then _report "$1" bad "present: $2"; else _report "$1" ok; fi; }
rc_is()  { if [[ "$3" == "$2" ]]; then _report "$1" ok; else _report "$1" bad "rc=$3 want $2 | $(tr '\n' ' ' < "$SB/out" | cut -c1-500)"; fi; }
log_has()   { if grep -qF -- "$3" "$SB/$2"; then _report "$1" ok; else _report "$1" bad "$2 lacks: $3"; fi; }
log_hasnt() { if grep -qF -- "$3" "$SB/$2"; then _report "$1" bad "$2 has: $3"; else _report "$1" ok; fi; }
calls() { grep -c "^KEY=$1\$" "$SB/curl.log" || true; }

printf 'canary\n' > "$SB/out"
for c in "have x __absent__" "havent x canary" "rc_is x 0 1" "log_has x out __absent__" "log_hasnt x out canary"; do
  b=$fail; $c >/dev/null 2>&1 || :
  (( fail == b + 1 )) || { echo "FAIL: helper canary '$c' cannot fail" >&2; exit 1; }
  fail=$((fail - 1))
done

F="$SB/fix"
PRE="kw_preconditions git-data-host-replace"

# ── P1 all green ─────────────────────────────────────────────────────────────────────────────────
fixtures "$F"
rc_is "P1a every check passes -> rc 0" 0 "$(run_pre "$F" "$PRE")"
have "P1b verdict=ok" "verdict=ok"
have "P1c prints 'polling window-open'" "polling window-open"
have "P1d prints the exact window-line helper command with the live IP and the commit" \
  "bun apps/keyward/bin/keyward-window-line.ts --label prd --pin-ipv4 $IP --commit $SHA"
have "P1e reports four assets checked" "assets checked=4"
log_has "P1f the window read uses the exact Worker URL" curl.log "URL=$WINDOW_URL"
if grep -q -- "--proto =https" < <(grep -A2 "^URL=$WINDOW_URL\$" "$SB/curl.log") && grep -q -- "--max-redirs 0" < <(grep -A2 "^URL=$WINDOW_URL\$" "$SB/curl.log"); then
  _report "P1g the window read pins --proto =https --max-redirs 0" ok; else _report "P1g the window read pins --proto =https --max-redirs 0" bad; fi
log_has "P1h the B-3 read is prod /health" curl.log "URL=https://app.soleur.ai/health"
log_has "P1i the rule read is pinned to the org host" curl.log "URL=https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/workflows/"
log_hasnt "P1j the Sentry token never reaches argv" curl.log "ARGS=*syntheticsentrytoken"
if grep -qE '^ARGS=.*(syntheticsentrytoken|synthetichcloudtoken)' "$SB/curl.log"; then _report "P1k no bearer token in any curl argv" bad; else _report "P1k no bearer token in any curl argv" ok; fi
log_has "P1l the build_sha is checked for ancestry of origin/main" git.log "merge-base --is-ancestor $SHA origin/main"
log_has "P1m the B-3 file is read at the build_sha" git.log "cat-file -e $SHA:apps/web-platform/server/git-data-availability.ts"
log_hasnt "P1n no audit is sent on a paired replace" curl.log "KEY=sentry_store"
# ordering: the window poll is the LAST read (a refusal never spends an opened window)
last="$(grep '^KEY=' "$SB/curl.log" | tail -1 || true)"
[[ "$last" == "KEY=window" ]] && _report "P1o the window is read last" ok || _report "P1o the window is read last" bad "$last"
first_win=$(grep -n '^KEY=window' "$SB/curl.log" | head -1 | cut -d: -f1); ip_at=$(grep -n '^KEY=ip' "$SB/curl.log" | head -1 | cut -d: -f1)
health_at=$(grep -n '^KEY=health' "$SB/curl.log" | head -1 | cut -d: -f1); asset_at=$(grep -n '^KEY=asset_' "$SB/curl.log" | head -1 | cut -d: -f1)
(( asset_at < health_at && health_at < ip_at && ip_at < first_win )) && _report "P1p order: assets, B-3, pin, window" ok || _report "P1p order: assets, B-3, pin, window" bad "$asset_at $health_at $ip_at $first_win"

# ── P2 window refusals (never treated as open) ──────────────────────────────────────────────────
for row in '0|200|{"open":false}' '0|503|{"open":true}' '28|000|' '0|200|not json' '0|200|{"open":"true"}'; do
  fixtures "$F"; printf '%s\n' "$row" > "$F/window"
  rc_is "P2 window '$row' -> refuse" 1 "$(run_pre "$F" "$PRE")"
  have "P2 window '$row' -> verdict=no_window" "verdict=no_window"
done
fixtures "$F"; printf '0|200|{"open":false}\n' > "$F/window"
run_pre "$F" "$PRE" >/dev/null
[[ "$(calls window)" == 2 ]] && _report "P2f polls exactly KW_PRE_POLL_MAX times" ok || _report "P2f polls exactly KW_PRE_POLL_MAX times" bad "$(calls window)"
fixtures "$F"; printf '0|200|{"open":false}\n0|200|  {"open": true }\\n\n' > "$F/window"
rc_is "P2g (must-PASS) open on the second read, with whitespace and a trailing newline" 0 "$(run_pre "$F" "$PRE")"

# ── P3 pin read ──────────────────────────────────────────────────────────────────────────────────
for row in '0|500|{}' '0|200|{"primary_ips":[]}' '0|200|{"primary_ips":[{"ip":"999.1.1.1"}]}' '7|000|' \
           '0|200|{"primary_ips":[{"ip":"203.0.113.7"},{"ip":"203.0.113.8"}]}'; do
  fixtures "$F"; printf '%s\n' "$row" > "$F/ip"
  rc_is "P3 primary-IP read '$row' -> refuse" 1 "$(run_pre "$F" "$PRE")"
  have "P3 primary-IP read '$row' -> verdict=pin_unreadable" "verdict=pin_unreadable"
  [[ "$(calls window)" == 0 ]] && _report "P3 no window read after pin_unreadable" ok || _report "P3 no window read after pin_unreadable" bad
done
fixtures "$F"; printf '0|200|{"primary_ips":[{"id":9,"name":"soleur-web-ipv4","ip":"%s"}]}\n' "$IP" > "$F/ip"
rc_is "P3e a primary IP not named soleur-git-data-ipv4 -> refuse" 1 "$(run_pre "$F" "$PRE")"; have "P3e verdict" "verdict=pin_unreadable"
have "P3e2 the pin_unreadable remedy names the check" "check HCLOUD_TOKEN (Doppler prd_terraform)"
fixtures "$F"
rc_is "P3f a malformed GITHUB_SHA -> refuse" 1 "$(run_pre "$F" "$PRE" GITHUB_SHA='abc;id')"
have "P3g a malformed GITHUB_SHA -> pin_unreadable" "verdict=pin_unreadable"

# ── P4 assets ────────────────────────────────────────────────────────────────────────────────────
fixtures "$F"; printf '0|404|Not Found\n' > "$F/asset_git-data-liveness.timer"
rc_is "P4a a missing liveness asset -> refuse" 1 "$(run_pre "$F" "$PRE")"
have "P4b -> verdict=asset_missing" "verdict=asset_missing"
have "P4b2 a 404 asset names the publish workflows" "is not published: let publish-git-data-assets.yml"
have "P4b3 the ::error annotation carries the remedy (K3.7)" "::error title=git-data keyward preconditions::verdict=asset_missing remedy: "
[[ "$(calls health)" == 0 ]] && _report "P4c no B-3 read after asset_missing (cheapest first)" ok || _report "P4c no B-3 read after asset_missing" bad
fixtures "$F"; printf '0|200|@%s\n' "$SB/assets/keyward-host-linux-arm64" > "$F/asset_keyward-host-linux-amd64"
rc_is "P4d keyward-host bytes that miss the pin -> refuse" 1 "$(run_pre "$F" "$PRE")"
have "P4e -> verdict=asset_missing" "verdict=asset_missing"
have "P4e2 published bytes that miss the pin name the squat procedure" "(a squat): delete that release, bump its generation file"
fixtures "$F"; mv "$PIN" "$PIN.bak"
rc_is "P4f no pin file -> refuse asset_missing" 1 "$(run_pre "$F" "$PRE")"; have "P4f verdict" "verdict=asset_missing"
mv "$PIN.bak" "$PIN"
fixtures "$F"; sed -i 's/^[0-9a-f]\{64\}  keyward-host-linux-amd64$/'"$(printf '0%.0s' {1..64})"'  keyward-host-linux-amd64/' "$PIN"
rc_is "P4g an all-zero placeholder pin -> refuse asset_missing" 1 "$(run_pre "$F" "$PRE")"; have "P4g verdict" "verdict=asset_missing"
write_pin
for g in "$INFRA/modules/git-data-userdata/asset-generation" "$ROOT/apps/keyward/host/release-generation"; do
  assert_fixture_dir "$g" || exit 2
  fixtures "$F"; printf '0\n' > "$g"
  rc_is "P4m generation 0 in ${g##*/} -> refuse (the module never renders -g0)" 1 "$(run_pre "$F" "$PRE")"; have "P4m ${g##*/} verdict" "verdict=asset_missing"
  printf '1\n' > "$g"
done
fixtures "$F"
run_pre "$F" "$PRE" >/dev/null
for f in git-data-liveness.sh git-data-liveness.service git-data-liveness.timer; do
  want="https://github.com/jikig-ai/soleur/releases/download/git-data-asset-$(sha256sum "$INFRA/$f" | cut -c1-16)-g1/$f"
  log_has "P4h the $f URL derives from filesha256 + asset-generation (module parity)" curl.log "URL=$want"
done
want="https://github.com/jikig-ai/soleur/releases/download/keyward-host-$(sha256sum "$PIN" | cut -c1-16)-g1/keyward-host-linux-amd64"
log_has "P4i the keyward-host URL derives from the pin file + release-generation" curl.log "URL=$want"
# arch from the saved plan beats the variables.tf default
fixtures "$F"; printf '0|200|@%s\n' "$SB/assets/keyward-host-linux-arm64" > "$F/asset_keyward-host-linux-arm64"
printf '{"resource_changes":[{"address":"hcloud_server.git_data","change":{"after":{"server_type":"cax21"}}}]}' > "$INFRA/tfplan.json"
rc_is "P4j a cax server type in tfplan.json selects the arm64 asset" 0 "$(run_pre "$F" "$PRE")"
log_has "P4j arm64 URL fetched" curl.log "/keyward-host-linux-arm64"
rm -f "$INFRA/tfplan.json"
rc_is "P4k kw_pre_assets_check is callable alone (rehearsal) and passes" 0 "$(run_pre "$F" "kw_pre_assets_check '$INFRA'")"
fixtures "$F"; printf '0|404|\n' > "$F/asset_git-data-liveness.sh"
rc_is "P4l kw_pre_assets_check alone refuses a missing asset" 1 "$(run_pre "$F" "kw_pre_assets_check '$INFRA'")"

# ── P5 B-3 (T5) ──────────────────────────────────────────────────────────────────────────────────
fixtures "$F"
rc_is "P5a git-data-availability.ts absent at build_sha -> refuse" 1 "$(run_pre "$F" "$PRE" GIT_FILE_RC=1)"; have "P5a verdict" "verdict=b3_absent"
[[ "$(calls ip)" == 0 && "$(calls window)" == 0 ]] && _report "P5b no pin or window read after b3_absent" ok || _report "P5b no pin or window read after b3_absent" bad
for rules in '[{"id":"77","name":"git-data-unavailable","enabled":false}]' '[{"id":"78","name":"other","enabled":true}]'; do
  fixtures "$F"; printf '0|200|%s\n' "$rules" > "$F/rules"
  rc_is "P5c rule '$rules' -> refuse" 1 "$(run_pre "$F" "$PRE")"; have "P5c rule verdict b3_absent" "verdict=b3_absent"
done
for spec in "health|7|000|" "health|0|200|{\"version\":\"1\"}" "health|0|200|{\"build_sha\":\"dev\"}" "health|0|503|{}" \
            "rules|0|200|[{\"name\":\"git-data-unavailable\",\"enabled\":true},{\"name\":\"git-data-unavailable\",\"enabled\":true}]"; do
  fixtures "$F"; printf '%s\n' "${spec#*|}" > "$F/${spec%%|*}"
  rc_is "P5d '$spec' -> refuse" 1 "$(run_pre "$F" "$PRE")"; have "P5d '$spec' -> b3_unverifiable" "verdict=b3_unverifiable"
done
fixtures "$F"
rc_is "P5e build_sha not an ancestor of origin/main -> refuse" 1 "$(run_pre "$F" "$PRE" GIT_ANCESTOR_RC=1)"; have "P5e verdict" "verdict=b3_unverifiable"
rc_is "P5f build_sha absent locally and unfetchable -> refuse" 1 "$(run_pre "$F" "$PRE" GIT_COMMIT_RC=1 GIT_FETCH_RC=1)"; have "P5f verdict" "verdict=b3_unverifiable"
run_pre "$F" "$PRE" GIT_COMMIT_RC=1 >/dev/null
log_has "P5g a missing commit is fetched with --end-of-options" git.log "fetch --depth=1 --no-tags origin --end-of-options $SHA"
rc_is "P5h SENTRY_API_HOST not the pinned org host -> refuse" 1 "$(run_pre "$F" "$PRE" SENTRY_API_HOST=evil.example.com)"; have "P5h verdict" "verdict=b3_unverifiable"
# remedies name an action (K3.8)
run_pre "$F" "$PRE" GIT_FILE_RC=1 >/dev/null; have "P5j b3_absent (build file) names B-3's PR" "B-3 is PR #13975: merge and deploy it"
run_pre "$F" "$PRE" GIT_ANCESTOR_RC=1 >/dev/null; have "P5k a non-main build names the deploy" "deploy a build from main (web-platform-release.yml)"
run_pre "$F" "$PRE" GIT_COMMIT_RC=1 GIT_FETCH_RC=1 >/dev/null; have "P5l an unfetchable build names the re-dispatch" "re-dispatch (a transient fetch)"
printf '0|200|[{"id":"77","name":"git-data-unavailable","enabled":false}]\n' > "$F/rules"
run_pre "$F" "$PRE" >/dev/null; have "P5m a disabled rule names the Sentry re-apply" "gh workflow run apply-sentry-infra.yml --ref main -f reason=\"restore git-data-unavailable\" (restores"
printf '0|200|[{"name":"git-data-unavailable","enabled":true},{"name":"git-data-unavailable","enabled":true}]\n' > "$F/rules"
run_pre "$F" "$PRE" >/dev/null; have "P5m2 a duplicated rule names the Sentry re-apply with its required reason" "then gh workflow run apply-sentry-infra.yml --ref main -f reason=\"restore git-data-unavailable\""
printf '0|200|[{"id":"78","name":"other","enabled":true}]\n' > "$F/rules"
run_pre "$F" "$PRE" >/dev/null; have "P5n a missing rule names B-3's PR" "B-3 is PR #13975: merge and deploy it"
# D-2: a Sentry rule-read failure is its own verdict (refused here; P6x covers the bypass)
for row in '0|401|{}' '0|500|' '7|000|' '0|200|{"detail":"x"}' '0|200|not json' '0|200|'; do
  fixtures "$F"; printf '%s\n' "$row" > "$F/rules"
  rc_is "P5i rule read '$row' without the override -> refuse" 1 "$(run_pre "$F" "$PRE")"
  have "P5i rule read '$row' -> verdict=b3_rule_unreadable" "verdict=b3_rule_unreadable"
  [[ "$(calls ip)" == 0 && "$(calls window)" == 0 ]] && _report "P5i '$row' no pin or window read" ok || _report "P5i '$row' no pin or window read" bad
done

# FR-X1: an empty or malformed token, or a local curl refusal, is a wiring fault (b3_unverifiable), not an outage
for tok in '' 'bad token'; do
  fixtures "$F"
  rc_is "P5i token '$tok' -> refuse" 1 "$(run_pre "$F" "$PRE" "SENTRY_ACTIONS_RO_TOKEN=$tok")"
  have "P5i token '$tok' -> verdict=b3_unverifiable" "verdict=b3_unverifiable"
  have "P5i token '$tok' -> the precheck names the secret and says no Sentry call was made" "SENTRY_ACTIONS_RO_TOKEN is empty or malformed (checked locally; no Sentry call was made)"
  [[ "$(calls rules)" == 0 && "$(calls ip)" == 0 ]] && _report "P5i token '$tok' no rule, pin or window read" ok || _report "P5i token '$tok' no rule, pin or window read" bad
done
fixtures "$F"; printf '2|000|\n' > "$F/rules"
rc_is "P5o a local curl refusal (rc 2) on the rule read -> refuse" 1 "$(run_pre "$F" "$PRE")"
have "P5o -> verdict=b3_unverifiable (not the bypassable b3_rule_unreadable)" "verdict=b3_unverifiable"
have "P5o -> names the local refusal" "refused locally (bc_curl rc=2)"
# C2: KW_PRE_NO_OVERRIDE=1 (the reboot interlock) prints no override and no replace route
NOOV="a reboot has no override: wait for B-3 / the Sentry outage, then re-dispatch"
for spec in "rules|0|503||" "rules|0|200|{\"detail\":\"x\"}|" "health|0|503|{}|" "health|0|200|{\"version\":\"1\"}|" "health|0|200|{\"build_sha\":\"$SHA\"}|GIT_FILE_RC=1"; do
  extra="${spec##*|}"; row="${spec%|*}"
  fixtures "$F"; printf '%s\n' "${row#*|}" > "$F/${row%%|*}"
  rc_is "P5p no-override '$row' -> refuse" 1 "$(run_pre "$F" kw_pre_b3_check KW_PRE_NO_OVERRIDE=1 ${extra:+"$extra"})"
  have "P5p no-override '$row' -> the reboot remedy" "$NOOV"
  havent "P5p no-override '$row' -> no unpaired_replace bypass" "unpaired_replace"
  havent "P5p no-override '$row' -> no replace route" "then replace"
  run_pre "$F" kw_pre_b3_check ${extra:+"$extra"} >/dev/null
  havent "P5q without KW_PRE_NO_OVERRIDE '$row' -> the replace remedies stand" "$NOOV"
done
have "P5q the build-file arm keeps its replace route" "roll web forward to a build that has it, then replace)"

# ── P6 the unpaired override (D3) ────────────────────────────────────────────────────────────────
REASON="UNPAIRED-REPLACE: keyward unreachable since 10:00"
fixtures "$F"
rc_is "P6a override without a reason refuses before any read" 1 "$(run_pre "$F" "$PRE" UNPAIRED_REPLACE=true UNPAIRED_REASON=)"
have "P6a verdict" "verdict=unpaired_reason_missing"
[[ ! -s "$SB/curl.log" ]] && _report "P6b no read before the override check" ok || _report "P6b no read before the override check" bad
rc_is "P6c a reason without the confirm word refuses" 1 "$(run_pre "$F" "$PRE" UNPAIRED_REPLACE=true UNPAIRED_REASON='keyward down')"
rc_is "P6c2 the remedy's own placeholder reason refuses" 1 "$(run_pre "$F" "$PRE" UNPAIRED_REPLACE=true 'UNPAIRED_REASON=UNPAIRED-REPLACE: <why>')"
have "P6c2 verdict" "verdict=unpaired_reason_missing"
fixtures "$F"; printf '0|200|{"open":false}\n' > "$F/window"
rc_is "P6d override + closed window + all sinks up -> proceed" 0 "$(run_pre "$F" "$PRE" UNPAIRED_REPLACE=true "UNPAIRED_REASON=$REASON")"
have "P6e verdict=unpaired_override" "verdict=unpaired_override"
log_has "P6f the Sentry event carries stage=keyward_unpaired_replace" curl.log '"stage":"keyward_unpaired_replace"'
log_has "P6g ...and label=prd" curl.log '"label":"prd"'
log_has "P6h ...and the actor" curl.log '"actor":"synthetic-actor"'
log_has "P6i ...and the run URL" curl.log '"run_url":"https://github.com/jikig-ai/soleur/actions/runs/4242"'
log_has "P6j the Better Stack row was sent" curl.log "KEY=bs_ingest"
if grep -qE '^ARGS=.*syntheticbstoken' "$SB/curl.log"; then _report "P6k2 the Better Stack token never reaches curl argv" bad; else _report "P6k2 the Better Stack token never reaches curl argv" ok; fi
log_has "P6k the Sentry key rides the stdin config, not argv" curl.log "STDIN=header = \"X-Sentry-Auth: Sentry sentry_version=7, sentry_key=0123456789abcdef0123456789abcdef\""
fixtures "$F"; printf '0|200|{"open":false}\n' > "$F/window"; printf '0|500|\n' > "$F/sentry_store"
rc_is "P6m Sentry down -> still proceed" 0 "$(run_pre "$F" "$PRE" UNPAIRED_REPLACE=true "UNPAIRED_REASON=$REASON")"
have "P6n ::error UNAUDITED annotation (neutral title: paired b3_rule bypasses use it too)" "::error title=keyward replace audit UNAUDITED::"
log_hasnt "P6o no GitHub issue sink (the job token is contents/actions read only)" gh.log "issue create"
fixtures "$F"; printf '0|200|{"open":false}\n' > "$F/window"; printf '0|500|\n' > "$F/sentry_store"; printf '0|401|\n' > "$F/bs_ingest"
rc_is "P6q both sinks down -> refuse" 1 "$(run_pre "$F" "$PRE" UNPAIRED_REPLACE=true "UNPAIRED_REASON=$REASON")"
have "P6r verdict=audit_unsent" "verdict=audit_unsent"
havent "P6r2 the audit_unsent remedy names no GitHub-issue sink (D-4)" "GitHub issue"
fixtures "$F"; printf '0|200|{"open":false}\n' > "$F/window"
rc_is "P6s override never bypasses B-3" 1 "$(run_pre "$F" "$PRE" UNPAIRED_REPLACE=true "UNPAIRED_REASON=$REASON" GIT_FILE_RC=1)"
have "P6s verdict b3_absent" "verdict=b3_absent"
log_hasnt "P6t no audit when the override did not decide" curl.log "KEY=sentry_store"
fixtures "$F"; printf '0|200|{"open":false}\n' > "$F/window"; printf '0|500|{}\n' > "$F/ip"
rc_is "P6u override never bypasses pin_unreadable" 1 "$(run_pre "$F" "$PRE" UNPAIRED_REPLACE=true "UNPAIRED_REASON=$REASON")"
fixtures "$F"
rc_is "P6v an override with an OPEN window sends no audit" 0 "$(run_pre "$F" "$PRE" UNPAIRED_REPLACE=true "UNPAIRED_REASON=$REASON")"
log_hasnt "P6v no audit" curl.log "KEY=sentry_store"
have "P6v2 an override with an open window is verdict=ok (D-7)" "verdict=ok"
# D-7: an override run reads the window exactly once, whatever the poll budget
fixtures "$F"; printf '0|200|{"open":false}\n' > "$F/window"
rc_is "P6y override + closed window, KW_PRE_POLL_MAX=5 -> proceed" 0 "$(run_pre "$F" "$PRE" UNPAIRED_REPLACE=true "UNPAIRED_REASON=$REASON" KW_PRE_POLL_MAX=5)"
[[ "$(calls window)" == 1 ]] && _report "P6y the override reads window-open exactly once" ok || _report "P6y the override reads window-open exactly once" bad "$(calls window)"
fixtures "$F"; printf '0|200|{"open":false}\n' > "$F/window"
run_pre "$F" "$PRE" >/dev/null
have "P6z the no_window remedy says to open the window before an override run" "open it before dispatching if pairing is still wanted"
# sanitising: control bytes, U+2028/U+2029 stripped, 200-char cap, JSON built by jq
fixtures "$F"; printf '0|200|{"open":false}\n' > "$F/window"
long="UNPAIRED-REPLACE: a"$'\x01\x1b'"b"$' '"c"$' '"\"q\"$(printf 'x%.0s' {1..300})"
run_pre "$F" "$PRE" UNPAIRED_REPLACE=true "UNPAIRED_REASON=$long" >/dev/null
reason_sent="$(awk '/^KEY=sentry_store$/{f=1} f&&/^DATA=/{sub(/^DATA=/,""); print; exit}' "$SB/curl.log" | jq -r '.tags.reason' 2>/dev/null || true)"
if [[ -n "$reason_sent" && "${#reason_sent}" -le 200 && "$reason_sent" != *$'\x01'* && "$reason_sent" != *$' '* && "$reason_sent" != *$' '* && "$reason_sent" == 'UNPAIRED-REPLACE: abc"q"x'* ]]; then
  _report "P6w the reason is stripped, capped at 200 and JSON-escaped" ok; else _report "P6w the reason is stripped, capped at 200 and JSON-escaped" bad "${reason_sent:0:80} len=${#reason_sent}"; fi

# ── P6x D-2: the override bypasses b3_rule_unreadable, audited whatever the window ────────────────
audit_tag() { awk '/^KEY=sentry_store$/{f=1} f&&/^DATA=/{sub(/^DATA=/,""); print; exit}' "$SB/curl.log" | jq -r ".tags.$1" 2>/dev/null || true; }
fixtures "$F"; printf '0|503|\n' > "$F/rules"
rc_is "P6x1 rule unreadable + override + open window -> proceed" 0 "$(run_pre "$F" "$PRE" UNPAIRED_REPLACE=true "UNPAIRED_REASON=$REASON")"
have "P6x1 verdict=b3_rule_bypassed" "verdict=b3_rule_bypassed"
[[ "$(calls sentry_store)" == 1 ]] && _report "P6x1 the audit is sent although the window is open" ok || _report "P6x1 audit sent with an open window" bad "$(calls sentry_store)"
[[ "$(audit_tag b3_rule)" == unreadable && "$(audit_tag window)" == open ]] && _report "P6x1 audit tagged b3_rule=unreadable window=open" ok || _report "P6x1 audit tags" bad "$(audit_tag b3_rule) $(audit_tag window)"
fixtures "$F"; printf '0|200|{"detail":"x"}\n' > "$F/rules"; printf '0|200|{"open":false}\n' > "$F/window"
rc_is "P6x2 rule unreadable + override + closed window -> proceed" 0 "$(run_pre "$F" "$PRE" UNPAIRED_REPLACE=true "UNPAIRED_REASON=$REASON")"
have "P6x2 verdict=unpaired_override" "verdict=unpaired_override"
[[ "$(calls sentry_store)" == 1 ]] && _report "P6x2 exactly one audit for both bypasses" ok || _report "P6x2 one audit" bad "$(calls sentry_store)"
[[ "$(audit_tag b3_rule)" == unreadable && "$(audit_tag window)" == none ]] && _report "P6x2 audit tagged b3_rule=unreadable window=none" ok || _report "P6x2 audit tags" bad "$(audit_tag b3_rule) $(audit_tag window)"
fixtures "$F"; printf '0|503|\n' > "$F/rules"; printf '0|500|\n' > "$F/sentry_store"; printf '0|401|\n' > "$F/bs_ingest"
rc_is "P6x3 rule unreadable + override + both sinks down -> refuse" 1 "$(run_pre "$F" "$PRE" UNPAIRED_REPLACE=true "UNPAIRED_REASON=$REASON")"
have "P6x3 verdict=audit_unsent" "verdict=audit_unsent"
fixtures "$F"
rc_is "P6x4 a paired run with a live rule sends no audit" 0 "$(run_pre "$F" "$PRE" UNPAIRED_REPLACE=true "UNPAIRED_REASON=$REASON")"
[[ "$(calls sentry_store)" == 0 ]] && _report "P6x4 no audit" ok || _report "P6x4 no audit" bad
# the override bypasses no other B-3 arm
for spec in "rules|0|200|[{\"name\":\"git-data-unavailable\",\"enabled\":true},{\"name\":\"git-data-unavailable\",\"enabled\":true}]|b3_unverifiable" \
            "rules|0|200|[{\"name\":\"git-data-unavailable\",\"enabled\":false}]|b3_absent" "rules|0|200|[]|b3_absent" \
            "health|0|503|{}|b3_unverifiable" "health|7|000||b3_unverifiable"; do
  want="${spec##*|}"; row="${spec%|*}"
  fixtures "$F"; printf '%s\n' "${row#*|}" > "$F/${row%%|*}"
  rc_is "P6x5 override never bypasses '$row'" 1 "$(run_pre "$F" "$PRE" UNPAIRED_REPLACE=true "UNPAIRED_REASON=$REASON")"
  have "P6x5 '$row' -> $want" "verdict=$want"
  [[ "$(calls sentry_store)" == 0 ]] && _report "P6x5 '$row' no audit" ok || _report "P6x5 '$row' no audit" bad
done
for tok in '' 'bad token'; do
  fixtures "$F"
  rc_is "P6x5 override never bypasses an empty/malformed token ('$tok')" 1 "$(run_pre "$F" "$PRE" UNPAIRED_REPLACE=true "UNPAIRED_REASON=$REASON" "SENTRY_ACTIONS_RO_TOKEN=$tok")"
  have "P6x5 token '$tok' -> b3_unverifiable" "verdict=b3_unverifiable"
  [[ "$(calls sentry_store)" == 0 ]] && _report "P6x5 token '$tok' no audit" ok || _report "P6x5 token '$tok' no audit" bad
done
fixtures "$F"; printf '2|000|\n' > "$F/rules"
rc_is "P6x5 override never bypasses a local curl refusal" 1 "$(run_pre "$F" "$PRE" UNPAIRED_REPLACE=true "UNPAIRED_REASON=$REASON")"
have "P6x5 local refusal -> b3_unverifiable" "verdict=b3_unverifiable"
rc_is "P6x6 override never bypasses the build-file arm" 1 "$(run_pre "$F" "$PRE" UNPAIRED_REPLACE=true "UNPAIRED_REASON=$REASON" GIT_FILE_RC=1)"
fixtures "$F"; printf '0|503|\n' > "$F/rules"
rc_is "P6x7 plan_only + override + rule unreadable -> rc 0" 0 "$(run_pre "$F" "$PRE" KW_PRE_PLAN_ONLY=true UNPAIRED_REPLACE=true "UNPAIRED_REASON=$REASON")"
have "P6x7 plan_only names the audited bypass" "plan_only: would proceed past b3_rule_unreadable if Sentry or Better Stack takes the audit"
fixtures "$F"; printf '0|503|\n' > "$F/rules"; printf '0|200|{"open":false}\n' > "$F/window"
rc_is "P6x7b plan_only + override + rule unreadable + closed window -> rc 0" 0 "$(run_pre "$F" "$PRE" KW_PRE_PLAN_ONLY=true UNPAIRED_REPLACE=true "UNPAIRED_REASON=$REASON")"
have "P6x7b plan_only names both bypasses" "plan_only: would proceed past b3_rule_unreadable and no_window if Sentry or Better Stack takes the audit"
fixtures "$F"; printf '0|503|\n' > "$F/rules"
log_hasnt "P6x7 plan_only sends no audit" curl.log "KEY=sentry_store"
rc_is "P6x8 plan_only without the override names b3_rule_unreadable" 0 "$(run_pre "$F" "$PRE" KW_PRE_PLAN_ONLY=true)"
have "P6x8 line" "plan_only: would refuse verdict=b3_rule_unreadable"

# ── P7 plan_only ─────────────────────────────────────────────────────────────────────────────────
fixtures "$F"; printf '0|200|{"open":false}\n' > "$F/window"
rc_is "P7a plan_only, window closed -> rc 0" 0 "$(run_pre "$F" "$PRE" KW_PRE_PLAN_ONLY=true)"
have "P7b plan_only prints what it would decide" "plan_only: would refuse verdict=no_window"
[[ "$(calls window)" == 1 ]] && _report "P7c plan_only reads window-open exactly once" ok || _report "P7c plan_only reads window-open exactly once" bad "$(calls window)"
fixtures "$F"; printf '0|404|\n' > "$F/asset_git-data-liveness.sh"
rc_is "P7d plan_only, asset missing -> rc 0" 0 "$(run_pre "$F" "$PRE" KW_PRE_PLAN_ONLY=true)"
have "P7e ...and names asset_missing" "plan_only: would refuse verdict=asset_missing"
[[ "$(calls health)" -ge 1 && "$(calls window)" == 1 ]] && _report "P7f plan_only still runs every static check and one window read" ok || _report "P7f plan_only still runs every static check" bad
fixtures "$F"; printf '0|200|{"open":false}\n' > "$F/window"
rc_is "P7g plan_only + override + closed window -> rc 0" 0 "$(run_pre "$F" "$PRE" KW_PRE_PLAN_ONLY=true UNPAIRED_REPLACE=true "UNPAIRED_REASON=$REASON")"
log_hasnt "P7g plan_only never sends the audit" curl.log "KEY=sentry_store"
have "P7g2 plan_only + override reports no_window as bypassed" "plan_only: would proceed past no_window if Sentry or Better Stack takes the audit"
havent "P7g3 plan_only + override does not report a refusal" "plan_only: would refuse"
fixtures "$F"
rc_is "P7h plan_only all green -> rc 0, would proceed" 0 "$(run_pre "$F" "$PRE" KW_PRE_PLAN_ONLY=true)"; have "P7h line" "plan_only: would proceed"

# ── P8 target gate ───────────────────────────────────────────────────────────────────────────────
fixtures "$F"
rc_is "P8a an unknown target is a wiring fault" 2 "$(run_pre "$F" "kw_preconditions web-host-replace")"
for t in git-data-host-rotate git-data-host-create; do rc_is "P8b $t runs the gate" 0 "$(run_pre "$F" "kw_preconditions $t")"; done
for iv in 08 010 1000; do
  rc_is "P8c KW_PRE_POLL_INTERVAL_S=$iv is a bad poll budget (no octal)" 2 "$(run_pre "$F" "$PRE" KW_PRE_POLL_INTERVAL_S=$iv)"; have "P8c $iv line" "bad poll budget"
done

# ── P9 census (Guard 3): every job that -target/-replace-s hcloud_server.git_data calls the gate ──
census() {
  python3 -I - "$@" <<'PY'
import sys, re, yaml, os
EXEMPT = {
    # The rung-2 rehearsal applies its OWN root (rung2-rehearsal/), labels its host `rehearsal` and has its
    # own gates (asset precondition, B10, the second-window wait); it never names hcloud_server.git_data.
    ("git-data-rung2-rehearsal.yml", "rehearse"),
}
TGT = re.compile(r"-(?:target|replace)=['\"]?hcloud_server\.git_data\b")
# K3.1: per-member pins. A member not listed here is a violation until it is pinned.
SRC = 'source "${GITHUB_WORKSPACE}/scripts/lib/git-data-keyward-preconditions.sh"'
PIN = {
    "git_data_host_replace": ('kw_preconditions "$APPLY_TARGET"', "${{ inputs.apply_target }}", "${{ inputs.plan_only }}"),
    "git_data_host_create": ("kw_preconditions git-data-host-create", "git-data-host-create", "false"),
}
GATE_IF = re.compile(r"always\(\)|cancelled\(\)|failure\(\)")
ENV_KEYS = {"APPLY_TARGET", "KW_PRE_PLAN_ONLY", "UNPAIRED_REPLACE", "UNPAIRED_REASON", "DOPPLER_TOKEN", "SENTRY_ACTIONS_RO_TOKEN"}
viol, members = [], []
for path in sys.argv[1:]:
    wf = yaml.safe_load(open(path)) or {}
    base = os.path.basename(path)
    for jid, job in (wf.get("jobs") or {}).items():
        steps = (job or {}).get("steps") or []
        runs = [str(s.get("run", "")) for s in steps]
        if not any(TGT.search(r) for r in runs):
            continue
        members.append(f"{base}:{jid}")
        if (base, jid) in EXEMPT:
            continue
        gate = [i for i, r in enumerate(runs) if re.search(r"^\s*kw_preconditions\b", r, re.M)]
        apply_ = [i for i, r in enumerate(runs) if re.search(r"terraform apply\b", r)]
        anchor = [i for i, s in enumerate(steps) if str(s.get("name", "")).startswith("Stamp boot-trail run anchor")]
        plan = [i for i, s in enumerate(steps) if s.get("id") == "plan"]
        if len(gate) != 1:
            viol.append(f"{base}:{jid} calls kw_preconditions {len(gate)} times"); continue
        g = gate[0]; s = steps[g]
        if apply_ and g > min(apply_): viol.append(f"{base}:{jid} gate after apply")
        if anchor and g > min(anchor): viol.append(f"{base}:{jid} gate after the anchor")
        if plan and g < plan[0]: viol.append(f"{base}:{jid} gate before the plan/destroy-guard")
        if "if" in s: viol.append(f"{base}:{jid} gate step carries if: (G5c)")
        if "${{" in str(s.get("run", "")): viol.append(f"{base}:{jid} gate run body inlines an expression")
        if not str(s.get("run", "")).lstrip().startswith("set -euo pipefail"): viol.append(f"{base}:{jid} gate run lacks set -euo pipefail")
        if jid not in PIN: viol.append(f"{base}:{jid} has no pinned gate expectation"); continue
        call, tgt, po = PIN[jid]
        body = [l.strip() for l in str(s.get("run", "")).splitlines() if l.strip() and not l.strip().startswith("#")]
        if body != ["set -euo pipefail", SRC, call]: viol.append(f"{base}:{jid} gate run body is not the pinned three lines")
        if "continue-on-error" in s or "continue-on-error" in (job or {}): viol.append(f"{base}:{jid} continue-on-error on the gate")
        env = s.get("env") or {}
        if set(env) != ENV_KEYS: viol.append(f"{base}:{jid} gate env keys are not the pinned set (extra={sorted(set(env) - ENV_KEYS)} missing={sorted(ENV_KEYS - set(env))})")
        if str(env.get("APPLY_TARGET", "")) != tgt: viol.append(f"{base}:{jid} gate APPLY_TARGET is not {tgt}")
        if str(env.get("KW_PRE_PLAN_ONLY", "")) != po: viol.append(f"{base}:{jid} gate KW_PRE_PLAN_ONLY is not {po}")
        for a in apply_:
            if GATE_IF.search(str(steps[a].get("if", ""))): viol.append(f"{base}:{jid} apply step if: runs past a failed gate")
print("MEMBERS " + " ".join(sorted(members)))
for v in viol: print("VIOL " + v)
PY
}
census "$REPO_ROOT"/.github/workflows/*.yml > "$SB/census.txt" || _report "P9 census ran" bad
members="$(grep '^MEMBERS' "$SB/census.txt" || true)"
[[ "$members" == *"apply-web-platform-infra.yml:git_data_host_create"* && "$members" == *"apply-web-platform-infra.yml:git_data_host_replace"* ]] \
  && _report "P9a census finds both git-data apply jobs (non-vacuity)" ok || _report "P9a census finds both git-data apply jobs" bad "$members"
if grep -q '^VIOL' "$SB/census.txt"; then _report "P9b live tree: every member calls the gate in place" bad "$(grep '^VIOL' "$SB/census.txt" | tr '\n' ' ')"
else _report "P9b live tree: every member calls the gate in place" ok; fi
# mutation: drop the call from the create job only (the second member)
python3 -I - "$WF" "$SB/mut.yml" <<'PY'
import sys
s = open(sys.argv[1]).read()
i = s.index("  git_data_host_create:\n")
j = s.index("kw_preconditions git-data-host-create", i)
s = s[:j] + "echo removed" + s[j + len("kw_preconditions git-data-host-create"):]
open(sys.argv[2], "w").write(s)
PY
census "$SB/mut.yml" > "$SB/census-mut.txt"
grep -q 'VIOL mut.yml:git_data_host_create calls kw_preconditions 0 times' "$SB/census-mut.txt" \
  && _report "P9c mutation: the create job loses its call -> census RED" ok || _report "P9c mutation: create job loses its call" bad "$(cat "$SB/census-mut.txt")"
python3 -I - "$WF" "$SB/mut2.yml" <<'PY'
import sys
s = open(sys.argv[1]).read()
s = s.replace('kw_preconditions "$APPLY_TARGET"', 'kw_preconditions "${{ inputs.apply_target }}"', 1)
open(sys.argv[2], "w").write(s)
PY
census "$SB/mut2.yml" > "$SB/census-mut2.txt"
grep -q 'inlines an expression' "$SB/census-mut2.txt" && _report "P9d mutation: \${{ inputs.* }} inlined in the gate run -> RED" ok || _report "P9d mutation: inlined input" bad "$(cat "$SB/census-mut2.txt")"

# K3.1 mutations, each on a copy of the workflow: every new census pin goes RED.
# mutate <out> <job> <old> <new> — replace the first <old> after the job's key with <new>.
mutate() {
  python3 -I - "$WF" "$SB/$1" "$2" "$3" "$4" <<'PY'
import sys
src, dst, job, a, b = sys.argv[1:6]
s = open(src).read()
i = s.find(f"  {job}:\n")
j = s.find(a, i) if i >= 0 else -1
if j < 0: sys.exit(3)
open(dst, "w").write(s[:j] + b + s[j + len(a):])
PY
}
m=0
census_mut() {  # <job> <old> <new> <expected VIOL suffix>
  m=$((m + 1))
  if ! mutate "mutk$m.yml" "$1" "$2" "$3"; then _report "P9e mutation $m ($1: $4)" bad "needle absent in job $1: $(printf '%q' "$2")"; return 0; fi
  census "$SB/mutk$m.yml" > "$SB/census-mutk$m.txt" || :
  grep -qF "VIOL mutk$m.yml:$1 $4" "$SB/census-mutk$m.txt" \
    && _report "P9e mutation $m ($1: $4) -> census RED" ok || _report "P9e mutation $m ($1: $4)" bad "$(cat "$SB/census-mutk$m.txt")"
}
NL=$'\n'
GH='      - name: Keyward preconditions (assets, B-3, pin, window)'"$NL"'        timeout-minutes: 30'"$NL"
census_mut git_data_host_replace 'kw_preconditions "$APPLY_TARGET"'"$NL" 'kw_preconditions "$APPLY_TARGET" || true'"$NL" "gate run body is not the pinned three lines"
census_mut git_data_host_create "kw_preconditions git-data-host-create$NL" "kw_preconditions git-data-host-create$NL          echo extra$NL" "gate run body is not the pinned three lines"
census_mut git_data_host_replace "$GH" "$GH        continue-on-error: true$NL" "continue-on-error on the gate"
census_mut git_data_host_create '          KW_PRE_PLAN_ONLY: "false"'"$NL" '          KW_PRE_PLAN_ONLY: ${{ inputs.plan_only }}'"$NL" "gate KW_PRE_PLAN_ONLY is not false"
census_mut git_data_host_replace '          KW_PRE_PLAN_ONLY: ${{ inputs.plan_only }}'"$NL" '          KW_PRE_PLAN_ONLY: "false"'"$NL" 'gate KW_PRE_PLAN_ONLY is not ${{ inputs.plan_only }}'
census_mut git_data_host_create "          APPLY_TARGET: git-data-host-create$NL" "" "gate APPLY_TARGET is not git-data-host-create"
census_mut git_data_host_replace "$GH        env:$NL"'          APPLY_TARGET: ${{ inputs.apply_target }}'"$NL" "$GH        env:$NL" 'gate APPLY_TARGET is not ${{ inputs.apply_target }}'
census_mut git_data_host_replace "if: inputs.plan_only != true$NL        id: apply$NL" "if: always() && inputs.plan_only != true$NL        id: apply$NL" "apply step if: runs past a failed gate"
census_mut git_data_host_create "      - name: Terraform apply (git-data birth)$NL        id: apply$NL" "      - name: Terraform apply (git-data birth)$NL"'        if: ${{ !cancelled() }}'"$NL        id: apply$NL" "apply step if: runs past a failed gate"
census_mut git_data_host_replace '          KW_PRE_PLAN_ONLY: ${{ inputs.plan_only }}'"$NL" '          KW_PRE_PLAN_ONLY: ${{ inputs.plan_only }}'"$NL"'          KW_PRE_POLL_MAX: "1"'"$NL" "gate env keys are not the pinned set (extra=['KW_PRE_POLL_MAX'] missing=[])"
(( m == 10 )) && _report "P9f all ten census mutations ran" ok || _report "P9f census mutations ran" bad "$m"

# ── P10 the dispatch inputs ──────────────────────────────────────────────────────────────────────
python3 -I - "$WF" > "$SB/inputs.txt" <<'PY'
import sys, yaml
wf = yaml.safe_load(open(sys.argv[1]))
on = wf.get("on") or wf.get(True)
ins = on["workflow_dispatch"]["inputs"]
u, r = ins.get("unpaired_replace", {}), ins.get("unpaired_reason", {})
print("count", len(ins))
print("ur", u.get("type"), u.get("default"), u.get("required"))
print("rr", r.get("type"), r.get("required"))
print("confirmword", "UNPAIRED-REPLACE:" in str(r.get("description", "")))
for job in ("git_data_host_replace", "git_data_host_create"):
    env = {}
    for s in wf["jobs"][job]["steps"]:
        if "kw_preconditions" in str(s.get("run", "")): env = s.get("env", {})
    print(job, env.get("UNPAIRED_REPLACE"), env.get("UNPAIRED_REASON"))
PY
grep -qx 'ur boolean False False' "$SB/inputs.txt" && _report "P10a unpaired_replace: boolean, default false, not required" ok || _report "P10a unpaired_replace shape" bad "$(cat "$SB/inputs.txt")"
grep -qx 'rr string False' "$SB/inputs.txt" && _report "P10b unpaired_reason: string, not required" ok || _report "P10b unpaired_reason shape" bad
grep -qx 'confirmword True' "$SB/inputs.txt" && _report "P10c unpaired_reason's description names the confirm word" ok || _report "P10c confirm word in description" bad
n="$(awk '/^count/{print $2}' "$SB/inputs.txt")"; (( n <= 25 )) && _report "P10d dispatch inputs within GitHub's cap of 25 ($n)" ok || _report "P10d input cap" bad "$n"
for job in git_data_host_replace git_data_host_create; do
  grep -qx "$job \${{ inputs.unpaired_replace }} \${{ inputs.unpaired_reason }}" "$SB/inputs.txt" \
    && _report "P10e $job routes both inputs through env:" ok || _report "P10e $job routes both inputs through env:" bad
done

echo "git-data-keyward-preconditions: $pass passed, $fail failed"
# Assertion floor (the real count): a block that silently stops running cannot pass as green.
FLOOR=274
if (( pass + fail < FLOOR )); then printf 'FAIL: %d assertions ran, floor is %d\n' "$((pass + fail))" "$FLOOR" >&2; exit 1; fi
(( fail == 0 )) || exit 1
exit 0
