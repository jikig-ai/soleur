#!/usr/bin/env bash
# cf-access-deploy-token-rotate.test.sh: battery for the --rotate-secret mode of
# scripts/cf-access-deploy-token-mint.sh (#9294, PR #13756).
# HARNESS: curl, doppler, gh, date and jq are PATH stubs over a per-case store. Every credential is
# synthetic. A stub refuses any call it does not model (exit 64 plus a refused.log line, asserted
# empty at the end). The final assertions scan output plus every recorded argv for every credential
# value. Stub log lines use the label `dp`, never the CLI name, so the trio census computes no key for
# this file (CTO F2, plan 2026-12-08).
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"
ulimit -c 0 2>/dev/null || true # the QUIT mutant row kills the script by SIGQUIT: no core file

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
SUT="$HERE/scripts/cf-access-deploy-token-mint.sh"
TUNNEL_TF="$HERE/tunnel.tf"
RUNBOOK="$REPO/knowledge-base/engineering/operations/runbooks/cloudflare-service-token-rotation.md"
GATE_LIB="$REPO/tests/scripts/lib/deploy-policy-gate.sh"
for f in "$SUT" "$TUNNEL_TF" "$RUNBOOK" "$GATE_LIB"; do
  [[ -f "$f" ]] || { printf '[FATAL] missing: %s\n' "$f" >&2; exit 2; }
done
REAL_JQ="$(command -v jq)" || { printf '[FATAL] jq is required\n' >&2; exit 2; }
REAL_DATE="$(command -v date)" || { printf '[FATAL] date is required\n' >&2; exit 2; }
# shellcheck source=/dev/null
source "$GATE_LIB" || { printf '[FATAL] cannot load %s\n' "$GATE_LIB" >&2; exit 2; }
declare -F deploy_policy_committed_ids >/dev/null || { printf '[FATAL] deploy_policy_committed_ids missing\n' >&2; exit 2; }

SBX="$(mktemp -d -t cf-rotate.XXXXXXXX)" || exit 2
trap 'rm -rf -- "$SBX"' EXIT
TREE="$SBX/tree"
mkdir -p "$SBX/bin" "$SBX/runs" "$SBX/ctl" "$TREE/apps/web-platform/infra/scripts" "$TREE/scripts/lib" || exit 2
ln -s "$REPO/scripts/lib/bearer-curl.sh" "$TREE/scripts/lib/bearer-curl.sh" || exit 2
ln -s "$REPO/scripts/lib/doppler-read.sh" "$TREE/scripts/lib/doppler-read.sh" || exit 2
cp "$SUT" "$TREE/apps/web-platform/infra/scripts/mint.sh" || exit 2
MINT0="$TREE/apps/web-platform/infra/scripts/mint.sh"
MINT="$MINT0"

NA=66d4f93f7397f196544e9fe84c3557c2
UUID=1755f023-7f9b-456b-90ca-97ce27d3420e
CI_SSH_UUID=72661962-376e-4f77-8b9a-5205d6bab3f4
BASE="https://api.cloudflare.com/client/v4/accounts/$NA/access/service_tokens"
FAKE_NOW=1800000000 # 2027-01-15T08:00:00Z, pinned so boundary rows never read the live clock
at() { "$REAL_DATE" -u -d "@$((FAKE_NOW + $1))" +%Y-%m-%dT%H:%M:%SZ; }
EXP="$(at 7200)"
S_ROTATE="synthetic-rotate-token-value"
S_MINTTOK="synthetic-mint-token-value"
S_ID="currentclientid0123456789.access"
S_OLD="currentsecret0123456789abcdef"
S_NEW="cfast_newsecret0123456789abcdef"
W1='soleur-infra-privileged/prd:CF_ACCESS_CLIENT_SECRET'
W2='soleur-deploy-channel/prd:CF_ACCESS_CLIENT_SECRET'

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
no() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; if [[ -n "${D:-}" && -f "$D/out" ]]; then sed 's/^/    /' "$D/out" | tail -n 8; fi; }
check() { if [[ "$1" -eq 0 ]]; then ok "$2"; else no "$2"; fi; }
# Instrument self-test: both helpers must move their own counter, and only theirs.
_p=$PASS; _f=$FAIL; ok "instrument probe" >/dev/null; no "instrument probe" >/dev/null
if [[ "$PASS" -ne $((_p + 1)) || "$FAIL" -ne $((_f + 1)) ]]; then printf '[FATAL] instrument\n' >&2; exit 2; fi
PASS=$_p; FAIL=$_f

# ---- stubs -------------------------------------------------------------------------------------
cat >"$SBX/bin/doppler" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
D="${STUB_DIR:?}"
v=""
if [[ " $* " == *" secrets set "* ]]; then v="$(cat)"; fi
no() { printf 'dp %s\n' "$*" >>"$D/refused.log"; exit 64; }
printf 'dp %s\n' "$*" >>"$D/argv.log"
# deliver <signal file>: signal the SUT once, after its pid is known, and record kill's own status.
deliver() {
  local i
  : >"$D/sig.sent"
  for i in $(seq 1 100); do [[ -s "$D/sutpid" ]] && break; sleep 0.05; done
  kill -s "$(cat "$D/sig.$1")" "$(cat "$D/sutpid")" 2>/dev/null; printf '%s' "$?" >"$D/sig.kill"
}
key() { printf '%s/store/%s__%s__%s' "$D" "$1" "$2" "$3"; }
holder() { case "$1/$2" in soleur-infra-privileged/prd|soleur-deploy-channel/prd|soleur-ssh-bridge/prd) return 0 ;; esac; return 1; }
if [[ $# -eq 7 && "$1 $2 $3 $4 $6" == "secrets --only-names --json -p -c" ]]; then
  holder "$5" "$7" || [[ "$5/$7" == soleur/prd_terraform ]] || no "$@"
  [[ ! -f "$D/nolist.$5.$7" ]] || exit 1
  ( shopt -s nullglob; for f in "$D/store/${5}__${7}__"*; do printf '%s\n' "${f##*__}"; done ) | REAL_JQ_PATH -Rn '[inputs | {(.): {}}] | add // {}'
  exit 0
fi
if [[ $# -eq 9 && "$1 $2 $4 $5 $6 $8" == "secrets get --plain --raw -p -c" ]]; then
  case "$7/$9/$3" in
    soleur-infra-privileged/prd/CF_API_TOKEN_ACCESS_ROTATE|soleur-infra-privileged/prd/CF_API_TOKEN_ACCESS_ROTATE_NEXT) ;;
    soleur-infra-privileged/prd/CF_ACCESS_CLIENT_ID|soleur-infra-privileged/prd/CF_ACCESS_CLIENT_SECRET) ;;
    soleur-deploy-channel/prd/CF_ACCESS_CLIENT_ID|soleur-deploy-channel/prd/CF_ACCESS_CLIENT_SECRET) ;;
    soleur-ssh-bridge/prd/CI_SSH_ACCESS_TOKEN_ID|soleur-ssh-bridge/prd/CI_SSH_ACCESS_TOKEN_SECRET) ;;
    soleur/prd_terraform/CF_API_TOKEN_ACCESS_MINT|soleur/prd_terraform/CF_API_TOKEN_ACCESS_MINT_NEXT) ;;
    *) no "$@" ;;
  esac
  f="$(key "$7" "$9" "$3")"
  [[ -f "$f" ]] || exit 1
  [[ ! -f "$D/getfail.$7.$9.$3" || "$(cat "$f")" != "$S_NEW" ]] || exit 1
  [[ ! -f "$D/getkill-new.$7.$9.$3" || "$(cat "$f")" != "$S_NEW" ]] || exit 137 # the timeout -s KILL fired
  [[ ! -f "$D/getempty.$7.$9.$3" ]] || exit 0 # a read that succeeds and prints nothing at all (zero bytes)
  cat "$f"; printf '\n'; exit 0
fi
if [[ $# -eq 9 && "$1 $2 $4 $5 $6 $8" == "secrets set --silent --no-interactive -p -c" ]]; then
  case "$7/$9/$3" in
    soleur-infra-privileged/prd/CF_ACCESS_CLIENT_SECRET|soleur-deploy-channel/prd/CF_ACCESS_CLIENT_SECRET) ;;
    soleur-ssh-bridge/prd/CI_SSH_ACCESS_TOKEN_SECRET) ;;
    *) no "$@" ;;
  esac
  [[ ! -f "$D/setfail.$7.$9.$3" ]] || exit 1
  [[ ! -f "$D/setfail-new.$7.$9.$3" || "$v" != "$S_NEW" ]] || exit 1
  [[ ! -f "$D/setkill.$7.$9.$3" ]] || exit 137 # the timeout -s KILL fired (any value, so the probe too)
  # setkill-landed-new: write succeeds on disk, THEN exits 137 (simulates timeout firing after write landed).
  if [[ -f "$D/setkill-landed-new.$7.$9.$3" && "$v" == "$S_NEW" ]]; then
    printf '%s' "$v" >"$(key "$7" "$9" "$3")"
    printf '%s %s %s\n' "$7" "$9" "$3" >>"$D/writes.log"
    exit 137
  fi
  # setkill-new holds the exit status to report (empty: 137); GNU timeout itself exits 124 when it kills.
  [[ ! -f "$D/setkill-new.$7.$9.$3" || "$v" != "$S_NEW" ]] || { rcf="$(cat "$D/setkill-new.$7.$9.$3")"; exit "${rcf:-137}"; }
  # setfail-once: the first set of the new secret fails, the retry succeeds.
  if [[ -f "$D/setfail-once.$7.$9.$3" && "$v" == "$S_NEW" && ! -f "$D/setfail-once-done.$7.$9.$3" ]]; then : >"$D/setfail-once-done.$7.$9.$3"; exit 1; fi
  # setkill-once: the first set of the new secret is killed, a retry would succeed (a retried killed attempt hides a landed write).
  if [[ -f "$D/setkill-once.$7.$9.$3" && "$v" == "$S_NEW" && ! -f "$D/setkill-once-done.$7.$9.$3" ]]; then : >"$D/setkill-once-done.$7.$9.$3"; exit 137; fi
  [[ ! -f "$D/slow.new" || "$v" != "$S_NEW" ]] || sleep 0.3 # lets a reader that quit early close the pipe first
  if [[ -f "$D/corrupt.$7.$9.$3" ]]; then v="corrupted-value"; fi
  if [[ -f "$D/corrupt-new.$7.$9.$3" && "$v" == "$S_NEW" ]]; then v="corrupted-value"; fi
  printf '%s' "$v" >"$(key "$7" "$9" "$3")"
  printf '%s %s %s\n' "$7" "$9" "$3" >>"$D/writes.log"
  # The real CLI prints a config table; a caller that does not discard it leaks the value.
  printf '| %s | %s |\n' "$3" "$v" >&2
  if [[ -f "$D/sig.write" && "$v" == "$S_NEW" && ! -f "$D/sig.sent" ]]; then deliver write; fi
  exit 0
fi
no "$@"
STUB
cat >"$SBX/bin/gh" <<'STUB'
#!/usr/bin/env bash
cat >/dev/null 2>&1 </dev/null
printf 'gh %s\n' "$*" >>"${STUB_DIR:?}/refused.log"
exit 64
STUB
cat >"$SBX/bin/curl" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
D="${STUB_DIR:?}"
J=REAL_JQ_PATH
method=GET; url=""; cfg=0; data=""; prev=""; wfmt=0; mt=0; ct=0
for a in "$@"; do
  case "$prev" in
    -X) method="$a" ;; -d) data="$a" ;; --config) [[ "$a" == - ]] && cfg=1 ;;
    -w) [[ "$a" == '\n%{http_code}' ]] && wfmt=1 ;;
    --max-time) [[ "$a" == 30 ]] && mt=1 ;;
    -H) [[ "$a" == 'Content-Type: application/json' ]] && ct=1 ;;
  esac
  [[ "$a" == https://* ]] && url="$a"
  prev="$a"
done
hdr="$(cat)"
no() { printf 'curl %s\n' "$*" >>"$D/refused.log"; exit 64; }
printf 'curl %s\n' "$*" >>"$D/argv.log"
[[ "$cfg" -eq 1 ]] || no "$@"
# The whole request shape, not only the URL: status line format, timeout, and the JSON content type on a POST.
[[ "$wfmt" -eq 1 && "$mt" -eq 1 ]] || no "(request lacks -w '\\n%{http_code}' or --max-time 30)"
if [[ "$method" == POST ]]; then [[ "$ct" -eq 1 && -n "$data" ]] || no "(POST lacks the JSON content type or a body)"; else [[ "$ct" -eq 0 && -z "$data" ]] || no "(GET carries a body or content type)"; fi
printf '%s %s\n' "$method" "$url" >>"$D/calls.log"
deliver() {
  local i
  : >"$D/sig.sent"
  for i in $(seq 1 100); do [[ -s "$D/sutpid" ]] && break; sleep 0.05; done
  kill -s "$(cat "$D/sig.$1")" "$(cat "$D/sutpid")" 2>/dev/null; printf '%s' "$?" >"$D/sig.kill"
}
sig() { if [[ -f "$D/sig.$1" && ! -f "$D/sig.sent" ]]; then deliver "$1"; fi; }
reply() { if [[ -f "$D/reply.$1" ]]; then cat "$D/reply.$1"; else printf '%s\n%s' "$2" "$3"; fi; exit 0; }
CF="BASE_URL/1755f023-7f9b-456b-90ca-97ce27d3420e"
CF_SSH="BASE_URL/72661962-376e-4f77-8b9a-5205d6bab3f4"
case "$method $url" in
  "GET $CF")
    [[ "$hdr" == "header = \"Authorization: Bearer $S_ROTATE\"" ]] || no "(not the rotation token)"
    sig get
    reply cfget "$($J -nc --arg id "$S_ID" '{success:true,result:{id:"1755f023-7f9b-456b-90ca-97ce27d3420e",name:"github-actions-deploy",enabled:true,client_id:$id,expires_at:"2027-03-21T10:00:00Z"}}')" 200 ;;
  "POST $CF/rotate")
    [[ "$hdr" == "header = \"Authorization: Bearer $S_ROTATE\"" ]] || no "(not the rotation token)"
    $J -e --argjson want "$EXPECT_BODY" '. == $want' <<<"$data" >/dev/null 2>&1 || no "(bad rotate body)"
    sig post
    reply cfrotate "$($J -nc --arg id "$S_ID" --arg s "$S_NEW" '{success:true,result:{id:"1755f023-7f9b-456b-90ca-97ce27d3420e",name:"github-actions-deploy",client_id:$id,client_secret:$s}}')" 200 ;;
  "GET $CF_SSH")
    [[ "$hdr" == "header = \"Authorization: Bearer $S_ROTATE\"" ]] || no "(not the rotation token)"
    sig get
    reply cfget "$($J -nc --arg id "$S_ID" '{success:true,result:{id:"72661962-376e-4f77-8b9a-5205d6bab3f4",name:"github-actions-ci-ssh",enabled:true,client_id:$id,expires_at:"2027-03-21T10:00:00Z"}}')" 200 ;;
  "POST $CF_SSH/rotate")
    [[ "$hdr" == "header = \"Authorization: Bearer $S_ROTATE\"" ]] || no "(not the rotation token)"
    $J -e --argjson want "$EXPECT_BODY" '. == $want' <<<"$data" >/dev/null 2>&1 || no "(bad rotate body)"
    sig post
    reply cfrotate "$($J -nc --arg id "$S_ID" --arg s "$S_NEW" '{success:true,result:{id:"72661962-376e-4f77-8b9a-5205d6bab3f4",name:"github-actions-ci-ssh",client_id:$id,client_secret:$s}}')" 200 ;;
  "GET BASE_URL?per_page=100")
    [[ "$hdr" == "header = \"Authorization: Bearer $S_MINTTOK\"" ]] || no "(not the mint token)"
    reply cflist '{"success":true,"result":[]}' 200 ;;
  *) no "$@" ;;
esac
STUB
# Pinned clock: only `date -u +%s` is faked; every other form reaches the real date, except that
# DATE_NO_D=1 makes any -d form fail (a date without GNU -d).
cat >"$SBX/bin/date" <<'STUB'
#!/usr/bin/env bash
if [[ "$*" == "-u +%s" ]]; then printf '%s\n' "${FAKE_NOW:?}"; exit 0; fi
if [[ "${DATE_NO_D:-0}" == 1 && " $* " == *" -d "* ]]; then exit 1; fi
exec REAL_DATE_PATH "$@"
STUB
# Recording jq: every jq call the script makes lands in argv.log, so a credential passed by --arg
# is caught by the leak scan. The stubs call the real jq by absolute path and are not recorded.
cat >"$SBX/bin/jq" <<'STUB'
#!/usr/bin/env bash
printf 'jq %s\n' "$*" >>"${STUB_DIR:?}/argv.log"
exec REAL_JQ_PATH "$@"
STUB
sed -i -e "s|BASE_URL|$BASE|g" -e "s|REAL_JQ_PATH|$REAL_JQ|g" -e "s|REAL_DATE_PATH|$REAL_DATE|g" "$SBX/bin/"* || exit 2
chmod +x "$SBX/bin/"* || exit 2
grep -q 'BASE_URL\|REAL_JQ_PATH\|REAL_DATE_PATH' "$SBX/bin/"* && { printf '[FATAL] stub placeholder left\n' >&2; exit 2; }

CASE_N=0
new_case() {
  CASE_N=$((CASE_N + 1))
  D="$SBX/runs/$CASE_N-${1//[^A-Za-z0-9_-]/_}"
  mkdir -p "$D/store" || exit 2
  : >"$D/argv.log"; : >"$D/calls.log"; : >"$D/writes.log"; : >"$D/out"
  put soleur-infra-privileged prd CF_API_TOKEN_ACCESS_ROTATE "$S_ROTATE"
  put soleur-infra-privileged prd CF_ACCESS_CLIENT_ID "$S_ID"
  put soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET "$S_OLD"
  put soleur-deploy-channel prd CF_ACCESS_CLIENT_ID "$S_ID"
  put soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET "$S_OLD"
  RUN_EXP="$EXP"; EXPECT_BODY="{\"previous_client_secret_expires_at\":\"$EXP\"}"
}
put() { printf '%s' "$4" >"$D/store/${1}__${2}__${3}"; }
STUB_ENV() {
  printf '%s\0' PATH="$SBX/bin:$PATH" STUB_DIR="$D" FAKE_NOW="$FAKE_NOW" EXPECT_BODY="$EXPECT_BODY" \
    S_ROTATE="$S_ROTATE" S_MINTTOK="$S_MINTTOK" S_ID="$S_ID" S_NEW="$S_NEW"
}
# raw <args...>: run the script with exactly these arguments (no implied flags).
raw() {
  local -a e=(); mapfile -d '' e < <(STUB_ENV)
  env -u GH_TOKEN -u GITHUB_TOKEN -u CF_API_TOKEN "${e[@]}" ${XENV[@]+"${XENV[@]}"} bash "$MINT" "$@" >"$D/out" 2>&1; RC=$?
}
run() { raw --rotate-secret --expires-at "$RUN_EXP" "$@"; }
# sigrun <signal-file> <signal> <args...>: run in the background under job control so the stub can
# signal the script's own pid (a non-job-control background job would ignore SIGINT).
sigrun() {
  local f="$1" s="$2"; shift 2
  printf '%s' "$s" >"$D/sig.$f"
  local -a e=(); mapfile -d '' e < <(STUB_ENV)
  set -m
  # perl installs handlers, which exec resets to the default dispositions: a harness that inherits INT, QUIT, TERM or HUP ignored (nohup, a CI wrapper) would make these rows vacuous.
  env -u GH_TOKEN -u GITHUB_TOKEN -u CF_API_TOKEN "${e[@]}" perl -e '$SIG{$_} = sub { 1 } for qw(INT QUIT TERM HUP); exec @ARGV' bash "$MINT" "$@" >"$D/out" 2>&1 &
  local pid=$!
  printf '%s' "$pid" >"$D/sutpid" # the stubs wait for this file before they signal
  wait "$pid"; RC=$?
  set +m
}
# delivered: the stub signalled the SUT and kill itself reported success (an undelivered signal fails the row).
# A SUT the signal kills is reaped before the stub writes sig.kill (kill returns, then printf), so once sig.sent exists
# wait up to 5 s for a non-empty sig.kill; with no sig.sent there is nothing to wait for (CI raced this on #13756).
delivered() {
  [[ -f "$D/sig.sent" ]] || return 1
  for _ in $(seq 1 100); do [[ -s "$D/sig.kill" ]] && break; sleep 0.05; done
  [[ "$(cat "$D/sig.kill" 2>/dev/null)" == 0 ]]
}
# post_sets <project>: doppler set attempts on that holder after the rotate POST (the probe is before it).
post_sets() { awk -v h="$1" '/^curl .*\/rotate/ {f=1; next} f && /^dp secrets set / && index($0, "-p " h " ") {n++} END {print n+0}' "$D/argv.log"; }
# cfget <jq program>: replace the target GET reply (the program may use $id, the holders' client id).
cfget() { printf '%s\n200' "$("$REAL_JQ" -nc --arg id "$S_ID" "$1")" >"$D/reply.cfget"; }
# kill_sites <comment-stripped script>: every doppler get/set/names listing runs under `timeout -s KILL` (the pre-POST
# bound, or the post-POST `$tmo`), and no other timeout wraps it.
kill_sites() {
  local n_dop n_to n_kill
  n_dop="$(grep -cE 'dopple[r]\s+secrets\s+(get|set|--only-names)\s' "$1")"
  n_to="$(grep -cE '(^|[^A-Za-z_-])timeout ' "$1")"
  n_kill="$(grep -cE 'timeout -s KILL "\$(DOPPLER_TIMEOUT|POST_DOPPLER_TIMEOUT|tmo)" dopple[r]\s+secrets\s+(get|set|--only-names)\s' "$1")"
  [[ "$n_dop" -ge 5 && "$n_to" -eq "$n_dop" && "$n_kill" -eq "$n_dop" ]]
}
# timeout_pin <comment-stripped script>: both bounds are positive integers (0 would disable `timeout`), and the post-POST
# writes use the post-POST bound.
timeout_pin() {
  grep -qE '^readonly DOPPLER_TIMEOUT=[1-9][0-9]*$' "$1" && grep -qE '^readonly POST_DOPPLER_TIMEOUT=[1-9][0-9]*$' "$1" \
    && grep -qF 'tmo="$POST_DOPPLER_TIMEOUT"' "$1" && grep -qF 'tmo="$DOPPLER_TIMEOUT"' "$1"
}
# code_of <script>: the script without comments (full-line, and trailing ` # ...`), so a comment cannot satisfy a source check.
code_of() { perl -ne 's/^\s*#.*//; s/\s#\s.*$//; print' "$1"; }
XENV=()
has() { grep -qF -- "$1" "$D/out"; }
n_writes() { grep -c . "$D/writes.log"; }
rotated() { grep -c '^POST .*/rotate$' "$D/calls.log"; }
val() { cat "$D/store/${1}__${2}__${3}" 2>/dev/null; }
writes_sorted() { sort "$D/writes.log" | tr '\n' ';'; }
TWO_HOLDERS='soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET;soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET;'
FOUR_WRITES='soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET;soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET;soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET;soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET;'
refused_clean() { [[ "$RC" -eq 1 && "$(rotated)" -eq 0 && "$(n_writes)" -eq 0 ]] && has "verdict=refuse reason=$1"; }
usage_clean() { [[ "$RC" -eq 2 && ! -s "$D/argv.log" && ! -s "$D/calls.log" ]] && grep -qF -- '--rotate-secret --expires-at <RFC3339Z>' "$D/out"; }
# mutant <name> <perl-substitution>: a copy of the script with one edit, proven to have landed.
mutant() {
  local m="$TREE/apps/web-platform/infra/scripts/mut-$1.sh"
  cp "$MINT0" "$m" || exit 2
  perl -0pi -e "$2" "$m" || exit 2
  if cmp -s "$MINT0" "$m"; then printf '[FATAL] mutant %s did not land\n' "$1" >&2; exit 2; fi
  printf '%s' "$m"
}

# ---- dry run -----------------------------------------------------------------------------------
printf '\n[dry run]\n'
new_case dry; run
r=1; [[ "$RC" -eq 0 ]] && has "verdict=dry-run action=rotate-secret token_id=$UUID expires_at=$EXP" && [[ "$(rotated)" -eq 0 && "$(n_writes)" -eq 0 ]] && r=0
check "$r" "rotation default is a dry run: no rotate POST and no write"
r=1; [[ "$(grep -c 'would-write action=rotate-secret' "$D/out")" -eq 2 ]] \
  && has 'would-write action=rotate-secret holder=soleur-infra-privileged/prd names=CF_ACCESS_CLIENT_SECRET' \
  && has 'would-write action=rotate-secret holder=soleur-deploy-channel/prd names=CF_ACCESS_CLIENT_SECRET' && r=0
check "$r" "the dry run names exactly two holders and exactly names=CF_ACCESS_CLIENT_SECRET"
r=1; grep -qx "GET $BASE/$UUID" "$D/calls.log" && r=0
check "$r" "the dry run proves the live token target by a read-only GET"
r=1; has 'hazard=one-previous-secret' && r=0
check "$r" "the dry run prints the one-previous-secret hazard banner"
r=1; ! grep -q prd_terraform "$D/argv.log" && r=0
check "$r" "a rotate run never touches soleur/prd_terraform"
r=1; [[ "$(grep -c '^cf-access-deploy-token-mint token_expires_at=' "$D/out")" -eq 1 ]] && has 'token_expires_at=2027-03-21T10:00:00Z' && r=0
check "$r" "the dry run prints the token's own expiry on its own line"
new_case exp-absent; cfget '{success:true,result:{id:"1755f023-7f9b-456b-90ca-97ce27d3420e",name:"github-actions-deploy",enabled:true,client_id:$id}}'; run
r=1; [[ "$RC" -eq 0 ]] && has 'token_expires_at=unknown' && r=0
check "$r" "a token read without expires_at prints token_expires_at=unknown and still passes"
new_case exp-garbage; cfget '{success:true,result:{id:"1755f023-7f9b-456b-90ca-97ce27d3420e",name:"github-actions-deploy",enabled:true,client_id:$id,expires_at:"not a date; rm -rf"}}'; run
r=1; [[ "$RC" -eq 0 ]] && has 'token_expires_at=unknown' && ! has 'rm -rf' && r=0
check "$r" "an expires_at outside the timestamp alphabet is printed as unknown, never echoed"

# ---- apply -------------------------------------------------------------------------------------
printf '\n[apply]\n'
new_case apply; run --apply
r=1; [[ "$RC" -eq 0 ]] && has "verdict=ok action=rotate-secret token_id=$UUID written=2 expires_at=$EXP" && r=0
check "$r" "--apply rotates and reports exactly two writes"
r=1; [[ "$(val soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET)" == "$S_NEW" && "$(val soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET)" == "$S_NEW" ]] && r=0
check "$r" "both holders hold the new secret byte-exact"
r=1; [[ "$(val soleur-infra-privileged prd CF_ACCESS_CLIENT_ID)" == "$S_ID" && "$(val soleur-deploy-channel prd CF_ACCESS_CLIENT_ID)" == "$S_ID" ]] && r=0
check "$r" "the unchanged client id is not rewritten"
r=1; [[ "$(writes_sorted)" == "$FOUR_WRITES" ]] && r=0
check "$r" "apply writes the two holders twice each (same-value probe, then the new secret) and nothing else"
r=1; [[ "$(sed -n 1p "$D/writes.log")" == "soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET" && "$(sed -n 3p "$D/writes.log")" == "soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET" ]] && r=0
check "$r" "the privileged holder is written first, both in the probe and in the real write"
r=1; [[ "$(grep -c 'verify=digest' "$D/out")" -eq 2 && "$(grep -c 'probe=ok' "$D/out")" -eq 2 ]] && r=0
check "$r" "each real write is digest-verified and each holder passed the write probe"
r=1; has 'hazard=one-previous-secret' && r=0
check "$r" "apply prints the one-previous-secret hazard banner"
r=1; [[ "$(grep -n 'token_expires_at=2027-03-21T10:00:00Z' "$D/out" | cut -d: -f1)" -lt "$(grep -n 'probe=ok' "$D/out" | head -n1 | cut -d: -f1)" ]] && r=0
check "$r" "apply prints the token's own expiry before the probe and the POST"
r=1; ! grep -qF -- "$S_ID" "$D/argv.log" && grep -qF '$ENV.CID' "$D/argv.log" && r=0
check "$r" "the client id reaches jq through the environment, never argv"
MINT="$(mutant argcid 's/CID="\$CURRENT_ID" jq -e --arg id/jq -e --arg cid "\$CURRENT_ID" --arg id/; s/\.result\.client_id == \$ENV\.CID\x27 >\/dev\/null/.result.client_id == \$cid\x27 >\/dev\/null/')"
[[ -f "$MINT" ]] || { printf '[FATAL] mutant argcid did not land\n' >&2; exit 2; }
new_case mut-argcid; run; MINT="$MINT0"
r=1; [[ "$RC" -eq 0 ]] && grep -qF -- "$S_ID" "$D/argv.log" && r=0
check "$r" "mutant passing the client id by --arg: the run still passes and the argv recorder sees the id (the row above discriminates)"
mv "$D" "$SBX/ctl/" || exit 2 # a planted leak by design: keep it out of the end-of-suite scans
# The curl stub pins -w, --max-time and the POST content type; each mutant drops one, so the stub must refuse it.
for m in "nowfmt:s/ -w '\\\\n%\\{http_code\\}'//" "nomaxtime:s/ --max-time 30//" "noct:s/-H 'Content-Type: application\\/json' //"; do
  MINT="$(mutant "${m%%:*}" "${m#*:}")"; [[ -f "$MINT" ]] || { printf '[FATAL] mutant %s did not land\n' "${m%%:*}" >&2; exit 2; }
  new_case "mut-${m%%:*}"; run --apply; MINT="$MINT0"
  r=1; [[ -s "$D/refused.log" ]] && r=0
  check "$r" "mutant ${m%%:*}: the curl stub refuses a request without that flag (the request-shape pin discriminates)"
  mv "$D" "$SBX/ctl/" || exit 2 # a refusal by design: keep it out of the end-of-suite refused scan
done
new_case next; rm "$D/store/soleur-infra-privileged__prd__CF_API_TOKEN_ACCESS_ROTATE"; put soleur-infra-privileged prd CF_API_TOKEN_ACCESS_ROTATE_NEXT "$S_ROTATE"; run --apply
r=1; [[ "$RC" -eq 0 ]] && has 'verdict=ok action=rotate-secret' && r=0
check "$r" "the rotation token staged as _NEXT is used"
new_case eqform; raw --rotate-secret "--expires-at=$EXP"
r=1; [[ "$RC" -eq 0 ]] && has "verdict=dry-run action=rotate-secret token_id=$UUID expires_at=$EXP" && r=0
check "$r" "the --expires-at=<value> form is accepted"
new_case oddsecret; printf '%s\n200' "$("$REAL_JQ" -nc --arg id "$S_ID" '{success:true,result:{id:"1755f023-7f9b-456b-90ca-97ce27d3420e",name:"github-actions-deploy",client_id:$id,client_secret:"new secret with spaces"}}')" >"$D/reply.cfrotate"; run --apply
r=1; [[ "$RC" -eq 0 && "$(val soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET)" == "new secret with spaces" ]] && has 'warn=secret-not-header-safe' && r=0
check "$r" "a new secret outside the header alphabet is still written, then warned about"

# ---- revoke-previous-now (leaked token) ---------------------------------------------------------
printf '\n[revoke previous now]\n'
new_case rpn-dry; raw --rotate-secret --revoke-previous-now
r=1; [[ "$RC" -eq 0 ]] && has "verdict=dry-run action=rotate-secret token_id=$UUID expires_at=now" && [[ "$(rotated)" -eq 0 && "$(n_writes)" -eq 0 ]] && has 'hazard=revoke-previous-now' && r=0
check "$r" "--revoke-previous-now dry run: banner, no POST, no write"
new_case rpn-apply; EXPECT_BODY='{}'; raw --rotate-secret --revoke-previous-now --apply
r=1; [[ "$RC" -eq 0 ]] && has "verdict=ok action=rotate-secret token_id=$UUID written=2 expires_at=now" && [[ "$(writes_sorted)" == "$FOUR_WRITES" && "$(val soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET)" == "$S_NEW" ]] && r=0
check "$r" "--revoke-previous-now --apply posts an empty JSON object {} (immediate revoke) and writes both holders"
new_case rpn-part; EXPECT_BODY='{}'; : >"$D/setfail-new.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; raw --rotate-secret --revoke-previous-now --apply
r=1; [[ "$RC" -eq 1 ]] && has "written= failed=$W1 not_attempted=$W2 cause=write-refused" && has 'Re-run the same command' && r=0
check "$r" "revoke-now partial with nothing written: the recovery is to re-run the same command"
r=1; ! has 'second rotation' && has 'a re-run is safe' && r=0
check "$r" "revoke-now default-arm recovery does not warn that a second rotation revokes the original (it is already revoked)"
new_case rpn-disabled; EXPECT_BODY='{}'; cfget '{success:true,result:{id:"1755f023-7f9b-456b-90ca-97ce27d3420e",name:"github-actions-deploy",enabled:false,client_id:$id,expires_at:"2027-03-21T10:00:00Z"}}'; raw --rotate-secret --revoke-previous-now --apply
r=1; [[ "$RC" -eq 0 ]] && has 'verdict=ok action=rotate-secret' && has 'note=token-disabled' && has 're-enabling-it-is-a-separate-operator-step' && [[ "$(rotated)" -eq 1 && "$(val soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET)" == "$S_NEW" ]] && r=0
check "$r" "--revoke-previous-now rotates a disabled (leaked) token and prints note=token-disabled with the re-enable step"
new_case rpn-enabled; EXPECT_BODY='{}'; raw --rotate-secret --revoke-previous-now
r=1; [[ "$RC" -eq 0 ]] && ! has 'note=token-disabled' && r=0
check "$r" "--revoke-previous-now on an enabled token prints no note=token-disabled"
new_case rpn-nogd; EXPECT_BODY='{}'; XENV=(DATE_NO_D=1); raw --rotate-secret --revoke-previous-now --apply; XENV=()
r=1; [[ "$RC" -eq 0 ]] && has 'verdict=ok action=rotate-secret' && r=0
check "$r" "--revoke-previous-now never calls date, so a date without GNU -d still rotates"
for a in "--rotate-secret --revoke-previous-now --expires-at $EXP" "--revoke-previous-now" "--revoke-previous-now --apply" "--rotate-secret --revoke-previous-now --revoke-previous-now"; do
  new_case rpn-usage; read -ra args <<<"$a"; raw "${args[@]}"
  usage_clean; check "$?" "usage refusal (exit 2, nothing touched): $a"
done

# ---- refused before rotation --------------------------------------------------------------------
printf '\n[refused before rotation]\n'
new_case no-rotate-token; rm "$D/store/soleur-infra-privileged__prd__CF_API_TOKEN_ACCESS_ROTATE"; run --apply
refused_clean rotate-token-missing; check "$?" "no rotation token -> refused"
new_case both-rotate-token; put soleur-infra-privileged prd CF_API_TOKEN_ACCESS_ROTATE_NEXT other; run --apply
refused_clean rotate-token-ambiguous; check "$?" "both the rotation token and _NEXT -> refused"
new_case rotate-token-malformed; put soleur-infra-privileged prd CF_API_TOKEN_ACCESS_ROTATE "bad token"; run --apply
refused_clean rotate-token-missing; check "$?" "a malformed staged rotation token -> refused"
new_case rotate-token-unreadable; rm "$D/store/soleur-infra-privileged__prd__CF_API_TOKEN_ACCESS_ROTATE"; put soleur-infra-privileged prd CF_API_TOKEN_ACCESS_ROTATE_NEXT ""; run --apply
refused_clean rotate-token-missing; check "$?" "an unreadable (empty) staged rotation token -> refused"
new_case nolist-priv; : >"$D/nolist.soleur-infra-privileged.prd"; run --apply
refused_clean holders-unreadable; check "$?" "an unreadable privileged names listing -> refused before rotation"
new_case nolist-deploy; : >"$D/nolist.soleur-deploy-channel.prd"; run --apply
refused_clean holders-unreadable; check "$?" "an unreadable deploy holder names listing -> refused before rotation"
new_case skew-id; put soleur-deploy-channel prd CF_ACCESS_CLIENT_ID other-client-id.access; run --apply
refused_clean current-pair-skewed; check "$?" "skewed client ids -> refused"
new_case skew-secret; put soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET other-secret; run --apply
refused_clean current-pair-skewed; check "$?" "skewed client secrets -> refused"
new_case skew-id-priv; put soleur-infra-privileged prd CF_ACCESS_CLIENT_ID other-client-id.access; run --apply
refused_clean current-pair-skewed; check "$?" "skewed client ids with the privileged holder as the odd one -> refused"
new_case skew-secret-priv; put soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET other-secret; run --apply
refused_clean current-pair-skewed; check "$?" "skewed client secrets with the privileged holder as the odd one -> refused"
new_case missing-secret; rm "$D/store/soleur-deploy-channel__prd__CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; refused_clean current-pair-unreadable && has 'holder=soleur-deploy-channel/prd' && r=0
check "$r" "a missing deploy-channel secret -> refused naming that holder"
new_case missing-priv; rm "$D/store/soleur-infra-privileged__prd__CF_ACCESS_CLIENT_ID"; run --apply
r=1; refused_clean current-pair-unreadable && has 'holder=soleur-infra-privileged/prd' && r=0
check "$r" "the first holder's pair unreadable -> refused naming that holder"
new_case newline-pair; put soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET "$S_OLD"$'\n'"x"; put soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET "$S_OLD"$'\n'"x"; run --apply
refused_clean current-pair-unreadable; check "$?" "a pair containing a newline -> refused"
new_case cfget403; printf '%s\n403' '{"success":false}' >"$D/reply.cfget"; run --apply
refused_clean token-read-unreadable; check "$?" "the rotation token cannot read the service token -> refused"
new_case get-false; cfget '{success:false,result:{id:"1755f023-7f9b-456b-90ca-97ce27d3420e",name:"github-actions-deploy",enabled:true,client_id:$id}}'; run --apply
refused_clean token-target-mismatch; check "$?" "HTTP 200 with success:false on the GET -> refused"
new_case wrong-cid; cfget '{success:true,result:{id:"1755f023-7f9b-456b-90ca-97ce27d3420e",name:"github-actions-deploy",enabled:true,client_id:"wrong.access"}}'; run --apply
refused_clean token-target-mismatch; check "$?" "Cloudflare client id differs from the holders -> refused"
new_case disabled; cfget '{success:true,result:{id:"1755f023-7f9b-456b-90ca-97ce27d3420e",name:"github-actions-deploy",enabled:false,client_id:$id}}'; run --apply
refused_clean token-target-mismatch; check "$?" "a disabled service token -> refused"
new_case enabled-absent; cfget '{success:true,result:{id:"1755f023-7f9b-456b-90ca-97ce27d3420e",name:"github-actions-deploy",client_id:$id}}'; run --apply
r=1; [[ "$RC" -eq 0 ]] && has 'verdict=ok action=rotate-secret' && ! has 'note=token-disabled' && r=0
check "$r" "a token read with no enabled field is treated as enabled"
new_case wrong-uuid; cfget '{success:true,result:{id:"99999999-2222-4333-8444-555555555555",name:"github-actions-deploy",enabled:true,client_id:$id}}'; run --apply
refused_clean token-target-mismatch; check "$?" "the wrong token UUID -> refused"
new_case renamed-get; cfget '{success:true,result:{id:"1755f023-7f9b-456b-90ca-97ce27d3420e",name:"some-other-token",enabled:true,client_id:$id}}'; run --apply
refused_clean token-target-mismatch; check "$?" "a renamed token on the GET -> refused"

# ---- write probe (apply only, before the POST) ---------------------------------------------------
printf '\n[write probe]\n'
new_case probe-refused; : >"$D/setfail.soleur-deploy-channel.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 1 && "$(rotated)" -eq 0 ]] && has 'verdict=refuse reason=write-probe-failed' && has 'holder=soleur-deploy-channel/prd' && [[ "$(writes_sorted)" == 'soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET;' ]] && r=0
check "$r" "a refused probe write on the second holder aborts before the POST"
new_case probe-first; : >"$D/setfail.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 1 && "$(rotated)" -eq 0 && "$(n_writes)" -eq 0 ]] && has 'reason=write-probe-failed' && r=0
check "$r" "a refused probe write on the first holder aborts with no write and no POST"
new_case probe-digest; : >"$D/corrupt.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 1 && "$(rotated)" -eq 0 ]] && has 'reason=write-probe-failed' && has 'cause=digest-mismatch' && has "restore it from soleur-deploy-channel/prd with the runbook's no-print restore recipe" && ! has 'copy recipe' && r=0
check "$r" "a probe digest mismatch on the privileged holder aborts before the POST and names the RESTORE recipe (holder 2 back into holder 1)"
new_case probe-digest-2; : >"$D/corrupt.soleur-deploy-channel.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 1 && "$(rotated)" -eq 0 ]] && has 'reason=write-probe-failed' && has 'holder=soleur-deploy-channel/prd' && has 'cause=digest-mismatch' && has "restore it from soleur-infra-privileged/prd with the runbook's no-print copy recipe" && ! has 'restore recipe' && r=0
check "$r" "a probe digest mismatch on the deploy-channel holder aborts before the POST and names the COPY recipe (holder 1 into holder 2)"
new_case probe-timeout; : >"$D/setkill.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 1 && "$(rotated)" -eq 0 && "$(n_writes)" -eq 0 ]] && has 'reason=write-probe-failed' && has 'cause=write-timeout' && has 'fix write access and re-run' && r=0
check "$r" "a killed probe write aborts before the POST as a write-timeout and changed nothing"
new_case probe-dry; : >"$D/setfail.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; run
r=1; [[ "$RC" -eq 0 && "$(n_writes)" -eq 0 ]] && has 'verdict=dry-run' && r=0
check "$r" "the dry run does not probe"

# ---- expiry gate (pinned clock) ------------------------------------------------------------------
printf '\n[expiry gate]\n'
exp_case() { # <name> <expiry> <expected reason or "ok">
  new_case "$1"; RUN_EXP="$2"; run
  if [[ "$3" == ok ]]; then [[ "$RC" -eq 0 ]] && has "verdict=dry-run action=rotate-secret token_id=$UUID expires_at=$2"
  else refused_clean "$3" && ! grep -qx "GET $BASE/$UUID" "$D/calls.log"; fi
}
exp_case past "$(at -3600)" expiry-too-soon; check "$?" "a past expiry -> refused"
exp_case plus30m "$(at 1800)" expiry-too-soon; check "$?" "+30 minutes -> refused"
exp_case plus3599 "$(at 3599)" expiry-too-soon; check "$?" "+3599 s -> refused"
exp_case plus3600 "$(at 3600)" ok; check "$?" "exactly +1 hour (3600 s) -> accepted"
exp_case plus30d "$(at 2592000)" ok; check "$?" "exactly +30 days (2592000 s) -> accepted"
exp_case plus2592001 "$(at 2592001)" expiry-too-late; check "$?" "+2592001 s -> refused"
exp_case plus31d "$(at 2678400)" expiry-too-late; check "$?" "+31 days -> refused"
exp_case malformed 2027-01-16 expiry-invalid; check "$?" "a non-RFC3339Z expiry -> refused"
exp_case notreal 2027-02-30T00:00:00Z expiry-invalid; check "$?" "a calendar-impossible expiry -> refused"
exp_case h24 2027-01-15T24:00:00Z expiry-invalid; check "$?" "a T24:00:00Z expiry (no round trip) -> refused"
new_case nogd; XENV=(DATE_NO_D=1); run; XENV=()
r=1; [[ "$RC" -eq 1 && ! -s "$D/argv.log" ]] && has 'verdict=refuse reason=missing-gnu-date' && r=0
check "$r" "a date without GNU -d -> refused before any call"

# ---- the rotate call itself ----------------------------------------------------------------------
printf '\n[the rotate call itself]\n'
cfrot() { printf '%s\n200' "$("$REAL_JQ" -nc --arg id "$S_ID" --arg s "$S_NEW" --arg o "$S_OLD" "$1")" >"$D/reply.cfrotate"; }
post_refused() { [[ "$RC" -eq 1 && "$(rotated)" -eq 1 && "$(writes_sorted)" == "$TWO_HOLDERS" ]] && has "verdict=refuse reason=$1" && has "occurred=${2:-maybe}"; }
new_case post500; printf '%s\n500' '{"success":false}' >"$D/reply.cfrotate"; run --apply
r=1; post_refused rotate-failed && has 'a rotation may have occurred' && r=0
check "$r" "the rotate POST fails -> refused with occurred=maybe, only probe writes, says a rotation may have occurred"
new_case post-false; cfrot '{success:false,result:{id:"1755f023-7f9b-456b-90ca-97ce27d3420e",name:"github-actions-deploy",client_id:$id,client_secret:$s}}'; run --apply
r=1; post_refused rotate-response-invalid && has 'a rotation may have occurred' && r=0
check "$r" "HTTP 200 with success:false on the POST -> refused"
new_case post-nosecret; cfrot '{success:true,result:{id:"1755f023-7f9b-456b-90ca-97ce27d3420e",name:"github-actions-deploy",client_id:$id}}'; run --apply
r=1; post_refused rotate-response-invalid && has 'the new secret was not stored' && r=0
check "$r" "a rotate response with no secret -> refused, nothing stored"
new_case same-secret; cfrot '{success:true,result:{id:"1755f023-7f9b-456b-90ca-97ce27d3420e",name:"github-actions-deploy",client_id:$id,client_secret:$o}}'; run --apply
r=1; post_refused rotate-response-invalid && has 'vacuous rotation' && r=0
check "$r" "Cloudflare returning the same secret is refused as a vacuous rotation"
new_case changed-cid; cfrot '{success:true,result:{id:"1755f023-7f9b-456b-90ca-97ce27d3420e",name:"github-actions-deploy",client_id:"changed.access",client_secret:$s}}'; run --apply
post_refused rotate-response-invalid; check "$?" "a changed client id in the rotate response -> refused"
new_case changed-id; cfrot '{success:true,result:{id:"99999999-2222-4333-8444-555555555555",name:"github-actions-deploy",client_id:$id,client_secret:$s}}'; run --apply
post_refused rotate-response-invalid; check "$?" "an id mismatch in the rotate response -> refused"
new_case renamed-post; cfrot '{success:true,result:{id:"1755f023-7f9b-456b-90ca-97ce27d3420e",name:"some-other-token",client_id:$id,client_secret:$s}}'; run --apply
post_refused rotate-response-invalid; check "$?" "a renamed token in the rotate response -> refused"
new_case multiline-secret; cfrot '{success:true,result:{id:"1755f023-7f9b-456b-90ca-97ce27d3420e",name:"github-actions-deploy",client_id:$id,client_secret:"a\nb"}}'; run --apply
r=1; post_refused rotate-response-invalid yes && has 'the rotation occurred, and the new secret was not stored' && ! has 'may have occurred' && r=0
check "$r" "a multi-line new secret -> refused with occurred=yes: the rotation occurred, the new secret was not stored"

# ---- partial writes ------------------------------------------------------------------------------
printf '\n[partial writes]\n'
new_case part-first; : >"$D/setfail-new.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 1 ]] && has "verdict=partial action=rotate-secret token_id=$UUID written= failed=$W1 not_attempted=$W2 cause=write-refused" && has 'the new secret is probably lost' && has "the original secret is still accepted until $EXP" && has 'a second rotation probably revokes the original secret at once' && r=0
check "$r" "first write refused: exact fields, the new secret is probably lost, the original stays accepted, a second rotation is the hazard"
new_case part-second; : >"$D/setfail-new.soleur-deploy-channel.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 1 ]] && has "written=$W1 failed=$W2 not_attempted= cause=write-refused" && has 'converge the failed holder from the written one' && r=0
check "$r" "second write refused: exact fields and converge-from-the-written-holder recovery"
new_case digest-first; : >"$D/corrupt-new.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
l="$(grep -F '::error' "$D/out")"
r=1; [[ "$RC" -eq 1 ]] && has "written= failed=$W1 not_attempted=$W2 cause=digest-mismatch" && [[ "$l" == *'a canary cannot tell the old secret from the new one during the overlap'*'restore holder 1 from soleur-deploy-channel/prd with the runbook restore recipe'*'brief 403'* ]] && [[ "$l" != *'canary holder 1 first'* ]] && r=0
check "$r" "expires-at digest mismatch at holder 1: a canary proves nothing in the overlap, so restore holder 1 from holder 2 and re-run (brief 403 hazard named)"
new_case digest-first-now; EXPECT_BODY='{}'; : >"$D/corrupt-new.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; raw --rotate-secret --revoke-previous-now --apply
l="$(grep -F '::error' "$D/out")"
r=1; [[ "$RC" -eq 1 ]] && has "written= failed=$W1 not_attempted=$W2 cause=digest-mismatch" && [[ "$l" == *'canary holder 1 first'*'the old one is revoked'*'copy recipe (holder 1 to holder 2)'*'if it fails restore holder 1 from soleur-deploy-channel/prd with the runbook restore recipe'* ]] && [[ "$l" != *'cannot tell'* ]] && r=0
check "$r" "revoke-now digest mismatch at holder 1: canary holder 1, pass means it holds the new secret (copy to holder 2), fail means restore from holder 2 and re-run"
new_case digest-second; : >"$D/corrupt-new.soleur-deploy-channel.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 1 ]] && has "written=$W1 failed=$W2 not_attempted= cause=digest-mismatch" && has 'converge the failed holder from the written one' && r=0
check "$r" "a second-holder digest mismatch -> converge from the written holder"
new_case readback-first; : >"$D/getfail.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 1 ]] && has "written= failed=$W1 not_attempted=$W2 cause=readback-failed" && has 'probably holds the new secret' && has 'equal: both holders agree, so the write never landed and the new secret is lost' && has 'run the compare recipe twice and act only if it repeats' && has 'unreadable: fix the read' && r=0
check "$r" "a first-holder readback failure says holder 1 probably holds the new secret and names the equal (lost, re-run) and unreadable branches"
rm -f "$D/getfail.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; : >"$D/argv.log"; : >"$D/calls.log"; : >"$D/writes.log"; run --apply
refused_clean current-pair-skewed; check "$?" "a re-run after a readback failure refuses as current-pair-skewed"
new_case timeout-first; : >"$D/setkill-new.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 1 ]] && has "verdict=partial action=rotate-secret token_id=$UUID written= failed=$W1 not_attempted=$W2 cause=write-timeout" && has 'may have landed' && has 'run the compare recipe before anything else and do not re-run' && has 'run the compare twice and act only if it repeats' && has 'hit the 25 s kill' && ! has 'cause=write-refused' && [[ "$(post_sets soleur-infra-privileged)" -eq 1 && "$(post_sets soleur-deploy-channel)" -eq 0 ]] && r=0
check "$r" "a set killed by the timeout at holder 1 is cause=write-timeout (25 s kill, one attempt, never retried): compare twice before anything else, do not re-run"
new_case timeout-once; : >"$D/setkill-once.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 1 && "$(post_sets soleur-infra-privileged)" -eq 1 && "$(post_sets soleur-deploy-channel)" -eq 0 ]] && has "written= failed=$W1 not_attempted=$W2 cause=write-timeout" && ! has 'verdict=ok' && ! has 'cause=write-refused' && r=0
check "$r" "a killed first attempt whose retry would succeed is NOT retried: exactly one set at that holder and cause=write-timeout (the write may have landed)"
new_case timeout-readback-once; : >"$D/getkill-new.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 1 && "$(post_sets soleur-infra-privileged)" -eq 1 ]] && has 'cause=write-timeout' && r=0
check "$r" "a killed readback does not trigger a second set: one set, then cause=write-timeout"
new_case timeout-124; printf 124 >"$D/setkill-new.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 1 ]] && has "written= failed=$W1 not_attempted=$W2 cause=write-timeout" && ! has 'cause=write-refused' && r=0
check "$r" "a set that exits 124 (GNU timeout's own status when it kills) is cause=write-timeout too"
new_case timeout-readback; : >"$D/getkill-new.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 1 ]] && has "written= failed=$W1 not_attempted=$W2 cause=write-timeout" && has 'do not re-run' && ! has 'cause=readback-failed' && r=0
check "$r" "a readback killed by the timeout is also cause=write-timeout, distinct from readback-failed"
new_case timeout-second; : >"$D/setkill-new.soleur-deploy-channel.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 1 ]] && has "written=$W1 failed=$W2 not_attempted= cause=write-timeout" && has 'converge the failed holder from the written one' && r=0
check "$r" "a set killed by the timeout at holder 2: holder 1 holds the new secret, converge from it"
new_case retry-once; : >"$D/setfail-once.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 0 ]] && has 'verdict=ok action=rotate-secret' && [[ "$(post_sets soleur-infra-privileged)" -eq 2 && "$(post_sets soleur-deploy-channel)" -eq 1 && "$(val soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET)" == "$S_NEW" ]] && r=0
check "$r" "a holder set that fails once is retried once (two attempts after the POST) and the run ends ok"
new_case retry-exhausted; : >"$D/setfail-new.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$RC" -eq 1 && "$(post_sets soleur-infra-privileged)" -eq 2 && "$(post_sets soleur-deploy-channel)" -eq 0 ]] && has 'cause=write-refused' && r=0
check "$r" "a holder set that keeps failing is attempted exactly twice after the POST, then classified (no third try)"
new_case retry-probe-none; : >"$D/setfail.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; run --apply
r=1; [[ "$(grep -c '^dp secrets set ' "$D/argv.log")" -eq 1 ]] && r=0
check "$r" "the pre-POST probe is not retried (one attempt on a refused holder)"

# ---- signals -------------------------------------------------------------------------------------
printf '\n[signals]\n'
for s in INT TERM HUP QUIT; do
  new_case "sig-write-$s"; sigrun write "$s" --rotate-secret --expires-at "$EXP" --apply
  r=1; [[ "$RC" -eq 0 ]] && has 'verdict=ok action=rotate-secret' && delivered && [[ "$(val soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET)" == "$S_NEW" ]] && r=0
  check "$r" "SIG$s at the first real write is delivered, ignored, and both holders are written"
done
new_case sig-post; sigrun post TERM --rotate-secret --expires-at "$EXP" --apply
r=1; [[ "$RC" -eq 0 ]] && delivered && has 'verdict=ok action=rotate-secret' && r=0
check "$r" "SIGTERM during the rotate POST is delivered, ignored, and the run completes"
new_case sig-post-quit; sigrun post QUIT --rotate-secret --expires-at "$EXP" --apply
r=1; [[ "$RC" -eq 0 ]] && delivered && has 'verdict=ok action=rotate-secret' && r=0
check "$r" "SIGQUIT during the rotate POST is delivered, ignored, and the run completes"
new_case sig-get; sigrun get TERM --rotate-secret --expires-at "$EXP" --apply
r=1; [[ ( "$RC" -eq 143 || "$RC" -eq 130 ) && "$(rotated)" -eq 0 ]] && delivered && r=0
check "$r" "negative control: SIGTERM at the target GET (before the trap) is delivered and kills the run with no POST"
MINT="$(mutant notrap "s/^\\s*trap '' INT TERM HUP QUIT PIPE\\n//m")"
[[ -f "$MINT" ]] || { printf '[FATAL] mutant notrap did not land\n' >&2; exit 2; }
for s in TERM HUP; do
  new_case "mut-notrap-$s"; sigrun write "$s" --rotate-secret --expires-at "$EXP" --apply
  r=1; [[ "$RC" -ne 0 ]] && delivered && ! has 'verdict=ok' && r=0
  check "$r" "mutant without the signal trap: SIG$s at the first real write kills the run (row discriminates)"
done
MINT="$(mutant noquit "s/(trap '' INT TERM HUP) QUIT (PIPE)/\$1 \$2/")"
[[ -f "$MINT" ]] || { printf '[FATAL] mutant noquit did not land\n' >&2; exit 2; }
# bash 5.3 ignores SIGQUIT at startup in a non-interactive shell, so there only the trap-free default holds and the
# mutant cannot die of QUIT; the row runs wherever the shell lets QUIT through (CI's bash) and is a counted skip otherwise.
qmask="$(bash -c 'while read -r k v; do [[ $k == SigIgn: ]] && echo "$v"; done <<< "$(</proc/$$/status)"; :')"
new_case mut-noquit
if (( (16#${qmask:-0} & 4) != 0 )); then
  ok "mutant whose trap omits QUIT: skipped, this bash ($BASH_VERSION) ignores SIGQUIT at startup so the row cannot discriminate here"
  printf 'skipped\n' >"$D/out"
else
  sigrun write QUIT --rotate-secret --expires-at "$EXP" --apply
  r=1; [[ "$RC" -ne 0 ]] && delivered && ! has 'verdict=ok' && r=0
  check "$r" "mutant whose trap omits QUIT: SIGQUIT at the first real write kills the run (the QUIT row discriminates)"
fi
MINT="$MINT0"
# A reader that quits after the probe closes the pipe before the post-POST output: the holder writes must still run.
piperun() { # <script> <fixture name>
  local -a e=(); mapfile -d '' e < <(STUB_ENV)
  : >"$D/slow.new"
  # perl resets PIPE to the default before exec: a harness that starts the suite with SIGPIPE ignored (the Actions runner
  # does) passes the ignore on, bash cannot undo an inherited ignore, and the nopipe mutant would then survive.
  env -u GH_TOKEN -u GITHUB_TOKEN -u CF_API_TOKEN "${e[@]}" perl -e '$SIG{PIPE} = "DEFAULT"; exec @ARGV' bash "$1" --rotate-secret --expires-at "$RUN_EXP" --apply 2>&1 \
    | sed -n -e p -e '/probe=ok holder=soleur-deploy-channel/q' >"$D/out"
  RC="${PIPESTATUS[0]}"
}
new_case pipe-closed; piperun "$MINT0"
r=1; [[ "$RC" -eq 0 && "$(writes_sorted)" == "$FOUR_WRITES" && "$(val soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET)" == "$S_NEW" && "$(val soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET)" == "$S_NEW" && "$(rotated)" -eq 1 ]] && ! has 'wrote holder=' && r=0
check "$r" "stdout closed after the probe: the run still rotates and writes both holders, and the reader never saw a write line"
MINT="$(mutant nopipe "s/(trap '' INT TERM HUP QUIT) PIPE/\$1/")"
[[ -f "$MINT" ]] || { printf '[FATAL] mutant nopipe did not land\n' >&2; exit 2; }
new_case mut-nopipe; piperun "$MINT"; MINT="$MINT0"
r=1; [[ "$RC" -ne 0 && "$(val soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET)" != "$S_NEW" ]] && r=0
check "$r" "mutant without PIPE in the trap: the closed pipe kills the run before the holder writes land (the PIPE row discriminates)"

# ---- inputs --------------------------------------------------------------------------------------
printf '\n[inputs]\n'
for a in "--force" "--expires-at $EXP" "--rotate-secret" "--rotate-secret --expires-at" "--rotate-secret --expires-at $EXP --expires-at $EXP" "--rotate-secret --rotate-secret --expires-at $EXP" "--apply --apply"; do
  new_case usage; read -ra args <<<"$a"; raw "${args[@]}"
  usage_clean; check "$?" "usage refusal (exit 2, nothing touched): $a"
done
new_case ambient; XENV=(CF_API_TOKEN=ambient); run --apply; XENV=()
refused_clean ambient-token-present; check "$?" "an ambient CF_API_TOKEN is refused before rotation"
new_case xtrace
mapfile -d '' _e < <(STUB_ENV); env "${_e[@]}" bash -x "$MINT" --rotate-secret --expires-at "$EXP" --apply >"$D/out" 2>&1; RC=$?
r=1; [[ "$RC" -eq 78 && ! -s "$D/argv.log" ]] && r=0
check "$r" "xtrace refuses (78) before any call"
# Missing tool: a toolbox PATH holding every tool the script needs except the one under test.
TOOLS="$SBX/tools"; mkdir -p "$TOOLS" || exit 2
for t in bash env cat grep sed cut sha256sum timeout tr head tail mktemp rm sort dirname basename printf perl; do
  p="$(command -v "$t" 2>/dev/null)" && [[ "$p" == /* ]] && ln -sf "$p" "$TOOLS/$t"
done
for t in doppler curl jq gh; do ln -sf "$SBX/bin/$t" "$TOOLS/$t"; done
toolrun() { local -a e=(); mapfile -d '' e < <(STUB_ENV); e[0]="PATH=$1"; shift; env -u CF_API_TOKEN "${e[@]}" "$TOOLS/bash" "$MINT" "$@" >"$D/out" 2>&1; RC=$?; }
ln -sf "$SBX/bin/date" "$TOOLS/date"
new_case toolbox-control; toolrun "$TOOLS" --rotate-secret --expires-at "$EXP"
r=1; [[ "$RC" -eq 0 ]] && has 'verdict=dry-run action=rotate-secret' && r=0
check "$r" "control: the toolbox PATH is sufficient for a dry run"
rm -f "$TOOLS/date"
new_case no-date; toolrun "$TOOLS" --rotate-secret --expires-at "$EXP"
r=1; [[ "$RC" -eq 1 && ! -s "$D/argv.log" ]] && has 'verdict=refuse reason=missing-tool' && has 'date is required' && r=0
check "$r" "date missing from PATH -> missing-tool before any call"
ln -sf "$SBX/bin/date" "$TOOLS/date"; rm -f "$TOOLS/timeout"
new_case no-timeout; toolrun "$TOOLS" --rotate-secret --expires-at "$EXP"
r=1; [[ "$RC" -eq 1 && ! -s "$D/argv.log" ]] && has 'verdict=refuse reason=missing-tool' && has 'timeout is required' && r=0
check "$r" "timeout missing from PATH -> missing-tool before any call (the Doppler calls cannot run unbounded)"

# ---- first-mint deltas (the mint mode is otherwise covered by cf-access-deploy-token-mint.test.sh) --
printf '\n[first-mint deltas]\n'
mint_case() { new_case "$1"; put soleur prd_terraform CF_API_TOKEN_ACCESS_MINT "$S_MINTTOK"; }
mint_case mint-dry; raw
r=1; [[ "$RC" -eq 0 && "$(grep -c 'would-write action=first-mint' "$D/out")" -eq 2 ]] && has 'verdict=dry-run action=first-mint holders=2' && [[ "$(rotated)" -eq 0 && "$(n_writes)" -eq 0 ]] && r=0
check "$r" "first-mint dry run: action=first-mint labels, no /rotate call, no write"
mint_case mint-ambient; XENV=(CF_API_TOKEN=ambient); raw; XENV=()
r=1; [[ "$RC" -eq 1 && ! -s "$D/argv.log" ]] && has 'verdict=refuse reason=ambient-token-present' && r=0
check "$r" "first-mint mode also refuses an ambient CF_API_TOKEN"
mint_case mint-nolist; : >"$D/nolist.soleur-deploy-channel.prd"; raw
r=1; [[ "$RC" -eq 1 ]] && has 'reason=holders-unreadable' && has 'nothing was minted or rotated' && r=0
check "$r" "first-mint refusal wording says minted or rotated"
mint_case mint-exists; printf '%s\n200' '{"success":true,"result":[{"id":"1755f023-7f9b-456b-90ca-97ce27d3420e","name":"github-actions-deploy"}]}' >"$D/reply.cflist"; raw
r=1; [[ "$RC" -eq 1 ]] && has 'reason=token-exists' && has 'Use --rotate-secret' && r=0
check "$r" "first mint over an existing token points at --rotate-secret"

# ---- Guard 1: the script's token id is a member of the committed tunnel.tf list -----------------
printf '\n[guard 1: script id vs tunnel.tf]\n'
guard1() { # <script> <tunnel.tf>: rc 0 iff the one readonly DEPLOY_TOKEN_UUID constant is a member of the list
  local s="$1" tf="$2" lines n id ids
  lines="$(grep -E '^readonly DEPLOY_TOKEN_UUID=' "$s" || true)"
  n=0; [[ -n "$lines" ]] && n="$(grep -c . <<<"$lines")"
  [[ "$n" -eq 1 ]] || { printf 'guard1: DEPLOY_TOKEN_UUID constant missing or repeated (%s)\n' "$n"; return 1; }
  id="$(sed -nE 's/^readonly DEPLOY_TOKEN_UUID="([0-9a-f-]{36})"$/\1/p' <<<"$lines")"
  [[ -n "$id" ]] || { printf 'guard1: DEPLOY_TOKEN_UUID constant missing a UUID literal\n'; return 1; }
  ids="$(deploy_policy_committed_ids "$tf" 2>&1)" || { printf 'guard1: %s\n' "$ids"; return 1; }
  "$REAL_JQ" -e --arg id "$id" 'index($id) != null' <<<"$ids" >/dev/null || { printf 'guard1: %s is not a member of %s\n' "$id" "$ids"; return 1; }
}
G="$SBX/g1"; mkdir -p "$G" || exit 2
gtf() { cp "$TUNNEL_TF" "$G/$1.tf" || exit 2; [[ -z "${2:-}" ]] || perl -0pi -e "$2" "$G/$1.tf" || exit 2; [[ -z "${2:-}" ]] || ! cmp -s "$TUNNEL_TF" "$G/$1.tf" || { printf '[FATAL] tf edit %s did not land\n' "$1" >&2; exit 2; }; printf '%s' "$G/$1.tf"; }
gsh() { cp "$SUT" "$G/$1.sh" || exit 2; perl -0pi -e "$2" "$G/$1.sh" || exit 2; ! cmp -s "$SUT" "$G/$1.sh" || { printf '[FATAL] script edit %s did not land\n' "$1" >&2; exit 2; }; printf '%s' "$G/$1.sh"; }
g1row() { # <label> <expected rc> <expected message fragment or -> <script> <tf>
  # gsh/gtf run in a command substitution, so their FATAL exit cannot stop the suite: an empty path is fatal here.
  [[ -f "$4" && -f "$5" ]] || { printf '[FATAL] %s: a mutated input did not land\n' "$1" >&2; exit 2; }
  local out rc=0; out="$(guard1 "$4" "$5")" || rc=$?
  if [[ "$rc" -eq "$2" ]] && { [[ "$3" == - ]] || grep -qF -- "$3" <<<"$out"; }; then ok "$1"; else no "$1 (rc=$rc out=$out)"; fi
}
UNREL=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee
NEAR="${UUID%?}f"
g1row "real script and real tunnel.tf: the id is a member" 0 - "$SUT" "$TUNNEL_TF"
g1row "harness (b): a two-id list with the script id second passes" 0 - "$SUT" "$(gtf two "s/(^\\s*deploy_service_token_ids\\s*=\\s*\\[)/\$1\"$UNREL\", /m")"
g1row "mutation 1: one hex digit of the script constant changed" 1 'is not a member' "$(gsh digit "s/^(readonly DEPLOY_TOKEN_UUID=\"[0-9a-f-]{35})e\"/\${1}f\"/m")" "$TUNNEL_TF"
g1row "mutation 2: the tunnel.tf declaration commented out (zero ids parsed)" 1 'on 0 line(s)' "$SUT" "$(gtf zero 's/^(\s*)(deploy_service_token_ids\s*=)/$1# $2/m')"
g1row "mutation 3a: decoy comment BEFORE a changed constant" 1 'is not a member' "$(gsh decoy-before "s/^readonly DEPLOY_TOKEN_UUID=\"$UUID\"/# DEPLOY_TOKEN_UUID=\"$UUID\"\\nreadonly DEPLOY_TOKEN_UUID=\"$NEAR\"/m")" "$TUNNEL_TF"
g1row "mutation 3b: decoy comment AFTER a changed constant" 1 'is not a member' "$(gsh decoy-after "s/^readonly DEPLOY_TOKEN_UUID=\"$UUID\"/readonly DEPLOY_TOKEN_UUID=\"$NEAR\"\\n# DEPLOY_TOKEN_UUID=\"$UUID\"/m")" "$TUNNEL_TF"
g1row "mutation 4: no readonly DEPLOY_TOKEN_UUID line" 1 'constant missing' "$(gsh noconst 's/^readonly DEPLOY_TOKEN_UUID=.*\n//m')" "$TUNNEL_TF"
g1row "mutation 5: two non-comment declaration lines in tunnel.tf" 1 'on 2 line(s)' "$SUT" "$(gtf twice 's/^(\s*deploy_service_token_ids\s*=.*\n)/$1$1/m')"
g1row "mutation 6: an unrelated id then a near-miss of the script id" 1 'is not a member' "$SUT" "$(gtf nearmiss "s/^(\\s*deploy_service_token_ids\\s*=\\s*)\\[[^]]*\\]/\${1}[\"$UNREL\", \"$NEAR\"]/m")"

# ---- runbook: cited slugs exist, the pinned recipes run -----------------------------------------
printf '\n[runbook]\n'
# Scope: the "## Rotation Procedures" section only (other sections cite other scripts' slugs, e.g. verdict=clean).
awk '/^## Rotation Procedures$/ {f=1; print; next} f && /^## / {exit} f' "$RUNBOOK" >"$SBX/rb-sec.md" || exit 2
slugs_cited() { grep -oE '(reason|cause|verdict|hazard|warn|note|occurred)=[a-z][a-z0-9-]*' "$1" | sort -u; }
# The script without comments, so a comment that names a slug cannot satisfy a check.
CODE="$SBX/sut-code.sh"; code_of "$SUT" >"$CODE" || exit 2
emits() { # <key=slug> [<code file>]: rc 0 iff the script has an EMITTING site for it, keyed by how each key is printed
  local k="${1%%=*}" v="${1#*=}" src="${2:-$CODE}"
  case "$k" in
    reason) grep -qE "(^|[^a-z_])(refuse|post_refuse) ${v}( |\$)" "$src" ;;
    cause) grep -qE "WRITE_CAUSE=${v}( |;|\$)" "$src" ;;
    occurred) grep -qE "(^|[^a-z_])occurred=${v}( |;|\$)" "$src" ;;
    # verdict=, hazard=, warn=, note=: inside a printf or say format string, followed by a non-slug character
    *) grep -qE "(printf|say) '[^']*${1}([^a-z0-9-]|')" "$src" ;;
  esac
}
slug_gap() { local s missing=""; while read -r s; do emits "$s" || missing+=" $s"; done < <(slugs_cited "$1"); printf '%s' "$missing"; }
n_cited="$(slugs_cited "$SBX/rb-sec.md" | grep -c .)"
r=1; [[ "$(grep -c . "$SBX/rb-sec.md")" -ge 40 && "$n_cited" -ge 12 && -z "$(slug_gap "$SBX/rb-sec.md")" ]] && r=0
check "$r" "every reason=/cause=/verdict=/hazard=/warn=/note= slug the rotation section cites is emitted by the script ($n_cited cited)$(slug_gap "$SBX/rb-sec.md")"
cp "$SBX/rb-sec.md" "$SBX/rb-neg.md" && printf '\nreason=no-such-slug-anywhere\ncause=no-such-cause\nverdict=no-such-verdict\nhazard=no-such-hazard\nwarn=no-such-warn\nnote=no-such-note\noccurred=no-such-occurred\n' >>"$SBX/rb-neg.md"
gap="$(slug_gap "$SBX/rb-neg.md")"
r=1; [[ "$gap" == *reason=no-such-slug-anywhere* && "$gap" == *cause=no-such-cause* && "$gap" == *verdict=no-such-verdict* && "$gap" == *hazard=no-such-hazard* && "$gap" == *warn=no-such-warn* && "$gap" == *note=no-such-note* && "$gap" == *occurred=no-such-occurred* ]] && r=0
check "$r" "negative control: a runbook citing a slug the script lacks is caught in every key family (reason, cause, verdict, hazard, warn, note, occurred)"
# Each planted comment has the exact shape its emits() arm reads, so stripping comments is the only thing that rejects it.
cp "$SUT" "$SBX/sut-cmt.sh" && cat >>"$SBX/sut-cmt.sh" <<'PLANT'
# say '%s verdict=comment-only\n' "$P"
# say '%s warn=comment-only\n' "$P"
# printf '%s hazard=comment-only\n' "$P"
# say '%s note=comment-only\n' "$P"
# WRITE_CAUSE=comment-only;
# post_refuse comment-only "x"
# refuse comment-only "x"
# local occurred=comment-only
true # say '%s verdict=trailing-comment\n' "$P"
PLANT
code_of "$SBX/sut-cmt.sh" >"$SBX/sut-cmt-code.sh"
r=1; emits verdict=comment-only "$SBX/sut-cmt.sh" && emits warn=comment-only "$SBX/sut-cmt.sh" && emits hazard=comment-only "$SBX/sut-cmt.sh" && emits note=comment-only "$SBX/sut-cmt.sh" \
  && emits cause=comment-only "$SBX/sut-cmt.sh" && emits reason=comment-only "$SBX/sut-cmt.sh" && emits occurred=comment-only "$SBX/sut-cmt.sh" && emits verdict=trailing-comment "$SBX/sut-cmt.sh" && r=0
check "$r" "control for the control: the planted comment text WOULD match every emits() arm if comments were not stripped"
r=1; ! emits verdict=comment-only "$SBX/sut-cmt-code.sh" && ! emits warn=comment-only "$SBX/sut-cmt-code.sh" && ! emits hazard=comment-only "$SBX/sut-cmt-code.sh" && ! emits note=comment-only "$SBX/sut-cmt-code.sh" \
  && ! emits cause=comment-only "$SBX/sut-cmt-code.sh" && ! emits reason=comment-only "$SBX/sut-cmt-code.sh" && ! emits occurred=comment-only "$SBX/sut-cmt-code.sh" && ! emits verdict=trailing-comment "$SBX/sut-cmt-code.sh" \
  && emits verdict=partial "$SBX/sut-cmt-code.sh" && r=0
check "$r" "negative control: a slug that only a comment (full-line or trailing) names is not an emitting site in any key family (comments are stripped; a real emitter still matches)"
# Key-level coverage (keys that carry values, not slugs): each key the script emits is named in the rotation section, and each one the section names is emitted.
KEYS="occurred token_expires_at note warn hazard"
key_emitted() { # <key> <code file>
  case "$1" in
    occurred) grep -qE 'occurred=\$occurred' "$2" ;;
    *) grep -qE "(printf|say) '[^']*[^a-z_]$1=" "$2" ;;
  esac
}
key_gap() { # <code file> <section file>: keys emitted but never named (reverse) and keys named but never emitted (forward)
  local k out=""
  for k in $KEYS; do
    if key_emitted "$k" "$1" && ! grep -qE "(^|[^a-z_])${k}=" "$2"; then out+=" reverse:$k"; fi
    if grep -qE "(^|[^a-z_])${k}=" "$2" && ! key_emitted "$k" "$1"; then out+=" forward:$k"; fi
  done
  printf '%s' "$out"
}
r=1; [[ -z "$(key_gap "$CODE" "$SBX/rb-sec.md")" ]] && key_emitted occurred "$CODE" && key_emitted token_expires_at "$CODE" && key_emitted note "$CODE" && key_emitted warn "$CODE" && key_emitted hazard "$CODE" && r=0
check "$r" "every value key the script emits (occurred=, token_expires_at=, note=, warn=, hazard=) is named in the rotation section and every one the section names is emitted$(key_gap "$CODE" "$SBX/rb-sec.md")"
sed 's/hazard=//g; s/occurred=//g' "$SBX/rb-sec.md" >"$SBX/rb-nokeys.md"
sed 's/token_expires_at=//g; s/note=//g' "$CODE" >"$SBX/sut-nokeys-code.sh"
gap_rev="$(key_gap "$CODE" "$SBX/rb-nokeys.md")"; gap_fwd="$(key_gap "$SBX/sut-nokeys-code.sh" "$SBX/rb-sec.md")"
r=1; [[ "$gap_rev" == *reverse:hazard* && "$gap_rev" == *reverse:occurred* && "$gap_fwd" == *forward:token_expires_at* && "$gap_fwd" == *forward:note* ]] && r=0
check "$r" "negative control: a key the section lost (reverse) and a key the script lost (forward) are both reported"
# Reverse coverage: every refusal and cause the script can emit is documented in the rotation section.
FIRST_MINT_ONLY=" setup mint-token-missing mint-token-ambiguous token-list-unreadable token-list-truncated mint-failed mint-response-invalid "
emitted_slugs() { # <code file>: every refuse/post_refuse slug and every cause slug
  { grep -oE '(^|[^a-z_=])(refuse|post_refuse) [a-z][a-z-]+' "$1" | awk '{print $NF}'; grep -oE '(WRITE_CAUSE=|cause=)[a-z][a-z-]+' "$1" | sed 's/.*=//'; } | sort -u
}
undocumented() { # <code file> <section file>: emitted slugs the section never names (first-mint-only slugs live in the mint modes)
  local s out=""
  while read -r s; do
    [[ "$FIRST_MINT_ONLY" != *" $s "* ]] || continue
    grep -qE "(^|[^a-z-])${s}([^a-z-]|\$)" "$2" || out+=" $s"
  done < <(emitted_slugs "$1")
  printf '%s' "$out"
}
n_emitted="$(emitted_slugs "$CODE" | grep -c .)"
r=1; [[ "$n_emitted" -ge 20 && -z "$(undocumented "$CODE" "$SBX/rb-sec.md")" ]] && r=0
check "$r" "every refuse slug and cause slug the script emits (outside the first-mint-only ones) is documented in the rotation section ($n_emitted emitted)$(undocumented "$CODE" "$SBX/rb-sec.md")"
cp "$SUT" "$SBX/sut-plant.sh" && printf 'refuse planted-undocumented-slug "x"\nWRITE_CAUSE=planted-undocumented-cause; \nrefuse write-probe "prefix of a documented slug"\n' >>"$SBX/sut-plant.sh"
code_of "$SBX/sut-plant.sh" >"$SBX/sut-plant-code.sh"
gap="$(undocumented "$SBX/sut-plant-code.sh" "$SBX/rb-sec.md")"
r=1; [[ "$gap" == *planted-undocumented-slug* && "$gap" == *planted-undocumented-cause* && "$gap" == *" write-probe"* ]] && r=0
check "$r" "negative control: an emitted slug the runbook never names (including a bare prefix of a documented one) is reported"
# Every holder Doppler call runs under `timeout -s KILL` (the rotation ignores TERM, which children inherit).
r=1; kill_sites "$CODE" && r=0
check "$r" "source check: every doppler get/set/names listing in the script runs under timeout -s KILL (\$DOPPLER_TIMEOUT pre-POST, \$tmo for the holder writes), one timeout per call site"
M1="$(mutant plaintimeout 's/timeout -s KILL ("\$tmo" dopple[r]\s+secrets\s+set)/timeout $1/')"; code_of "$M1" >"$SBX/mut-pt-code.sh"
M2="$(mutant plaintimeout2 's/timeout -s KILL ("\$DOPPLER_TIMEOUT" dopple[r]\s+secrets\s+get\s+CF_ACCESS_CLIENT_SECRET)/timeout $1/')"; code_of "$M2" >"$SBX/mut-pt2-code.sh"
M3="$(mutant notimeout 's/timeout -s KILL "\$tmo" (dopple[r]\s+secrets\s+get\s+"\$2")/$1/')"; code_of "$M3" >"$SBX/mut-pt3-code.sh"
M4="$(mutant notimeout-names 's/timeout -s KILL "\$DOPPLER_TIMEOUT" (dopple[r]\s+secrets\s+--only-names)/$1/')"; code_of "$M4" >"$SBX/mut-pt4-code.sh"
r=1; [[ -f "$M1" && -f "$M2" && -f "$M3" && -f "$M4" ]] && ! kill_sites "$SBX/mut-pt-code.sh" && ! kill_sites "$SBX/mut-pt2-code.sh" && ! kill_sites "$SBX/mut-pt3-code.sh" && ! kill_sites "$SBX/mut-pt4-code.sh" && r=0
check "$r" "negative control: a plain timeout, or no timeout, on any doppler call (write, readback, pair read, names listing) fails the source check"
r=1; timeout_pin "$CODE" && r=0
check "$r" "source pin: DOPPLER_TIMEOUT and POST_DOPPLER_TIMEOUT are positive integers (0 would disable the kill) and the holder writes pick the post-POST bound"
for m in 'zero-pre:s/^readonly DOPPLER_TIMEOUT=60$/readonly DOPPLER_TIMEOUT=0/m' 'zero-post:s/^readonly POST_DOPPLER_TIMEOUT=25$/readonly POST_DOPPLER_TIMEOUT=0/m' 'word-post:s/^readonly POST_DOPPLER_TIMEOUT=25$/readonly POST_DOPPLER_TIMEOUT=x/m' 'pre-in-write:s/tmo="\$POST_DOPPLER_TIMEOUT"/tmo="\$DOPPLER_TIMEOUT"/'; do
  MZ="$(mutant "${m%%:*}" "${m#*:}")"; code_of "$MZ" >"$SBX/mut-z-code.sh"
  r=1; [[ -f "$MZ" ]] && ! timeout_pin "$SBX/mut-z-code.sh" && r=0
  check "$r" "negative control: mutant ${m%%:*} fails the timeout pin"
done
recipe() { # <marker>: the first bash fence after <!-- recipe:<marker> -->
  awk -v m="<!-- recipe:$1 -->" '$0 == m {f=1; next} f && /^```bash$/ {b=1; next} b && /^```$/ {exit} b {print}' "$2"
}
COPY_R="$(recipe rotate-copy-holder1-to-holder2 "$RUNBOOK")"
REST_R="$(recipe rotate-restore-holder2-to-holder1 "$RUNBOOK")"
CMP_R="$(recipe rotate-compare-holders "$RUNBOOK")"
r=1; [[ "$(grep -c . <<<"$COPY_R")" -ge 3 && "$(grep -c . <<<"$REST_R")" -ge 3 && "$(grep -c . <<<"$CMP_R")" -ge 3 ]] && r=0
check "$r" "the runbook carries all three pinned recipes (copy, restore and compare)"
rrun() { # <recipe text>: run it against the stubs
  local -a e=(); mapfile -d '' e < <(STUB_ENV)
  env -u CF_API_TOKEN "${e[@]}" bash -c "$1" >"$D/out" 2>&1; RC=$?
}
new_case recipe-copy; put soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET "$S_NEW"; rrun "$COPY_R"$'\n'"$CMP_R"
r=1; [[ "$RC" -eq 0 && "$(val soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET)" == "$S_NEW" ]] && grep -qx equal "$D/out" && r=0
check "$r" "copy recipe converges holder 2 from holder 1 and the compare prints equal"
new_case recipe-src-unreadable; rm "$D/store/soleur-infra-privileged__prd__CF_ACCESS_CLIENT_SECRET"; rrun "$COPY_R"
r=1; [[ "$RC" -ne 0 && "$(val soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET)" == "$S_OLD" ]] && r=0
check "$r" "copy recipe: an unreadable source never blanks holder 2"
new_case recipe-src-empty; put soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET ""; rrun "$COPY_R"
r=1; [[ "$RC" -ne 0 && "$(val soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET)" == "$S_OLD" ]] && r=0
check "$r" "copy recipe: an empty source never blanks holder 2"
new_case recipe-restore; put soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET "$S_NEW"; put soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET wrong-value; rrun "$REST_R"$'\n'"$CMP_R"
r=1; [[ "$RC" -eq 0 && "$(val soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET)" == "$S_NEW" ]] && grep -qx equal "$D/out" && r=0
check "$r" "restore recipe converges holder 1 from holder 2 and the compare prints equal"
new_case recipe-restore-unreadable; rm "$D/store/soleur-deploy-channel__prd__CF_ACCESS_CLIENT_SECRET"; rrun "$REST_R"
r=1; [[ "$RC" -ne 0 && "$(val soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET)" == "$S_OLD" ]] && r=0
check "$r" "restore recipe: an unreadable source never blanks holder 1"
new_case recipe-restore-empty; put soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET ""; rrun "$REST_R"
r=1; [[ "$RC" -ne 0 && "$(val soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET)" == "$S_OLD" ]] && r=0
check "$r" "restore recipe: an empty source never blanks holder 1"
new_case recipe-cmp-empty; : >"$D/getempty.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; : >"$D/getempty.soleur-deploy-channel.prd.CF_ACCESS_CLIENT_SECRET"; rrun "$CMP_R"
r=1; grep -qx unreadable "$D/out" && ! grep -qx equal "$D/out" && r=0
check "$r" "compare recipe: two holders whose read prints nothing (empty hash) print unreadable, never equal"
new_case recipe-mut-emptyguard; : >"$D/getempty.soleur-infra-privileged.prd.CF_ACCESS_CLIENT_SECRET"; : >"$D/getempty.soleur-deploy-channel.prd.CF_ACCESS_CLIENT_SECRET"
MUT_CMP="$(sed 's/^  if .*; then echo unreadable$/  if false; then echo unreadable/' <<<"$CMP_R")"
r=1; [[ "$MUT_CMP" != "$CMP_R" ]] && rrun "$MUT_CMP" && grep -qx equal "$D/out" && r=0
check "$r" "mutant without the empty-hash guard calls two empty holders equal (the guard row discriminates)"
new_case recipe-cmp-emptyval; put soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET ""; put soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET ""; rrun "$CMP_R"
r=1; grep -qx unreadable "$D/out" && ! grep -qx equal "$D/out" && r=0
check "$r" "compare recipe: two holders holding an empty value (read prints one newline) print unreadable, never equal"
new_case recipe-mut-nlguard; put soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET ""; put soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET ""
MUT_CMP="$(sed '/^  n=/s/=[0-9a-f]*/=0/' <<<"$CMP_R")"
r=1; [[ "$MUT_CMP" != "$CMP_R" ]] && rrun "$MUT_CMP" && grep -qx equal "$D/out" && r=0
check "$r" "mutant without the newline hash calls two empty-valued holders equal (the newline arm discriminates)"
new_case recipe-cmp-unreadable; rm "$D/store/soleur-infra-privileged__prd__CF_ACCESS_CLIENT_SECRET" "$D/store/soleur-deploy-channel__prd__CF_ACCESS_CLIENT_SECRET"; rrun "$CMP_R"
r=1; grep -qx unreadable "$D/out" && ! grep -qx equal "$D/out" && ! grep -qx differ "$D/out" && r=0
check "$r" "compare recipe: two unreadable holders print unreadable, never differ or equal"
new_case recipe-cmp-one-unreadable-1; rm "$D/store/soleur-infra-privileged__prd__CF_ACCESS_CLIENT_SECRET"; put soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET "$S_NEW"; rrun "$CMP_R"
r=1; grep -qx unreadable "$D/out" && ! grep -qx differ "$D/out" && ! grep -qx equal "$D/out" && r=0
check "$r" "compare recipe: holder 1 unreadable and holder 2 readable prints unreadable, not differ"
new_case recipe-cmp-one-unreadable-2; put soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET "$S_NEW"; rm "$D/store/soleur-deploy-channel__prd__CF_ACCESS_CLIENT_SECRET"; rrun "$CMP_R"
r=1; grep -qx unreadable "$D/out" && ! grep -qx differ "$D/out" && ! grep -qx equal "$D/out" && r=0
check "$r" "compare recipe: holder 2 unreadable and holder 1 readable prints unreadable, not differ"
new_case recipe-cmp-differ; put soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET "$S_NEW"; rrun "$CMP_R"
r=1; grep -qx differ "$D/out" && ! grep -qx unreadable "$D/out" && r=0
check "$r" "compare recipe: two readable holders holding different values print differ"
new_case recipe-mut-guard; put soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET ""; rrun "$(sed '/\[ -n "\$v" \]/d' <<<"$COPY_R")"
r=1; [[ -z "$(val soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET)" ]] && r=0
check "$r" "mutant without the empty guard blanks holder 2 (the guard row discriminates)"
new_case recipe-mut-redirect; put soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET "$S_NEW"; rrun "$(sed 's| >/dev/null 2>&1||' <<<"$COPY_R")"
r=1; grep -qF -- "$S_NEW" "$D/out" && r=0
check "$r" "mutant without the setter redirect prints the value (the redirect is load-bearing)"
printf 'scrubbed: the planted leak above was proven, then removed before the leak scan\n' >"$D/out"
new_case recipe-mut-pipefail; rm "$D/store/soleur-infra-privileged__prd__CF_ACCESS_CLIENT_SECRET"; put soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET "$S_NEW"
rrun "$CMP_R"; real_out="$(cat "$D/out")"
rrun "$(sed '/set -o pipefail/d' <<<"$CMP_R")"
r=1; [[ "$real_out" == unreadable && "$(cat "$D/out")" == differ ]] && r=0
check "$r" "mutant without pipefail: a failed read of one holder hashes as empty and prints differ, where the real recipe prints unreadable (pipefail is what keeps a failed read unreadable)"

# Prose the agents and the operator act on (key phrases, not the whole text).
printf '\n[runbook prose]\n'
prose() { # <label> <fixed string>...: every string appears in the rotation section
  local label="$1" f r=0; shift
  for f in "$@"; do grep -qF -- "$f" "$SBX/rb-sec.md" || { r=1; label+=" [missing: $f]"; }; done
  check "$r" "$label"
}
prose "R2: equal means the holders agree; the no-verdict branch is canary-first in revoke-now and re-run in expires-at" \
  'means only that the' 'not that the secret is lost' 'In `--revoke-previous-now` mode canary the pair' 'a canary cannot distinguish old' 'a canary proves nothing during the overlap'
prose "R3: agents run --apply detached with a log and the step-3 filter carries note=, hazard= and ::error" \
  'setsid nohup bash' "grep -E 'verdict=|cause=|occurred=|warn=|note=|hazard=|token_expires_at=|::error'" '810 s'
# R3b runs the filter itself (#13839): the recovery lines the script prints as `::error title=...::` must
# survive it. The pattern is taken from step 3's own block (from "3. **Rotate.**" to the next numbered step), so a filter
# moved to another step, or a step 3 with no filter, extracts nothing and fails the non-empty test. The line
# must be bare (no trailing comment or suffix): a suffix such as `| grep -v ::error` could drop the lines,
# so it reads as unextractable. A pattern with an empty alternative would match everything, which the
# chatter check catches.
awk '/^3\. \*\*Rotate\.\*\*/ {f=1; next} f && /^[0-9]+\. / {exit} f' "$SBX/rb-sec.md" >"$SBX/rb-step3.md"
r3b_pat="$(sed -n "s/^ *grep -E '\(.*\)' \"\$d\/apply\.log\"\$/\1/p" "$SBX/rb-step3.md")"
printf 'verdict=failed\n::error title=cf-access-deploy-token-mint::the write to holder failed. recovery\nunrelated chatter\n' >"$SBX/r3b.log"
: >"$SBX/r3b.out"
[[ -z "$r3b_pat" || "$r3b_pat" == *$'\n'* ]] || grep -E -- "$r3b_pat" "$SBX/r3b.log" >"$SBX/r3b.out"
r=1; [[ -n "$r3b_pat" && "$r3b_pat" != *$'\n'* ]] && grep -qF '::error title=cf-access-deploy-token-mint::' "$SBX/r3b.out" \
  && grep -qx 'verdict=failed' "$SBX/r3b.out" && ! grep -qx 'unrelated chatter' "$SBX/r3b.out" && r=0
check "$r" "R3b: the step-3 filter (one bare non-empty grep -E line in step 3's block) keeps the verdict and ::error recovery lines and drops chatter"
prose "R4: step 4 has an Operator-authorizes refresh recipe with the bearer on stdin, a 60-day threshold, and the unverified scope" \
  '`Operator-authorizes:` this recipe' '--config -' 'within 60 days' 'Run this right after step 3' 'covers `/refresh` is **unverified**'
r=1; ! grep -qE -- "-H '?\"?Authorization" "$SBX/rb-sec.md" && grep -qF -- "printf 'header = \"Authorization: Bearer %s\"" "$SBX/rb-sec.md" && r=0
check "$r" "R4: the refresh recipe passes the bearer only through a printf into curl --config - (never a -H header on argv)"
prose "R5: a disabled token keeps deploys failing until re-enabled; re-enable is Operator-authorizes and unverified; a post-expiry canary step exists" \
  'until it is re-enabled (not for seconds)' 'the API shape for re-enabling is' 'Post-expiry canary' 'routine step 4' 'no positive control'
r=0; ! grep -qE 'printf [^|]*\| *grep -q' "$SBX/rb-sec.md" || r=1
check "$r" "R6: no recipe in the rotation section pipes printf into grep -q (the names-only check uses a here-string)"

# ---- --target ci-ssh (G1b #10582): single-holder soleur-ssh-bridge/prd rotation ----------------
printf '\n[--target ci-ssh]\n'
ssh_case() {
  new_case "ci-ssh-$1"
  put soleur-ssh-bridge prd CI_SSH_ACCESS_TOKEN_ID "$S_ID"
  put soleur-ssh-bridge prd CI_SSH_ACCESS_TOKEN_SECRET "$S_OLD"
}
ssh_case first-mint-refused; raw --target ci-ssh --apply
r=1; [[ "$RC" -eq 2 && ! -s "$D/calls.log" && "$(n_writes)" -eq 0 ]] && r=0
check "$r" "--target ci-ssh without --rotate-secret exits 2 and makes zero calls"
ssh_case bad-target; raw --target invalid --rotate-secret --expires-at "$EXP"
r=1; [[ "$RC" -eq 2 && ! -s "$D/calls.log" && "$(n_writes)" -eq 0 ]] && r=0
check "$r" "unknown --target value exits 2 and makes zero calls"
ssh_case dry; raw --target ci-ssh --rotate-secret --expires-at "$EXP"
r=1; [[ "$RC" -eq 0 && "$(rotated)" -eq 0 && "$(n_writes)" -eq 0 ]] \
  && has "would-write action=rotate-secret holder=soleur-ssh-bridge/prd names=CI_SSH_ACCESS_TOKEN_SECRET" \
  && has "verdict=dry-run action=rotate-secret token_id=$CI_SSH_UUID expires_at=$EXP holders=1" \
  && ! has 'holder=soleur-deploy-channel/prd' && ! has 'holder=soleur-infra-privileged/prd' && r=0
check "$r" "--target ci-ssh dry run targets soleur-ssh-bridge/prd exclusively (holders=1, zero writes)"
ssh_case apply; raw --target ci-ssh --rotate-secret --expires-at "$EXP" --apply
r=1; [[ "$RC" -eq 0 && "$(rotated)" -eq 1 && "$(n_writes)" -eq 2 ]] \
  && [[ "$(val soleur-ssh-bridge prd CI_SSH_ACCESS_TOKEN_SECRET)" == "$S_NEW" ]] \
  && [[ "$(val soleur-infra-privileged prd CF_ACCESS_CLIENT_SECRET)" == "$S_OLD" ]] \
  && [[ "$(val soleur-deploy-channel prd CF_ACCESS_CLIENT_SECRET)" == "$S_OLD" ]] \
  && has "verdict=ok action=rotate-secret token_id=$CI_SSH_UUID written=1 expires_at=$EXP" && r=0
check "$r" "--target ci-ssh --apply probes + writes CI_SSH_ACCESS_TOKEN_SECRET only to soleur-ssh-bridge/prd"
ssh_case revoke-now; EXPECT_BODY='{}'; raw --target ci-ssh --rotate-secret --revoke-previous-now --apply
r=1; [[ "$RC" -eq 0 && "$(rotated)" -eq 1 && "$(val soleur-ssh-bridge prd CI_SSH_ACCESS_TOKEN_SECRET)" == "$S_NEW" ]] \
  && has 'hazard=revoke-previous-now note=the-previous-secret-is-revoked-at-the-POST;ssh-bridge-fails-until-holder-write-lands' \
  && has "verdict=ok action=rotate-secret token_id=$CI_SSH_UUID written=1 expires_at=now" && r=0
check "$r" "--target ci-ssh --revoke-previous-now sends empty JSON object and updates single holder"
ssh_case timeout-landed; : >"$D/setkill-landed-new.soleur-ssh-bridge.prd.CI_SSH_ACCESS_TOKEN_SECRET"
raw --target ci-ssh --rotate-secret --expires-at "$EXP" --apply
r=1; [[ "$RC" -eq 1 ]] && has 'verdict=partial action=rotate-secret' && has 'cause=write-timeout' \
  && has 'single_holder_state=landed' && ! has 'holder 2' && ! has 'compare recipe' && r=0
check "$r" "--target ci-ssh single-holder recovery detects landed write after timeout (no nonexistent sibling holder)"
ssh_case timeout-unchanged; : >"$D/setkill-new.soleur-ssh-bridge.prd.CI_SSH_ACCESS_TOKEN_SECRET"
raw --target ci-ssh --rotate-secret --expires-at "$EXP" --apply
r=1; [[ "$RC" -eq 1 ]] && has 'verdict=partial action=rotate-secret' && has 'cause=write-timeout' \
  && has 'single_holder_state=unchanged' && ! has 'holder 2' && ! has 'compare recipe' && r=0
check "$r" "--target ci-ssh single-holder recovery detects unchanged secret after timeout"
ssh_case readback-unreadable; : >"$D/getfail.soleur-ssh-bridge.prd.CI_SSH_ACCESS_TOKEN_SECRET"
raw --target ci-ssh --rotate-secret --expires-at "$EXP" --apply
r=1; [[ "$RC" -eq 1 ]] && has 'cause=readback-failed' && has 'single_holder_state=unreadable' && has 'cannot distinguish the old secret' && ! has 'holder 2' && r=0
check "$r" "--target ci-ssh single-holder recovery reports unreadable and warns against overlap canary"
ssh_case digest-mismatch-unexpected; : >"$D/corrupt-new.soleur-ssh-bridge.prd.CI_SSH_ACCESS_TOKEN_SECRET"
raw --target ci-ssh --rotate-secret --expires-at "$EXP" --apply
r=1; [[ "$RC" -eq 1 ]] && has 'cause=digest-mismatch' && has 'single_holder_state=unexpected' && has 'cannot distinguish the old secret' && ! has 'holder 2' && r=0
check "$r" "--target ci-ssh digest-mismatch runs single_holder_probe_state and warns against overlap canary"
ssh_case write-refused; : >"$D/setfail-new.soleur-ssh-bridge.prd.CI_SSH_ACCESS_TOKEN_SECRET"
raw --target ci-ssh --rotate-secret --expires-at "$EXP" --apply
r=1; [[ "$RC" -eq 1 ]] && has 'cause=write-refused' && has 'nothing holds the new secret' && ! has 'holder 2' && r=0
check "$r" "--target ci-ssh write-refused emits single-holder rerun guidance"
ssh_case probe-corrupt; : >"$D/corrupt.soleur-ssh-bridge.prd.CI_SSH_ACCESS_TOKEN_SECRET"
raw --target ci-ssh --rotate-secret --expires-at "$EXP" --apply
r=1; [[ "$RC" -eq 1 && "$(rotated)" -eq 0 ]] && has 'reason=write-probe-failed' \
  && has 'single holder soleur-ssh-bridge/prd' && ! has 'restore it from' && r=0
check "$r" "--target ci-ssh probe digest mismatch refuses before POST without referencing a nonexistent sibling holder"
r=1; grep -qE '^readonly CI_SSH_TOKEN_UUID="72661962-376e-4f77-8b9a-5205d6bab3f4"$' "$SUT" && r=0
check "$r" "script pins live CI_SSH_TOKEN_UUID constant"

# ---- instrument controls and end-of-suite scans --------------------------------------------------
printf '\n[no secret anywhere]\n'
S_OLD_SHA="$(printf '%s' "$S_OLD" | sha256sum | cut -d' ' -f1)"
S_NEW_SHA="$(printf '%s' "$S_NEW" | sha256sum | cut -d' ' -f1)"
leak_scan() { # <runs dir>: prints the run dirs whose output or recorded argv carries a credential value or secret digest
  local d v
  for d in "$1"/*/; do
    for v in "$S_ROTATE" "$S_MINTTOK" "$S_ID" "$S_OLD" "$S_NEW" "$S_OLD_SHA" "$S_NEW_SHA"; do
      if grep -qF -- "$v" "$d/out" "$d/argv.log" 2>/dev/null; then printf ' %s' "${d%/}"; break; fi
    done
  done
}
refused_scan() { local d; for d in "$1"/*/; do [[ ! -s "$d/refused.log" ]] || printf ' %s' "${d%/}"; done; }
mkdir -p "$SBX/ctl/leak" "$SBX/ctl/refused" && printf 'x %s\n' "$S_NEW" >"$SBX/ctl/leak/out" && : >"$SBX/ctl/leak/argv.log"
D="$SBX/ctl/refused"; mkdir -p "$D/store"; STUB_DIR="$D" S_NEW="$S_NEW" "$SBX/bin/doppler" configs list >/dev/null 2>&1 </dev/null; D=""
r=1; [[ -n "$(leak_scan "$SBX/ctl")" && -n "$(refused_scan "$SBX/ctl")" ]] && r=0
check "$r" "controls: a planted value and an unmodeled call are both detected by the scans"
r=1; [[ -z "$(leak_scan "$SBX/runs")" ]] && r=0
check "$r" "no credential value in the output or any recorded argv of any run$(leak_scan "$SBX/runs")"
r=1; [[ -z "$(refused_scan "$SBX/runs")" ]] && r=0
check "$r" "no stub refused an unmodeled call in any run$(refused_scan "$SBX/runs")"
empty=""; for d in "$SBX"/runs/*/; do [[ -s "$d/out" ]] || empty+=" ${d%/}"; done
r=1; [[ -z "$empty" ]] && r=0
check "$r" "every run left a non-empty output$empty"

# ---- floor ---------------------------------------------------------------------------------------
printf '\ncf-access-deploy-token-rotate: %d passed, %d failed\n' "$PASS" "$FAIL"
MIN_CASES=189
if [[ "$((PASS + FAIL))" -lt "$MIN_CASES" ]]; then
  printf '[VACUITY] only %d cases ran, floor %d\n' "$((PASS + FAIL))" "$MIN_CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]] || exit 1
