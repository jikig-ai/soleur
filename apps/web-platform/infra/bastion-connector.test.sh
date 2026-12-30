#!/usr/bin/env bash
# bastion-connector.sh unit suite (#12867 C-a, plan F2-F6).
#
#   INSTALL  `install <ver> <sha256>` fetches exactly the pinned release .deb over https only, refuses a sha256
#            mismatch before dpkg, names its failure in one why= word, refuses malformed args with no fetch, and
#            leaves no temp file behind.
#   PROBE    `probe` dials exactly the (ip . port) elements of the baseline's uid-cloudflared origin row, each
#            under the cloudflared uid (setpriv); no binary or no row is a named refusal. (#13782 PR 2, Guard 4,
#            D4/D10) Before any dial it requires the pinned trust anchor /etc/soleur/webhook-tls-ca.pem: readable,
#            exactly one certificate, not a CA, valid for > 1 day (why=no_ca / why=bad_ca). After the dials, every
#            reachable :9443 row must complete a TLS 1.3 handshake verified against that anchor, as the cloudflared
#            uid, with -partial_chain and -verify_ip <ip> (why=tls_unverified <ip>:9443).
#            (#12868 PR 1, Guard 2) The start rule: DEPLOY_ORIGIN (the env file) must be a :9443 member of the row
#            (why=no_deploy_origin); an unreachable origin on ITS address refuses (why=unreachable <every one>); any
#            other unreachable origin is named in the pass line's missing=. A pass prints one line,
#            verified=<a,b> reachable=<a,b> missing=<a,b|none>, which cloud-init sends once.
#            The x509 checks run the real openssl on certificates synthesized here;
#            the handshake is shimmed per row, plus one real s_server/s_client case on an ephemeral loopback port.
#   ID       `id` reads the connector id from /diag/tunnel and sends _emit's event shape (stage tunnel_connector,
#            detail connector_id=<uuid>) to the env file's SENTRY_ID_DSN (the infra-only identity project, #13894
#            ruling A), never to SENTRY_DSN; no id, or an id whose send failed (SENTRY_ID_DSN absent included), sends
#            warning tunnel_connector_id to SENTRY_DSN, without the id (boot-stage events stay on web-platform).
#            Worst case about 57 s, inside the unit's TimeoutStartSec=60, which bounds ExecStartPost= too: an id on the
#            tenth try of the local port (19 s), then two sends of up to 19 s (a retry starts within 10 s, runs 8 s).
#   TOKEN    with TUNNEL_TOKEN exported (as soleur-cloudflared.service's EnvironmentFile= hands it to the
#            ExecStartPost= id sender), the token never reaches any fake's argv or environment, nor any output.
#            Mutant: the script's `unset TUNNEL_TOKEN` deleted must turn that row RED.
# Every external command is a PATH-shimmed fake (BCN_TEST=1 seam) that logs its argv and environment and exits
# 64 on an argv it does not model. No network, no root. Fixture token and DSN are synthesized.
# Presence under apps/web-platform/infra/ IS registration — run-registered-suites.sh (#8736).
# The fakes' bodies and the row conditions are single-quoted on purpose: they expand inside the fake or the eval.
# shellcheck disable=SC2016
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$DIR/bastion-connector.sh"
[[ -s "$SUT" ]] || { echo "HARNESS: missing $SUT" >&2; exit 2; }

cases=0 passes=0 fails=0
pass() { passes=$((passes + 1)); printf '  ok   %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL %s\n' "$1"; [[ -z "${2:-}" ]] || printf '       %s\n' "$(head -c 600 <<<"$2")"; }
# The instrument self-test: its one pass stays counted (SELFTEST_PASSES at the floor); its fail runs in a subshell.
pass "instrument self-test (pass)"
if [[ "$passes" -ne 1 || "$fails" -ne 0 ]] || ! ( fail "instrument self-test (fail) - EXPECTED, in a subshell" >/dev/null; [[ "$fails" -eq 1 ]] ); then
  echo "FATAL: INSTRUMENT BROKEN" >&2; exit 2
fi

WORK=$(mktemp -d -t bcn.XXXXXXXX) || exit 2
case "$WORK" in /*/bcn.*) : ;; *) echo "HARNESS: mktemp returned '$WORK'" >&2; exit 2 ;; esac
trap 'rm -rf "${WORK:?}"' EXIT
# The fakes' logs, bound before the fakes that write them (each run truncates them).
export FAKE_LOG="$WORK/log" FAKE_SENT="$WORK/sent" FAKE_SENT_ID="$WORK/sentid" FAKE_DIALS="$WORK/dials" FAKE_DIAG_N="$WORK/diagn" FAKE_TLS="$WORK/tls"

TOKEN="FixtureTunnelTok3n-$(printf 'synthesized' | sha256sum | cut -c1-40)"
VER=2026.10.4
printf 'fixture deb bytes\n' > "$WORK/fixture.deb"
SHA="$(sha256sum "$WORK/fixture.deb" | cut -d' ' -f1)"
UUID=0f1e2d3c-4b5a-4968-8776-a5b4c3d2e1f0
BIN="$WORK/bin"; mkdir -p "$BIN" "$WORK/tmp"
printf 'SENTRY_DSN=https://pubkey123@o1.ingest.de.sentry.io/4242\nSENTRY_ID_DSN=https://idkey456@o1.ingest.de.sentry.io/5151\nDEPLOY_ORIGIN=10.0.1.12:9443\n' > "$WORK/conn.env"
dep_env() { sed '/^DEPLOY_ORIGIN=/d' "$WORK/conn.env"; printf '%b' "$1"; } # <the DEPLOY_ORIGIN line(s), or nothing>
printf 'i-fixture-42\n' > "$WORK/iid"
cat > "$WORK/nft.conf" <<'NFT'
add rule inet soleur_bastion output meta skuid soleur-jump ip daddr { 10.0.1.12, 10.0.1.11, 10.0.1.20 } tcp dport 22 accept comment "soleur-egress: ssh.service"
add rule inet soleur_bastion output meta skuid cloudflared ip daddr { 198.41.192.0/24, 198.41.200.0/24 } tcp dport 7844 accept comment "soleur-egress: soleur-cloudflared.service"
add rule inet soleur_bastion output meta skuid cloudflared ip daddr . tcp dport { 10.0.1.12 . 22, 10.0.1.12 . 9443, 10.0.1.30 . 5000 } accept comment "soleur-egress: soleur-cloudflared.service"
NFT
grep -v 'ip daddr \. tcp dport' "$WORK/nft.conf" > "$WORK/nft-norow.conf"
sed 's/10\.0\.1\.12 \. 9443, /10.0.1.12 . 9443, 10.0.1.13 . 9443, /' "$WORK/nft.conf" > "$WORK/nft-two.conf"
sed 's/10\.0\.1\.12 \. 9443, /10.0.1.99 . 9443, /' "$WORK/nft.conf" > "$WORK/nft-wrongip.conf"
sed 's/10\.0\.1\.12 \. 9443, /10.0.1.12 . 9000, /' "$WORK/nft.conf" > "$WORK/nft-no9443.conf"
dep_env 'DEPLOY_ORIGIN=10.0.1.99:9443\n' > "$WORK/wrongip.env"

# (#13782 Guard 4) Synthesized trust anchors (cq-test-fixtures-synthesized-only): a CA:FALSE P-256 IP-SAN leaf (the shape
# webhook-tls.tf issues), the same leaf twice, a CA:TRUE cert, a 1-day leaf (fails -checkend 86400), a PEM that does not
# parse, and an unrelated leaf (the wrong-anchor case).
REAL_OPENSSL="$(command -v openssl)" || { echo "HARNESS: openssl is required" >&2; exit 2; }
export REAL_OPENSSL
mkcert() { # <name> <basicConstraints> <keyUsage> <days>
  printf '[req]\ndistinguished_name=dn\nprompt=no\nx509_extensions=ext\n[dn]\nCN=webhook-tls-synth-%s\n[ext]\nbasicConstraints=critical,%s\nkeyUsage=critical,%s\nextendedKeyUsage=serverAuth\nsubjectAltName=IP:10.0.1.12,IP:10.0.1.13,IP:127.0.0.1\n' "$1" "$2" "$3" > "$WORK/$1.cnf"
  "$REAL_OPENSSL" req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$WORK/$1.key" -out "$WORK/$1.pem" -days "$4" -config "$WORK/$1.cnf" >/dev/null 2>&1
}
if ! { mkcert good CA:FALSE digitalSignature 30 && mkcert catrue CA:TRUE "keyCertSign,cRLSign" 30 \
  && mkcert expiring CA:FALSE digitalSignature 1 && mkcert other CA:FALSE digitalSignature 30; }; then
  echo "HARNESS: could not synthesize the test certificates" >&2; exit 2
fi
MINT_S="$(date +%s)" # every cert above was minted at or before this second (read by the G4.2 clock wait)
cat "$WORK/good.pem" "$WORK/good.pem" > "$WORK/two.pem"
printf -- '-----BEGIN CERTIFICATE-----\nbm90LWEtY2VydGlmaWNhdGU=\n-----END CERTIFICATE-----\n' > "$WORK/garbage.pem"

# The fakes. Each appends "<name> <argv...>" and its environment to $FAKE_LOG; an unmodelled argv is UNEXPECTED, rc 64.
fake() { # <name> <body>
  printf '#!/usr/bin/env bash\n{ printf "%%s" "%s"; printf " %%q" "$@"; printf "\\n"; env | sed "s/^/  env /"; } >> "$FAKE_LOG"\nunexpected() { printf "UNEXPECTED %s %%s\\n" "$*" >> "$FAKE_LOG"; exit 64; }\n%s\n' "$1" "$1" "$2" > "$BIN/$1"
  chmod +x "$BIN/$1"
}
fake curl '
case "$*" in
  "--proto =https --proto-redir =https -fsSL --connect-timeout 15 --retry 2 -m 180 -o "*" https://github.com/cloudflare/cloudflared/releases/download/'"$VER"'/cloudflared-linux-amd64.deb")
    [[ "${FAKE_DL_RC:-0}" -eq 0 ]] || exit "$FAKE_DL_RC"; cp "${FAKE_DEB:?}" "${13}"; exit 0 ;;
  "-fsS -m 1 http://127.0.0.1:20241/diag/tunnel")
    printf diag >> "$FAKE_DIAG_N"; [[ -n "${FAKE_DIAG:-}" ]] || exit 7; printf "%s" "$FAKE_DIAG"; exit 0 ;;
  "--proto =https --tlsv1.2 --connect-timeout 5 -m 8 --retry 1 --retry-max-time 10 -s -o /dev/null -w %{http_code} -X POST https://o1.ingest.de.sentry.io/api/4242/store/ -H Content-Type: application/json -H X-Sentry-Auth: Sentry sentry_version=7, sentry_key=pubkey123 -d "*)
    printf "%s\n" "${25}" >> "$FAKE_SENT"; printf 200; exit 0 ;;
  "--proto =https --tlsv1.2 --connect-timeout 5 -m 8 --retry 1 --retry-max-time 10 -s -o /dev/null -w %{http_code} -X POST https://o1.ingest.de.sentry.io/api/5151/store/ -H Content-Type: application/json -H X-Sentry-Auth: Sentry sentry_version=7, sentry_key=idkey456 -d "*)
    # Real curl (8.18, 8.23) ends rc 0 on a 429 whose Retry-After passes --retry-max-time: only the code tells.
    [[ "${FAKE_ID_POST:-200 0}" == "200 0" ]] || { printf "%s" "${FAKE_ID_POST% *}"; exit "${FAKE_ID_POST#* }"; }
    printf "%s\n" "${25}" >> "$FAKE_SENT_ID"; printf 200; exit 0 ;;
esac
unexpected "$@"'
fake dpkg '[[ $# -eq 2 && "$1" == -i && -f "$2" ]] || unexpected "$@"; exit "${FAKE_DPKG_RC:-0}"'
fake setpriv '
if [[ $# -eq 9 && "$1 $2 $3 $4 $5 $6 $7" == "--reuid=cloudflared --regid=cloudflared --clear-groups timeout 5 bash -c" && "$8" == ": < \"/dev/tcp/\${0%:*}/\${0#*:}\"" ]]; then
  printf "%s\n" "$9" >> "$FAKE_DIALS"; case " ${FAKE_DOWN:-} " in *" $9 "*) exit 1 ;; esac; exit 0
fi
# (#13782 D4b) The handshake: exactly this argv, as the cloudflared uid, -verify_ip equal to the dialled address.
if [[ $# -eq 16 && "$1 $2 $3 $4 $5 $6 $7 $8 $9" == "--reuid=cloudflared --regid=cloudflared --clear-groups timeout 10 openssl s_client -tls1_3 -connect" \
      && "${11} ${13} ${14} ${15}" == "-CAfile -partial_chain -verify_return_error -verify_ip" && "${10%:*}" == "${16}" ]]; then
  printf "%s %s %s\n" "${10}" "${12}" "${16}" >> "$FAKE_TLS"
  a=("${@:4}"); [[ -z "${FAKE_REAL_CONNECT:-}" ]] || a[6]="$FAKE_REAL_CONNECT"
  exec "${a[@]}"
fi
unexpected "$@"'
fake hostname '[[ $# -eq 0 ]] || unexpected "$@"; echo soleur-bastion'
fake sleep '[[ $# -eq 1 && "$1" == 1 ]] || unexpected "$@"; exit 0'
fake cloudflared 'unexpected "$@"'
# x509 runs the real binary on the synthesized anchors; s_client is driven per row by FAKE_TLS_FAIL (the dialled
# <ip>:<port> values that fail), or runs for real under FAKE_REAL_TLS=1.
fake openssl '
case "$1" in
  x509) exec "$REAL_OPENSSL" "$@" ;;
  s_client) [[ "${FAKE_REAL_TLS:-0}" != 1 ]] || exec "$REAL_OPENSSL" "$@"
    case " ${FAKE_TLS_FAIL:-} " in *" $4 "*) exit 1 ;; esac; exit 0 ;;
esac
unexpected "$@"'

# run <script> <args...>: one invocation with fresh logs; sets RC, OUT (stdout+stderr), and the log paths.
run() {
  local s="$1"; shift
  : > "$FAKE_LOG"; : > "$FAKE_SENT"; : > "$FAKE_SENT_ID"; : > "$FAKE_DIALS"; : > "$FAKE_DIAG_N"; : > "$FAKE_TLS"
  OUT="$(TMPDIR="$WORK/tmp" TUNNEL_TOKEN="$TOKEN" BCN_TEST=1 BCN_BIN="$BIN" BCN_NFT="${NFT_FILE:-$WORK/nft.conf}" BCN_ENV="${ENV_FILE:-$WORK/conn.env}" BCN_IID="$WORK/iid" BCN_CA="${CA_FILE-$WORK/good.pem}" \
    FAKE_DEB="${FAKE_DEB:-$WORK/fixture.deb}" bash "$s" "$@" 2>&1)"; RC=$?
}
# row <label> <condition...>: the condition is a command; it passes on rc 0.
row() { local l="$1"; shift; cases=$((cases + 1)); if "$@"; then pass "$l"; else fail "$l" "rc=$RC out=$OUT | $(grep -v '^  env ' "$FAKE_LOG" | head -5 | tr '\n' ' ')"; fi; }
# row() self-test, in subshells and exiting directly (never through row/pass/fail): a neutered row() that passes a
# false condition, or never counts, would turn every row below green.
if ! ( passes=0 fails=0 cases=0 RC=0 OUT=; row "row self-test (pass)" true >/dev/null 2>&1; [[ "$passes" -eq 1 && "$fails" -eq 0 && "$cases" -eq 1 ]] ) \
  || ! ( passes=0 fails=0 cases=0 RC=0 OUT=; row "row self-test (fail)" false >/dev/null 2>&1; [[ "$passes" -eq 0 && "$fails" -eq 1 && "$cases" -eq 1 ]] ); then
  printf 'FATAL: row() self-test: a known-pass or known-fail row did not move the counters as expected\n' >&2; exit 1
fi
no_unexpected() { ! grep -q '^UNEXPECTED' "$FAKE_LOG"; }
calls() { grep -c "^$1 " "$FAKE_LOG"; }
token_absent() { ! grep -qF "$TOKEN" "$FAKE_LOG" "$FAKE_SENT" "$FAKE_SENT_ID" <<<"$OUT" && [[ "$OUT" != *"$TOKEN"* ]]; }
tmp_clean() { [[ -z "$(ls -A "$WORK/tmp")" ]]; }

echo "INSTALL"
run "$SUT" install "$VER" "$SHA"
row "install: the pinned .deb fetched, verified and installed (ok, rc 0)" eval '[[ $RC -eq 0 && "$OUT" == ok ]] && no_unexpected && [[ $(calls curl) -eq 1 && $(calls dpkg) -eq 1 ]]'
row "install: no temp file left" tmp_clean
row "install: the token reaches no argv, environment or output" token_absent
run "$SUT" install "$VER" "$(printf '0%.0s' {1..64})"
row "install: a sha256 mismatch is why=sha256, rc 1, and dpkg never runs" eval '[[ $RC -eq 1 && "$OUT" == why=sha256 && $(calls dpkg) -eq 0 ]] && no_unexpected && tmp_clean'
FAKE_DL_RC=22 run "$SUT" install "$VER" "$SHA"
row "install: a failed fetch is why=fetch, rc 1, no dpkg" eval '[[ $RC -eq 1 && "$OUT" == why=fetch && $(calls dpkg) -eq 0 ]] && tmp_clean'
FAKE_DPKG_RC=1 run "$SUT" install "$VER" "$SHA"
row "install: a dpkg failure is why=dpkg, rc 1" eval '[[ $RC -eq 1 && "$OUT" == why=dpkg ]] && tmp_clean'
run "$SUT" install "v$VER" "$SHA"
row "install: a malformed version is rc 64 with no fetch" eval '[[ $RC -eq 64 && $(calls curl) -eq 0 ]]'
run "$SUT" install "$VER" "${SHA:0:63}"
row "install: a short sha256 is rc 64 with no fetch" eval '[[ $RC -eq 64 && $(calls curl) -eq 0 ]]'

echo "PROBE"
run "$SUT" probe
OK1="verified=10.0.1.12:9443 reachable=10.0.1.12:22,10.0.1.30:5000 missing=none"
row "probe: all three origins dialled as cloudflared, the pass line names each once, rc 0" eval '[[ $RC -eq 0 && "$OUT" == "$OK1" ]] && no_unexpected && [[ "$(paste -sd, "$FAKE_DIALS")" == "10.0.1.12:22,10.0.1.12:9443,10.0.1.30:5000" ]]'
row "probe H1/H2: only the :9443 row is handshaken, once, against the pinned anchor with -verify_ip 10.0.1.12" eval '[[ "$(cat "$FAKE_TLS")" == "10.0.1.12:9443 $WORK/good.pem 10.0.1.12" ]]'
row "probe: the token reaches no argv, environment or output" token_absent
echo "PROBE: start rule (#12868 Guard 2)"
# probed <rc> <output> <dials>: the last run's verdict, its exact line, and every origin dialled.
probed() { [[ $RC -eq "$1" && "$OUT" == "$2" && $(wc -l < "$FAKE_DIALS") -eq "$3" ]] && no_unexpected; }
g22() { NFT_FILE="$WORK/nft-two.conf" FAKE_DOWN="10.0.1.12:9443" run "$1" probe; probed 1 "why=unreachable 10.0.1.12:9443" 4 && [[ ! -s "$FAKE_TLS" ]]; }
g27() { NFT_FILE="$WORK/nft-two.conf" FAKE_DOWN="10.0.1.12:22" run "$1" probe; probed 1 "why=unreachable 10.0.1.12:22" 4 && [[ ! -s "$FAKE_TLS" ]]; }
g28() { NFT_FILE="$WORK/nft-two.conf" FAKE_DOWN="10.0.1.13:9443" run "$1" probe; probed 0 "verified=10.0.1.12:9443 reachable=10.0.1.12:22,10.0.1.30:5000 missing=10.0.1.13:9443" 4 && [[ "$(cut -d" " -f1 "$FAKE_TLS")" == 10.0.1.12:9443 ]]; }
g29() { FAKE_DOWN="10.0.1.30:5000" run "$1" probe; probed 0 "verified=10.0.1.12:9443 reachable=10.0.1.12:22 missing=10.0.1.30:5000" 3; }
row "G2.2: the deploy. target unreachable while the other host answers: why=unreachable, rc 1, no handshake" g22 "$SUT"
row "G2.7: the deploy. host's :22 unreachable while its :9443 answers: why=unreachable, rc 1" g27 "$SUT"
row "G2.8: another host's :9443 unreachable: passes, named in missing=, never handshaken" g28 "$SUT"
row "G2.9: the registry unreachable: passes, named in missing=" g29 "$SUT"
NFT_FILE="$WORK/nft-two.conf" FAKE_DOWN="10.0.1.13:9443 10.0.1.30:5000" run "$SUT" probe
row "G2.10: two tolerated origins down: both named in missing=" probed 0 "verified=10.0.1.12:9443 reachable=10.0.1.12:22 missing=10.0.1.13:9443,10.0.1.30:5000" 4
FAKE_DOWN="10.0.1.12:22 10.0.1.12:9443 10.0.1.30:5000" run "$SUT" probe
row "G2.11: everything down: every unreachable origin is named, not only the deploy. host's" probed 1 "why=unreachable 10.0.1.12:22 10.0.1.12:9443 10.0.1.30:5000" 3
# An address that is a prefix of the deploy. host's is another host (10.0.1.1 against 10.0.1.12).
sed 's/10\.0\.1\.12 \. 9443, /10.0.1.1 . 9443, 10.0.1.12 . 9443, /' "$WORK/nft.conf" > "$WORK/nft-prefix.conf"
NFT_FILE="$WORK/nft-prefix.conf" FAKE_DOWN="10.0.1.1:9443" run "$SUT" probe
row "G2.12: an unreachable host whose address is a prefix of the deploy. host's is tolerated" probed 0 "verified=10.0.1.12:9443 reachable=10.0.1.12:22,10.0.1.30:5000 missing=10.0.1.1:9443" 4
# Row 6: DEPLOY_ORIGIN empty, absent, given twice, off :9443, a glob, or not in the nft row.
for c in 'empty|DEPLOY_ORIGIN=\n' 'absent|' 'given twice|DEPLOY_ORIGIN=10.0.1.12:9443\nDEPLOY_ORIGIN=10.0.1.13:9443\n' \
         'off :9443|DEPLOY_ORIGIN=10.0.1.12:22\n' 'a glob|DEPLOY_ORIGIN=*:9443\n' 'outside the nft row|DEPLOY_ORIGIN=10.0.1.13:9443\n'; do
  dep_env "${c#*|}" > "$WORK/dep.env"
  ENV_FILE="$WORK/dep.env" run "$SUT" probe
  row "G2.6: DEPLOY_ORIGIN ${c%%|*} is why=no_deploy_origin, rc 1, no dial" eval '[[ $RC -eq 1 && "$OUT" == why=no_deploy_origin && ! -s "$FAKE_DIALS" ]] && no_unexpected'
done
# Rows 3 and 4: the committed origins lock, joined as bastion.tf joins it, is what the probe dials: every line, in order.
LOCK="$DIR/bastion-connector-origins.lock"
LOCK_ROWS="$(grep -vE '^[[:space:]]*(#|$)' "$LOCK")"
LOCK_TLS="$(grep ':9443$' <<<"$LOCK_ROWS")"
[[ -n "$LOCK_TLS" ]] || { echo "HARNESS: $LOCK lists no :9443 origin" >&2; exit 2; }
printf 'add rule inet soleur_bastion output meta skuid cloudflared ip daddr . tcp dport { %s } accept\n' "$(sed 's/:/ . /' <<<"$LOCK_ROWS" | paste -sd, - | sed 's/,/, /g')" > "$WORK/nft-lock.conf"
dep_env "DEPLOY_ORIGIN=$(head -1 <<<"$LOCK_TLS")\n" > "$WORK/lock.env"
lock_dials() { NFT_FILE="$WORK/nft-lock.conf" ENV_FILE="$WORK/lock.env" run "$1" probe; [[ $RC -eq 0 && "$(cat "$FAKE_DIALS")" == "$LOCK_ROWS" && "$(cut -d" " -f1 "$FAKE_TLS")" == "$LOCK_TLS" ]] && no_unexpected; }
row "G2.3/G2.4: the probe dials every origins-lock line and handshakes every :9443 one" lock_dials "$SUT"
# Every host that serves a :9443 webhook is a var.web_hosts key: the lock holds one :9443 line per key.
WEB_IPS="$(sed -n '/^variable "web_hosts" {/,/^}/p' "$DIR/variables.tf" | sed -nE 's/^    "web-[0-9]+" = \{.*private_ip = "([0-9.]+)".*/\1:9443/p' | LC_ALL=C sort)"
cases=$((cases + 1))
if [[ -n "$WEB_IPS" && "$WEB_IPS" == "$LOCK_TLS" ]]; then pass "G2: the lock's :9443 lines are exactly the var.web_hosts addresses"; else fail "G2: the lock's :9443 lines are exactly the var.web_hosts addresses" "lock: ${LOCK_TLS//$'\n'/ } web_hosts: ${WEB_IPS//$'\n'/ }"; fi
# g2_mut <label> <check> <from> <to>: the edit lands exactly once and turns the named row RED.
g2_mut() {
  local m="$WORK/g2m$((cases + 1)).sh"; cases=$((cases + 1))
  if ! python3 -c 'import sys; s = open(sys.argv[1]).read(); assert s.count(sys.argv[3]) == 1; open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4]))' "$SUT" "$m" "$3" "$4" 2>/dev/null || ! bash -n "$m"; then
    fail "G2 mutant: $1 (did not land)"; return; fi
  if "$2" "$m"; then fail "G2 mutant: $1: $2 still passes"; else pass "G2 mutant: $1: $2 goes RED"; fi
}
g2_mut "the parser drops the last origin (row 3)" lock_dials "s/ \\. /:/g; s/,//g" "s/ \\. /:/g; s/,//g; s/ [^ ]*\$//"
g2_mut "the parser returns no origin (row 4)" lock_dials '| head -1 | sed' '| head -0 | sed'
g2_mut "the start rule removed (row 2)" g22 '" ${d%:*}:"' '" none:"'
g2_mut "the start rule read as the deploy. target only, not its address (row 7)" g27 '" ${d%:*}:"' '" $d"'
g2_mut "every unreachable origin refused (row 8)" g28 '" ${d%:*}:"' '" "'
g2_mut "every unreachable origin refused (row 9)" g29 '" ${d%:*}:"' '" "'
# Row 5: with a dialer that always succeeds, rows 2, 7, 8 and 9 must all go RED.
cp "$BIN/setpriv" "$WORK/setpriv.real"; sed -i 's/case " ${FAKE_DOWN:-} " in/case "" in/' "$BIN/setpriv"
cases=$((cases + 1))
if cmp -s "$BIN/setpriv" "$WORK/setpriv.real"; then fail "G2.5: the always-succeeding dialer did not land"
elif g22 "$SUT" || g27 "$SUT" || g28 "$SUT" || g29 "$SUT"; then fail "G2.5: a row passes with a dialer that always succeeds"
else pass "G2.5: a dialer that always succeeds turns rows 2, 7, 8 and 9 RED"; fi
mv "$WORK/setpriv.real" "$BIN/setpriv"
echo "PROBE: trust anchor and TLS (#13782 Guard 4)"
# The 1-day leaf's notAfter is its mint second + 86400. Checked within that same second, `-checkend 86400` compares
# equal and openssl reports "will not expire" (measured on OpenSSL 4.1.1), so the expiring row flaked green-to-red on
# a fast host. Wait until the clock has passed the mint second; the wait is at most one second.
while [[ "$(date +%s)" -le "$MINT_S" ]]; do sleep 0.2; done
CA_FILE="$WORK/absent.pem" run "$SUT" probe
row "G4.1: no trust anchor is why=no_ca, rc 1, no dial" eval '[[ $RC -eq 1 && "$OUT" == why=no_ca && ! -s "$FAKE_DIALS" ]] && no_unexpected'
for bad in two catrue expiring garbage; do
  CA_FILE="$WORK/$bad.pem" run "$SUT" probe
  row "G4.2: a $bad trust anchor is why=bad_ca, rc 1, no dial" eval '[[ $RC -eq 1 && "$OUT" == why=bad_ca && ! -s "$FAKE_DIALS" ]] && no_unexpected'
done
FAKE_TLS_FAIL="10.0.1.12:9443" run "$SUT" probe
row "G4.3: a failed verified handshake is why=tls_unverified 10.0.1.12:9443, rc 1, after every dial" eval '[[ $RC -eq 1 && "$OUT" == "why=tls_unverified 10.0.1.12:9443" && $(wc -l < "$FAKE_DIALS") -eq 3 && "$(cat "$FAKE_TLS")" == "10.0.1.12:9443 $WORK/good.pem 10.0.1.12" ]] && no_unexpected'
NFT_FILE="$WORK/nft-two.conf" FAKE_TLS_FAIL="10.0.1.13:9443" run "$SUT" probe
row "G4.4: two :9443 rows, the first verifies and the second fails: why=tls_unverified 10.0.1.13:9443, both handshaken" eval '[[ $RC -eq 1 && "$OUT" == "why=tls_unverified 10.0.1.13:9443" && "$(cut -d" " -f1 "$FAKE_TLS" | paste -sd,)" == "10.0.1.12:9443,10.0.1.13:9443" ]]'
NFT_FILE="$WORK/nft-two.conf" run "$SUT" probe
row "G4.4b: two :9443 rows that both verify pass, both named" eval '[[ $RC -eq 0 && "$OUT" == "verified=10.0.1.12:9443,10.0.1.13:9443 reachable=10.0.1.12:22,10.0.1.30:5000 missing=none" && $(wc -l < "$FAKE_TLS") -eq 2 ]]'
# The real binary (D10): s_server on an ephemeral loopback port serving the synthesized leaf; the setpriv fake keeps the
# probe's argv (-verify_ip from the nft row) and only redirects -connect there.
SRV_PORT="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1]); s.close()')"
"$REAL_OPENSSL" s_server -accept "127.0.0.1:$SRV_PORT" -cert "$WORK/good.pem" -key "$WORK/good.key" -tls1_3 -quiet </dev/null >/dev/null 2>&1 &
SRV_PID=$!
trap 'kill "$SRV_PID" 2>/dev/null; rm -rf "${WORK:?}"' EXIT
for _ in $(seq 1 50); do (: < "/dev/tcp/127.0.0.1/$SRV_PORT") 2>/dev/null && break; sleep 0.2; done
FAKE_REAL_TLS=1 FAKE_REAL_CONNECT="127.0.0.1:$SRV_PORT" run "$SUT" probe
row "G4.R1 (real openssl): the synthesized leaf verifies with -partial_chain and the right -verify_ip, a pass" eval '[[ $RC -eq 0 && "$OUT" == "$OK1" ]] && no_unexpected'
FAKE_REAL_TLS=1 FAKE_REAL_CONNECT="127.0.0.1:$SRV_PORT" NFT_FILE="$WORK/nft-wrongip.conf" ENV_FILE="$WORK/wrongip.env" run "$SUT" probe
row "G4.R2 (real openssl): a -verify_ip outside the leaf SANs is why=tls_unverified, s_server still up" eval '[[ $RC -eq 1 && "$OUT" == "why=tls_unverified 10.0.1.99:9443" ]] && kill -0 "$SRV_PID" 2>/dev/null'
FAKE_REAL_TLS=1 FAKE_REAL_CONNECT="127.0.0.1:$SRV_PORT" CA_FILE="$WORK/other.pem" run "$SUT" probe
row "G4.R3 (real openssl): a different anchor is why=tls_unverified, s_server still up" eval '[[ $RC -eq 1 && "$OUT" == "why=tls_unverified 10.0.1.12:9443" ]] && kill -0 "$SRV_PID" 2>/dev/null'
# A dead s_server refuses every handshake the same way R2/R3 expect; R1 re-run after them proves it still served.
FAKE_REAL_TLS=1 FAKE_REAL_CONNECT="127.0.0.1:$SRV_PORT" run "$SUT" probe
row "G4.R1b (real openssl): R1 re-run after R2/R3 is still a pass (the server that refused them was live)" eval '[[ $RC -eq 0 && "$OUT" == "$OK1" ]] && no_unexpected'
kill "$SRV_PID" 2>/dev/null; wait "$SRV_PID" 2>/dev/null
NFT_FILE="$WORK/nft-no9443.conf" run "$SUT" probe
row "G4.5: origins present but none on :9443 is why=no_deploy_origin, rc 1, no dial (never a TCP-only pass)" eval '[[ $RC -eq 1 && "$OUT" == why=no_deploy_origin && ! -s "$FAKE_DIALS" ]] && no_unexpected'
# Mutants: the probe with the handshake's verdict ignored, or without its anchor gate, turns G4.3 / G4.2 green.
python3 - "$SUT" "$WORK/mut-notls.sh" "$WORK/mut-noca.sh" <<'PY'
import re, sys
s = open(sys.argv[1]).read()
a = s.replace('|| { echo "why=tls_unverified $t"; exit 1; }', '|| :', 1)
b = s.replace('[[ -r "$C" ]] || { echo why=no_ca; exit 1; }', ':', 1)
b = re.sub(r'\n[^\n]*why=bad_ca[^\n]*', '', b)
open(sys.argv[2], 'w').write(a); open(sys.argv[3], 'w').write(b)
PY
cases=$((cases + 1))
FAKE_TLS_FAIL="10.0.1.12:9443" run "$WORK/mut-notls.sh" probe
if ! cmp -s "$SUT" "$WORK/mut-notls.sh" && [[ $RC -eq 0 ]]; then pass "G4 mutant: with the handshake's verdict ignored G4.3 passes (G4.3 depends on it)"; else fail "G4 mutant: the handshake mutant did not land or did not turn G4.3 green"; fi
cases=$((cases + 1))
CA_FILE="$WORK/catrue.pem" run "$WORK/mut-noca.sh" probe
if ! cmp -s "$SUT" "$WORK/mut-noca.sh" && [[ $RC -eq 0 ]]; then pass "G4 mutant: without the anchor gate a CA:TRUE anchor is accepted (G4.2 depends on it)"; else fail "G4 mutant: the anchor-gate mutant did not land or did not turn G4.2 green"; fi
NFT_FILE="$WORK/nft-norow.conf" run "$SUT" probe
row "probe: a baseline with no origin row is why=no_origins, never ok" eval '[[ $RC -eq 1 && "$OUT" == why=no_origins && ! -s "$FAKE_DIALS" ]]'
# (#13918) The script's own PATH literal names the host's system directories, so a developer machine with cloudflared
# installed answered this row. The copy's literal is an empty directory; only builtins run before `command -v`.
mkdir -p "$WORK/emptybin"
sed "s#PATH=/usr/sbin:/usr/bin:/sbin:/bin\$#PATH=$WORK/emptybin#" "$SUT" > "$WORK/nopath.sh"
grep -qF "PATH=$WORK/emptybin" "$WORK/nopath.sh" || { echo "HARNESS: the PATH literal in $SUT is not the one the not_installed row edits" >&2; exit 2; }
mv "$BIN/cloudflared" "$WORK/cloudflared.off"
run "$WORK/nopath.sh" probe
mv "$WORK/cloudflared.off" "$BIN/cloudflared"
row "probe: no cloudflared binary is why=not_installed, no dial" eval '[[ $RC -eq 1 && "$OUT" == why=not_installed && ! -s "$FAKE_DIALS" ]]'

echo "ID"
DIAG_OK="{\"tunnelID\":\"11111111-2222-4333-8444-555555555555\",\"connectorID\":\"$UUID\",\"connections\":[]}"
FAKE_DIAG="$DIAG_OK" run "$SUT" id
row "id: the connector id read and sent to the identity project only (stage tunnel_connector, connector_id=<uuid>), rc 0" eval '[[ $RC -eq 0 && "$OUT" == "connector_id=$UUID" ]] && no_unexpected && [[ $(wc -l < "$FAKE_SENT_ID") -eq 1 ]] && ! [[ -s "$FAKE_SENT" ]]'
row "id: the event is _emit's shape with the instance id and host name" eval '[[ "$(cat "$FAKE_SENT_ID")" == "{\"message\":\"soleur-cloud-init boot stage\",\"level\":\"info\",\"tags\":{\"stage\":\"tunnel_connector\",\"host_id\":\"i-fixture-42\",\"detail\":\"connector_id=$UUID\",\"host_name\":\"soleur-bastion\"}}" ]]'
row "id: the token (exported, as the unit hands it to ExecStartPost) reaches no argv, environment or output" token_absent
FAKE_DIAG="" run "$SUT" id
row "id: no /diag answer sends warning tunnel_connector_id why=no_id after 10 tries, rc 1" eval '[[ $RC -eq 1 && "$OUT" == why=no_id && "$(cat "$WORK/diagn")" == "$(printf "diag%.0s" {1..10})" ]] && grep -q "\"level\":\"warning\",\"tags\":{\"stage\":\"tunnel_connector_id\"" "$FAKE_SENT" && ! [[ -s "$FAKE_SENT_ID" ]] && no_unexpected'
FAKE_DIAG='{"connectorID":"not-a-uuid"}' run "$SUT" id
row "id: a non-UUID connector id is never sent as one" eval '[[ $RC -eq 1 && "$OUT" == why=no_id ]] && ! grep -q "connector_id=" "$FAKE_SENT" "$FAKE_SENT_ID"'
printf 'SENTRY_DSN=http://pubkey123@o1.ingest.de.sentry.io/4242\nSENTRY_ID_DSN=https://idkey456@o1.ingest.de.sentry.io/5151\n' > "$WORK/bad.env"
FAKE_DIAG="" ENV_FILE="$WORK/bad.env" run "$SUT" id
row "id: no id and a non-https SENTRY_DSN sends no warning anywhere (never to the identity DSN), rc 1" eval '[[ $RC -eq 1 && "$OUT" == why=no_id && ! -s "$FAKE_SENT" && ! -s "$FAKE_SENT_ID" ]] && [[ $(calls curl) -eq 10 ]]'
printf 'SENTRY_DSN=https://pubkey123@o1.ingest.de.sentry.io/4242\n' > "$WORK/noid.env"
FAKE_DIAG="$DIAG_OK" ENV_FILE="$WORK/noid.env" run "$SUT" id
send_failed() { # [curl calls, default 2: the read and the warning]
  [[ $RC -eq 1 && "$OUT" == why=id_send_failed && ! -s "$FAKE_SENT_ID" && $(calls curl) -eq ${1:-2} ]] && grep -q '"level":"warning","tags":{"stage":"tunnel_connector_id".*"detail":"why=id_send_failed"' "$FAKE_SENT" && ! grep -qF "$UUID" "$FAKE_SENT"; }
row "id: no SENTRY_ID_DSN sends the warning why=id_send_failed on the web DSN, never the id, rc 1" send_failed
printf 'SENTRY_DSN=https://pubkey123@o1.ingest.de.sentry.io/4242\nSENTRY_ID_DSN=http://idkey456@o1.ingest.de.sentry.io/5151\n' > "$WORK/badid.env"
FAKE_DIAG="$DIAG_OK" FAKE_ID_POST="429 0" run "$SUT" id
row "id: a throttled id send, on which curl itself ends rc 0, sends the same warning, never the id, rc 1" send_failed 3
FAKE_DIAG="$DIAG_OK" FAKE_ID_POST="000 28" run "$SUT" id
row "id: an id send that times out sends the same warning, never the id, rc 1" send_failed 3
FAKE_DIAG="$DIAG_OK" ENV_FILE="$WORK/badid.env" run "$SUT" id
row "id: a non-https SENTRY_ID_DSN sends the same warning, never the id, rc 1" send_failed

echo "USAGE"
run "$SUT"
row "usage: no mode is rc 64" eval '[[ $RC -eq 64 && ! -s "$FAKE_LOG" ]]'
run "$SUT" id extra
row "usage: id with an extra argument is rc 64" eval '[[ $RC -eq 64 && ! -s "$FAKE_LOG" ]]'

echo "TOKEN MUTANT"
grep -vx 'unset TUNNEL_TOKEN' "$SUT" > "$WORK/mut.sh"
cases=$((cases + 1))
if cmp -s "$SUT" "$WORK/mut.sh"; then fail "token mutant: the unset line was not found (did not land)"
else
  FAKE_DIAG="$DIAG_OK" run "$WORK/mut.sh" id
  if token_absent; then fail "token mutant: the unset removed, yet the token-absence check still passes (vacuous)"; else pass "token mutant: the unset removed turns the token-absence row RED"; fi
fi

echo
# Floor: INSTALL, PROBE (incl. the #13782 CA gate, :9443 handshake, real s_server rows incl. the R1 re-run, and their 2
# mutants; the #12868 start rule's 15 rows, 6 mutants and always-succeeding dialer), ID, USAGE and the token mutant = 63
# rows (measured).
SELFTEST_PASSES=1
MIN_ASSERTIONS=63
if [[ $((passes + fails - SELFTEST_PASSES)) -lt "$MIN_ASSERTIONS" ]]; then
  printf 'bastion-connector: FAIL (only %d assertions ran; floor %d)\n' "$((passes + fails - SELFTEST_PASSES))" "$MIN_ASSERTIONS" >&2
  exit 1
fi
if [[ $((passes + fails - 1)) -ne "$cases" ]]; then
  printf 'bastion-connector: FAIL (verdicts %d != cases %d: an assertion lost its verdict)\n' "$((passes + fails - 1))" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then printf 'bastion-connector: FAIL (%d of %d)\n' "$fails" "$cases" >&2; exit 1; fi
printf 'bastion-connector: PASS (%d assertions, 0 failed)\n' "$cases"
