# shellcheck shell=bash
set -euo pipefail
echo "--- #8609 Guard 7: GitHub App key overlay + canary key check, BOTH assembly sites ---"
# Property (plan 2026-09-30-security-evict-runtime-app-key-from-prd-reachability §Guard 7, as amended
# by the CTO ruling on PR #9263): a container gets exactly one GITHUB_APP_PRIVATE_KEY, taken from
# soleur-github-app only when the read token is present, the image passed the MAIN-pinned cosign
# verify in this run (ci) or its digest equals the last one ci-deploy verified (boot), no prd name
# falls in a runtime-hijack class, and the fetch succeeds; every other prd line survives; it is
# promoted only after the probe (under `env -i`) accepted that key IN THE CANARY (or could not reach
# GitHub); the token itself never reaches an env-file, a child's env or argv, or a log/Sentry sink.
# Two assembly sites carry the shared block: ci-deploy.sh (driven end to end, trace mode) and
# soleur-host-bootstrap.sh's soleur-doppler-download + soleur-github-app-key-check (driven by the
# boot-site driver below, under dash where available — the host's /bin/sh).
#
# Every mutation row: (1) the mutation is applied to a COPY and proven to have LANDED (the copy
# differs from the pristine one), (2) the unmutated control is green on every site the row names,
# (3) the mutant is RED on EVERY site it names — and RED means its own property check failed, never
# a crash or an unrelated canary failure (those are scored as a FAILED row, test-design F11). A row
# whose anchor drifted therefore fails loudly instead of measuring the pristine script. Fixture keys
# are generated here (openssl) and never printed.
GAK_FIX="$(mktemp -d)"
GAK_TOKEN="dp.st.prd.""guard7-app-key-read-fixture"
GAK_TOKEN_B64="$(printf '%s' "$GAK_TOKEN" | base64 | tr -d '\n')"
GAK_PRD_TOKEN="dp.st.prd.""guard7-prd-read-fixture"
GAK_STDERR_CANARY="dp.st.prd.""guard7-doppler-stderr-canary"
GAK_DIGEST="sha256:$(printf '0%.0s' {1..64})"
GAK_REF_OK="10.0.1.30:5000/jikig-ai/soleur-web-platform@$GAK_DIGEST"
# What verify_image_signature echoes on rc 0 in this harness (zot armed by default, create_base_mocks).
GAK_CI_VERIFIED="10.0.1.30:5000/jikig-ai/soleur-web-platform@$GAK_DIGEST"
GAK_BOOT="$SCRIPT_DIR/soleur-host-bootstrap.sh"
GAK_SH="$(command -v dash || command -v sh)"
GAK_REAL_MV="$(command -v mv)"
# One line, literal `\n` separators — the Doppler docker-format shape measured in plan §0.2.
_gak_pem() {
  local pem
  pem="$(openssl genrsa 2048 2>/dev/null || true)"
  [[ -n "$pem" ]] || pem="$(printf -- '-----BEGIN RSA PRIVATE KEY-----\n%s\n-----END RSA PRIVATE KEY-----' "synthesized-$1")" # gitleaks:allow # issue:#9294 synthesized test fixture moved from ci-deploy.test.sh
  printf '%s' "$pem" | awk 'BEGIN{ORS=""} NR>1{print "\\n"} {print}'
}
GAK_PRD_KEY="$(_gak_pem prd)"; GAK_ISO_KEY="$(_gak_pem iso)"; GAK_RETIRED_KEY="$(_gak_pem retired)"
# Slices from the middle of each key body: never header text two keys share.
GAK_ISO_MARK="${GAK_ISO_KEY:80:40}"; GAK_PRD_MARK="${GAK_PRD_KEY:80:40}"
# The base prd env carries one legitimate name of each excepted shape (NODE_ENV, the app's GIT_DATA_*
# config), so every control proves the hijack refusal does not over-reach.
_gak_prd_base() { printf 'KEY=value\nDOPPLER_PROJECT=soleur\nDOPPLER_CONFIG=prd\nDOPPLER_ENVIRONMENT=prd\nNODE_ENV=production\nGIT_DATA_SSH_HOST=git.example.invalid\nGITHUB_APP_ID=4242\n'; }
{ _gak_prd_base; printf 'GITHUB_APP_PRIVATE_KEY=%s\nZZ_LAST=1\n' "$GAK_PRD_KEY"; } > "$GAK_FIX/prd.env"
{ printf 'GITHUB_APP_PRIVATE_KEY=%s\n' "$GAK_PRD_KEY"; _gak_prd_base; printf 'GITHUB_APP_PRIVATE_KEY=%s\nZZ_LAST=1\n' "$GAK_PRD_KEY"; } > "$GAK_FIX/prd-twice.env"
{ _gak_prd_base; printf 'ZZ_LAST=1\n'; } > "$GAK_FIX/prd-nokey.env"
{ _gak_prd_base; printf 'GITHUB_APP_PRIVATE_KEY=EVICTED_SEE_ADR_241\nZZ_LAST=1\n'; } > "$GAK_FIX/prd-evicted.env"
# The parked _RETIRED name shares the prefix: the mock's `^GITHUB_APP_PRIVATE_KEY=` grep must not pick it up
# for the single-name read (a real host token cannot see it at all, the stub can).
printf 'GITHUB_APP_PRIVATE_KEY_RETIRED=%s\nGITHUB_APP_PRIVATE_KEY=%s\n' "$GAK_RETIRED_KEY" "$GAK_ISO_KEY" > "$GAK_FIX/app.env"
printf 'GITHUB_APP_PRIVATE_KEY_RETIRED=%s\n' "$GAK_RETIRED_KEY" > "$GAK_FIX/app-empty.env"
# A `mv` that refuses to rename the overlay's merge temp file (the atomic-write failure arm).
mkdir -p "$GAK_FIX/mvfail"
printf '#!/bin/bash\ncase "$*" in *.gak.*) exit 1 ;; esac\nexec %s "$@"\n' "$GAK_REAL_MV" > "$GAK_FIX/mvfail/mv"
chmod +x "$GAK_FIX/mvfail/mv"

# Runtime-hijack classes (#8609 d): <id> <one representative prd line> <the class's literal
# alternative in the refusal regex, as a mutation removes it>.
GAK_HIJACK_CLASSES=(
  "node|NODE_PATH=/workspaces/x|NODE_[A-Za-z0-9_]*|"
  "node_options|NODE_OPTIONS=--require /tmp/x.js|NODE_[A-Za-z0-9_]*|"
  "node_tls_reject|NODE_TLS_REJECT_UNAUTHORIZED=0|NODE_[A-Za-z0-9_]*|"
  "node_extra_ca|NODE_EXTRA_CA_CERTS=/tmp/evil-ca.pem|NODE_[A-Za-z0-9_]*|"
  "ld|LD_AUDIT=/tmp/x.so|LD_[A-Za-z0-9_]*|"
  "glibc|GLIBC_TUNABLES=glibc.malloc.x=1|GLIBC_[A-Za-z0-9_]*|"
  "git|GIT_CONFIG_COUNT=1|GIT_[A-Za-z0-9_]*|"
  "bash|BASH_ENV=/tmp/x|BASH_[A-Za-z0-9_]*|"
  "env|ENV=/tmp/x|ENV|"
  "path|PATH=/workspaces/bin:/usr/bin|PATH|"
  "shell|SHELL=/tmp/sh|SHELL|"
  "home|HOME=/workspaces|HOME|"
  "tmpdir|TMPDIR=/workspaces|TMPDIR|"
  "ssl|SSL_CERT_FILE=/tmp/ca.pem|SSL_[A-Za-z0-9_]*|"
  "openssl|OPENSSL_CONF=/tmp/o.cnf|OPENSSL_[A-Za-z0-9_]*|"
  "curl|CURL_CA_BUNDLE=/tmp/ca.pem|CURL_[A-Za-z0-9_]*|"
  "proxy_uc|HTTPS_PROXY=http://10.9.9.9:3128|[A-Za-z0-9_]*_PROXY|"
  "proxy_lc|https_proxy=http://10.9.9.9:3128|[A-Za-z0-9_]*_proxy|"
  "npm_lc|npm_config_userconfig=/tmp/x|npm_config_[A-Za-z0-9_]*|"
  "npm_uc|NPM_CONFIG_PREFIX=/tmp/x|NPM_CONFIG_[A-Za-z0-9_]*|"
  "python|PYTHONPATH=/tmp/x|PYTHON[A-Za-z0-9_]*|"
  "perl|PERL5OPT=-Mx|PERL[A-Za-z0-9_]*)"
)
for _hc in "${GAK_HIJACK_CLASSES[@]}"; do
  IFS='|' read -r _hid _hline _ <<<"$_hc"
  { _gak_prd_base; printf '%s\nGITHUB_APP_PRIVATE_KEY=%s\nZZ_LAST=1\n' "$_hline" "$GAK_PRD_KEY"; } > "$GAK_FIX/prd-hijack-$_hid.env"
done
# A bare NAME line (docker --env-file then copies the docker CLI's own value) and a leading-blank line.
{ _gak_prd_base; printf 'LD_PRELOAD\nGITHUB_APP_PRIVATE_KEY=%s\n' "$GAK_PRD_KEY"; } > "$GAK_FIX/prd-hijack-bare.env"
{ _gak_prd_base; printf '  NODE_OPTIONS=--require /tmp/x.js\nGITHUB_APP_PRIVATE_KEY=%s\n' "$GAK_PRD_KEY"; } > "$GAK_FIX/prd-hijack-ws.env"

# gak_mut <src> <dst> <old> <new> [all]: literal replace (first occurrence, or every one with `all`).
# An absent <old> copies <src> unchanged — the caller's landed-check then fails the row.
gak_mut() {
  GAK_OLD="$3" GAK_NEW="$4" GAK_ALL="${5:-}" python3 - "$1" "$2" <<'PY'
import os, sys
s = open(sys.argv[1]).read(); o = os.environ["GAK_OLD"]; n = os.environ["GAK_NEW"]
s = s.replace(o, n) if os.environ["GAK_ALL"] else s.replace(o, n, 1)
open(sys.argv[2], "w").write(s)
PY
}

# gak_run_ci <dir> <token yes|no> <prd-body> <script> [extra]: one traced web-platform deploy.
gak_run_ci() {
  local d="$1" tok="$2" body="$3" script="$4" extra="${5:-}" rc=0
  assert_fixture_dir "$d"
  : > "$d/calls.log"; : > "$d/gak.log"; : > "$d/logger.txt"; : > "$d/sentry.txt"
  { printf 'DOPPLER_TOKEN=%s\n' "$GAK_PRD_TOKEN"
    if [[ "$tok" == yes ]]; then printf 'GITHUB_APP_DOPPLER_TOKEN=%s\n' "$GAK_TOKEN"; fi; } > "$d/cred"
  sed "s#/etc/default/soleur-doppler-token#$d/cred#g" "$script" > "$d/ci-deploy.sh"
  (
    export SSH_ORIGINAL_COMMAND="deploy web-platform ghcr.io/jikig-ai/soleur-web-platform v1.0.0"
    MOCK_DIR=$(mktemp -d); trap 'rm -rf "$MOCK_DIR"' EXIT
    export PLUGIN_MOUNT_DIR="$MOCK_DIR/plugin-mount" CI_DEPLOY_LOCK="$MOCK_DIR/ci-deploy.lock"
    export CRON_DEPLOY_LEASE_FILE="$MOCK_DIR/deploy-lease" CRON_DRAIN_STATE_FILE="$MOCK_DIR/cron-drain.json"
    export CI_DEPLOY_STATE="$d/ci-deploy.state" MOCK_DOCKER_MODE="trace"
    export GITHUB_APP_KEY_VERIFIED_REF_FILE="$d/verified-ref" MOCK_COSIGN_IDENTITY_SIM=1
    export MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt" MOCK_SENTRY_CAPTURE_FILE="$d/sentry.txt"
    export MOCK_DOPPLER_CALL_LOG="$d/calls.log" MOCK_GAK_LOG="$d/gak.log" MOCK_GAK_TOKEN="$GAK_TOKEN"
    export MOCK_GAK_PRD_BODY="$body" MOCK_GAK_APP_BODY="$GAK_FIX/app.env" MOCK_GAK_STDERR_CANARY="$GAK_STDERR_CANARY"
    export MOCK_GAK_KEY_MARK="$GAK_ISO_MARK"
    GAK_PATH_PREFIX=""
    eval "$extra"
    create_base_mocks "$MOCK_DIR"
    export DOPPLER_TOKEN="dp.st.prd.mock-token" PATH="${GAK_PATH_PREFIX:+$GAK_PATH_PREFIX:}$MOCK_DIR:$TEST_PATH_BASE"
    export CANARY_LAYER_3_SCRIPT="$MOCK_DIR/canary-bundle-claim-check.sh"
    bash "$d/ci-deploy.sh"
  ) > "$d/out.txt" 2>&1 || rc=$?
  printf '%s\n' "$rc" > "$d/rc"
}

# gak_run_boot <dir> <token yes|no> <prd-body> <bootstrap> [extra]: the boot-site driver. Extracts
# the two baked helpers from <bootstrap> and replays cloud-init's terminal order: the download
# helper (overlay included, which LAUNCHES the check through the systemd-run stub), then `docker run
# --env-file` (snapshotted here, since that is the moment the container's env is fixed), then the
# check exactly as it was launched (the stub records the argv; the driver never calls it itself,
# so a helper that does not launch it emits nothing — test-design F3).
gak_run_boot() {
  local d="$1" tok="$2" body="$3" boot="$4" extra="${5:-}"
  assert_fixture_dir "$d"
  mkdir -p "$d/bin" "$d/detail"
  : > "$d/calls.log"; : > "$d/gak.log"; : > "$d/logger.txt"; : > "$d/emits.txt"
  awk "/cat > \/usr\/local\/bin\/soleur-doppler-download <[<]'DDLEOF'/{f=1;next} f&&/^DDLEOF\$/{f=0} f{print}" "$boot" > "$d/bin/soleur-doppler-download"
  awk "/cat > \/usr\/local\/bin\/soleur-github-app-key-check <[<]'GAKEOF'/{f=1;next} f&&/^GAKEOF\$/{f=0} f{print}" "$boot" > "$d/bin/soleur-github-app-key-check"
  create_mock_doppler "$d/bin"; create_mock_logger "$d/bin"
  # The boot helper's prd leg execs soleur-doppler-fetch by name (#9294 PR-B: the baked shim whose
  # whole body is the one bulk download line). Copy the REAL shim — its doppler exec resolves to the
  # mock first on PATH, so the production fetch chain is exercised end to end.
  cp "$SCRIPT_DIR/soleur-doppler-fetch.sh" "$d/bin/soleur-doppler-fetch"
  cat > "$d/bin/docker" <<'MOCK'
#!/bin/bash
case " $* " in *" --password-stdin "*) [ -t 0 ] || timeout 2 cat >/dev/null ;; esac
if [[ "${1:-}" == "inspect" ]]; then echo "${MOCK_BOOT_RUNNING:-true}"; exit 0; fi
if [[ "${1:-}" == "exec" && "$*" == *github-app-key-probe.mjs* ]]; then
  _gtok=0; _gkey=0; _giso=0
  if [[ -n "${MOCK_GAK_TOKEN:-}" ]] && { env | grep -v '^MOCK_' | grep -cF >/dev/null -- "$MOCK_GAK_TOKEN" || [[ "$*" == *"$MOCK_GAK_TOKEN"* ]]; }; then _gtok=1; fi
  if [[ -n "${MOCK_GAK_KEY_MARK:-}" && "$*" == *"$MOCK_GAK_KEY_MARK"* ]]; then _gkey=1; fi
  # shellcheck disable=SC2016
  if [[ "${3:-}" == /bin/sh && "${4:-}" == -c && "${5:-}" == *'exec /usr/bin/env -i PATH=/usr/local/bin:/usr/bin:/bin GITHUB_APP_ID="$GITHUB_APP_ID" GITHUB_APP_PRIVATE_KEY="$GITHUB_APP_PRIVATE_KEY" /usr/local/bin/node "$1"' ]]; then _giso=1; fi
  printf 'probe:%s token=%s key_argv=%s isolated=%s\n' "${2:-}" "$_gtok" "$_gkey" "$_giso" >> "$MOCK_GAK_LOG"
  if [[ "${MOCK_GAK_PLANTED_NODE:-}" == "1" && "$_giso" == 0 ]]; then printf 'github_app_key_probe=ok\n'; exit 0; fi
  if [[ -n "${MOCK_GAK_PROBE_OUT+x}" ]]; then printf '%s' "$MOCK_GAK_PROBE_OUT"; else printf 'github_app_key_probe=ok\n'; fi
  exit "${MOCK_GAK_PROBE_RC:-0}"
fi
exit 0
MOCK
  cat > "$d/bin/soleur-boot-emit" <<'MOCK'
#!/bin/bash
_t=0
if [[ -n "${MOCK_GAK_TOKEN:-}" ]] && { env | grep -v '^MOCK_' | grep -cF >/dev/null -- "$MOCK_GAK_TOKEN" || [[ "$*" == *"$MOCK_GAK_TOKEN"* ]]; }; then _t=1; fi
printf 'emit:%s env_token=%s\n' "$1" "$_t" >> "$MOCK_GAK_LOG"
printf '%s %s %s\n' "$1" "$2" "$(cat "$SOLEUR_STAGE_DETAIL_DIR/$1" 2>/dev/null)" >> "$MOCK_BOOT_EMITS"
MOCK
  cat > "$d/bin/systemd-run" <<'MOCK'
#!/bin/bash
_t=0
if [[ -n "${MOCK_GAK_TOKEN:-}" ]] && { env | grep -v '^MOCK_' | grep -cF >/dev/null -- "$MOCK_GAK_TOKEN" || [[ "$*" == *"$MOCK_GAK_TOKEN"* ]]; }; then _t=1; fi
if [[ "${MOCK_SYSTEMD_RUN_FAIL:-}" == "1" ]]; then printf 'systemd-run-failed env_token=%s %s\n' "$_t" "$*" >> "$MOCK_GAK_LOG"; exit 1; fi
printf 'systemd-run env_token=%s %s\n' "$_t" "$*" >> "$MOCK_GAK_LOG"
exit 0
MOCK
  chmod +x "$d/bin/"*
  { printf 'DOPPLER_TOKEN=%s\n' "$GAK_PRD_TOKEN"
    if [[ "$tok" == yes ]]; then printf 'GITHUB_APP_DOPPLER_TOKEN=%s\n' "$GAK_TOKEN"; fi; } > "$d/cred"
  printf '%s' "$GAK_REF_OK" > "$d/image-ref"
  printf '%s\n' "$GAK_REF_OK" > "$d/verified-ref"
  (
    export PATH="$d/bin:$TEST_PATH_BASE" HOME="$d" DOPPLER_TOKEN="$GAK_PRD_TOKEN"
    export SOLEUR_STAGE_DETAIL_DIR="$d/detail" SOLEUR_DOPPLER_ERRDIR="$d" SOLEUR_DOPPLER_ATTEMPTS=1
    export SOLEUR_DOPPLER_TOKEN_FILE="$d/cred" SOLEUR_IMAGE_REF_FILE="$d/image-ref"
    export SOLEUR_GAK_VERIFIED_REF_FILE="$d/verified-ref" GITHUB_APP_KEY_FETCH_BACKOFF=0
    export SOLEUR_GAK_STATE_FILE="$d/gak.state" SOLEUR_GAK_CHECK="$d/bin/soleur-github-app-key-check"
    export SOLEUR_GAK_WAIT_POLLS=1 SOLEUR_GAK_WAIT_SECS=0 MOCK_BOOT_EMITS="$d/emits.txt"
    export MOCK_DOPPLER_CALL_LOG="$d/calls.log" MOCK_GAK_LOG="$d/gak.log" MOCK_LOGGER_CAPTURE_FILE="$d/logger.txt"
    export MOCK_GAK_PRD_BODY="$body" MOCK_GAK_APP_BODY="$GAK_FIX/app.env" MOCK_GAK_STDERR_CANARY="$GAK_STDERR_CANARY"
    export MOCK_GAK_TOKEN="$GAK_TOKEN" MOCK_GAK_KEY_MARK="$GAK_ISO_MARK"
    GAK_PATH_PREFIX=""
    eval "$extra"
    if [[ -n "$GAK_PATH_PREFIX" ]]; then export PATH="$GAK_PATH_PREFIX:$PATH"; fi
    rc=0; "$GAK_SH" "$d/bin/soleur-doppler-download" "$d/envfile" || rc=$?
    printf '%s\n' "$rc" > "$d/rc"
    if [[ "$rc" == 0 ]]; then
      cp "$d/envfile" "$d/envfile.soleur-web-platform"
      printf 'run:soleur-web-platform\n' >> "$d/gak.log"
      if [[ "$(grep -c '^systemd-run ' "$d/gak.log")" == 1 ]]; then
        "$GAK_SH" "$(sed -n 's/^systemd-run .* //p' "$d/gak.log")" || true
      fi
    fi
  ) > "$d/out.txt" 2>&1
}

# --- readers -------------------------------------------------------------------------------------
_gak_st() { jq -r --arg f "$2" '.[$f] // "<absent>"' "$1/ci-deploy.state" 2>/dev/null || echo "<nostate>"; }
_gak_keys() { grep -c '^GITHUB_APP_PRIVATE_KEY=' "$1/envfile.$2" 2>/dev/null || true; }
_gak_keyval() { sed -n 's/^GITHUB_APP_PRIVATE_KEY=//p' "$1/envfile.$2" 2>/dev/null | head -1; }
_gak_appcalls() { grep -c '^project=soleur-github-app ' "$1/calls.log" 2>/dev/null || true; }
_gak_appcalls_tok() { grep -cxF "project=soleur-github-app config=prd token=$GAK_TOKEN" "$1/calls.log" 2>/dev/null || true; }
_gak_sentry() { jq -rs --arg f "$2" '[.[] | select(.tags.op=="github-app-key")] | map(if $f == "level" then .level elif $f == "detail" then .extra.detail else .tags.classification end) | join(",")' "$1/sentry.txt" 2>/dev/null; }
_gak_line() { grep -n -m1 -xF "$2" "$1/gak.log" 2>/dev/null | cut -d: -f1; }
_gak_emits() { cut -d' ' -f1,2 "$1/emits.txt" 2>/dev/null | tr '\n' ',' | sed 's/,$//'; }
# _gak_env_intact <dir> <container> <prd-fixture>: every NON-key line of the prd env reached the
# container in order, no GITHUB_APP_PRIVATE_KEY_* line did, and exactly one key line is present
# (test-design F1/F4: an overlay that drops the prd env, or smuggles the _RETIRED key, is RED).
_gak_env_intact() {
  local f="$1/envfile.$2"
  [[ -f "$f" ]] || { GAK_WHY="$2: no env-file snapshot"; return 1; }
  if ! diff -q <(grep -v '^GITHUB_APP_PRIVATE_KEY=' "$3" | grep -v '^$') <(grep -v '^GITHUB_APP_PRIVATE_KEY=' "$f" | grep -v '^$') >/dev/null; then
    GAK_WHY="$2: the non-key prd lines did not survive the overlay intact"; return 1
  fi
  if grep -q '^GITHUB_APP_PRIVATE_KEY_' "$f"; then GAK_WHY="$2: a GITHUB_APP_PRIVATE_KEY_* line reached the container"; return 1; fi
  [[ "$(_gak_keys "$1" "$2")" == 1 ]] || { GAK_WHY="$2: $(_gak_keys "$1" "$2") key lines"; return 1; }
}
# _gak_no_token_leak <dir>: the app read token (raw or base64) and the isolated key's body appear in
# no env-file (token only), no child env/argv the mocks saw, and no log, Sentry, state or detail sink.
_gak_no_token_leak() {
  local f
  if grep -qF "$GAK_TOKEN" "$1"/envfile.* 2>/dev/null; then GAK_WHY="the app read token reached an env-file"; return 1; fi
  if grep -qE '(env_token|token|key_argv)=1' "$1/gak.log" 2>/dev/null; then
    GAK_WHY="the app read token (or the key, on the host argv) reached a child: $(grep -E '(env_token|token|key_argv)=1' "$1/gak.log" | head -1 | cut -c1-80)"; return 1
  fi
  for f in "$1/logger.txt" "$1/sentry.txt" "$1/out.txt" "$1/emits.txt" "$1/ci-deploy.state" "$1/gak.state" "$1"/detail/*; do
    [[ -f "$f" ]] || continue
    if grep -qF -e "$GAK_TOKEN" -e "$GAK_TOKEN_B64" -e "$GAK_ISO_MARK" -e "$GAK_PRD_MARK" "$f" 2>/dev/null; then
      GAK_WHY="a token/key byte reached ${f##*/}"; return 1
    fi
  done
  return 0
}
_gak_promoted() {  # predicate: 0 = promoted
  if [[ "$(cat "$1/rc")" == 0 && "$(_gak_st "$1" reason)" == ok ]] && grep -q '^run:soleur-web-platform ' "$1/gak.log"; then return 0; fi
  return 1
}
_gak_refused() {  # <dir> <reason>: predicate — refused with <reason>; production never started
  if [[ "$(cat "$1/rc")" != 0 && "$(_gak_st "$1" reason)" == "$2" ]] && ! grep -q '^run:soleur-web-platform ' "$1/gak.log"; then return 0; fi
  return 1
}
_gak_probe_in_canary_before_swap() {
  local c p s
  c="$(_gak_line "$1" 'run:soleur-web-platform-canary env_token=0')"
  p="$(grep -n -m1 '^probe:soleur-web-platform-canary ' "$1/gak.log" | cut -d: -f1 || true)"
  s="$(grep -n -m1 '^run:soleur-web-platform ' "$1/gak.log" | cut -d: -f1 || true)"
  # A predicate, not an `if`: guard-vacuity-floor reads any `if [[ … -lt … ]]` naming a counter
  # (`-n` matches the counter `n`) as an anti-vacuity floor, and this ordering check is not one.
  [[ -n "$c" && -n "$p" && -n "$s" && "$c" -lt "$p" && "$p" -lt "$s" ]] || return 1
  ! grep -q '^probe:soleur-web-platform ' "$1/gak.log"
}
_gak_record() { cat "$1/verified-ref" 2>/dev/null || echo "<absent>"; }
# The boot launch: exactly one systemd-run, of the check, under a per-boot unique unit name.
_gak_launched() {
  local l
  l="$(grep '^systemd-run ' "$1/gak.log" 2>/dev/null)" || l=""
  [[ "$(printf '%s\n' "$l" | grep -c .)" == 1 ]] || { GAK_WHY="systemd-run launches: $(printf '%s\n' "$l" | grep -c .)"; return 1; }
  [[ "$l" == *" $1/bin/soleur-github-app-key-check" ]] || { GAK_WHY="launched [$l]"; return 1; }
  [[ "$l" =~ --unit=soleur-github-app-key-check-[0-9a-f]+-[0-9]+\  ]] || { GAK_WHY="unit name is not per-boot unique: [$l]"; return 1; }
}

# --- per-scenario property checks: <site> <dir> → 0 when the property holds; GAK_WHY otherwise ---
_gak_chk_iso() {  # token present, both projects hold keys, verified image, probe ok (7.p2 and most rows' base)
  local s="$1" d="$2" c
  if [[ "$s" == ci ]]; then
    _gak_promoted "$d" || { GAK_WHY="not promoted (rc=$(cat "$d/rc") reason=$(_gak_st "$d" reason))"; return 1; }
    [[ "$(_gak_st "$d" github_app_key_source)/$(_gak_st "$d" github_app_key_fetch)/$(_gak_st "$d" github_app_key_probe)" == isolated/ok/ok ]] \
      || { GAK_WHY="state $(_gak_st "$d" github_app_key_source)/$(_gak_st "$d" github_app_key_fetch)/$(_gak_st "$d" github_app_key_probe)"; return 1; }
    for c in soleur-web-platform-canary soleur-web-platform; do
      [[ "$(_gak_keyval "$d" "$c")" == "$GAK_ISO_KEY" ]] || { GAK_WHY="$c env-file: isolated=no"; return 1; }
      _gak_env_intact "$d" "$c" "$GAK_FIX/prd.env" || return 1
    done
    _gak_probe_in_canary_before_swap "$d" || { GAK_WHY="probe not in the canary between its run and the swap: $(tr '\n' ' ' < "$d/gak.log")"; return 1; }
    grep -q '^probe:soleur-web-platform-canary .* isolated=1$' "$d/gak.log" || { GAK_WHY="the probe exec is not the env -i form"; return 1; }
    [[ -z "$(_gak_sentry "$d" cls)" ]] || { GAK_WHY="unexpected Sentry events: $(_gak_sentry "$d" cls)"; return 1; }
    [[ "$(_gak_record "$d")" == "$GAK_CI_VERIFIED" ]] || { GAK_WHY="verified-ref record [$(_gak_record "$d")] (want the verified digest)"; return 1; }
  else
    [[ "$(cat "$d/rc")" == 0 ]] || { GAK_WHY="helper rc=$(cat "$d/rc")"; return 1; }
    [[ "$(_gak_keyval "$d" soleur-web-platform)" == "$GAK_ISO_KEY" ]] || { GAK_WHY="env-file at docker run: isolated=no"; return 1; }
    _gak_env_intact "$d" soleur-web-platform "$GAK_FIX/prd.env" || return 1
    [[ "$(cat "$d/gak.state" 2>/dev/null)" == "source=isolated fetch=ok present=1 vref=match" ]] || { GAK_WHY="state [$(cat "$d/gak.state" 2>/dev/null)]"; return 1; }
    _gak_launched "$d" || return 1
    [[ "$(_gak_emits "$d")" == "github_app_key_ok info" ]] || { GAK_WHY="emits [$(_gak_emits "$d")]"; return 1; }
    grep -qF 'source=isolated fetch=ok present=1 vref=match probe=ok rc=0 up=1' "$d/emits.txt" || { GAK_WHY="detail [$(cat "$d/emits.txt")]"; return 1; }
    grep -q '^probe:soleur-web-platform .* isolated=1$' "$d/gak.log" || { GAK_WHY="the probe exec is not the env -i form"; return 1; }
  fi
  [[ "$(_gak_appcalls "$d")" == "${GAK_WANT_APPCALLS:-1}" && "$(_gak_appcalls_tok "$d")" == "${GAK_WANT_APPCALLS:-1}" ]] \
    || { GAK_WHY="app-project calls=$(_gak_appcalls "$d") with the app token=$(_gak_appcalls_tok "$d") (want ${GAK_WANT_APPCALLS:-1})"; return 1; }
  _gak_no_token_leak "$d" || return 1
  return 0
}
_gak_chk_prd() {  # token absent: prd key, no isolated call, no Sentry; boot reports ok_no_token at info (7.p1)
  local s="$1" d="$2"
  if [[ "$s" == ci ]]; then
    _gak_promoted "$d" && [[ "$(_gak_st "$d" github_app_key_source)/$(_gak_st "$d" github_app_key_fetch)" == prd/no_token ]] \
      && [[ "$(_gak_keyval "$d" soleur-web-platform)" == "$GAK_PRD_KEY" && -z "$(_gak_sentry "$d" cls)" ]] \
      || { GAK_WHY="rc=$(cat "$d/rc") state=$(_gak_st "$d" github_app_key_source)/$(_gak_st "$d" github_app_key_fetch) sentry=[$(_gak_sentry "$d" cls)]"; return 1; }
  else
    [[ "$(cat "$d/gak.state" 2>/dev/null)" == "source=prd fetch=no_token present=1 vref=match" && "$(_gak_emits "$d")" == "github_app_key_ok_no_token info" \
       && "$(_gak_keyval "$d" soleur-web-platform)" == "$GAK_PRD_KEY" ]] \
      || { GAK_WHY="state [$(cat "$d/gak.state" 2>/dev/null)] emits [$(_gak_emits "$d")]"; return 1; }
  fi
  _gak_env_intact "$d" soleur-web-platform "$GAK_FIX/prd.env" || return 1
  [[ "$(_gak_appcalls "$d")" == 0 ]] || { GAK_WHY="isolated project fetched with no token"; return 1; }
}
_gak_chk_transport() {  # probe could not reach GitHub → promote/serve, loudly (7.p3)
  if [[ "$1" == ci ]]; then
    _gak_promoted "$2" && [[ "$(_gak_st "$2" github_app_key_probe)" == transport && "$(_gak_sentry "$2" cls)" == probe_transport && "$(_gak_sentry "$2" level)" == warning ]] \
      || { GAK_WHY="rc=$(cat "$2/rc") probe=$(_gak_st "$2" github_app_key_probe) sentry=[$(_gak_sentry "$2" cls)/$(_gak_sentry "$2" level)]"; return 1; }
  else
    [[ "$(_gak_emits "$2")" == "github_app_key_transport warning" ]] || { GAK_WHY="emits [$(_gak_emits "$2")]"; return 1; }
  fi
}
_gak_chk_absent() {  # an image without the probe (rc 127) → promote, but at WARNING both sites (7.p4, 7.a1)
  if [[ "$1" == ci ]]; then
    _gak_promoted "$2" && [[ "$(_gak_st "$2" github_app_key_probe)" == absent ]] && grep -q 'GITHUB_APP_KEY: class=probe_absent level=warning' "$2/logger.txt" \
      && [[ "$(_gak_sentry "$2" cls)" == probe_absent && "$(_gak_sentry "$2" level)" == warning ]] \
      || { GAK_WHY="rc=$(cat "$2/rc") probe=$(_gak_st "$2" github_app_key_probe) sentry=[$(_gak_sentry "$2" cls)/$(_gak_sentry "$2" level)]"; return 1; }
  else
    [[ "$(_gak_emits "$2")" == "github_app_key_probe_absent warning" ]] || { GAK_WHY="emits [$(_gak_emits "$2")]"; return 1; }
  fi
}
_gak_chk_fetchfail() {  # token present, isolated fetch fails/answers wrong → degrade to prd, loudly, no stderr (7.p5, 7.2d)
  local f
  if [[ "$1" == ci ]]; then
    _gak_promoted "$2" && [[ "$(_gak_st "$2" github_app_key_source)/$(_gak_st "$2" github_app_key_fetch)" == prd/failed \
      && "$(_gak_keyval "$2" soleur-web-platform)" == "$GAK_PRD_KEY" && "$(_gak_sentry "$2" cls)" == fetch_failed && "$(_gak_sentry "$2" level)" == error ]] \
      || { GAK_WHY="rc=$(cat "$2/rc") state=$(_gak_st "$2" github_app_key_source)/$(_gak_st "$2" github_app_key_fetch) sentry=[$(_gak_sentry "$2" cls)]"; return 1; }
  else
    [[ "$(cat "$2/gak.state" 2>/dev/null)" == "source=prd fetch=failed present=1 vref=match" && "$(_gak_emits "$2")" == "github_app_key_ok_fallback warning" \
       && "$(_gak_keyval "$2" soleur-web-platform)" == "$GAK_PRD_KEY" ]] \
      || { GAK_WHY="state [$(cat "$2/gak.state" 2>/dev/null)] emits [$(_gak_emits "$2")]"; return 1; }
  fi
  _gak_env_intact "$2" soleur-web-platform "$GAK_FIX/prd.env" || return 1
  for f in logger.txt sentry.txt out.txt emits.txt; do
    if grep -qF "$GAK_STDERR_CANARY" "$2/$f" 2>/dev/null; then GAK_WHY="Doppler stderr reached $f"; return 1; fi
  done
}
_gak_chk_flaky() {  # the isolated fetch fails once, then answers → the retry keeps the isolated key (7.r1)
  local rc=0
  GAK_WANT_APPCALLS=2 _gak_chk_iso "$@" || rc=1
  (( rc == 0 )) || return 1
  if [[ "$1" == ci ]]; then grep -q 'GITHUB_APP_KEY: class=ok level=info len=[0-9]* attempts=2' "$2/logger.txt" || { GAK_WHY="no attempts=2 ok line"; return 1; }
  else grep -q 'GITHUB_APP_KEY_BOOT: class=ok level=info len=[0-9]* attempts=2' "$2/logger.txt" || { GAK_WHY="no attempts=2 ok line"; return 1; }; fi
}
_gak_chk_missing() {  # no usable key in the env → refuse (ci) / stage missing at error (boot) (7.3, 7.4)
  if [[ "$1" == ci ]]; then
    _gak_refused "$2" canary_github_app_key_missing && [[ "$(_gak_st "$2" github_app_key_probe)" == missing ]] \
      || { GAK_WHY="rc=$(cat "$2/rc") reason=$(_gak_st "$2" reason)"; return 1; }
  else
    [[ "$(_gak_emits "$2")" == "github_app_key_missing error" ]] || { GAK_WHY="emits [$(_gak_emits "$2")]"; return 1; }
  fi
}
_gak_chk_rejected() {  # the probe's rejected verdict (reason http_401) → refuse / stage rejected at error (7.9, 7.10)
  if [[ "$1" == ci ]]; then
    _gak_refused "$2" canary_github_app_key_rejected && [[ "$(_gak_sentry "$2" cls)" == probe_rejected ]] \
      && [[ "$(_gak_st "$2" github_app_key_probe_reason)" == http_401 && "$(_gak_sentry "$2" detail)" == *" reason=http_401" ]] \
      || { GAK_WHY="rc=$(cat "$2/rc") reason=$(_gak_st "$2" reason) probe_reason=$(_gak_st "$2" github_app_key_probe_reason)"; return 1; }
  else
    [[ "$(_gak_emits "$2")" == "github_app_key_rejected error" ]] && grep -q ' reason=http_401 ' "$2/emits.txt" \
      || { GAK_WHY="emits [$(_gak_emits "$2")] detail [$(cat "$2/emits.txt")]"; return 1; }
  fi
}
_gak_chk_noverdict() {  # probe exits 1 with no verdict line → rejected/no_verdict (ci) / exec_failed (boot) (7.12)
  if [[ "$1" == ci ]]; then
    _gak_refused "$2" canary_github_app_key_rejected && [[ "$(_gak_st "$2" github_app_key_probe_reason)" == no_verdict ]] \
      || { GAK_WHY="rc=$(cat "$2/rc") reason=$(_gak_st "$2" reason)"; return 1; }
  else
    [[ "$(_gak_emits "$2")" == "github_app_key_exec_failed error" ]] || { GAK_WHY="emits [$(_gak_emits "$2")]"; return 1; }
  fi
}
# token present, image NOT verified → no isolated fetch, prd key, loud (7.14, 7.14b, 7.b*, 7.c*, 7.e1).
# <want-vref> (boot only): the verified-ref verdict the state must carry.
_gak_unverified_core() {
  if [[ "$1" == ci ]]; then
    _gak_promoted "$2" && [[ "$(_gak_st "$2" github_app_key_fetch)" == unverified_image && "$(_gak_sentry "$2" cls)" == unverified_image ]] \
      || { GAK_WHY="rc=$(cat "$2/rc") fetch=$(_gak_st "$2" github_app_key_fetch) sentry=[$(_gak_sentry "$2" cls)]"; return 1; }
    [[ "$(_gak_record "$2")" == "<absent>" ]] || { GAK_WHY="an unverified image was recorded as verified: [$(_gak_record "$2")]"; return 1; }
  else
    [[ "$(cat "$2/gak.state" 2>/dev/null)" == "source=prd fetch=unverified_image present=1 vref=$3" && "$(_gak_emits "$2")" == "github_app_key_ok_fallback warning" ]] \
      || { GAK_WHY="state [$(cat "$2/gak.state" 2>/dev/null)] emits [$(_gak_emits "$2")]"; return 1; }
  fi
  [[ "$(_gak_appcalls "$2")" == 0 && "$(_gak_keyval "$2" soleur-web-platform)" == "$GAK_PRD_KEY" ]] \
    || { GAK_WHY="app-project calls=$(_gak_appcalls "$2"); the unverified image received the isolated key"; return 1; }
}
_gak_chk_unverified() { _gak_unverified_core "$1" "$2" mismatch; }
_gak_chk_norec() { _gak_unverified_core "$1" "$2" absent; }
_gak_chk_recmismatch() { _gak_unverified_core "$1" "$2" mismatch; }
_gak_chk_tagref() { _gak_unverified_core "$1" "$2" match; }  # the record matches, but the ref is no digest
_gak_chk_sig() {  # a signature from a non-main ref / another repo → WARN fail-open, no key (7.b*)
  _gak_unverified_core "$1" "$2" mismatch || return 1
  grep -q 'IMAGE_VERIFY_FAIL: result=wrong_identity' "$2/logger.txt" || { GAK_WHY="the verify failure is not classified wrong_identity"; return 1; }
}
_gak_chk_cache() {  # the local-cache reload arm (#6512) → no key for a never-re-verified image (7.e1)
  _gak_unverified_core "$1" "$2" mismatch || return 1
  grep -q 'reused_local_reload' "$2/sentry.txt" || { GAK_WHY="the local-cache arm did not fire"; return 1; }
}
_gak_chk_hijack() {  # a runtime-hijack class in prd → refuse before any KEY-CARRYING container (7.15*; the
  # pre-overlay `run:soleur-plugin-seed` is the sanctioned #8743 seed — it holds no key, so it is the ONE
  # tolerated run line and must itself read env_token=0)
  if [[ "$1" == ci ]]; then
    [[ "$(cat "$2/rc")" != 0 && "$(_gak_st "$2" reason)" == github_app_key_env_hijack && "$(_gak_st "$2" github_app_key_fetch)" == env_hijack ]] \
      && ! grep -vqxF 'run:soleur-plugin-seed env_token=0' < <(grep '^run:' "$2/gak.log") \
      || { GAK_WHY="rc=$(cat "$2/rc") reason=$(_gak_st "$2" reason) runs=$(grep -c '^run:' "$2/gak.log")"; return 1; }
  else
    [[ "$(cat "$2/rc")" == 72 ]] && grep -qF 'cond=github_app_key_env_hijack attempt=1/1' "$2/detail/doppler_download" 2>/dev/null \
      && [[ ! -e "$2/envfile.soleur-web-platform" ]] || { GAK_WHY="helper rc=$(cat "$2/rc") detail=[$(cat "$2/detail/doppler_download" 2>/dev/null)]"; return 1; }
  fi
  [[ "$(_gak_appcalls "$2")" == 0 ]] || { GAK_WHY="isolated project fetched for a hijacked env"; return 1; }
}
_gak_chk_mergefail() {  # the atomic rename fails → abort (ci refuses, boot exits 72), env-file untouched (7.m*; the
  # pre-overlay `run:soleur-plugin-seed` is the sanctioned #8743 seed — tolerated, env_token=0, see _gak_chk_hijack)
  if [[ "$1" == ci ]]; then
    [[ "$(cat "$2/rc")" != 0 && "$(_gak_st "$2" reason)" == github_app_key_merge_failed && "$(_gak_st "$2" github_app_key_fetch)" == merge_failed ]] \
      && ! grep -vqxF 'run:soleur-plugin-seed env_token=0' < <(grep '^run:' "$2/gak.log") \
      || { GAK_WHY="rc=$(cat "$2/rc") reason=$(_gak_st "$2" reason) runs=$(grep -c '^run:' "$2/gak.log")"; return 1; }
  else
    [[ "$(cat "$2/rc")" == 72 ]] && grep -qF 'cond=github_app_key_merge_failed' "$2/detail/doppler_download" 2>/dev/null \
      && [[ ! -e "$2/envfile.soleur-web-platform" ]] || { GAK_WHY="helper rc=$(cat "$2/rc")"; return 1; }
    cmp -s "$2/envfile" "$GAK_FIX/prd.env" || { GAK_WHY="the env-file was modified in place by a failed merge"; return 1; }
    if compgen -G "$2/envfile.gak.*" >/dev/null; then GAK_WHY="the merge temp file was left behind"; return 1; fi
  fi
}
_gak_chk_launchfail() {  # systemd-run cannot launch the check → exec_failed at error, synchronously (7.l1)
  [[ "$(cat "$2/rc")" == 0 && "$(_gak_emits "$2")" == "github_app_key_exec_failed error" ]] && grep -qF 'launch=failed' "$2/emits.txt" \
    || { GAK_WHY="rc=$(cat "$2/rc") emits [$(_gak_emits "$2")]"; return 1; }
}
_gak_chk_planted() {  # a planted `node` answers ok, but the env -i probe says rejected → refused (7.16)
  _gak_chk_rejected "$@"
}
_gak_chk_inherit() {  # inherited GITHUB_APP_KEY_* values never reach state on an abort before the overlay (7.s2)
  [[ "$(cat "$2/rc")" != 0 && "$(_gak_st "$2" reason)" == cosign_verify_failed ]] \
    && [[ "$(jq -r 'has("github_app_key_fetch") or has("github_app_key_source") or has("github_app_key_probe")' "$2/ci-deploy.state" 2>/dev/null)" == false ]] \
    || { GAK_WHY="rc=$(cat "$2/rc") reason=$(_gak_st "$2" reason) fetch=$(_gak_st "$2" github_app_key_fetch)"; return 1; }
}
_gak_chk_twice() { _gak_chk_iso "$@"; }  # prd holds the key line twice (7.1b)

# Scenario table: <token> <prd-body> <extra-env> (boot extra is the same unless GAK_BOOTX_<scn> is set).
declare -A GAK_SCN=(
  [iso]="yes|$GAK_FIX/prd.env|"
  [prd]="no|$GAK_FIX/prd.env|"
  [transport]="yes|$GAK_FIX/prd.env|export MOCK_GAK_PROBE_OUT=\$'github_app_key_probe=transport\\n'"
  [absent]="yes|$GAK_FIX/prd.env|export MOCK_GAK_PROBE_OUT='' MOCK_GAK_PROBE_RC=127"
  [fetchfail]="yes|$GAK_FIX/prd.env|export MOCK_GAK_APP_FAIL=1"
  [appempty]="yes|$GAK_FIX/prd.env|export MOCK_GAK_APP_BODY=$GAK_FIX/app-empty.env"
  [flaky]="yes|$GAK_FIX/prd.env|printf 1 > \"\$MOCK_GAK_LOG.failfirst\"; export MOCK_GAK_APP_FAIL_FIRST=\"\$MOCK_GAK_LOG.failfirst\""
  [missing]="yes|$GAK_FIX/prd-nokey.env|export MOCK_GAK_APP_FAIL=1"
  [evicted]="no|$GAK_FIX/prd-evicted.env|"
  [rejected]="yes|$GAK_FIX/prd.env|export MOCK_GAK_PROBE_OUT=\$'github_app_key_probe=rejected reason=http_401\\n' MOCK_GAK_PROBE_RC=1"
  [planted]="yes|$GAK_FIX/prd.env|export MOCK_GAK_PROBE_OUT=\$'github_app_key_probe=rejected reason=http_401\\n' MOCK_GAK_PROBE_RC=1 MOCK_GAK_PLANTED_NODE=1"
  [noverdict]="yes|$GAK_FIX/prd.env|export MOCK_GAK_PROBE_OUT='' MOCK_GAK_PROBE_RC=1"
  # #6129: ENFORCE is the default, so an unverified or wrongly-signed image never reaches the key
  # handoff at all. These five scenarios test the WARN fail-open override, where the image DOES
  # run, and so must pin IMAGE_VERIFY_MODE=warn explicitly.
  [unverified]="yes|$GAK_FIX/prd.env|export IMAGE_VERIFY_MODE=warn MOCK_INSPECT_NO_DIGEST=1"
  [cosignfail]="yes|$GAK_FIX/prd.env|export IMAGE_VERIFY_MODE=warn MOCK_COSIGN_VERIFY_FAIL=1"
  [sigtag]="yes|$GAK_FIX/prd.env|export IMAGE_VERIFY_MODE=warn MOCK_COSIGN_SAN_REF=refs/tags/v9.9.9 MOCK_COSIGN_WF_REF=refs/tags/v9.9.9"
  [sigbranch]="yes|$GAK_FIX/prd.env|export IMAGE_VERIFY_MODE=warn MOCK_COSIGN_WF_REF=refs/heads/feat-branch"
  [sigfork]="yes|$GAK_FIX/prd.env|export IMAGE_VERIFY_MODE=warn MOCK_COSIGN_WF_REPO=evil-fork/soleur"
  [cache]="yes|$GAK_FIX/prd.env|export MOCK_ZOT_PULL_FAIL=1 MOCK_RUNNING_IMAGE_ID=sha256:$(printf '6%.0s' {1..64}) MOCK_RUNNING_IMAGE_TAG=v1.0.0"
  [norec]="yes|$GAK_FIX/prd.env|rm -f \"\$SOLEUR_GAK_VERIFIED_REF_FILE\""
  [tagref]="yes|$GAK_FIX/prd.env|printf '%s' 'ghcr.io/jikig-ai/soleur-web-platform:v1.0.0' > \"\$SOLEUR_IMAGE_REF_FILE\"; printf '%s\\n' 'ghcr.io/jikig-ai/soleur-web-platform:v1.0.0' > \"\$SOLEUR_GAK_VERIFIED_REF_FILE\""
  [recmismatch]="yes|$GAK_FIX/prd.env|printf '%s\\n' '10.0.1.30:5000/jikig-ai/soleur-web-platform@sha256:$(printf 'f%.0s' {1..64})' > \"\$SOLEUR_GAK_VERIFIED_REF_FILE\""
  [mergefail]="yes|$GAK_FIX/prd.env|GAK_PATH_PREFIX=$GAK_FIX/mvfail"
  [launchfail]="yes|$GAK_FIX/prd.env|export MOCK_SYSTEMD_RUN_FAIL=1"
  [inherit]="yes|$GAK_FIX/prd.env|export GITHUB_APP_KEY_FETCH=ok GITHUB_APP_KEY_SOURCE=isolated GITHUB_APP_KEY_PROBE=ok MOCK_COSIGN_VERIFY_FAIL=1 IMAGE_VERIFY_MODE=enforce"
  [hijack_bare]="yes|$GAK_FIX/prd-hijack-bare.env|"
  [hijack_ws]="yes|$GAK_FIX/prd-hijack-ws.env|"
  [twice]="yes|$GAK_FIX/prd-twice.env|"
)
declare -A GAK_CHK=([iso]=_gak_chk_iso [prd]=_gak_chk_prd [transport]=_gak_chk_transport [absent]=_gak_chk_absent
  [fetchfail]=_gak_chk_fetchfail [appempty]=_gak_chk_fetchfail [flaky]=_gak_chk_flaky
  [missing]=_gak_chk_missing [evicted]=_gak_chk_missing [rejected]=_gak_chk_rejected [planted]=_gak_chk_planted
  [noverdict]=_gak_chk_noverdict [unverified]=_gak_chk_unverified [cosignfail]=_gak_chk_unverified
  [sigtag]=_gak_chk_sig [sigbranch]=_gak_chk_sig [sigfork]=_gak_chk_sig [cache]=_gak_chk_cache
  [norec]=_gak_chk_norec [recmismatch]=_gak_chk_recmismatch [tagref]=_gak_chk_tagref [mergefail]=_gak_chk_mergefail
  [launchfail]=_gak_chk_launchfail [inherit]=_gak_chk_inherit
  [hijack_bare]=_gak_chk_hijack [hijack_ws]=_gak_chk_hijack [twice]=_gak_chk_twice)
for _hc in "${GAK_HIJACK_CLASSES[@]}"; do
  IFS='|' read -r _hid _ _ <<<"$_hc"
  GAK_SCN[hijack_$_hid]="yes|$GAK_FIX/prd-hijack-$_hid.env|"
  GAK_CHK[hijack_$_hid]=_gak_chk_hijack
done
# The boot path's unverified arm is a ref file that is not a digest (the boot has no cosign step).
declare -A GAK_BOOTX=([unverified]="printf '%s' 'ghcr.io/jikig-ai/soleur-web-platform:v1.0.0' > \"\$SOLEUR_IMAGE_REF_FILE\"")
GAK_SITES_EXERCISED=""

# gak_eval <site> <scenario> <script-or-bootstrap> → 0 the scenario's property holds; 1 the
# property check failed (GAK_WHY names it); 2 the run CRASHED or failed for an unrelated reason
# (a shell error, reason=unhandled, a canary health/login/dashboard failure) — never a kill (F11).
gak_eval() {
  local site="$1" scn="$2" file="$3" d tok body extra rc=0 r
  IFS='|' read -r tok body extra <<<"${GAK_SCN[$scn]}"
  d="$(mktemp -d)"
  if [[ "$site" == ci ]]; then
    gak_run_ci "$d" "$tok" "$body" "$file" "$extra"
  else
    gak_run_boot "$d" "$tok" "$body" "$file" "$extra${GAK_BOOTX[$scn]:+; ${GAK_BOOTX[$scn]}}"
  fi
  [[ " $GAK_SITES_EXERCISED " == *" $site "* ]] || GAK_SITES_EXERCISED="$GAK_SITES_EXERCISED $site"
  GAK_WHY=""
  "${GAK_CHK[$scn]}" "$site" "$d" || rc=1
  if (( rc == 1 )); then
    r="$(_gak_st "$d" reason)"
    if grep -qE 'unbound variable|parameter not set|[Ss]yntax error|command not found|: not found' "$d/out.txt" 2>/dev/null \
      || [[ "$site" == ci && "$r" =~ ^(unhandled|canary_health_failed|canary_login_failed|canary_dashboard_5xx|canary_error_boundary|image_pull_failed|doppler_fetch_failed)$ ]]; then
      GAK_WHY="CRASH/unrelated (reason=$r; $(grep -m1 -E 'unbound variable|parameter not set|[Ss]yntax error|command not found|: not found' "$d/out.txt" 2>/dev/null | cut -c1-100)) — $GAK_WHY"
      rc=2
    fi
  fi
  rm -rf "$d"
  return "$rc"
}

# Pristine controls, run once per (site, scenario) and reused by every row.
declare -A GAK_CTRL=()
gak_ctrl() {  # <site> <scn>
  local k="$1/$2" f
  if [[ -z "${GAK_CTRL[$k]:-}" ]]; then
    if [[ "$1" == ci ]]; then f="$DEPLOY_SCRIPT"; else f="$GAK_BOOT"; fi
    if gak_eval "$1" "$2" "$f"; then GAK_CTRL[$k]=green; else GAK_CTRL[$k]="RED($GAK_WHY)"; fi
  fi
  [[ "${GAK_CTRL[$k]}" == green ]]
}

# _gak_row_core <scenario> <sites> <old> <new> [all] → 0 when the row is a valid KILL: <sites> is
# non-empty, and on EVERY site the mutation landed, the control is green, and the mutant failed its
# own property check (gak_eval rc 1). Sets GAK_ROW_BAD / GAK_ROW_VERDICTS. Counts nothing.
# shellcheck disable=SC2034  # GAK_ROW_RED is read through a nameref in _gak_dispatch_gaps (7.13)
declare -A GAK_ROW_DECL=() GAK_ROW_RED=()
_gak_row_core() {
  local scn="$1" sites="$2" old="$3" new="$4" all="${5:-}" site src m erc n_sites=0
  GAK_ROW_BAD=""; GAK_ROW_VERDICTS=""; GAK_ROW_WHY=""
  for site in $sites; do
    n_sites=$((n_sites + 1))
    if [[ "$site" == ci ]]; then src="$DEPLOY_SCRIPT"; else src="$GAK_BOOT"; fi
    m="$(mktemp)"; gak_mut "$src" "$m" "$old" "$new" "$all"
    if cmp -s "$src" "$m"; then GAK_ROW_BAD="$GAK_ROW_BAD [$site: mutation did NOT land — anchor drifted, row would measure the pristine file]"; rm -f "$m"; continue; fi
    gak_ctrl "$site" "$scn" || GAK_ROW_BAD="$GAK_ROW_BAD [$site: unmutated control is not green: ${GAK_CTRL[$site/$scn]}]"
    erc=0; gak_eval "$site" "$scn" "$m" || erc=$?
    case "$erc" in
      0) GAK_ROW_BAD="$GAK_ROW_BAD [$site: mutant stayed GREEN]" ;;
      1) GAK_ROW_VERDICTS="$GAK_ROW_VERDICTS $site=RED"; GAK_ROW_WHY="$GAK_ROW_WHY [$site: ${GAK_WHY:0:90}]" ;;
      *) GAK_ROW_BAD="$GAK_ROW_BAD [$site: $GAK_WHY]" ;;
    esac
    rm -f "$m"
  done
  (( n_sites > 0 )) || GAK_ROW_BAD="$GAK_ROW_BAD [no site declared — nothing was measured]"
  for site in $sites; do
    [[ " $GAK_ROW_VERDICTS " == *" $site=RED "* ]] || GAK_ROW_BAD="$GAK_ROW_BAD [$site: no RED verdict]"
  done
  [[ -z "$GAK_ROW_BAD" ]]
}
# gak_row <id> <label> <scenario> <sites> <old> <new> [all]: one counted mutation row. The same
# literal edit is applied to each site's file (the shared block is byte-identical, so a block
# mutation lands in both); a site-specific edit names one site.
gak_row() {
  local id="$1" label="$2"
  TOTAL=$((TOTAL + 1))
  # A repeated id would overwrite the first entry, and row 7.13 would then read one row where two ran.
  [[ -z "${GAK_ROW_DECL[$id]+x}" ]] || { FAIL=$((FAIL + 1)); echo "  FAIL: $id $label — this row id is already used"; return 0; }
  GAK_ROW_DECL[$id]="$4"
  if _gak_row_core "$3" "$4" "$5" "$6" "${7:-}"; then
    GAK_ROW_RED[$id]="$GAK_ROW_VERDICTS"
    PASS=$((PASS + 1)); echo "  PASS: $id $label — mutant${GAK_ROW_VERDICTS}, control green; killed by:${GAK_ROW_WHY}"
  else
    GAK_ROW_RED[$id]="$GAK_ROW_VERDICTS"
    FAIL=$((FAIL + 1)); echo "  FAIL: $id $label —$GAK_ROW_BAD"
  fi
}
# gak_must_pass <id> <label> <scenario> <sites>
gak_must_pass() {
  local id="$1" label="$2" scn="$3" sites="$4" site bad=""
  TOTAL=$((TOTAL + 1))
  [[ -n "$sites" ]] || bad=" [no site declared]"
  for site in $sites; do gak_ctrl "$site" "$scn" || bad="$bad [$site: ${GAK_CTRL[$site/$scn]}]"; done
  if [[ -z "$bad" ]]; then PASS=$((PASS + 1)); echo "  PASS: $id $label (PASS on: $sites)"
  else FAIL=$((FAIL + 1)); echo "  FAIL: $id $label —$bad"; fi
}

GAK_BOTH="ci boot"

# The refusal rows, one per class given. Two suites share the classes: fragment 11 runs the first GAK_HIJACK_CUT, fragment 21 the
# others, so a class added to the list always runs in one of them. A new class adds one row, to the refusal-edges suite only.
# shellcheck disable=SC2034  # read by fragments 11 and 21
GAK_HIJACK_CUT=14
gak_hijack_rows() {  # <class line>...
  local _hc _hid _hline _halt _hsep
  for _hc in "$@"; do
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
}
