#!/usr/bin/env bash
# Regression guard for #6595: verify-tunnel-ingress-origin.sh must resolve its
# infra dir from its OWN location (absolute, CWD-independent), NOT by `cd`-ing a
# possibly-relative $INFRA_DIR env var.
#
# The post-merge apply of PR #6595 died here:
#   verify-tunnel-ingress-origin.sh: line 18: cd: apps/web-platform/infra: No such file or directory
# because apply-web-platform-infra.yml exports INFRA_DIR=apps/web-platform/infra
# (relative) AND runs the step with working-directory=$INFRA_DIR — so the CWD is
# ALREADY the infra dir, and `cd apps/web-platform/infra` from inside it fails.
# That failure is not cosmetic: the verify step gates the SSH-provisioned apply
# leg (`if: success()`), so it skipped the apply that delivers the fail2ban
# `ignoreip` grant and every other SSH-provisioned resource fleet-wide.
#
# This test reproduces the CI invocation exactly (CWD = infra dir, INFRA_DIR set
# to the relative value) with a stub `doppler` on PATH, and asserts the script
# gets PAST the `cd` — i.e. it reaches its first external call instead of dying
# on a path that does not exist. Hermetic: no network, no doppler, no prod.

set -euo pipefail
# Canonical copy of plugins/soleur/test/test-helpers.sh assert_fixture_dir (byte-identical, #7652).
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

echo "verify-tunnel-ingress-origin-infradir.test.sh"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
INFRA_ABS="$SCRIPT_DIR"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
TARGET="$INFRA_ABS/scripts/verify-tunnel-ingress-origin.sh"
# The relative value the workflow exports (env.INFRA_DIR at line 128).
REL_INFRA_DIR="apps/web-platform/infra"

[[ -f "$TARGET" ]] || { echo "FAIL: $TARGET not found"; exit 1; }

fails=0

# --- Stub PATH: a fake `doppler` that records it was reached, then exits. -----------
# doppler is the FIRST external command the script runs after the cd, so reaching
# it proves the cd resolved. It exits 0 with no output; the script then fails its
# own IP-regex check and exits 1 — expected, and irrelevant to this test.
STUB_DIR="$(mktemp -d)"
# MARKER lives inside the unique STUB_DIR and is created ONLY by the stub's
# `touch` below — so the `-e` check on it is the stub-hit observable. Creating
# it up front (plain `mktemp`) would make that arm vacuous: the file would
# exist whether or not the script ever reached doppler.
MARKER="$STUB_DIR/marker"
trap 'rm -rf "$STUB_DIR"' EXIT
cat >"$STUB_DIR/doppler" <<STUB
#!/usr/bin/env bash
touch "$MARKER"
exit 0
STUB
chmod +x "$STUB_DIR/doppler"

# --- Reproduce the CI invocation: CWD = absolute infra dir, INFRA_DIR = relative. ---
set +e
OUT="$(cd "$INFRA_ABS" && INFRA_DIR="$REL_INFRA_DIR" PATH="$STUB_DIR:$PATH" \
  bash "$TARGET" 2>&1)"
set -e

if printf '%s' "$OUT" | grep -ciE 'cd:.*No such file or directory' >/dev/null; then
  echo "FAIL: script died on the relative-INFRA_DIR cd — #6595 regression:"
  printf '%s\n' "$OUT" | sed 's/^/    /'
  fails=1
elif [[ ! -e "$MARKER" ]]; then
  echo "FAIL: script never reached its first external call (doppler stub not hit) — it did not get past the cd:"
  printf '%s\n' "$OUT" | sed 's/^/    /'
  fails=1
else
  echo "PASS: script resolves the infra dir absolutely and reaches its first call with CWD=infra-dir + relative INFRA_DIR"
fi

# --- Also assert the source no longer honors a relative $INFRA_DIR override. --------
# A structural belt to the behavioral test above: the resolution must not be
# `${INFRA_DIR:-...}` (which re-admits the relative env value). It must derive from
# BASH_SOURCE unconditionally.
if grep -qE 'INFRA_DIR="\$\{INFRA_DIR:-' "$TARGET"; then
  echo "FAIL: script still honors a relative \$INFRA_DIR override (\${INFRA_DIR:-...}) — the #6595 bug can recur"
  fails=1
else
  echo "PASS: infra dir is derived from BASH_SOURCE, not a relative env override"
fi

# --- Self-registration: presence under infra/ is registration since #8736, so
# what this suite pins is the CONNECTION — the legs' runner invocation. --------
INFRA_VALIDATION="$REPO_ROOT/.github/workflows/infra-validation.yml"
if [[ -f "$INFRA_VALIDATION" ]] && \
   grep -qE 'run: bash apps/web-platform/infra/run-registered-suites\.sh' "$INFRA_VALIDATION"; then
  echo "PASS: the suite runner is invoked in infra-validation.yml"
else
  echo "FAIL: the suite runner is NOT invoked in infra-validation.yml — no infra suite would run in CI (#5417 class)"
  fails=1
fi

# ─── #12937 Guard 3: the verify reads the tunnel the CNAMEs point at, and checks all three routes ─────────────────────
# Hermetic: stub doppler / terraform / curl / sleep on PATH, synthesized Cloudflare bodies, no network. The stubs log
# every curl URL so a row can assert WHICH account and tunnel the script read (behavior, not a source grep).
# The stubs read their answers with `printenv`, never a bash name indirection: test-trio-baseline-census.sh
# treats an indirection as a credential READ SHAPE, and this file only sets the deploy trio for the script.
# Resolved before any stub is on PATH; empty when absent.
REAL_TF="$(type -P terraform || true)"
G3="$(mktemp -d)"
trap 'rm -rf "$STUB_DIR" "$G3"' EXIT
mkdir -p "$G3/bin"
cat >"$G3/bin/doppler" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  # The flags carry the credentials into console (TF_VAR_*), so any other argv is refused.
  run) [[ "$*" == "run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform console" ]] || exit 64
    while [[ $# -gt 0 && "$1" != "--" ]]; do shift; done; shift; exec "$@" ;;
  secrets) val="$(printenv "STUB_DOPPLER_$3")" && [[ -n "$val" ]] || exit 1; printf '%s' "$val" ;;
  *) exit 1 ;;
esac
STUB
cat >"$G3/bin/terraform" <<'STUB'
#!/usr/bin/env bash
case "$1" in
  console)
    echo "stub console stderr" >&2   # the script must keep stderr out of the answer
    # STUB_REAL_TF: the real binary answers instead, on a synthesized root (STUB_TFROOT), with no inherited credential variable.
    if [[ -n "${STUB_REAL_TF:-}" ]]; then
      exec env -i PATH="$PATH" HOME="$HOME" CHECKPOINT_DISABLE=1 "$STUB_REAL_TF" -chdir="$STUB_TFROOT" console
    fi
    # As the real binary does (#13149): evaluate every stdin line, print only the LAST result, and answer nothing with
    # rc 1 on any line it does not know. The host key is a glob: web-hosts-generic.test.sh only lets the web-1 literals
    # shrink, and row R1 pins the key through the real binary.
    ans=""; last=""
    while IFS= read -r line || [[ -n "$line" ]]; do
      case "$line" in
        'var.web_hosts["'*'"].private_ip') ans="\"$STUB_WEB1_IP\""; last=tuple ;;
        'local.registry_endpoint') ans="\"$STUB_REG_EP\""; last=tuple ;;
        'jsonencode([var.web_hosts["'*'"].private_ip, local.registry_endpoint])') ans="\"[\\\"$STUB_WEB1_IP\\\",\\\"$STUB_REG_EP\\\"]\""; last=tuple ;;
        # (#12867 J-a) the ssh. row's origin, the jump holder's address: its own read, one expression.
        'local.jump_holder_private_ip') ans="\"$STUB_JUMP_IP\""; last=jump ;;
        # (#12868) every web host's key, private address and server id: its own read, one expression. STUB_NO_IDS: a host is missing from state.
        'jsonencode([for k, h in var.web_hosts : [k, h.private_ip, local.web_host_server_ids[k]]])') [[ -z "${STUB_NO_IDS:-}" ]] || exit 1; ans="$(jq -cn --arg k web --arg a "$STUB_WEB1_IP" '[["\($k)-1", $a, "4401"], ["\($k)-2", "10.0.1.13", "4402"]] | tojson')"; last=hosts ;;
        'jsonencode([for k, h in var.web_hosts : [k, h.private_ip, "0"]])') ans="$(jq -cn --arg k web --arg a "$STUB_WEB1_IP" '[["\($k)-1", $a, "0"], ["\($k)-2", "10.0.1.13", "0"]] | tojson')"; last=hosts ;;
        *) exit 1 ;;
      esac
    done
    # STUB_CONSOLE_RAW / STUB_JUMP_RAW, when SET (an empty value counts), replace the answer of their own read.
    if [[ "$last" == hosts ]]; then printf '%s\n' "${STUB_HOSTS_RAW-$ans}"; exit "${STUB_HOSTS_RC:-0}"; fi
    if [[ "$last" == jump ]]; then printf '%s\n' "${STUB_JUMP_RAW-$ans}"; exit "${STUB_JUMP_RC:-0}"; fi
    printf '%s\n' "${STUB_CONSOLE_RAW-$ans}"
    exit "${STUB_CONSOLE_RC:-0}" ;;
  output) val="$(printenv "STUB_TFOUT_$3")" && [[ -n "$val" ]] || exit 1; printf '%s' "$val" ;;
  state) printf '  id = "%s"\n' "$STUB_STATE_TUNNEL_ID" ;;
  *) exit 1 ;;
esac
STUB
cat >"$G3/bin/curl" <<'STUB'
#!/usr/bin/env bash
cat >/dev/null
url=""; out=""; hdr=""; prev=""
for a in "$@"; do
  [[ "$prev" == "-o" ]] && out="$a"
  [[ "$prev" == "-D" ]] && hdr="$a"
  [[ "$a" == https://* ]] && url="$a"
  prev="$a"
done
printf '%s\n' "$url" >>"$STUB_CURL_LOG"
case "$url" in
  */configurations) cat "$STUB_CFG_FILE"; exit "${STUB_CFG_RC:-0}" ;;
  */connections)
    [[ "$url" == "https://api.cloudflare.com/client/v4/${STUB_CONN_PATH}" ]] || { printf '%s\n' "$url" >>"$STUB_REFUSED_LOG"; exit 64; }
    cat "$STUB_CONN_FILE"; printf '\n%s' "$STUB_CONN_CODE" ;;
  # (#12868) a deploy hostname: without --config (no service token) Access answers; with it the host behind it does.
  # STUB_HOST_ANSWERS="web-2=4401": that hostname is answered by another server id. STUB_ANON_HDR replaces the stamp.
  # STUB_ONLY=<deploy or a host key>: every other STUB_ANON_*/STUB_HOST_* setting applies to that hostname alone.
  # STUB_HOST_BLIP="web-2@5=machine": that one call answers a machine- id, or the given HTTP code. 000 is a curl failure.
  https://deploy[.-]*/hooks/deploy-status|https://ssh.*/hooks/deploy-status|https://registry.*/hooks/deploy-status)
    key="${url#https://}"; key="${key%%.*}"; key="${key#deploy-}"
    if [[ "$key" == ssh || "$key" == registry ]] && [[ " $* " == *" --config "* ]]; then printf '%s\n' "$url" >>"$STUB_REFUSED_LOG"; exit 64; fi
    if [[ -n "${STUB_ONLY:-}" && "$STUB_ONLY" != "$key" ]]; then unset STUB_ANON_CODE STUB_ANON_HDR STUB_ANON_SEQ STUB_HOST_CODE STUB_HOST_HDR STUB_HOST_PREFIX; fi
    if [[ " $* " != *" --config "* ]]; then
      code="${STUB_ANON_CODE:-403}"
      # STUB_ANON_SEQ="200 000": the Nth tokenless read of a hostname answers the Nth code (the last one repeats).
      if [[ -n "${STUB_ANON_SEQ:-}" ]]; then
        read -ra seq <<<"$STUB_ANON_SEQ"; i=$(( $(grep -cF "$url" "$STUB_CURL_LOG") - 1 ))
        (( i < ${#seq[@]} )) || i=$(( ${#seq[@]} - 1 )); code="${seq[$i]}"
      fi
      # A cut-off transfer: the headers arrived, curl still fails.
      [[ "$code" != cut ]] || { printf 'HTTP/2 200\r\ncf-access-domain: x\r\n' >"$hdr"; printf 200; exit 28; }
      [[ "$code" != 000 ]] || { printf 000; exit 6; }
      [[ -n "$hdr" ]] && printf '%b' "HTTP/2 ${code}\r\n${STUB_ANON_HDR-cf-access-domain: x}\r\n" >"$hdr"
      printf '%s' "$code"; exit 0
    fi
    if [[ "$key" == deploy ]]; then
      [[ -n "$out" ]] && printf '%s' "${STUB_DEPLOY_BODY:-{\"host_id\":\"stub-host\"\}}" >"$out"
      code="$STUB_DEPLOY_CODE"
      # (#13782 D13) STUB_DEPLOY_SEQ="200 200 502": the Nth deploy-status call answers the Nth code (the last one repeats).
      if [[ -n "${STUB_DEPLOY_SEQ:-}" ]]; then
        read -ra seq <<<"$STUB_DEPLOY_SEQ"; i=$(( $(grep -c '//deploy\.soleur\.ai/hooks/deploy-status' "$STUB_CURL_LOG") - 1 ))
        (( i < ${#seq[@]} )) || i=$(( ${#seq[@]} - 1 )); code="${seq[$i]}"
      fi
      [[ -n "$hdr" ]] && printf '%b' "HTTP/2 ${code}\r\n${STUB_DEPLOY_HDR:-}\r\n" >"$hdr"; printf '%s' "$code"; exit 0
    fi
    code="${STUB_HOST_CODE:-200}"; id="440${key##*-}"
    n="$(grep -cF "$url" "$STUB_CURL_LOG")"
    for kv in ${STUB_HOST_BLIP:-}; do
      [[ "${kv%%=*}" == "${key}@${n}" ]] || continue
      if [[ "${kv#*=}" == machine ]]; then STUB_HOST_PREFIX="machine-"; else code="${kv#*=}"; fi
    done
    [[ "$code" != 000 ]] || { printf 000; exit 28; }
    for kv in ${STUB_HOST_ANSWERS:-}; do
      # <key>=<id>[@<from-call>]: from that call to this hostname on (default: every call).
      v="${kv#*=}"; [[ "${kv%%=*}" == "$key" && "$n" -ge "$( [[ "$v" == *@* ]] && printf '%s' "${v#*@}" || printf 0)" ]] && id="${v%@*}"
    done
    [[ -n "$out" ]] && printf '{"host_id":"%s"}' "${STUB_HOST_PREFIX-hetzner-}${id}" >"$out"
    [[ -n "$hdr" ]] && printf '%b' "HTTP/2 ${code}\r\n${STUB_HOST_HDR:-}\r\n" >"$hdr"
    printf '%s' "$code" ;;
  *) exit 7 ;;
esac
STUB
cat >"$G3/bin/sleep" <<'STUB'
#!/usr/bin/env bash
# Never sleeps; records each duration so the D13 rows can assert the post-pickup wait (#13782).
[[ -n "${STUB_SLEEP_LOG:-}" ]] && printf '%s\n' "$*" >>"$STUB_SLEEP_LOG"
exit 0
STUB
chmod +x "$G3/bin/"*

NEW_ACCT="66d4f93f7397f196544e9fe84c3557c2"; OLD_ACCT="0123456789abcdef0123456789abcdef"
NEW_TUN="11111111-2222-4333-8444-555555555555"; OLD_TUN="99999999-8888-4777-8666-555555555555"
# cfg <registry-service> [extra-rule-json] [deploy/ssh IP] [ssh IP] -> a synthesized /configurations body (the ssh. rule
# rides the deploy IP unless a fourth argument gives the jump holder's own address)
cfg() {
  jq -nc --arg reg "$1" --argjson extra "${2:-[]}" --arg ip "${3:-10.0.1.12}" --arg sship "${4:-${3:-10.0.1.12}}" --arg ip2 "${5:-10.0.1.13}" '{success: true, result: {config: {ingress: ([
    {hostname: "deploy.soleur.ai", service: "https://\($ip):9443", originRequest: {caPool: "/etc/soleur/webhook-tls-ca.pem"}},
    {hostname: "ssh.soleur.ai", service: "ssh://\($sship):22"},
    {hostname: "registry.soleur.ai", service: $reg},
    {hostname: "deploy-web-1.soleur.ai", service: "https://\($ip):9443", originRequest: {caPool: "/etc/soleur/webhook-tls-ca.pem"}},
    {hostname: "deploy-web-2.soleur.ai", service: "https://\($ip2):9443", originRequest: {caPool: "/etc/soleur/webhook-tls-ca.pem"}}] + $extra + [{service: "http_status:404"}])}}}' >"$G3/cfg.json"
}
conns() { jq -nc --argjson n "$1" '{success: true, result: ([range($n)] | map({id: "c\(.)aaaaaaaa", conns: [{colo_name: "hel01", client_version: "2026.10.4"}]}))}' >"$G3/conns.json"; }
# g3run [script] -> runs the verify with the stubs; leaves rc in G3RC, stdout+stderr in $G3/out, curl URLs in $G3/curl.log
g3run() {
  : >"$G3/curl.log"; : >"$G3/refused.log"; : >"$G3/gh_output"; : >"$G3/gh_summary"; : >"$G3/sleep.log"
  set +e
  ( cd "$INFRA_ABS" && env PATH="$G3/bin:$PATH" STUB_CURL_LOG="$G3/curl.log" STUB_REFUSED_LOG="$G3/refused.log" STUB_CONN_PATH="$CONN_URL" STUB_CFG_FILE="$G3/cfg.json" \
      STUB_CONN_FILE="$G3/conns.json" STUB_CONN_CODE="${G3_CONN_CODE:-200}" STUB_DEPLOY_CODE="${G3_DEPLOY_CODE:-200}" \
      STUB_DEPLOY_HDR="${G3_DEPLOY_HDR:-}" STUB_DEPLOY_BODY="${G3_DEPLOY_BODY:-}" STUB_DEPLOY_SEQ="${G3_DEPLOY_SEQ:-}" STUB_SLEEP_LOG="$G3/sleep.log" \
      ${G3_CONSOLE_RAW+"STUB_CONSOLE_RAW=$G3_CONSOLE_RAW"} STUB_CONSOLE_RC="${G3_CONSOLE_RC:-0}" \
      ${G3_JUMP_RAW+"STUB_JUMP_RAW=$G3_JUMP_RAW"} STUB_JUMP_RC="${G3_JUMP_RC:-0}" STUB_JUMP_IP="${G3_JUMP_IP:-10.0.1.12}" \
      ${G3_HOSTS_RAW+"STUB_HOSTS_RAW=$G3_HOSTS_RAW"} STUB_HOSTS_RC="${G3_HOSTS_RC:-0}" STUB_HOST_ANSWERS="${G3_HOST_ANSWERS:-}" \
      STUB_HOST_CODE="${G3_HOST_CODE:-200}" STUB_HOST_HDR="${G3_HOST_HDR:-}" ${G3_HOST_PREFIX+"STUB_HOST_PREFIX=$G3_HOST_PREFIX"} \
      ${G3_ANON_HDR+"STUB_ANON_HDR=$G3_ANON_HDR"} STUB_ANON_CODE="${G3_ANON_CODE:-403}" STUB_ANON_SEQ="${G3_ANON_SEQ:-}" \
      STUB_ONLY="${G3_ONLY:-}" STUB_NO_IDS="${G3_NO_IDS:-}" STUB_HOST_BLIP="${G3_HOST_BLIP:-}" \
      STUB_CFG_RC="${G3_CFG_RC:-0}" ${G3_LEG1+"LEG1_OUTCOME=$G3_LEG1"} \
      STUB_REAL_TF="${G3_REAL_TF:-}" STUB_TFROOT="$G3/tfroot" \
      STUB_WEB1_IP="10.0.1.12" STUB_REG_EP="10.0.1.30:5000" STUB_STATE_TUNNEL_ID="$OLD_TUN" \
      STUB_TFOUT_cf_tunnel_id="${G3_TFOUT_TUN-$NEW_TUN}" STUB_TFOUT_cf_tunnel_account_id="${G3_TFOUT_ACCT-$NEW_ACCT}" \
      STUB_DOPPLER_CF_API_TOKEN="stubtoken123" STUB_DOPPLER_CF_ACCOUNT_ID="$OLD_ACCT" STUB_DOPPLER_APP_DOMAIN_BASE="soleur.ai" \
      APP_DOMAIN_BASE="soleur.ai" \
      WEBHOOK_DEPLOY_SEC''RET="whsec" CF_ACCESS_CLIENT_''ID="id.access" CF_ACCESS_CLIENT_''SECRET="sec" \
      GITHUB_OUTPUT="$G3/gh_output" GITHUB_STEP_SUMMARY="$G3/gh_summary" \
      bash "${1:-$TARGET}" ${G3_PART:-} </dev/null >"$G3/out" 2>&1 )
  G3RC=$?
  set -e
}
g3pass() { echo "PASS: $1"; }
g3fail() { echo "FAIL: $1"; sed 's/^/    /' "$G3/out" | tail -8; fails=1; }
g3rows=0
g3row() { g3rows=$((g3rows + 1)); if eval "$2"; then g3pass "$1"; else g3fail "$1"; fi; }
# Self-test, exiting directly: a neutered g3fail/g3row that never moves the fail flag would turn every row green.
( fails=0; g3fail "self-test" >/dev/null 2>&1; [[ "$fails" -eq 1 ]] ) || { printf 'FAIL: g3fail does not set the fail flag\n'; exit 1; }
( fails=0; g3row "self-test" false >/dev/null 2>&1; [[ "$fails" -eq 1 ]] ) || { printf 'FAIL: a false g3row predicate does not set the fail flag\n'; exit 1; }
CFG_URL="accounts/${NEW_ACCT}/cfd_tunnel/${NEW_TUN}/configurations"
CONN_URL="accounts/${NEW_ACCT}/cfd_tunnel/${NEW_TUN}/connections"
# The must-PASS predicate, reused by the mutation rows: green AND the read went to the TF-output account + tunnel.
p_reads_soleur_tunnel() { if [[ "$G3RC" -eq 0 ]] && ! grep -qF "stub console stderr" "$G3/out" && grep -qF "$CFG_URL" "$G3/curl.log"; then return 0; fi; return 1; }

# Must-PASS: all three correct rules + the catch-all, deploy-status 200.
cfg "tcp://10.0.1.30:5000"; conns 1
g3run
g3row "G3 must-PASS: three origin-relative rules + catch-all verify green, read from the TF-output account and tunnel" p_reads_soleur_tunnel
g3row "G3 row 1/4: the read never names the old account or the old state-address tunnel" '! grep -qE "${OLD_ACCT}|${OLD_TUN}" "$G3/curl.log"'
cfg "http://10.0.1.30:5000"; g3run
g3row "G3 row 2: a registry. rule rewritten to http:// reds, naming registry." '[[ "$G3RC" -ne 0 ]] && grep -qF "live registry. ingress service is" "$G3/out"'
# (#13782 D14) The step also runs after a FAILED Leg 1 apply: the mismatch line reports the outcome, never "the apply succeeded".
g3row "L1: with no LEG1_OUTCOME the mismatch line says the outcome is unknown and the config may not have landed, never that the apply succeeded" \
  'grep -qF "expected '"'"'tcp://10.0.1.30:5000'"'"'. Leg 1 apply outcome: unknown, so the config may simply not have landed" "$G3/out" && ! grep -qiF "apply reported success" "$G3/out"'
G3_LEG1=failure g3run
g3row "L2: LEG1_OUTCOME=failure is reported as failure, with the may-not-have-landed note" \
  '[[ "$G3RC" -ne 0 ]] && grep -qF "Leg 1 apply outcome: failure, so the config may simply not have landed" "$G3/out"'
G3_LEG1=success g3run
g3row "L3: LEG1_OUTCOME=success is reported as success, without the may-not-have-landed note" \
  '[[ "$G3RC" -ne 0 ]] && grep -qF "expected '"'"'tcp://10.0.1.30:5000'"'"'. Leg 1 apply outcome: success." "$G3/out" && ! grep -qF "may simply not have landed" "$G3/out"'
cfg "tcp://10.0.1.30:5000" '[{"hostname":"registry.soleur.ai","service":"tcp://10.0.1.31:5000"}]'; g3run
g3row "G3 row 3: a second registry. rule after a compliant first reds (every matching rule is checked)" '[[ "$G3RC" -ne 0 ]] && grep -qF "live registry. ingress service is" "$G3/out"'
cfg "tcp://10.0.1.30:5000" '[{"hostname":"registry.soleur.ai","service":"tcp://localhost:5000"}]'; g3run
g3row "G3 row 3b: ... and a second localhost: registry. rule reds too" '[[ "$G3RC" -ne 0 ]]'
cfg "tcp://10.0.1.30:5000"
G3_TFOUT_TUN="" g3run
g3row "G3 harness: an EMPTY terraform output for cf_tunnel_id reds (never a skip)" '[[ "$G3RC" -ne 0 ]] && grep -qF "terraform output cf_tunnel_id" "$G3/out" && ! grep -q . "$G3/curl.log"'
G3_TFOUT_ACCT="" g3run
g3row "G3 harness: an EMPTY terraform output for cf_tunnel_account_id reds (never a skip)" '[[ "$G3RC" -ne 0 ]] && grep -qF "terraform output cf_tunnel_account_id" "$G3/out"'

# #13149: the origin read. Piped `terraform console` prints only the last result, so one tuple expression carries both
# values and every answer that is not that tuple's canonical encoding stops before the first network call.
# p_joint_stop: red, the joint annotation printed, and curl never ran.
# p_decode_stop: the same, with the read itself having succeeded, so the answer is what was refused.
p_decode_stop() { p_joint_stop && grep -qF "(console rc=0, from doppler or terraform;" "$G3/out"; }
p_joint_stop() {
  if [[ "$G3RC" -ne 0 ]] && grep -qF "via terraform console; one expression reads both" "$G3/out" && ! grep -q . "$G3/curl.log"; then return 0; fi
  return 1
}
cfg "tcp://10.0.1.30:5000"
RAW_OK='"[\"10.0.1.12\",\"10.0.1.30:5000\"]"'
RAW_TWO=$'"10.0.1.12"\n"10.0.1.30:5000"'
RAW_JUNK=$'"[\\"10.0.1.12\\",\\"10.0.1.30:5000\\"]"\nJUNKTOKEN'
RAW_BAD_IP='"[\"10.0.1.30:5000\",\"10.0.1.30:5000\"]"'
RAW_BAD_EP='"[\"10.0.1.12\",\"10.0.1.30\"]"'
G3_CONSOLE_RAW="" g3run
g3row "F1: an empty console answer stops before any network call, reported as rc 0 and 0 bytes" 'p_joint_stop && grep -qF "(console rc=0, from doppler or terraform; 0 bytes;" "$G3/out"'
G3_CONSOLE_RAW='"10.0.1.30:5000"' g3run
g3row "F2: one bare string (what the pre-#13149 read got) stops before any network call" p_decode_stop
G3_CONSOLE_RAW="$RAW_TWO" g3run
g3row "F3: two answers, one per line (what the real binary never prints) stop before any network call" p_decode_stop
G3_CONSOLE_RAW="$RAW_JUNK" g3run
g3row "F4: the valid tuple followed by a junk line stops before any network call, neither value is blamed, and the answer is never echoed" \
  'p_joint_stop && ! grep -q JUNKTOKEN "$G3/out" && grep -qF "private_ip (got '"'"''"'"') and local.registry_endpoint (got '"'"''"'"')" "$G3/out"'
G3_CONSOLE_RAW="$RAW_BAD_IP" g3run
g3row "F5: a bad IP with a good endpoint stops, and the annotation names the bad value" 'p_joint_stop && grep -qF "private_ip (got '"'"'10.0.1.30:5000'"'"')" "$G3/out"'
G3_CONSOLE_RAW="$RAW_BAD_EP" g3run
g3row "F6: a good IP with a bad endpoint stops, and the annotation names the bad value" 'p_joint_stop && grep -qF "registry_endpoint (got '"'"'10.0.1.30'"'"')" "$G3/out"'
G3_CONSOLE_RC=1 g3run
g3row "F7: a failing console (rc 1) stops with the annotation, even when it printed the tuple, and the rc and size are reported" \
  'p_joint_stop && grep -qF "(console rc=1, from doppler or terraform; ${#RAW_OK} bytes;" "$G3/out"'
# F8: answers whose two decoded values are good but which are not the tuple's encoding. jq alone accepts each of these.
RAW_LOOSE=('"[\"10.0.1.12\",\"10.0.1.30:5000\",\"x\"]"' "$RAW_OK"$'\n''"[\"\",\"\"]"' $'null\n'"$RAW_OK" '"[\"10.0.1.12\\n\",\"10.0.1.30:5000\"]"')
RAW_LOOSE_NAME=("a third element" "a second document of empty strings" "a leading null document" "an element ending in a newline")
for i in "${!RAW_LOOSE[@]}"; do
  G3_CONSOLE_RAW="${RAW_LOOSE[$i]}" g3run
  g3row "F8.$i: ${RAW_LOOSE_NAME[$i]} stops before any network call, and the annotation names the encoding" \
    'p_decode_stop && grep -qF "both well formed means the answer was not exactly that two-value encoding" "$G3/out"'
done
G3_CONSOLE_RAW='"[\"x10.0.1.12\",\"10.0.1.30:5000\"]"' g3run
g3row "F9: a prefixed IP stops (the IP shape is anchored)" 'p_decode_stop && grep -qF "(got '"'"'x10.0.1.12'"'"')" "$G3/out"'
G3_CONSOLE_RAW='"[\"10.0.1.12\",\"10.0.1.30:5000x\"]"' g3run
g3row "F10: a suffixed endpoint stops (the endpoint shape is anchored)" 'p_decode_stop && grep -qF "(got '"'"'10.0.1.30:5000x'"'"')" "$G3/out"'
G3_CONSOLE_RAW='"[\"10.0.1.12\",\"x10.0.1.30:5000\"]"' g3run
g3row "F10b: a prefixed endpoint stops" 'p_decode_stop && grep -qF "(got '"'"'x10.0.1.30:5000'"'"')" "$G3/out"'
LC_ALL=C.UTF-8 G3_CONSOLE_RAW="│││" g3run
g3row "F7c: the size is bytes, not characters (a warning draws boxes)" 'p_decode_stop && grep -qF "; 9 bytes;" "$G3/out"'
G3_CONSOLE_RC=137 g3run
g3row "F7b: the annotation reports the console's own rc, not a constant" 'p_joint_stop && grep -qF "(console rc=137, from doppler or terraform;" "$G3/out"'
RAW_INJECT='"[\"10.0.1.12\\n::warning::INJECTED\\r::warning::CR\",\"10.0.1.30:5000\\n::warning::INJECTED2\"]"'
G3_CONSOLE_RAW="$RAW_INJECT" g3run
g3row "F11: a newline inside a value cannot start a workflow command in the annotation" \
  'p_joint_stop && grep -qF "(got '"'"'10.0.1.12?::warning::INJECTED?::warning::CR'"'"')" "$G3/out" && grep -qF "(got '"'"'10.0.1.30:5000?::warning::INJECTED2'"'"')" "$G3/out" && ! grep -q "^::warning::" "$G3/out" && ! grep -q $'"'"'\r'"'"' "$G3/out"'
# The doubles and the real-binary root synthesize the two names, so tie them to the declared Terraform.
g3row "N1: zot-registry.tf declares registry_endpoint, and variables.tf declares a non-sensitive web_hosts with private_ip" \
  'grep -qE "^[[:space:]]+registry_endpoint[[:space:]]*=" "$INFRA_ABS/zot-registry.tf" && awk "/^variable \"web_hosts\"/{f=1} f{print} f&&/^}/{exit}" "$INFRA_ABS/variables.tf" >"$G3/wh.tf" && grep -qE "^[[:space:]]+private_ip[[:space:]]*=" "$G3/wh.tf" && ! grep -qE "^[[:space:]]+sensitive[[:space:]]*=" "$G3/wh.tf"'

# 1.9: the data plane fails -> SOLEUR_TUNNEL_VERIFY names the measured cause, and the script STILL exits non-zero.
# T1's must-hold predicate (reused by MG3-T1c): red, the no-connector line, and the census read went to the TF-output account + tunnel.
p_t1() {
  if [[ "$G3RC" -ne 0 ]] && grep -qxF "SOLEUR_TUNNEL_VERIFY cause=no-connector tunnel=${NEW_TUN} connections=0" "$G3/out" \
     && grep -qF "$CONN_URL" "$G3/curl.log" && ! grep -q . "$G3/refused.log"; then return 0; fi
  return 1
}
# Exactly one SOLEUR_TUNNEL_VERIFY line per run: the annotations carry their own prefix, so the runbook grep is unambiguous.
one_marker() { [[ "$(grep -c "SOLEUR_TUNNEL_VERIFY" "$G3/out")" -eq 1 ]]; }
conns 0; G3_DEPLOY_CODE=530 g3run
g3row "T1: 0 connectors -> 'SOLEUR_TUNNEL_VERIFY cause=no-connector tunnel=<id> connections=0', a non-zero exit, census read from the TF-output account + tunnel" p_t1
g3row "T1c: ... the annotation carries the full web-2 rebake dispatch (confirm included) and never blames the origin or prescribes the pin revert" \
  'grep -qF "::error::Tunnel verify (no-connector):" "$G3/out" && grep -qF "gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=web-host-replace -f web_host_key=web-2 -f confirm=REPLACE-web-2 -f reason=" "$G3/out" && ! grep -qF "management plane is down" "$G3/out" && ! grep -qF "revert-13782-cutover-partial" "$G3/out"'
g3row "T1d: ... exactly one SOLEUR_TUNNEL_VERIFY line (no-connector)" one_marker
g3row "T1b: ... the cause reaches GITHUB_OUTPUT (the failure email reads it) and the step summary explains it" \
  'grep -qxF "cause=no-connector" "$G3/gh_output" && grep -qF "no connector" "$G3/gh_summary"'
conns 1; G3_DEPLOY_CODE=502 g3run
g3row "T2: a live connector but a dead origin -> cause=origin-not-serving connections=1, non-zero exit" \
  '[[ "$G3RC" -ne 0 ]] && grep -qxF "SOLEUR_TUNNEL_VERIFY cause=origin-not-serving tunnel=${NEW_TUN} connections=1" "$G3/out" && ! grep -q . "$G3/gh_summary"'
g3row "T2b: ... and only origin-not-serving prints the origin-down annotation, the partial-revert recovery and the wrong-vs-missing anchor split" \
  'grep -qF "management plane is down" "$G3/out" && grep -qF "ADR-346 \"PR 2 Cutover\" partial-revert rollback. Its branch revert-13782-cutover-partial is stale: re-cut it on main first, and remove both deploy-web-N. rules" "$G3/out" && grep -qF "reverting tunnel.tf alone leaves this script asserting" "$G3/out" && grep -qF "A WRONG anchor" "$G3/out" && grep -qF "A MISSING anchor does not 502" "$G3/out" && grep -qF "WEBHOOK_TLS_WEB2_VERIFY_OK .*legA=403" "$G3/out" && grep -qF "booted DARK at stage webhook_tls_ca" "$G3/out" && ! grep -qF "fresh_boot_not_ready_webhook_tls_ca" "$G3/out"'
g3row "T2c: ... exactly one SOLEUR_TUNNEL_VERIFY line (origin-not-serving)" one_marker
G3_DEPLOY_CODE=502 G3_DEPLOY_HDR='cf-access-domain: deploy.soleur.ai' g3run
g3row "T2d: a stamped 502 is still a dead origin, not a refused token" \
  '[[ "$G3RC" -ne 0 ]] && grep -qxF "SOLEUR_TUNNEL_VERIFY cause=origin-not-serving tunnel=${NEW_TUN} connections=1" "$G3/out"'
# Access's own 403 carries its stamp; the webhook's 403 (hooks.json HMAC rule) does not.
G3_DEPLOY_CODE=403 G3_DEPLOY_HDR='cf-access-aud: synthaud\r\ncf-access-domain: deploy.soleur.ai' g3run
g3row "T4: a live connector and an Access-stamped 403 -> cause=access-refused (not an origin fault), non-zero exit" \
  '[[ "$G3RC" -ne 0 ]] && grep -qxF "SOLEUR_TUNNEL_VERIFY cause=access-refused tunnel=${NEW_TUN} connections=1" "$G3/out" && grep -qxF "cause=access-refused" "$G3/gh_output" && ! grep -qF "management plane is down" "$G3/out"'
g3row "T4d: ... the annotation names what was seen and gives the read-only Access-pair probe; exactly one marker line" \
  'grep -qF "::error::Tunnel verify (access-refused): deploy-status answered HTTP 403 with Cloudflare Access" "$G3/out" && grep -qF -- "-c prd_terraform -- bash scripts/check-cloudflare-token-drift.sh" "$G3/out" && one_marker'
G3_DEPLOY_CODE=403 G3_DEPLOY_BODY='Hook rules were not satisfied.' G3_DEPLOY_HDR='content-type: text/plain' g3run
g3row "T4b: a live connector and an UNSTAMPED 403 (the webhook's HMAC refusal) -> cause=origin-refused, never access-refused" \
  '[[ "$G3RC" -ne 0 ]] && grep -qxF "SOLEUR_TUNNEL_VERIFY cause=origin-refused tunnel=${NEW_TUN} connections=1" "$G3/out" && grep -qxF "cause=origin-refused" "$G3/gh_output" && ! grep -qF "access-refused" "$G3/out"'
g3row "T4e: ... names WEBHOOK_DEPLOY_SEC''RET parity with a read-only command, never the pin revert; exactly one marker line" \
  'grep -qF "::error::Tunnel verify (origin-refused):" "$G3/out" && grep -qF -- "_SECRET parity: doppler" "$G3/out" && grep -qF -- "-c prd_terraform -- bash scripts/check-deploy-script-parity.sh --status-only" "$G3/out" && ! grep -qF "revert-13782-cutover-partial" "$G3/out" && one_marker'
G3_DEPLOY_CODE=302 G3_DEPLOY_HDR='location: https://synthteam.cloudflareaccess.com/cdn-cgi/access/login/deploy.soleur.ai' g3run
g3row "T4c: a live connector and a 302 to the Access login -> cause=access-refused (not origin-not-serving)" \
  '[[ "$G3RC" -ne 0 ]] && grep -qxF "SOLEUR_TUNNEL_VERIFY cause=access-refused tunnel=${NEW_TUN} connections=1" "$G3/out" && grep -qF "HTTP 302" "$G3/out"'
G3_DEPLOY_CODE=302 G3_DEPLOY_HDR='location: https://elsewhere.example/' g3run
g3row "T4f: a 302 elsewhere is not an Access refusal (origin-not-serving)" \
  'grep -qxF "SOLEUR_TUNNEL_VERIFY cause=origin-not-serving tunnel=${NEW_TUN} connections=1" "$G3/out"'
G3_DEPLOY_CODE=000 G3_CONN_CODE=500 g3run
g3row "T3: an unreadable connection count -> cause=connections-unreadable (never a zero), non-zero exit" \
  '[[ "$G3RC" -ne 0 ]] && grep -qxF "SOLEUR_TUNNEL_VERIFY cause=connections-unreadable tunnel=${NEW_TUN} connections=unknown" "$G3/out"'
g3row "T3b: ... says nothing was measured, never blames the origin, gives a census re-read; exactly one marker line" \
  'grep -qF "neither the connector nor the origin was measured" "$G3/out" && grep -qF "gh workflow run scheduled-inngest-health.yml" "$G3/out" && ! grep -qF "management plane is down" "$G3/out" && one_marker'
conns 1

# ─── #12867 J-a (J-8): the ssh. row expects the JUMP HOLDER's address, read by its own console expression ────────
# Holder web-1 is the default stub (the jump read answers web-1's address, 10.0.1.12 here); holder bastion answers the
# bastion's 10.0.1.70 (bastion.tf local.bastion_private_ip, cross-checked by row J0). Only the ssh. row moves.
p_jump_stop() {
  if [[ "$G3RC" -ne 0 ]] && grep -qF "could not resolve local.jump_holder_private_ip" "$G3/out" && ! grep -q . "$G3/curl.log"; then return 0; fi
  return 1
}
g3row "J0: the bastion address these rows use is bastion.tf's literal, and tunnel.tf declares the local the stub answers" \
  'grep -qxE "[[:space:]]*bastion_private_ip[[:space:]]*=[[:space:]]*\"10\.0\.1\.70\"" "$INFRA_ABS/bastion.tf" && grep -qE "^[[:space:]]+jump_holder_private_ip[[:space:]]*=" "$INFRA_ABS/tunnel.tf"'
cfg "tcp://10.0.1.30:5000"; g3run
g3row "J1: holder web-1 (the default): the ssh. row is checked against web-1's address and verifies green" \
  'p_reads_soleur_tunnel && grep -qxF "ok: live ssh. ingress service == ssh://10.0.1.12:22" "$G3/out"'
cfg "tcp://10.0.1.30:5000" "[]" "10.0.1.12" "10.0.1.70"; G3_JUMP_IP=10.0.1.70 g3run
g3row "J2: holder bastion: ssh. at the bastion's address verifies green, deploy. still at web-1's" \
  'p_reads_soleur_tunnel && grep -qxF "ok: live ssh. ingress service == ssh://10.0.1.70:22" "$G3/out" && grep -qxF "ok: live deploy. ingress service == https://10.0.1.12:9443" "$G3/out"'
# shellcheck source=scripts/lib/jump-holder.sh
source "$REPO_ROOT/scripts/lib/jump-holder.sh"
COMMITTED_HOLDER="$(jump_holder_committed "$REPO_ROOT")"
[[ "$COMMITTED_HOLDER" =~ ^(bastion|web-[0-9]+)$ ]] || { echo "FAIL: J3: unreadable committed jump holder: '$COMMITTED_HOLDER'"; exit 1; }
cfg "tcp://10.0.1.30:5000"; G3_JUMP_IP=10.0.1.70 g3run
g3row "J3: holder bastion while the edge still serves ssh. at web-1: red, the ssh. row names the holder and its address" \
  '[[ "$G3RC" -ne 0 ]] && grep -qF "::error::live ssh. ingress service is '"'"'ssh://10.0.1.12:22'"'"', expected '"'"'ssh://10.0.1.70:22'"'"' (the jump holder ${COMMITTED_HOLDER}" "$G3/out" && grep -qxF "ok: live deploy. ingress service == https://10.0.1.12:9443" "$G3/out"'
cfg "tcp://10.0.1.30:5000" "[]" "10.0.1.12" "10.0.1.70"; g3run
g3row "J4: holder web-1 while the edge serves ssh. at the bastion: red on the ssh. row" \
  '[[ "$G3RC" -ne 0 ]] && grep -qF "::error::live ssh. ingress service is '"'"'ssh://10.0.1.70:22'"'"', expected '"'"'ssh://10.0.1.12:22'"'"'" "$G3/out"'
cfg "tcp://10.0.1.30:5000"
G3_JUMP_RC=1 g3run
g3row "J5: a failing jump-holder read stops before any network call, with its own annotation and rc" 'p_jump_stop && grep -qF "(console rc=1," "$G3/out"'
G3_JUMP_RAW='"x10.0.1.70"' g3run
g3row "J6: a prefixed holder address stops before any network call (the shape is anchored)" 'p_jump_stop && grep -qF "(got '"'"'x10.0.1.70'"'"')" "$G3/out"'
G3_JUMP_RAW="" g3run
g3row "J7: an empty holder answer stops before any network call" 'p_jump_stop && grep -qF "(got '"'"''"'"')" "$G3/out"'
G3_JUMP_RAW=$'"10.0.1.70"\n"10.0.1.71"' g3run
g3row "J8: two holder answers (not one encoding) stop before any network call" 'p_jump_stop'
G3_JUMP_RAW='"10.0.1.70\n::warning::INJ"' g3run
g3row "J9: a newline inside the holder answer cannot start a workflow command" 'p_jump_stop && ! grep -q "^::warning::" "$G3/out"'
# T5: the Cloudflare read now runs in scripts/lib/tunnel-config-read.sh; the verifier's messages and exit codes are unchanged.
jq -nc '{success: false, errors: [{code: 10000, message: "Authentication error"}]}' >"$G3/cfg.json"; g3run
g3row "T5a: a success:false configurations body is red with the unchanged annotation, the API errors on stderr, no deploy-status call" \
  '[[ "$G3RC" -eq 1 ]] && grep -qxF "::error::CF API configurations read failed — cannot verify the live ingress." "$G3/out" && grep -qF "Authentication error" "$G3/out" && ! grep -q "hooks/deploy-status" "$G3/curl.log"'
cfg "tcp://10.0.1.30:5000"; G3_CFG_RC=7 g3run
g3row "T5b: a failed configurations transfer exits with curl's own code (7), as before the extraction" '[[ "$G3RC" -eq 7 ]] && ! grep -q "hooks/deploy-status" "$G3/curl.log"'
cfg "tcp://10.0.1.30:5000"

# ─── #13782 PR 2b Guard 1 (deploy-tls-live-readback): every deploy. rule is the TLS 1.3 origin with the pinned CA ──────
# Each rule's originRequest is read through tunnel_config_route_origin_request (the one parser, D2). cfg_mut applies a jq
# filter to the canonical fixture; harness H1: a filter that leaves the fixture canonical is a FAIL, never a silent pass.
cfg_mut() {
  cfg "tcp://10.0.1.30:5000"; cp "$G3/cfg.json" "$G3/cfg.canon.json"
  jq -c "$1" "$G3/cfg.canon.json" >"$G3/cfg.json" || { echo "FAIL: cfg_mut filter did not apply: $1"; fails=1; return 0; }
  if [[ "$(jq -cS . "$G3/cfg.canon.json")" == "$(jq -cS . "$G3/cfg.json")" ]]; then
    echo "FAIL: H1 harness: the mutated fixture equals the canonical one ($1)"; fails=1
  fi
}
TLS_CA="/etc/soleur/webhook-tls-ca.pem"
# n_status counts reads of deploy. itself; n_any counts every deploy-status read, the per-host ones included.
n_status() { grep -c '//deploy\.soleur\.ai/hooks/deploy-status' "$G3/curl.log" || true; }
n_any() { grep -c 'hooks/deploy-status' "$G3/curl.log" || true; }
# p_tls_ok [deploy-rule index]: green, and every first-match, rule-scope and config-level ok: line printed whole.
p_tls_ok() {
  [[ "$G3RC" -eq 0 ]] || return 1
  local l
  for l in "ok: live deploy. ingress service == https://10.0.1.12:9443" \
    "ok: the first live ingress rule that matches deploy.soleur.ai is the deploy. rule itself (rule ${1:-0})" \
    "ok: live deploy. originRequest caPool is \"${TLS_CA}\" on every deploy. rule (1)" \
    "ok: live deploy. originRequest noTLSVerify is absent or false on every deploy. rule (1)" \
    "ok: live deploy. originRequest originServerName is absent or \"\" on every deploy. rule (1)" \
    "ok: live deploy. originRequest httpHostHeader is absent or \"\" on every deploy. rule (1)" \
    "ok: live deploy. originRequest bastionMode is absent or false on every deploy. rule (1)" \
    "ok: live deploy. originRequest proxyType is absent or \"\" on every deploy. rule (1)" \
    "ok: live config-level originRequest noTLSVerify is absent or false" \
    "ok: live config-level originRequest bastionMode is absent or false" \
    "ok: live config-level originRequest caPool is absent or \"\"" \
    "ok: live config-level originRequest originServerName is absent or \"\"" \
    "ok: live config-level originRequest httpHostHeader is absent or \"\"" \
    "ok: live config-level originRequest proxyType is absent or \"\""; do
    grep -qxF "$l" "$G3/out" || return 1
  done
}
# p_tls_red <key> <emitted value> [rule "i of n"]: red on that deploy. rule, before any deploy-status call.
p_tls_red() { if [[ "$G3RC" -ne 0 ]] && grep -qF "::error::live deploy. originRequest $1 is '$2' on deploy. rule ${3:-1 of 1}, expected" "$G3/out" && [[ "$(n_any)" -eq 0 ]]; then return 0; else return 1; fi; }
# p_cfg_red <key> <emitted value>: red on the config-level default, before any deploy-status call.
p_cfg_red() { if [[ "$G3RC" -ne 0 ]] && grep -qF "::error::live config-level originRequest $1 is '$2', expected" "$G3/out" && [[ "$(n_any)" -eq 0 ]]; then return 0; else return 1; fi; }
# p_fm_red <index> <rule description>: an earlier rule serves deploy.<base>, red before any deploy-status call.
p_fm_red() { if [[ "$G3RC" -ne 0 ]] && grep -qF "::error::live ingress rule $1 ($2) matches deploy.soleur.ai before the deploy. rule" "$G3/out" && [[ "$(n_any)" -eq 0 ]]; then return 0; else return 1; fi; }
# p_closed_red: the live rule list is not exactly tunnel.tf's, red before any deploy-status call.
p_closed_red() { if [[ "$G3RC" -ne 0 ]] && grep -qF "::error::live ingress rule set is not exactly tunnel.tf's" "$G3/out" && [[ "$(n_any)" -eq 0 ]]; then return 0; else return 1; fi; }
cfg "tcp://10.0.1.30:5000"; g3run
g3row "TLS0 must-PASS: the https://<web-1>:9443 rule with the pinned caPool (omitempty noTLSVerify) prints every TLS ok: line" p_tls_ok
g3row "D13 must-PASS: after the reachability 200 the verify waits 60s, then takes 3 more 200s about 10s apart (4 deploy-status calls)" \
  'p_tls_ok && [[ "$(n_status)" -eq 4 ]] && grep -qxF 60 "$G3/sleep.log" && [[ "$(grep -cxF 10 "$G3/sleep.log")" -eq 2 ]] && grep -qxF "ok: post-pickup check 3/3: deploy-status HTTP 200" "$G3/out" && grep -qxF "ok: deploy.soleur.ai answered HTTP 200 on 3 consecutive post-pickup checks (liveness only: the TLS path to web-1:9443 is proven by the peer_sessions readback, not here; host_id=stub-host)" "$G3/out"'
cfg_mut '.result.config.ingress[0].service = "http://10.0.1.12:9000"'; g3run
g3row "TLS1: the deploy rule back on http://<web-1>:9000 (caPool still set) reds on the service row, before any deploy-status call" \
  '[[ "$G3RC" -ne 0 ]] && grep -qF "::error::live deploy. ingress service is '"'"'http://10.0.1.12:9000'"'"', expected '"'"'https://10.0.1.12:9443'"'"'" "$G3/out" && [[ "$(n_any)" -eq 0 ]]'
cfg_mut 'del(.result.config.ingress[0].originRequest.caPool)'; g3run
g3row "TLS2a: caPool removed reds, naming absent" 'p_tls_red caPool absent'
cfg_mut '.result.config.ingress[0].originRequest.caPool = "/etc/soleur/other.pem"'; g3run
g3row "TLS2b: caPool pointed at another file reds, naming it (as JSON)" 'p_tls_red caPool "\"/etc/soleur/other.pem\""'
cfg_mut 'del(.result.config.ingress[0].originRequest)'; g3run
g3row "TLS2c: no originRequest at all reds on caPool (absent), and the absent keys still pass their own rows" \
  'p_tls_red caPool absent && grep -qxF "ok: live deploy. originRequest noTLSVerify is absent or false on every deploy. rule (1)" "$G3/out"'
cfg_mut '.result.config.ingress[0].originRequest.noTLSVerify = true'; g3run
g3row "TLS3: noTLSVerify true reds" 'p_tls_red noTLSVerify true'
cfg_mut '.result.config.ingress[0].originRequest.originServerName = "deploy.soleur.ai"'; g3run
g3row "TLS4a: an originServerName override reds (the cert is IP-SAN-only)" 'p_tls_red originServerName "\"deploy.soleur.ai\""'
cfg_mut '.result.config.ingress[0].originRequest.httpHostHeader = "deploy.soleur.ai"'; g3run
g3row "TLS4b: an httpHostHeader override reds" 'p_tls_red httpHostHeader "\"deploy.soleur.ai\""'
cfg_mut '.result.config.ingress |= (.[0:1] + [{hostname: "deploy.soleur.ai", service: "https://10.0.1.12:9443"}] + .[1:])'; g3run
g3row "TLS5: a compliant first deploy. rule plus a second one without caPool reds on the second rule's caPool only (one line per rule)" \
  'p_tls_red caPool absent "2 of 2" && ! grep -qF "originRequest caPool is '"'"'\"${TLS_CA}\"'"'"'" "$G3/out"'
cfg_mut '.result.config.ingress |= (.[0:1] + [{hostname: "deploy.soleur.ai", service: "https://10.0.1.12:9443", originRequest: {caPool: "/etc/soleur/webhook-tls-ca.pem", noTLSVerify: true}}] + .[1:])'; g3run
g3row "TLS5b: a second deploy. rule with the right caPool but noTLSVerify true reds on that rule's noTLSVerify" 'p_tls_red noTLSVerify true "2 of 2"'
cfg_mut '.result.config.ingress[0].originRequest = "not-an-object"'; g3run
g3row "TLS7: an unreadable originRequest (helper exit non-zero) reds with the read-failure line, never a pass" \
  '[[ "$G3RC" -ne 0 ]] && grep -qF "::error::could not read live deploy. originRequest caPool" "$G3/out" && [[ "$(n_any)" -eq 0 ]]'
cfg_mut '.result.config.ingress[0].originRequest.noTLSVerify = false'; g3run
g3row "H2a must-PASS: an explicit noTLSVerify false (instead of omitempty) verifies green" p_tls_ok
cfg_mut '.result.config.ingress[0].originRequest.connectTimeout = "5s" | .result.config.ingress[0].originRequest.originServerName = ""'; g3run
g3row "H2b must-PASS: an unrelated connectTimeout plus an explicitly empty originServerName verify green" p_tls_ok
cfg_mut '.result.config.ingress |= ([.[1], .[2], .[0]] + .[3:])'; g3run
g3row "H2c must-PASS: the deploy rule reordered after ssh./registry. verifies green" "p_tls_ok 2"
# (#13782 Q4) Rules the "deploy." prefix read never sees, and the config-level defaults every rule inherits.
cfg_mut '.result.config.ingress |= ([{hostname: "*.soleur.ai", service: "http://10.0.1.12:9000"}] + .)'; g3run
g3row "P1: a wildcard *.<base> rule above the deploy. rule reds on the first-match walk, naming it" 'p_fm_red 0 "*.soleur.ai -> http://10.0.1.12:9000"'
cfg_mut '.result.config.ingress |= ([{hostname: "DEPLOY.soleur.ai", service: "http://10.0.1.12:9000"}] + .)'; g3run
g3row "P3: a DEPLOY. case variant above the deploy. rule reds on the first-match walk" 'p_fm_red 0 "DEPLOY.soleur.ai -> http://10.0.1.12:9000"'
cfg_mut '.result.config.ingress |= ([{hostname: "*.example.org", service: "http://10.0.1.12:9000"}, .[0], {hostname: "*.soleur.ai", service: "http://10.0.1.12:9000"}] + .[1:])'; g3run
g3row "P1b: a foreign wildcard above and a *.<base> wildcard below the deploy. rule pass the first-match walk, and the closed rule set reds" \
  'p_closed_red && grep -qxF "ok: the first live ingress rule that matches deploy.soleur.ai is the deploy. rule itself (rule 1)" "$G3/out"'
cfg_mut '.result.config.originRequest = {noTLSVerify: true}'; g3run
g3row "P2: a config-level noTLSVerify true (inherited by a deploy. rule that omits it) reds" 'p_cfg_red noTLSVerify true'
cfg_mut '.result.config.ingress[0].originRequest.bastionMode = true'; g3run
g3row "P5: bastionMode true on the deploy. rule reds" 'p_tls_red bastionMode true'
cfg_mut '.result.config.originRequest = {caPool: "/etc/soleur/other.pem"}'; g3run
g3row "P12: a section-(a) mismatch ends with the remedy line, naming both a failed read and drift, and the re-push command" \
  'p_cfg_red caPool "\"/etc/soleur/other.pem\"" && grep -qF "does not match tunnel.tf, or could not be read (the lines above name which)" "$G3/out" && grep -qF "If a read failed, fix that read and re-run this step." "$G3/out" && grep -qF "gh workflow run apply-web-platform-infra.yml --ref main -f apply_target=manual-rerun" "$G3/out"'
g3row "P11: a config-level caPool reds on its own message (the deploy. rule's caPool outranks it only when set), not the generic config one" \
  'p_cfg_red caPool "\"/etc/soleur/other.pem\"" && grep -qF "every rule without its own caPool inherits it (the deploy. rule'"'"'s own caPool, checked exactly above, outranks it only when set)" "$G3/out" && ! grep -qF "inherits it, and " "$G3/out" && ! grep -qF "does not reach the deploy. hop" "$G3/out"'
# (#13782 Q6) One JSON line per rule: a comma stays inside its value, null is absent, a string "false" is not false.
cfg_mut '.result.config.ingress[0].originRequest.caPool = "/etc/soleur/webhook-tls-ca.pem,/etc/soleur/webhook-tls-ca.pem"'; g3run
g3row "Q6a: a comma inside caPool is one value, and it reds" 'p_tls_red caPool "\"/etc/soleur/webhook-tls-ca.pem,/etc/soleur/webhook-tls-ca.pem\""'
cfg_mut '.result.config.ingress[0].originRequest.noTLSVerify = null | .result.config.originRequest = {noTLSVerify: null, caPool: null}'; g3run
g3row "Q6b must-PASS: a JSON-null noTLSVerify on the rule and null config-level defaults read as absent and verify green" p_tls_ok
cfg_mut '.result.config.ingress[0].originRequest.noTLSVerify = "false"'; g3run
g3row "Q6c: a string \"false\" noTLSVerify is not the boolean false, and it reds" 'p_tls_red noTLSVerify "\"false\""'
cfg_mut 'del(.result.config.ingress[0])'; g3run
g3row "Q6d: zero deploy. rules reds every rule-scope TLS check (none passes vacuously) and the first-match walk" \
  '[[ "$G3RC" -ne 0 ]] && [[ "$(grep -cE "^::error::live deploy\. originRequest (caPool|noTLSVerify|originServerName|httpHostHeader|bastionMode|proxyType): there is no deploy\. rule to check" "$G3/out")" -eq 6 ]] && ! grep -qF "ok: live deploy. originRequest" "$G3/out" && p_fm_red 4 "<catch-all> -> http_status:404"'
# (#13782 fix round 2) First-match holes the prefix read cannot see, and the measured production shape.
cfg_mut '.result.config.ingress |= ([{hostname: "deploy.soleur.ai", path: "/hooks/.*", service: "https://10.0.1.12:9443", originRequest: {caPool: "/etc/soleur/webhook-tls-ca.pem"}}] + .)'; g3run
g3row "P4: a path-scoped deploy.<base> rule above the deploy. rule (full TLS posture copied) reds on the first-match walk, naming its path" \
  'p_fm_red 0 "deploy.soleur.ai path=/hooks/.* -> https://10.0.1.12:9443"'
# shellcheck disable=SC2034  # read inside P6's g3row predicate string, which g3row evals
FW_DEPLOY="$(jq -rn '"\uff44\uff45\uff50\uff4c\uff4f\uff59"')"  # fullwidth "deploy", kept as escapes so this file stays ASCII
cfg_mut '.result.config.ingress |= ([{hostname: "\uff44\uff45\uff50\uff4c\uff4f\uff59.soleur.ai", service: "http://10.0.1.12:9000"}] + .)'; g3run
g3row "P6: a non-ASCII (fullwidth) deploy. spelling above the deploy. rule reds on the first-match walk (fail closed)" \
  'p_fm_red 0 "${FW_DEPLOY}.soleur.ai -> http://10.0.1.12:9000"'
cfg_mut '.result.config.ingress |= (.[0:1] + [{hostname: "\uff44\uff45\uff50\uff4c\uff4f\uff59.soleur.ai", service: "http://10.0.1.12:9000"}] + .[1:])'; g3run
g3row "P6b: the same non-ASCII rule BELOW the deploy. rule passes the first-match walk, and the closed rule set reds" \
  'p_closed_red && grep -qxF "ok: the first live ingress rule that matches deploy.soleur.ai is the deploy. rule itself (rule 0)" "$G3/out"'
cfg_mut '.result.config.ingress |= (.[0:3] + [{hostname: 7, service: "http://10.0.1.12:9000"}] + .[3:])'; g3run
g3row "P7: a numeric hostname reds rc 1 with named lines (route read and first-match walk), never a silent set -e exit, before any deploy-status call" \
  '[[ "$G3RC" -eq 1 ]] && [[ "$(grep -cE "^::error::could not read the live ingress rules for (deploy|ssh|registry)\. \(the helper failed" "$G3/out")" -eq 3 ]] && grep -qF "::error::could not walk the live ingress rules for deploy.soleur.ai" "$G3/out" && [[ "$(n_any)" -eq 0 ]]'
# The production shape measured read-only (#13782): config-level originRequest {}, a rule that sets originRequest carries
# every provider default, a rule that does not carries null.
cfg_mut '(.result.config.originRequest = {}) | (.result.config.ingress[0].originRequest = {caPool: "/etc/soleur/webhook-tls-ca.pem", proxyType: "", bastionMode: false, http2Origin: false, noTLSVerify: false, originServerName: "", httpHostHeader: "", proxyAddress: "127.0.0.1", proxyPort: 0, connectTimeout: 5, keepAliveTimeout: 90, keepAliveConnections: 100, noHappyEyeballs: false, disableChunkedEncoding: false, tlsTimeout: 10, tcpKeepAlive: 30}) | (.result.config.ingress[1].originRequest = null) | (.result.config.ingress[2].originRequest = {caPool: "", proxyType: "", bastionMode: false, http2Origin: false, noTLSVerify: false, originServerName: "", httpHostHeader: "", proxyAddress: "127.0.0.1", connectTimeout: 5, noHappyEyeballs: true})'; g3run
g3row "LIVE0 must-PASS: the measured production shape (config {}, every provider default on a rule with originRequest, null elsewhere) verifies green" p_tls_ok
cfg "tcp://10.0.1.30:5000"; G3_DEPLOY_SEQ="200 200 502" g3run
g3row "D13: a 200 at reachability then a 502 after the pickup wait reds (origin-not-serving names :9443 and the terminator)" \
  '[[ "$G3RC" -ne 0 ]] && grep -qxF "SOLEUR_TUNNEL_VERIFY cause=origin-not-serving tunnel=${NEW_TUN} connections=1" "$G3/out" && grep -qF "the pinned origin 10.0.1.12:9443 (stunnel4 TLS terminator" "$G3/out" && [[ "$(n_status)" -eq 3 ]] && one_marker'
G3_DEPLOY_SEQ="200 200 200 502" g3run
g3row "D13b: the third post-pickup check failing still reds (all 3 must be 200)" '[[ "$G3RC" -ne 0 ]] && [[ "$(n_status)" -eq 4 ]]'
cfg "tcp://10.0.1.30:5000"
# ─── #12868 Guard 4: one closed rule per web host, and each hostname answered by its own host ──────────────────────────
# Fixture order: 0 deploy., 1 ssh., 2 registry., 3 deploy-web-1., 4 deploy-web-2., 5 catch-all.
lines_ok() { [[ "$G3RC" -eq 0 ]] || return 1; local l; for l in "$@"; do grep -qxF "$l" "$G3/out" || return 1; done; }
p_hostcfg_ok() {
  lines_ok "ok: live deploy-web-1. ingress service == https://10.0.1.12:9443" "ok: live deploy-web-2. ingress service == https://10.0.1.13:9443" \
    "ok: live deploy-web-2. originRequest caPool is \"${TLS_CA}\" on every deploy-web-2. rule (1)" \
    "ok: live ingress rule set is exactly tunnel.tf's (6 rules, no path)"
}
STAMP="refuses a request without the service token with Cloudflare Access's own stamp"
p_hosts_ok() {
  lines_ok "ok: deploy.soleur.ai ${STAMP}" "ok: ssh.soleur.ai ${STAMP}" "ok: registry.soleur.ai ${STAMP}" "ok: deploy-web-1.soleur.ai ${STAMP}" "ok: deploy-web-2.soleur.ai ${STAMP}" \
    "ok: deploy-web-1.soleur.ai answered 6 consecutive signed reads as hetzner-4401" \
    "ok: deploy-web-2.soleur.ai answered 6 consecutive signed reads as hetzner-4402"
}
# p_host_red <host> <reason>: red with one per-host marker line naming both.
p_host_red() { [[ "$G3RC" -ne 0 ]] && grep -qxF "SOLEUR_TUNNEL_VERIFY cause=per-host-route tunnel=${NEW_TUN} connections=unread host=$1 reason=$2" "$G3/out" && grep -qxF "cause=per-host-route" "$G3/gh_output" && one_marker; return; }
# p_marks <n> <host> <reason>: red, n marker lines in all, one of them naming this host and reason.
p_marks() { [[ "$G3RC" -ne 0 && "$(grep -c "^SOLEUR_TUNNEL_VERIFY " "$G3/out")" -eq "$1" ]] && grep -qxF "SOLEUR_TUNNEL_VERIFY cause=per-host-route tunnel=${NEW_TUN} connections=unread host=$2 reason=$3" "$G3/out" && [[ "$(cat "$G3/gh_output")" == "cause=per-host-route" ]]; return; }
p_hosts_stop() { [[ "$G3RC" -ne 0 ]] && grep -qF "::error::could not resolve every web host's key, private_ip and server id" "$G3/out" && ! grep -q . "$G3/curl.log"; return; }
cfg "tcp://10.0.1.30:5000"; g3run
g3row "HR0 must-PASS: part deploy verifies both per-host rules and the closed set, and requests no per-host hostname" \
  'p_hostcfg_ok && ! grep -qF "//deploy-web-" "$G3/curl.log"'
G3_PART=hosts g3run
g3row "HR0b must-PASS: part hosts verifies the Access refusal on all five tunnel hostnames and both host ids, and reads no config" \
  'p_hosts_ok && ! grep -qF "api.cloudflare.com" "$G3/curl.log"'
G3_PART=host g3run
g3row "HR0c: an unknown part is refused before any network call, never read as a pass" '[[ "$G3RC" -eq 64 ]] && ! grep -q . "$G3/curl.log"'
cfg_mut '.result.config.ingress |= ((.[3].service) as $a | (.[4].service) as $b | .[3].service = $b | .[4].service = $a)'; g3run
g3row "HR1: swapped web-1 and web-2 origins red on both hostnames, before any deploy-status call" \
  '[[ "$G3RC" -ne 0 ]] && [[ "$(n_any)" -eq 0 ]] && [[ "$(grep -cE "^::error::live deploy-web-[12]\. ingress service is" "$G3/out")" -eq 2 ]]'
cfg_mut '.result.config.ingress |= (.[0:3] + [{hostname: "*.soleur.ai", service: "https://10.0.1.12:9443"}] + .[3:])'; g3run
g3row "HR2: a wildcard above the per-host rules (below deploy.) reds on the closed set" p_closed_red
cfg_mut '.result.config.ingress |= (.[0:5] + [.[4]] + .[5:])'; g3run
g3row "HR3: a second identical rule for a per-host hostname after a compliant first reds" p_closed_red
cfg_mut 'del(.result.config.ingress[4].originRequest.caPool)'; g3run
g3row "HR4: ca_pool removed from the second per-host rule only reds, naming that rule" \
  '[[ "$G3RC" -ne 0 ]] && grep -qF "::error::live deploy-web-2. originRequest caPool is '"'"'absent'"'"' on deploy-web-2. rule 1 of 1, expected" "$G3/out" && [[ "$(n_any)" -eq 0 ]]'
cfg_mut '.result.config.ingress[3].originRequest.noTLSVerify = true'; g3run
g3row "HR4b: verification off on one per-host rule reds" '[[ "$G3RC" -ne 0 ]] && grep -qF "::error::live deploy-web-1. originRequest noTLSVerify is '"'"'true'"'"'" "$G3/out"'
cfg_mut '.result.config.ingress |= (.[0:5] + [{hostname: "extra.soleur.ai", service: "tcp://10.0.1.30:5000"}] + .[5:])'; g3run
g3row "HR5: an ordinary extra hostname added outside Terraform reds on the closed set, naming it" 'p_closed_red && grep -qF "extra.soleur.ai" "$G3/out"'
cfg_mut '.result.config.ingress[4].path = "/hooks/deploy"'; g3run
g3row "HR6: a path on a per-host rule reds on the closed set" p_closed_red
cfg_mut '.result.config.ingress[1].path = "/x"'; g3run
g3row "HR6b: a path on the ssh. rule reds on the closed set (every named rule)" p_closed_red
for rule in "1 ssh" "2 registry"; do
  for kv in "bastionMode true" 'proxyType "socks"'; do
    cfg_mut ".result.config.ingress[${rule% *}].originRequest.${kv% *} = ${kv#* }"; g3run
    g3row "HR6c/${rule#* }/${kv% *}: this key on the ${rule#* }. rule reds (a token holder could choose the destination)" \
      '[[ "$G3RC" -ne 0 ]] && grep -E "^::error::live '"${rule#* }"'\. originRequest '"${kv% *}"' is" "$G3/out" | grep -cF "a token holder could then choose the destination" >/dev/null && [[ "$(n_any)" -eq 0 ]]'
  done
done
cfg_mut 'del(.result.config.ingress[4])'; g3run
g3row "HR7: a missing per-host rule reds" 'p_closed_red && grep -qF "::error::live tunnel config has NO ingress rule for deploy-web-2." "$G3/out"'
cfg_mut '.result.config.ingress[5].service = "https://10.0.1.12:9443"'; g3run
g3row "HR7b: a catch-all that serves an origin instead of http_status:404 reds on the closed set" p_closed_red
cfg "tcp://10.0.1.30:5000"
G3_PART=hosts   # every row from here to HR13 drives the data-plane part
G3_HOST_ANSWERS="web-2=4401" g3run
g3row "HR8: deploy-web-2. answered by web-1's server reds as wrong-host" 'p_host_red deploy-web-2.soleur.ai wrong-host && grep -qF "hetzner-4401" "$G3/out"'
G3_HOST_ANSWERS="web-1=4402@8" g3run
g3row "HR8b: one wrong answer on the last of the consecutive reads reds (not any-of-N)" 'p_host_red deploy-web-1.soleur.ai wrong-host'
# Each fault on web-2 alone: a check that only judges the first host, or carries its verdict over, stays green here.
for only in web-1 web-2; do
  h="deploy-${only}.soleur.ai"
  G3_ONLY="$only" G3_HOST_PREFIX="machine-" g3run
  g3row "HR9/${only}: a host_id that stays the machine-id fallback reds as host-unidentified, never as a match" "p_host_red $h host-unidentified"
  G3_ONLY="$only" G3_HOST_CODE=502 g3run
  g3row "HR10/${only}: a per-host origin that does not serve reds as not-serving" "p_host_red $h not-serving"
  G3_ONLY="$only" G3_HOST_CODE=502 G3_HOST_HDR="cf-access-domain: x" g3run
  g3row "HR10b/${only}: a stamped 502 is still a host that does not serve, not a refused token" "p_host_red $h not-serving"
  G3_ONLY="$only" G3_HOST_CODE=403 G3_HOST_HDR="cf-access-domain: x" g3run
  g3row "HR11/${only}: Access refusing the service token reds as access-refused" "p_host_red $h access-refused"
  G3_ONLY="$only" G3_HOST_CODE=302 G3_HOST_HDR="location: https://synthteam.cloudflareaccess.com/cdn-cgi/access/login/x" g3run
  g3row "HR11e/${only}: a signed read sent to the Access login is a refused token, not a host that does not serve" "p_host_red $h access-refused"
  G3_ONLY="$only" G3_HOST_CODE=403 g3run
  g3row "HR11b/${only}: an unstamped 403 with the token is the webhook's refusal, not a dead terminator" "p_host_red $h origin-refused"
  G3_ONLY="$only" G3_HOST_CODE=404 g3run
  g3row "HR11d/${only}: a signed 404 is a missing route or hook, not a dead terminator" "p_host_red $h no-route"
  G3_ONLY="$only" G3_HOST_CODE=000 g3run
  g3row "HR11c/${only}: no answer to the signed reads is that host not serving (Access was just proven), not unreachable" "p_host_red $h not-serving"
done
for only in deploy ssh registry web-1 web-2; do
  h="deploy-${only}.soleur.ai"; [[ "$only" == web-* ]] || h="${only}.soleur.ai"
  G3_ONLY="$only" G3_ANON_HDR="" g3run
  g3row "HR12/${only}: a bare 403 to a request without the service token is a failure (the webhook answered, not Access)" "p_host_red $h access-unstamped"
  G3_ONLY="$only" G3_ANON_CODE=200 g3run
  g3row "HR12c/${only}: a 200 without the service token reds even when stamped" "p_host_red $h access-unstamped"
done
G3_ONLY=web-2 G3_ANON_HDR="" G3_HOST_ANSWERS="web-1=4402" g3run
g3row "HR12d: an open hostname is reported even when an earlier host is at fault, and no signed read is made first" \
  'p_host_red deploy-web-2.soleur.ai access-unstamped && ! grep -qF "consecutive signed reads" "$G3/out" && [[ "$(grep -cF "//deploy-web-1." "$G3/curl.log")" -eq 1 ]]'
G3_ANON_HDR="" g3run
g3row "HR12e: every open hostname is reported, not only the first" 'p_marks 5 ssh.soleur.ai access-unstamped && p_marks 5 deploy-web-2.soleur.ai access-unstamped'
G3_ONLY=web-1 G3_ANON_HDR="" G3_ANON_SEQ="403 403 403 403 302" G3_ANON_CODE=302 g3run
g3row "HR12f: five unstamped answers are needed before a hostname is called open (four, then one more)" \
  'p_host_red deploy-web-1.soleur.ai access-unstamped && [[ "$(grep -cF "//deploy-web-1." "$G3/curl.log")" -eq 5 ]]'
G3_ANON_CODE=302 G3_ANON_HDR="location: https://team.cloudflareaccess.com/cdn-cgi/access/login/x" g3run
g3row "HR12b must-PASS: a redirect to the Access login is a refusal" p_hosts_ok
for blip in web-1@8=machine web-2@5=000; do
  G3_HOST_BLIP="$blip" g3run
  g3row "HR14/${blip} must-PASS: one missed read is repeated once, and six matches are still required" \
    'p_hosts_ok && [[ "$(grep -cF "//deploy-${blip%%@*}.soleur.ai/" "$G3/curl.log")" -eq 9 ]]'
done
G3_HOST_BLIP="web-1@5=000 web-2@5=machine" g3run
g3row "HR14d must-PASS: the one repeat is per host, not per run" p_hosts_ok
G3_HOST_BLIP="web-2@5=machine web-2@6=000" g3run
g3row "HR14b: a second missed read on one host reds" 'p_host_red deploy-web-2.soleur.ai not-serving'
G3_HOST_BLIP="web-2@5=502" g3run
g3row "HR14c: one 502 among the consecutive reads is never repeated (one connector may not reach the host)" 'p_host_red deploy-web-2.soleur.ai not-serving'
G3_HOSTS_RC=1 g3run
g3row "HR13c: part hosts stops on a failing host read too" p_hosts_stop
G3_PART=""
for raw in "" '"[]"' '"[[\"web-1\",\"10.0.1.12\"]]"' '"[[\"web-1\",\"10.0.1.12\",\"44x\"]]"' '"[[\"web-1\",\"x10.0.1.12\",\"4401\"]]"' '"[[\"web|1\",\"10.0.1.12\",\"4401\"]]"'; do
  G3_HOSTS_RAW="$raw" g3run
  g3row "HR13: a host read of [${raw}] stops before any network call" p_hosts_stop
done
G3_NO_IDS=1 g3run
g3row "HR13d must-PASS: part deploy asks for no server id, so a host missing from state cannot stop deploy.'s own check" p_hostcfg_ok
G3_PART=hosts G3_NO_IDS=1 g3run
g3row "HR13e: part hosts does need the ids, and stops without them" p_hosts_stop
G3_HOSTS_RC=1 g3run
g3row "HR13b: a failing host read (rc 1) stops before any network call, even when it printed the rows" p_hosts_stop
cfg "tcp://10.0.1.30:5000"
# The helper itself (scripts/lib/tunnel-config-read.sh), sourced directly.
tcr_lib="$REPO_ROOT/scripts/lib/tunnel-config-read.sh"
jq -nc '{result: {config: {ingress: [
  {hostname: "deploy.soleur.ai", service: "https://10.0.1.12:9443", originRequest: {caPool: "/etc/soleur/webhook-tls-ca.pem", noTLSVerify: false}},
  {hostname: "deploy.soleur.ai", service: "https://10.0.1.12:9443"},
  {hostname: "ssh.soleur.ai", service: "ssh://10.0.1.12:22", originRequest: {noTLSVerify: true}},
  {service: "http_status:404"}]}}}' >"$G3/lib.json"
# shellcheck source=scripts/lib/tunnel-config-read.sh disable=SC1090  # the lib path, or MLIB1's mutant of it
lib_q() { ( source "$1" && tunnel_config_route_origin_request "$G3/lib.json" "$2" "$3" ) 2>/dev/null; }
g3row "LIB1: an explicit noTLSVerify false prints false, and a rule with no originRequest prints absent (one line per rule)" \
  '[[ "$(lib_q "$tcr_lib" deploy noTLSVerify)" == $'"'"'false\nabsent'"'"' ]]'
g3row "LIB2: a rule with no originRequest prints absent for every key; a string prints as JSON" \
  '[[ "$(lib_q "$tcr_lib" deploy caPool)" == $'"'"'"/etc/soleur/webhook-tls-ca.pem"\nabsent'"'"' && "$(lib_q "$tcr_lib" deploy originServerName)" == $'"'"'absent\nabsent'"'"' && "$(lib_q "$tcr_lib" deploy httpHostHeader)" == $'"'"'absent\nabsent'"'"' ]]'
g3row "LIB3: only rules under the route are read (the ssh. rule's noTLSVerify true never leaks into deploy.)" '[[ "$(lib_q "$tcr_lib" ssh noTLSVerify)" == "true" ]]'
python3 - "$tcr_lib" "$G3/tcr-alt.sh" <<'PY3'
import sys
s = open(sys.argv[1]).read(); old = s
s = s.replace('if ($o|has($k)) and $o[$k] != null then ($o[$k]|tojson) else "absent" end', '($o[$k] // "absent" | if . == "absent" then . else tojson end)', 1)
assert s != old, "MLIB1 mutation did not land"
open(sys.argv[2], "w").write(s)
PY3
g3row "MLIB1: the // fallback (instead of has) turns an explicit false into absent, which LIB1 catches" \
  '! cmp -s "$tcr_lib" "$G3/tcr-alt.sh" && [[ "$(lib_q "$G3/tcr-alt.sh" deploy noTLSVerify)" == $'"'"'absent\nabsent'"'"' ]]'

# Mutation proof: each Guard 3 row reds when its guard is removed. The mutant runs from a mirror of the repo layout
# (the script resolves its infra dir from its own location and sources ../../../scripts/ on the failure path).
assert_fixture_dir "$G3"
mkdir -p "$G3/tree/apps/web-platform/infra/scripts" "$G3/tree/scripts/lib"
cp "$REPO_ROOT/scripts/tunnel-connector-census.sh" "$G3/tree/scripts/"
cp "$REPO_ROOT/scripts/lib/doppler-read.sh" "$G3/tree/scripts/lib/"
cp "$REPO_ROOT/scripts/lib/tunnel-config-read.sh" "$G3/tree/scripts/lib/"
cp "$REPO_ROOT/scripts/lib/jump-holder.sh" "$G3/tree/scripts/lib/"
cp "$REPO_ROOT/scripts/derive-app-domain-base.sh" "$G3/tree/scripts/"
cp "$INFRA_ABS/variables.tf" "$G3/tree/apps/web-platform/infra/"
g3mut() { # <name> <python-snippet editing s> -> $G3/tree/apps/web-platform/infra/scripts/<name>.sh
  python3 - "$TARGET" "$G3/tree/apps/web-platform/infra/scripts/$1.sh" "$2" <<'PY'
import sys
s = open(sys.argv[1]).read(); old = s
exec(sys.argv[3])
assert s != old, "mutation did not land"
open(sys.argv[2], "w").write(s)
PY
}
MUT="$G3/tree/apps/web-platform/infra/scripts"
g3mut m_state 's = s.replace("TUNNEL_ID=$(terraform output -raw cf_tunnel_id 2>/dev/null || true)", "TUNNEL_ID=$(terraform state show cloudflare_zero_trust_tunnel_cloudflared.web 2>/dev/null | awk \x27/^[[:space:]]*id[[:space:]]*=/ { gsub(/\"/, \"\", $3); print $3; exit }\x27)", 1)' || fails=1
cfg "tcp://10.0.1.30:5000"; g3run "$MUT/m_state.sh"
g3row "MG3-1: a script reading the OLD state address fails the must-PASS predicate" '! p_reads_soleur_tunnel'
# The two "reads Doppler CF_ACCOUNT_ID again" mutants substitute the stub Doppler VALUE (the old account) rather
# than a literal Doppler command, so this test file carries no credential read shape for the trio census to key on.
g3mut m_doppler 's = s.replace("TUNNEL_ACCOUNT_ID=$(terraform output -raw cf_tunnel_account_id 2>/dev/null || true)", "TUNNEL_ACCOUNT_ID=$(printenv STUB_DOPPLER_CF_ACCOUNT_ID)", 1)' || fails=1
g3run "$MUT/m_doppler.sh"
g3row "MG3-4: a script reading the account from Doppler CF_ACCOUNT_ID again fails the must-PASS predicate" '! p_reads_soleur_tunnel'
g3mut m_noreg 's = s.replace(" \"registry|tcp://${REGISTRY_ENDPOINT}\"; do", "; do", 1).replace("[[ \"$n_checked\" -eq 3 ]]", "[[ \"$n_checked\" -eq 2 ]]", 1)' || fails=1
cfg "http://10.0.1.30:5000"; g3run "$MUT/m_noreg.sh"
g3row "MG3-2: without the registry. pair, row 2's http:// registry rule would verify GREEN (row 2 depends on it)" '[[ "$G3RC" -eq 0 ]]'
g3mut m_skip0 's = s.replace("  # Each cause gets its own annotation;", "  [[ \"$VERIFY_CAUSE\" == \"no-connector\" ]] \x26\x26 exit 0\n  # Each cause gets its own annotation;", 1)' || fails=1
cfg "tcp://10.0.1.30:5000"; conns 0; G3_DEPLOY_CODE=530 g3run "$MUT/m_skip0.sh"
g3row "MG3-T1: a green skip at zero connectors (the rejected advisor fork) fails T1's non-zero-exit predicate" '[[ "$G3RC" -eq 0 ]]'
g3mut m_oldconn 's = s.replace("accounts/${TUNNEL_ACCOUNT_ID}/cfd_tunnel/${TUNNEL_ID}/connections", "accounts/$(printenv STUB_DOPPLER_CF_ACCOUNT_ID)/cfd_tunnel/${TUNNEL_ID}/connections", 1)' || fails=1
conns 0; G3_DEPLOY_CODE=530 g3run "$MUT/m_oldconn.sh"
g3row "MG3-T1c: a census read pointed at the old account fails T1's predicate (the stub refuses it)" '! p_t1 && grep -qF "$OLD_ACCT" "$G3/refused.log"'
conns 1
# An unknown census verdict must read as unmeasured. A census lib whose classifier answers a verdict the script does not know:
assert_fixture_dir "$G3"
mkdir -p "$G3/fv/apps/web-platform/infra/scripts" "$G3/fv/scripts/lib"
printf 'classify_connector_census() { echo "future_verdict 2"; }\n' >"$G3/fv/scripts/tunnel-connector-census.sh"
cp "$REPO_ROOT/scripts/lib/doppler-read.sh" "$G3/fv/scripts/lib/"
cp "$REPO_ROOT/scripts/lib/tunnel-config-read.sh" "$G3/fv/scripts/lib/"
cp "$REPO_ROOT/scripts/lib/jump-holder.sh" "$G3/fv/scripts/lib/"
cp "$REPO_ROOT/scripts/derive-app-domain-base.sh" "$G3/fv/scripts/"
cp "$INFRA_ABS/variables.tf" "$G3/fv/apps/web-platform/infra/"
cp "$TARGET" "$G3/fv/apps/web-platform/infra/scripts/v.sh"
G3_DEPLOY_CODE=502 g3run "$G3/fv/apps/web-platform/infra/scripts/v.sh"
g3row "T5: an unknown census verdict -> cause=connections-unreadable connections=unknown (never origin-not-serving)" \
  '[[ "$G3RC" -ne 0 ]] && grep -qxF "SOLEUR_TUNNEL_VERIFY cause=connections-unreadable tunnel=${NEW_TUN} connections=unknown" "$G3/out"'
# #12867 C-a (F7, J-8): under_expected means a connector IS live, so it joins the ok|multi_connector arm. The verifier
# passes no expected value: a classifier called with a third argument answers a verdict the script does not know.
printf 'classify_connector_census() { if (( $# == 2 )); then echo "under_expected 1"; else echo "passed_expected 1"; fi; }\n' >"$G3/fv/scripts/tunnel-connector-census.sh"
G3_DEPLOY_CODE=502 g3run "$G3/fv/apps/web-platform/infra/scripts/v.sh"
g3row "T6: under_expected (a live connector, fewer than the holders) -> cause=origin-not-serving connections=1, and no expected value is passed" \
  '[[ "$G3RC" -ne 0 ]] && grep -qxF "SOLEUR_TUNNEL_VERIFY cause=origin-not-serving tunnel=${NEW_TUN} connections=1" "$G3/out" && one_marker'

# #13149 mutants: each asserts its own observable, never only a non-zero exit (rc 127 or a broken -chdir must not count).
OLD_READ='s = s.replace("<<<\x27jsonencode([var.web_hosts[\"web-1\"].private_ip, local.registry_endpoint])\x27", "<<<$\x27var.web_hosts[\"web-1\"].private_ip\\nlocal.registry_endpoint\x27", 1)
for i in (0, 1):
    old_s = s; s = s.replace("jq -r \x27fromjson[%d]\x27 <<<\"$CONSOLE_OUT\" 2>/dev/null" % i, "sed -n %dp <<<\"$CONSOLE_OUT\" | tr -d \x27\"\x27" % (i + 1), 1); assert s != old_s'
g3mut m_two "$OLD_READ" || fails=1
cfg "tcp://10.0.1.30:5000"; g3run "$MUT/m_two.sh"
g3row "M1: the pre-#13149 two-expression read gets the endpoint as the IP (got '10.0.1.30:5000') and stops before curl" \
  'p_joint_stop && grep -qF "private_ip (got '"'"'10.0.1.30:5000'"'"')" "$G3/out"'
g3mut m_swap 's = s.replace("fromjson[0]", "fromjson[9]").replace("fromjson[1]", "fromjson[0]").replace("fromjson[9]", "fromjson[1]")' || fails=1
g3run "$MUT/m_swap.sh"
g3row "M2: swapped decode indices fail both shape checks, naming both values" \
  'p_joint_stop && grep -qF "private_ip (got '"'"'10.0.1.30:5000'"'"') and local.registry_endpoint (got '"'"'10.0.1.12'"'"')" "$G3/out"'
g3mut m_noip 's = s.replace("! \"$WEB1_IP\" =~ ^10\\.0\\.1\\.[0-9]{1,3}$ || ", "", 1)' || fails=1
G3_CONSOLE_RAW="$RAW_BAD_IP" g3run "$MUT/m_noip.sh"
g3row "M3: without the IP half, F5's bad IP reaches the network" '! p_joint_stop && grep -qF "$CFG_URL" "$G3/curl.log"'
g3mut m_noep 's = s.replace(" || ! \"$REGISTRY_ENDPOINT\" =~ ^10\\.0\\.1\\.[0-9]{1,3}:[0-9]{1,5}$", "", 1)' || fails=1
G3_CONSOLE_RAW="$RAW_BAD_EP" g3run "$MUT/m_noep.sh"
g3row "M4: without the endpoint half, F6's bad endpoint reaches the network" '! p_joint_stop && grep -qF "$CFG_URL" "$G3/curl.log"'
g3mut m_exit0 's = s.replace("a blind check is worse than none.\"\n  exit 1", "a blind check is worse than none.\"\n  exit 0", 1)' || fails=1
G3_CONSOLE_RAW="" g3run "$MUT/m_exit0.sh"
g3row "M5: exit 0 after the annotation turns F1 green" '! p_joint_stop && [[ "$G3RC" -eq 0 ]] && grep -qF "via terraform console; one expression reads both" "$G3/out"'
DROP_CANON='n = s.count(" || \"$CONSOLE_OUT\" != \"$CANONICAL\" ]]"); assert n == 1; s = s.replace(" || \"$CONSOLE_OUT\" != \"$CANONICAL\" ]]", " ]]")'
g3mut m_ortrue 's = s.replace("|| WEB1_IP=\"\"", "|| true", 1).replace("|| REGISTRY_ENDPOINT=\"\"", "|| true", 1)'"; $DROP_CANON" || fails=1
G3_CONSOLE_RAW="$RAW_JUNK" g3run "$MUT/m_ortrue.sh"
g3row "M6: '|| true' decode guards without the encoding check accept F4's tuple-plus-junk (it reaches the network)" '! p_joint_stop && grep -qF "$CFG_URL" "$G3/curl.log"'
# PR-B puts the tf-var argv in scripts/lib/doppler-read.sh rather than in this script, so this
# mutation lands on the mirrored wrapper. The unmutated script copy proves the wrapper/strict-double boundary.
cp "$G3/tree/scripts/lib/doppler-read.sh" "$G3/doppler-read.sh.bak"
cp "$TARGET" "$MUT/m_argv.sh"
if python3 - "$G3/tree/scripts/lib/doppler-read.sh" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read(); old = s
s = s.replace('exec dop' + 'pler run --preserve-env -p soleur', 'exec dop' + 'pler run -p soleur', 1)
assert s != old, "wrapper mutation did not land"
open(p, "w").write(s)
PY
then
  g3run "$MUT/m_argv.sh"
  cp "$G3/doppler-read.sh.bak" "$G3/tree/scripts/lib/doppler-read.sh"
else
  fails=1
fi
g3row "M12: a read that drops --preserve-env is refused by the double (rc 64), so the argv pin is live" 'p_joint_stop && grep -qF "(console rc=64," "$G3/out"'
g3mut m_stderr 's = s.replace("registry_endpoint])\x27 2>/dev/null)", "registry_endpoint])\x27)", 1)' || fails=1
g3run "$MUT/m_stderr.sh"
g3row "M13: without 2>/dev/null the console's stderr reaches the log (control for the must-PASS absence)" '! p_reads_soleur_tunnel && grep -qF "stub console stderr" "$G3/out"'
g3mut m_noguard 's = s.replace(" || CONSOLE_RC=$?", "", 1)' || fails=1
G3_CONSOLE_RC=1 g3run "$MUT/m_noguard.sh"
g3row "M7: without the read guard, F7 dies before the annotation" '! p_joint_stop && [[ "$G3RC" -ne 0 ]] && ! grep -qF "via terraform console" "$G3/out" && ! grep -q . "$G3/curl.log"'
g3mut m_rcpass 's = s.replace("[[ \"$CONSOLE_RC\" -eq 0 ]] || CONSOLE_OUT=\"\"\n", "", 1)' || fails=1
G3_CONSOLE_RC=1 g3run "$MUT/m_rcpass.sh"
g3row "M8: without the rc refusal, F7's rc 1 tuple reaches the network" '! p_joint_stop && grep -qF "$CFG_URL" "$G3/curl.log"'
g3mut m_nocanon "$DROP_CANON" || fails=1
for i in "${!RAW_LOOSE[@]}"; do
  G3_CONSOLE_RAW="${RAW_LOOSE[$i]}" g3run "$MUT/m_nocanon.sh"
  g3row "M9.$i: without the encoding check, ${RAW_LOOSE_NAME[$i]} reaches the network" '! p_joint_stop && grep -qF "$CFG_URL" "$G3/curl.log"'
done
g3mut m_noexit 's = s.replace("a blind check is worse than none.\"\n  exit 1\n", "a blind check is worse than none.\"\n", 1)' || fails=1
G3_CONSOLE_RAW="$RAW_BAD_EP" g3run "$MUT/m_noexit.sh"
g3row "M10: without the block's exit, F6 prints the annotation, stays red and still reaches the network" \
  '! p_joint_stop && [[ "$G3RC" -ne 0 ]] && grep -qF "via terraform console; one expression reads both" "$G3/out" && grep -qF "$CFG_URL" "$G3/curl.log"'
g3mut m_rawecho 's = s.replace("${WEB1_IP//[[:cntrl:]]/?}", "${WEB1_IP}", 1)' || fails=1
G3_CONSOLE_RAW="$RAW_INJECT" g3run "$MUT/m_rawecho.sh"
g3row "M11: an unsanitized echo lets F11's value start a workflow command" 'grep -q "^::warning::INJECTED" "$G3/out"'
# #12867 J-a mutants: each J row reds when its guard is removed.
g3mut m_sshweb1 's = s.replace("\"ssh|ssh://${JUMP_IP}:22\"", "\"ssh|ssh://${WEB1_IP}:22\"", 1)' || fails=1
cfg "tcp://10.0.1.30:5000" "[]" "10.0.1.12" "10.0.1.70"; G3_JUMP_IP=10.0.1.70 g3run "$MUT/m_sshweb1.sh"
g3row "MJ1: an ssh. row pinned to web-1's address again turns J2 (holder bastion, edge at the bastion) red" '[[ "$G3RC" -ne 0 ]] && grep -qF "::error::live ssh. ingress service is" "$G3/out"'
cfg "tcp://10.0.1.30:5000"
g3mut m_nojumpshape 's = s.replace("! \"$JUMP_IP\" =~ ^10\\.0\\.1\\.[0-9]{1,3}$ || ", "", 1)' || fails=1
G3_JUMP_RAW='"x10.0.1.70"' g3run "$MUT/m_nojumpshape.sh"
g3row "MJ2: without the holder-address shape check, J6's prefixed address reaches the network" '! p_jump_stop && grep -qF "$CFG_URL" "$G3/curl.log"'
g3mut m_nojumpexit 's = s.replace("Refusing to verify the ssh. row against an unknown origin.\"\n  exit 1", "Refusing to verify the ssh. row against an unknown origin.\"", 1)' || fails=1
G3_JUMP_RC=1 g3run "$MUT/m_nojumpexit.sh"
g3row "MJ3: without the jump read's exit, J5 reaches the network" '! p_jump_stop && grep -qF "$CFG_URL" "$G3/curl.log"'
g3mut m_nojumpcanon 's = s.replace(" || \"$JUMP_OUT\" != \"$JUMP_CANONICAL\"", "", 1)' || fails=1
G3_JUMP_RAW=$'"10.0.1.70"\n"10.0.1.71"' g3run "$MUT/m_nojumpcanon.sh"
g3row "MJ4: without the one-encoding check, J8's two answers reach the network" '! p_jump_stop && grep -qF "$CFG_URL" "$G3/curl.log"'
# The helper's own success check, mutated in the mirrored tree.
cp "$G3/tree/scripts/lib/tunnel-config-read.sh" "$G3/tcr.bak"
python3 - "$G3/tree/scripts/lib/tunnel-config-read.sh" <<'PY2' || fails=1
import sys
p = sys.argv[1]; s = open(p).read(); old = s
s = s.replace('== "true" ]] || return 120', '== "true" ]] || return 0', 1)
assert s != old, "helper mutation did not land"
open(p, "w").write(s)
PY2
cp "$TARGET" "$MUT/m_tcr.sh"
jq -nc '{success: false, errors: []}' >"$G3/cfg.json"; g3run "$MUT/m_tcr.sh"
cp "$G3/tcr.bak" "$G3/tree/scripts/lib/tunnel-config-read.sh"
g3row "MT5: a helper whose success check is gone lets T5a's success:false body through (no annotation)" '! grep -qF "CF API configurations read failed" "$G3/out"'
cfg "tcp://10.0.1.30:5000"
# #13782 D13 mutant.
cfg "tcp://10.0.1.30:5000"
g3mut m_nopickup 's = s.replace("for check in 1 2 3; do", "for check in ; do", 1)' || fails=1
G3_DEPLOY_SEQ="200 200 502" g3run "$MUT/m_nopickup.sh"
g3row "MD13: without the post-pickup checks, D13's 200-then-502 verifies GREEN (D13 depends on them)" '[[ "$G3RC" -eq 0 ]]'
cfg "tcp://10.0.1.30:5000"

# #12868 mutants: each per-host row reds because of its own check.
G3_PART=hosts
g3mut m_hostid 's = s.replace("\"$got_id\" == \"hetzner-${id}\"", "\"$got_id\" == hetzner-*", 1)' || fails=1
G3_HOST_ANSWERS="web-2=4401" g3run "$MUT/m_hostid.sh"
g3row "MHR1: a host_id comparison that matches any server verifies HR8's wrong host GREEN" '[[ "$G3RC" -eq 0 ]]'
g3mut m_zeroconf 's = s.replace("for row in \"${HOST_ROWS[@]}\"; do # config plane", "for row in; do # config plane", 1)' || fails=1
G3_PART="" g3run "$MUT/m_zeroconf.sh"
g3row "MHR2: a config-plane host loop that checks zero hosts reds on its count" '[[ "$G3RC" -ne 0 ]] && grep -qF "::error::internal: checked 0 per-host routes, expected 2" "$G3/out"'
g3mut m_zerodata 's = s.replace("for row in \"${HOST_ROWS[@]}\"; do # data plane", "for row in; do # data plane", 1)' || fails=1
g3run "$MUT/m_zerodata.sh"
g3row "MHR3: a data-plane host loop that probes zero hosts reds on its count" '[[ "$G3RC" -ne 0 ]] && grep -qF "::error::internal: probed 0 per-host hostnames, expected 2" "$G3/out"'
g3mut m_nossh 's = s.replace("ANON_HOSTS=(\"deploy.${APP_DOMAIN_BASE}\" \"ssh.${APP_DOMAIN_BASE}\"", "ANON_HOSTS=(\"deploy.${APP_DOMAIN_BASE}\"", 1)' || fails=1
g3run "$MUT/m_nossh.sh"
g3row "MHR3b: dropping one hostname from the tokenless pass reds on the count" '[[ "$G3RC" -ne 0 ]] && grep -qF "::error::internal: read 4 hostnames without the token, expected 5" "$G3/out"'
g3mut m_notime 's = s.replace("HOST_PROBE_BUDGET_S=120\n", "HOST_PROBE_BUDGET_S=0\n", 1)' || fails=1
g3run "$MUT/m_notime.sh"
g3row "MHR4: with no time left, every hostname reds as out-of-time instead of passing or running on" 'p_marks 5 deploy.soleur.ai out-of-time && ! grep -q . "$G3/curl.log"'
# The rows below need the limit to run out. Their copy counts reads (12) instead of seconds, so a slow machine cannot change the result.
g3mut m_12 's = s.replace("HOST_PROBE_BUDGET_S=120\n", "HOST_PROBE_BUDGET_S=12\n", 1).replace("((SECONDS - HOST_T0 >= HOST_PROBE_BUDGET_S))", "(($(wc -l <\"$STUB_CURL_LOG\") >= HOST_PROBE_BUDGET_S))", 1); assert "wc -l <" in s' || fails=1
for code in 000 502 cut; do
  G3_ONLY=ssh G3_ANON_SEQ="$code" G3_ANON_HDR="" g3run "$MUT/m_12.sh"
  g3row "HR15/${code}: no usable answer without the token is retried to the limit, then reds as unreachable, never as open or as gated" \
    'p_host_red ssh.soleur.ai unreachable && [[ "$(grep -cF "//ssh.soleur.ai/" "$G3/curl.log")" -eq 8 ]]'
done
G3_ONLY=ssh G3_ANON_SEQ="200 200 000" G3_ANON_HDR="" g3run "$MUT/m_12.sh"
g3row "HR15b: unstamped answers followed by silence red as access-unstamped, not as a network fault" 'p_host_red ssh.soleur.ai access-unstamped'
# In the signed reads the limit runs out after Access was proven: a clock mutant jumps there.
g3mut m_late 's = s.replace("  HTTP_CODE=\"none\"\n", "  HTTP_CODE=\"none\"; if [[ \"$key\" == web-2 ]]; then HOST_T0=-999; fi\n", 1)' || fails=1
g3run "$MUT/m_late.sh"
g3row "HR15c: the limit running out before a later host's signed reads says that host was not read (HTTP none), never the previous host's code" \
  'p_host_red deploy-web-2.soleur.ai out-of-time && grep -qF "(last answer from it: HTTP none)" "$G3/out"'
G3_PART=""
cfg "tcp://10.0.1.30:5000"

# The real binary, on a synthesized provider-free root whose values all differ from the stub's, so a row whose real arm
# is not wired cannot stay green. Absent terraform is a FAIL under CI (the job pins it), a printed skip elsewhere.
if [[ -n "$REAL_TF" ]]; then
  mkdir -p "$G3/tfroot"
  cat >"$G3/tfroot/main.tf" <<'TF'
variable "web_hosts" {
  default = { web-1 = { private_ip = "10.0.1.77" }, web-2 = { private_ip = "10.0.1.78" } }
}
locals {
  registry_endpoint      = "10.0.1.88:5999"
  jump_holder_private_ip = "10.0.1.79"
  web_host_server_ids    = { web-1 = "5501", web-2 = "5502" }
}
TF
  cfg "tcp://10.0.1.88:5999" "[]" "10.0.1.77" "10.0.1.79" "10.0.1.78"
  G3_REAL_TF="$REAL_TF" g3run
  g3row "R1: the script's expression through the REAL terraform console resolves both values and verifies green" \
    'p_reads_soleur_tunnel && grep -qxF "ok: live deploy. ingress service == https://10.0.1.77:9443" "$G3/out" && grep -qxF "ok: live ssh. ingress service == ssh://10.0.1.79:22" "$G3/out" && grep -qxF "ok: live registry. ingress service == tcp://10.0.1.88:5999" "$G3/out" && grep -qxF "ok: live deploy-web-2. ingress service == https://10.0.1.78:9443" "$G3/out"'
  G3_PART=hosts G3_HOST_ANSWERS="web-1=5501 web-2=5502" G3_REAL_TF="$REAL_TF" g3run
  g3row "R1b: part hosts resolves both server ids through the REAL terraform console and verifies green" \
    'lines_ok "ok: deploy-web-1.soleur.ai answered 6 consecutive signed reads as hetzner-5501" "ok: deploy-web-2.soleur.ai answered 6 consecutive signed reads as hetzner-5502"'
  G3_REAL_TF="$REAL_TF" g3run "$MUT/m_two.sh"
  g3row "R2: the pre-#13149 two-expression read through the REAL binary gets only the last answer (got '10.0.1.88:5999')" \
    'p_joint_stop && grep -qF "private_ip (got '"'"'10.0.1.88:5999'"'"')" "$G3/out"'
  g3mut m_web2 's = s.replace("jsonencode([var.web_hosts[\"web-1\"]", "jsonencode([var.web_hosts[\"web-2\"]", 1)' || fails=1
  G3_REAL_TF="$REAL_TF" g3run "$MUT/m_web2.sh"
  g3row "R3: an expression reading web-2 fails the ingress comparison with web-2's address" \
    '[[ "$G3RC" -ne 0 ]] && grep -qF "live deploy. ingress service is '"'"'https://10.0.1.77:9443'"'"', expected '"'"'https://10.0.1.78:9443'"'"'" "$G3/out"'
  printf 'nope = 1\n' >"$G3/tfroot/terraform.tfvars"
  G3_REAL_TF="$REAL_TF" g3run
  g3row "R4: a warning the REAL binary prints on stdout stops the read (rc 0) and is never echoed" \
    'p_decode_stop && grep -qF "private_ip (got '"'"''"'"')" "$G3/out" && ! grep -qF "undeclared variable" "$G3/out" && grep -qF "terraform prints warnings on stdout" "$G3/out"'
  rm -f "$G3/tfroot/terraform.tfvars"
elif [[ -n "${CI:-}" ]]; then
  echo "FAIL: terraform is absent under CI, so the real-console rows did not run (the leg pins it with setup-terraform)"
  fails=1
else
  echo "SKIP: terraform is not installed; the real-console rows R1-R4 did not run"
fi

# Floor, exiting directly (not through g3fail): rows that silently stop running must not read as green.
# 5 of these are the real-binary rows, waived only on a local run without terraform. Decided here, outside the block that
# holds them, so deleting that block cannot lower the floor too.
G3_FLOOR=201  # #12868 PR 2: +76, from 125 (HR0-HR15, whose loops give more rows than labels, MHR1-MHR4, R1b, T2d); #13782 review round 5: +1 (P12). #13782 fix round 2: +5 (P4, P6, P6b, P7, LIVE0); review round: -2 (TLS6, MTLS3: the deleted n_tls_checked floor), +13 (L1-L3, P1, P1b, P2, P3, P5, P11, Q6a-Q6d); #13782 PR 2: +24 (TLS0-TLS7, H2a-H2c, D13 rows, LIB1-LIB3, MLIB1, TLS6, MD13, MTLS3); #12867 C-a: +1 (T6, under_expected); J-a: +17 (J0-J9, T5a/T5b, MJ1-MJ4, MT5); was 66
[[ -z "$REAL_TF" && -z "${CI:-}" ]] && G3_FLOOR=$((G3_FLOOR - 5))
[[ "$g3rows" -ge "$G3_FLOOR" ]] || { printf 'FAIL: only %s Guard 3 rows ran (floor %s)\n' "$g3rows" "$G3_FLOOR"; exit 1; }
[[ "$fails" -eq 0 ]] || exit 1
echo "OK (${g3rows} Guard 3 rows, floor ${G3_FLOOR})"
