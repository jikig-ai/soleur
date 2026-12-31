#!/usr/bin/env bash
# host.test.sh: the factory-runner host-file suite (ADR-352 plan Phase 4a, Guard 4, FR-11,
# FR-18, FR-20, NFR-3). Static predicates over the units and configs, plus behavioural arms
# that run the real scripts against PATH and root-prefix stubs:
#
#   INSTRUMENT  the verdict helpers and the stub argv refusal are themselves exercised.
#   NETWORK     F14: dedicated bridge, exact 127.0.0.1:8787 publish, never host networking;
#               container flags, refused flags, a closed option list, bind-only mounts, memory
#               above every tmpfs and at most 1 GiB, bootstrap downloads on disk.
#   NFT         the own-table replace idiom, the skuid-0 accept then drop, the forward drop,
#               Before=docker.service, and no `flush ruleset` anywhere.
#   UNITS       identity (non-root User= outside a closed root set), hardening, the dependency
#               graph, both TimeoutStartSec=infinity, no test seam reachable from a unit.
#   CUSTODY     no secret name or value on any Exec argv; per-consumer 0600 files and key sets.
#   SECRETS     secrets-fetch.sh latch rules, reasons, name filter, argv census, shred sweep.
#   LUKS        Guard 4 (T9): stubbed cryptsetup/blkid drive the format arm and every refusal.
#   HEARTBEAT   pings only on /health 200 AND cloudflared /ready 200 (F18); URL never on argv.
#   LOGS        emitted identifiers == Vector include_matches, both directions; scrub fixtures.
#   PROVENANCE  F20 via `bootstrap.sh --verify-only` against scratch git repos.
#
# Run: bash apps/factory-runner/host/host.test.sh
# shellcheck disable=SC2319 # `$( [ cond ]; echo $? )` deliberately captures the test verdict as a row rc.
set -euo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$DIR/../../.." && pwd)"

passes=0
fails=0
cases=0
pass() { passes=$((passes + 1)); }
fail() { fails=$((fails + 1)); printf 'FAIL: %s\n' "$1" >&2; if [ -n "${2:-}" ]; then printf '      %s\n' "$2" >&2; fi; }
# ok RC MESSAGE [DETAIL]: the case counter moves before the verdict helper runs (ADR-193).
ok() { cases=$((cases + 1)); if [ "$1" -eq 0 ]; then pass; else fail "$2" "${3:-}"; fi; }
# t: evaluate a command as a boolean row.
t() { local msg="$1"; shift; local rc=0; "$@" >/dev/null 2>&1 || rc=$?; ok "$rc" "$msg"; }
tn() { local msg="$1"; shift; local rc=0; "$@" >/dev/null 2>&1 || rc=$?; ok "$((rc == 0))" "$msg"; }

SCRATCH="$(mktemp -d "$TMPDIR/fr-host-test.XXXXXXXX")"
# The canonical operand guard, byte-identical to plugins/soleur/test/test-helpers.sh
# (fixture-dir-operand-assert.test.sh compares the copies).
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
assert_fixture_dir "$SCRATCH"
trap 'assert_fixture_dir "$SCRATCH"; chmod -R u+rwx "$SCRATCH" 2>/dev/null || true; rm -rf "$SCRATCH"' EXIT

H="$DIR"
SCRIPTS="bootstrap.sh luks-open.sh secrets-fetch.sh heartbeat.sh"
SERVICES="factory-runner-luks.service factory-runner-secrets-base.service factory-runner-secrets.service factory-runner.service factory-runner-cloudflared.service factory-runner-heartbeat.service factory-runner-nftables.service factory-runner-vector.service factory-runner-start.service"
ROOT_SERVICES="factory-runner-luks.service factory-runner-secrets-base.service factory-runner-secrets.service factory-runner-nftables.service factory-runner.service factory-runner-start.service"
CONFIGS="factory-runner-heartbeat.timer journald-factory-runner.conf docker-daemon.json vector.toml factory-runner.nft"
SIX_IDENTIFIERS="cloudflared factory-runner factory-runner-boot factory-runner-heartbeat factory-runner-luks factory-runner-secrets"

for f in $SCRIPTS $SERVICES $CONFIGS; do
  [ -f "$H/$f" ] || { printf 'FATAL: missing %s\n' "$H/$f" >&2; exit 1; }
done

# Unit helpers: drop comment lines, join backslash continuations, read KEY= values.
ujoin() { awk '/^[[:space:]]*[#;]/ { next } { if (sub(/\\$/, "")) { buf = buf $0 " " } else { print buf $0; buf = "" } }' "$1" | sed -E 's/[[:space:]]+/ /g; s/ $//'; }
uval() { ujoin "$1" | sed -n "s/^$2=//p"; }
uhas() { ujoin "$1" | grep -E "$2" >/dev/null; }
# Script body without comment lines (shebang kept).
sbody() { grep -vE '^[[:space:]]*#([^!]|$)' "$1"; }
# cgrep GREP-ARGS... FILE: grep over the comment-stripped body (TD-5), so a commented-out or
# documented-only line never satisfies a static row. Positive static rows over scripts use it.
cgrep() { local f="${*: -1}"; grep "${@:1:$#-1}" <(sbody "$f"); }  # no pipe: grep -q exiting early must not SIGPIPE sbody under pipefail

# Stub writer: every stub refuses unexpected argv with exit 64.
mkstub() { # dir name  (body on stdin, normally a quoted heredoc)
  assert_fixture_dir "$1"
  mkdir -p "$1"
  { printf '#!/bin/bash\n'; cat; } > "$1/$2"
  chmod 0755 "$1/$2"
}

# =====================================================================================
# INSTRUMENT
# =====================================================================================
_ip=$passes; _if=$fails; _ic=$cases
( ok 0 "instrument-pass" ) 2>/dev/null
_sub_rc=0; ( passes=0; fails=0; cases=0; ok 0 x; ok 1 y 2>/dev/null; [ "$passes" -eq 1 ] && [ "$fails" -eq 1 ] && [ "$cases" -eq 2 ] ) || _sub_rc=$?
passes=$_ip; fails=$_if; cases=$_ic
ok "$_sub_rc" "INSTRUMENT ok() records one pass and one fail and moves cases twice"
mkstub "$SCRATCH/instr" probe <<'STUB'
case "$*" in "expected arg") exit 0 ;; *) exit 64 ;; esac
STUB
_r=0; "$SCRATCH/instr/probe" "expected arg" || _r=$?
ok "$_r" "INSTRUMENT a stub accepts its expected argv"
_r=0; "$SCRATCH/instr/probe" surprise || _r=$?
ok "$((_r != 64))" "INSTRUMENT a stub exits 64 on unexpected argv (rc=$_r)"
_r=0; ( assert_fixture_dir "" ) 2>/dev/null || _r=$?
ok "$((_r != 2))" "INSTRUMENT assert_fixture_dir refuses an empty operand"

# =====================================================================================
# STATIC — scripts parse; shellcheck when present
# =====================================================================================
for s in $SCRIPTS host.test.sh; do
  t "SYNTAX bash -n $s" bash -n "$H/$s"
done
SC_RAN=0
if command -v shellcheck >/dev/null 2>&1; then
  SC_RAN=1
  for s in $SCRIPTS; do
    t "SHELLCHECK $s" shellcheck -x "$H/$s"
  done
else
  printf 'NOTE: shellcheck absent; shellcheck rows skipped\n' >&2
fi

# =====================================================================================
# NETWORK (F14, NFR-3) — factory-runner.service docker run
# =====================================================================================
RUN_UNIT="$H/factory-runner.service"
EXEC="$(uval "$RUN_UNIT" ExecStart)"
read -r -a TOK <<< "$EXEC"
ok "$(( ${#TOK[@]} < 20 ))" "NET ExecStart parsed into tokens (${#TOK[@]})"
ok "$( [ "${TOK[0]}" = /usr/bin/docker ] && [ "${TOK[1]}" = run ]; echo $? )" "NET ExecStart is /usr/bin/docker run"

# all unit files: never host networking
n=0
for u in $SERVICES; do
  if ujoin "$H/$u" | grep -E -- '--net(work)?[= ]host\b' >/dev/null; then n=$((n + 1)); fi
done
ok "$n" "NET no unit uses --network host"
pub=0; pubval=""
for i in "${!TOK[@]}"; do
  case "${TOK[$i]}" in -p|--publish) pub=$((pub + 1)); pubval="${TOK[$((i + 1))]}" ;; -p*|--publish=*) pub=$((pub + 1)); pubval="${TOK[$i]}" ;; esac
done
ok "$((pub != 1))" "NET exactly one publish flag (found $pub)"
ok "$( [ "$pubval" = "127.0.0.1:8787:8787" ]; echo $? )" "NET publish is exactly 127.0.0.1:8787:8787 (got '$pubval')"
flagval() { local f="$1" i; for i in "${!TOK[@]}"; do if [ "${TOK[$i]}" = "$f" ]; then printf '%s\n' "${TOK[$((i + 1))]}"; fi; done; return 0; }
ok "$( [ "$(flagval --network)" = factory-runner ]; echo $? )" "NET dedicated bridge network factory-runner"
t "NET network is created as a bridge" uhas "$RUN_UNIT" 'docker network create --driver bridge factory-runner'
n=0; for x in "${TOK[@]}"; do case "$x" in -e|--env|--env-file|-e*|--env=*|--env-file=*) n=$((n + 1)) ;; esac; done
ok "$n" "NET no -e/--env/--env-file in ExecStart (found $n)"
n=$(ujoin "$RUN_UNIT" | grep -cE -- '(^|[[:space:]])(-e|--env|--env-file)([[:space:]=]|$)' || true)
ok "$n" "NET no -e/--env/--env-file on any Exec line of factory-runner.service"
t "NET --read-only" grep -qE -- '(^| )--read-only( |$)' <<< "$EXEC"
ok "$( [ "$(flagval --cap-drop)" = ALL ]; echo $? )" "NET --cap-drop ALL"
ok "$( [ "$(flagval --security-opt)" = no-new-privileges ]; echo $? )" "NET --security-opt no-new-privileges"
ok "$( [ "$(flagval --user)" = 10001:10001 ]; echo $? )" "NET --user 10001:10001"
t "NET --init" grep -qE -- '(^| )--init( |$)' <<< "$EXEC"
ok "$( [ "$(flagval --pids-limit)" = 256 ]; echo $? )" "NET --pids-limit 256"
ok "$( [ "$(flagval --log-driver)" = journald ]; echo $? )" "NET --log-driver journald"
ok "$( [ "$(flagval --log-opt)" = tag=factory-runner ]; echo $? )" "NET --log-opt tag=factory-runner"
MEM="$(flagval --memory)"; MEMSWAP="$(flagval --memory-swap)"
ok "$( [ -n "$MEM" ] && [ "$MEM" = "$MEMSWAP" ]; echo $? )" "NET --memory equals --memory-swap ($MEM / $MEMSWAP)"
for bad in --privileged 'seccomp=unconfined' 'apparmor=unconfined' 'docker.sock' '--cap-add' '--device'; do
  n=$(ujoin "$RUN_UNIT" | grep -cF -- "$bad" || true)
  ok "$n" "NET refused flag absent: $bad"
done
n=0; for x in "${TOK[@]}"; do case "$x" in -v|--volume|-v*|--volume=*) n=$((n + 1)) ;; esac; done
ok "$n" "NET no -v/--volume (a missing source would be created)"
mounts=(); for i in "${!TOK[@]}"; do [ "${TOK[$i]}" = --mount ] && mounts+=("${TOK[$((i + 1))]}"); done
ok "$(( ${#mounts[@]} != 4 ))" "NET four --mount arguments (${#mounts[@]})"
n=0; for m in "${mounts[@]}"; do case "$m" in type=bind,*) ;; *) n=$((n + 1)) ;; esac; done
ok "$n" "NET every --mount is type=bind"
want_mounts="type=bind,src=/opt/factory-runner/repo,dst=/opt/factory-runner/repo,readonly
type=bind,src=/var/lib/factory-runner,dst=/var/lib/factory-runner,bind-propagation=rslave
type=bind,src=/run/factory-runner/runner.secrets,dst=/run/secrets/runner,readonly
type=bind,src=/etc/factory-runner/runner.conf,dst=/run/config/runner,readonly"
ok "$( [ "$(printf '%s\n' "${mounts[@]}" | sort)" = "$(printf '%s\n' "$want_mounts" | sort)" ]; echo $? )" "NET mount arguments are exactly the four pinned binds" "$(printf '%s ' "${mounts[@]}")"
tmpfs=(); for i in "${!TOK[@]}"; do [ "${TOK[$i]}" = --tmpfs ] && tmpfs+=("${TOK[$((i + 1))]}"); done
ws="$(printf '%s\n' "${tmpfs[@]}" | grep '^/workspaces:' || true)"
for o in noexec nosuid nodev size=512m; do
  ok "$( printf '%s' "$ws" | tr ':,' '\n\n' | grep -x "$o" >/dev/null; echo $? )" "NET workspace tmpfs carries $o"
done
n=0; for tf in "${tmpfs[@]}"; do case ",${tf#*:}," in *,noexec,*) ;; *) n=$((n + 1)) ;; esac; done
ok "$n" "NET every tmpfs is noexec"
to_bytes() { local v="${1,,}"; case "$v" in *g) echo $(( ${v%g} * 1073741824 )) ;; *m) echo $(( ${v%m} * 1048576 )) ;; *k) echo $(( ${v%k} * 1024 )) ;; *) echo "$v" ;; esac; }
n=0; tsum=0
for tf in "${tmpfs[@]}"; do
  s="$(printf '%s' "${tf#*:}" | tr ',' '\n' | grep '^size=' || true)"
  if [[ "$tf" == /*:* && "$s" =~ ^size=([1-9][0-9]*[kmg])$ ]]; then tsum=$((tsum + $(to_bytes "${BASH_REMATCH[1]}"))); else n=$((n + 1)); fi
done
ok "$n" "NET every tmpfs is /path:options with exactly one plain size= (the sum below reads no other form)"
ok "$(( $(to_bytes "$MEM") <= tsum ))" "NET --memory ($MEM) exceeds the summed tmpfs sizes ($tsum bytes)"
ok "$(( $(to_bytes "$MEM") > 1073741824 ))" "NET --memory ($MEM) is at most 1 GiB, half of the smallest allowed type"
# A new option, or another spelling of one, is a reviewed edit of this list: the rows above read only these forms.
n=0; extra=""
for x in "${TOK[@]}"; do
  case "$x" in
    --rm|--name|--hostname|--network|-p|--init|--read-only|--cap-drop|--security-opt|--user|--pids-limit) ;;
    --memory|--memory-swap|--log-driver|--log-opt|--pull|--tmpfs|--mount|--workdir) ;;
    '${FACTORY_RUNNER_IMAGE}') ;;
    -*|\"*|\'*|\\*|\$*) n=$((n + 1)); extra="$extra $x" ;;
  esac
done
ok "$n" "NET ExecStart carries no option outside the pinned list" "$extra"
ok "$( [ "$(flagval --workdir)" = /opt/factory-runner/repo ]; echo $? )" "NET --workdir is the repo root"
t "NET image is the host.env pin" grep -qF -- ' ${FACTORY_RUNNER_IMAGE} node ' <<< " $EXEC "
# Measured 2026-12-20 in the pinned base (Node v24.23.0): importing node:sqlite prints no
# ExperimentalWarning, so the plan's conditional --disable-warning flag is not added.
t "NET entry is node main.ts" grep -qE -- ' \$\{FACTORY_RUNNER_IMAGE\} node apps/factory-runner/src/main\.ts$' <<< "$EXEC"
t "NET image pulled before run" uhas "$RUN_UNIT" '^ExecStartPre=/usr/bin/docker pull \$\{FACTORY_RUNNER_IMAGE\}$'
t "NET --pull never on run" grep -qE -- '--pull never' <<< "$EXEC"
B="$H/bootstrap.sh"
t "NET bootstrap pins the image repo to the web base family" cgrep -qF 'IMAGE_REPO="mirror.gcr.io/library/node:24-trixie-slim"' "$B"
t "NET web-platform Dockerfile base is the same family" grep -qE '^FROM mirror\.gcr\.io/library/node:24-trixie-slim@sha256:[0-9a-f]{64}' "$REPO_ROOT/apps/web-platform/Dockerfile"
ok "$( [ "$(grep -vE '^[[:space:]]*#' "$B" | grep -F 'mktemp -d')" = 'WORK="$(mktemp -d /var/cache/factory-runner-boot.XXXXXX)" || die workdir' ]; echo $? )" "NET bootstrap unpacks its downloads on disk (/var/cache), not in /run"
t "NET bootstrap refuses a non-sha256 digest" cgrep -qF '[[ "$DIGEST" =~ ^sha256:[0-9a-f]{64}$ ]] || die base_image_digest_invalid' "$B"
t "NET bootstrap REPO_DIR equals the unit's repo bind" cgrep -qF 'REPO_DIR="/opt/factory-runner/repo"' "$B"
t "NET runner listens on 0.0.0.0 inside its namespace" cgrep -qF 'FACTORY_RUNNER_LISTEN_HOST=0.0.0.0' "$B"
t "NET runner port 8787" cgrep -qF 'FACTORY_RUNNER_PORT=8787' "$B"
t "NET daemon.json default bind ip is loopback" python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d.get("ip")=="127.0.0.1" else 1)' "$H/docker-daemon.json"

# =====================================================================================
# NFT (F14)
# =====================================================================================
NFT="$H/factory-runner.nft"
# An empty body (no non-comment line) is a valid answer: every NFT row below then fails on it.
NFTB="$(grep -vE '^[[:space:]]*#' "$NFT" || true)"
n=0
for f in $SCRIPTS $SERVICES $CONFIGS; do
  if grep -vE '^[[:space:]]*[#;]' "$H/$f" | grep -E 'flush[[:space:]]+ruleset' >/dev/null; then n=$((n + 1)); fi
done
ok "$n" "NFT no host file runs flush ruleset"
ok "$( printf '%s\n' "$NFTB" | grep -vE '^[[:space:]]*$' | sed -n 1,3p | tr -s ' ' | sed 's/ {$//' | paste -sd'|' | grep -x 'table inet factory_runner|delete table inet factory_runner|table inet factory_runner' >/dev/null; echo $? )" "NFT replace idiom: declare, delete, redefine"
OUTC="$(printf '%s\n' "$NFTB" | awk '/chain output/{p=1} p{print} p&&/}/{exit}')"
FWDC="$(printf '%s\n' "$NFTB" | awk '/chain forward/{p=1} p{print} p&&/}/{exit}')"
acc=$(printf '%s\n' "$OUTC" | grep -nE '^[[:space:]]*meta skuid 0 ip daddr 169\.254\.169\.254 accept$' | cut -d: -f1 || true)
drp=$(printf '%s\n' "$OUTC" | grep -nE '^[[:space:]]*ip daddr 169\.254\.169\.254 drop$' | cut -d: -f1 || true)
ok "$( [ -n "$acc" ] && [ -n "$drp" ] && [ "$acc" -lt "$drp" ]; echo $? )" "NFT output: skuid 0 accept precedes the metadata drop"
t "NFT output chain policy accept" grep -qE 'type filter hook output priority -10; policy accept;' <<< "$OUTC"
t "NFT forward chain drops the metadata address" grep -qE '^[[:space:]]*ip daddr 169\.254\.169\.254 drop$' <<< "$FWDC"
t "NFT forward chain policy accept" grep -qE 'type filter hook forward priority -10; policy accept;' <<< "$FWDC"
tn "NFT forward chain has no uid exemption" grep -q skuid <<< "$FWDC"
NU="$H/factory-runner-nftables.service"
t "NFT unit Before=docker.service" uhas "$NU" '^Before=.*\bdocker\.service\b'
t "NFT unit RequiredBy=docker.service" uhas "$NU" '^RequiredBy=docker\.service$'
t "NFT unit loads the installed rules file" uhas "$NU" '^ExecStart=/usr/sbin/nft -f /etc/factory-runner/factory-runner\.nft$'
t "NFT bootstrap installs the rules file there" cgrep -qF 'install -m 0644 "$SRC/factory-runner.nft" "$ETC/factory-runner.nft"' "$B"
t "NFT bootstrap loads the table before restarting docker" awk '/systemctl start factory-runner-nftables.service/{a=NR} /systemctl restart docker.service/{b=NR} END{exit !(a && b && a < b)}' "$B"

# =====================================================================================
# UNITS — identity, hardening, dependency graph
# =====================================================================================
for u in $SERVICES; do
  user="$(uval "$H/$u" User | tail -1)"
  # shellcheck disable=SC2086 # word-splitting the space-separated unit list is the intent; names carry no glob characters
  if printf '%s\n' $ROOT_SERVICES | grep -x "$u" >/dev/null; then
    ok "$( [ "$user" = root ]; echo $? )" "UNITS $u is in the closed root set and says User=root"
  else
    ok "$( [ -n "$user" ] && [ "$user" != root ] && [ "$user" != 0 ]; echo $? )" "UNITS $u runs as a non-root User= (got '${user}')"
    for k in 'NoNewPrivileges=yes' 'ProtectSystem=strict' 'CapabilityBoundingSet=' 'IPAddressDeny=169.254.169.254/32'; do
      t "UNITS $u hardening $k" uhas "$H/$u" "^${k//./\\.}\$"
    done
    t "UNITS $u InaccessiblePaths covers cloud-init" uhas "$H/$u" '^InaccessiblePaths=-/var/lib/cloud -/run/cloud-init$'
  fi
done
# shellcheck disable=SC2086 # word-splitting the space-separated unit list is the intent; names carry no glob characters
n=$(printf '%s\n' $ROOT_SERVICES | wc -l)
ok "$((n != 6))" "UNITS the root set is exactly six units"
n=0; for u in $SERVICES factory-runner-heartbeat.timer; do if ujoin "$H/$u" | grep '_TEST_' >/dev/null; then n=$((n + 1)); fi; done
ok "$n" "UNITS no unit sets a *_TEST_* seam"
for u in factory-runner-secrets-base.service factory-runner-secrets.service; do
  t "UNITS $u TimeoutStartSec=infinity" uhas "$H/$u" '^TimeoutStartSec=infinity$'
  t "UNITS $u DefaultDependencies=no" uhas "$H/$u" '^DefaultDependencies=no$'
  t "UNITS $u After=network-online.target" uhas "$H/$u" '^After=.*\bnetwork-online\.target\b'
  t "UNITS $u oneshot RemainAfterExit" uhas "$H/$u" '^RemainAfterExit=yes$'
done
t "UNITS phase 1 waits for cloud-final (shred never races runcmd)" uhas "$H/factory-runner-secrets-base.service" '^After=.*\bcloud-final\.service\b'
for u in factory-runner-secrets-base.service factory-runner-secrets.service factory-runner-luks.service factory-runner.service factory-runner-cloudflared.service factory-runner-vector.service factory-runner-heartbeat.service; do
  tn "UNITS $u is not WantedBy= any target (started by the starter)" uhas "$H/$u" '^WantedBy='
done
t "UNITS phase 2 Requires= phase 1" uhas "$H/factory-runner-secrets.service" '^Requires=factory-runner-secrets-base\.service$'
t "UNITS phase 2 After= phase 1" uhas "$H/factory-runner-secrets.service" '^After=.*\bfactory-runner-secrets-base\.service\b'
t "UNITS runner Wants= LUKS" uhas "$RUN_UNIT" '^Wants=.*\bfactory-runner-luks\.service\b'
tn "UNITS runner never Requires= LUKS (503 path reachable)" uhas "$RUN_UNIT" '^Requires=.*factory-runner-luks'
t "UNITS runner After= LUKS, secrets, docker, time-sync" uhas "$RUN_UNIT" '^After=.*docker\.service.*factory-runner-secrets\.service.*factory-runner-luks\.service.*time-sync\.target'
t "UNITS runner Requires= phase 2 and docker" uhas "$RUN_UNIT" '^Requires=docker\.service factory-runner-secrets\.service$'
t "UNITS runner Wants= systemd-time-wait-sync" uhas "$RUN_UNIT" '^Wants=.*\bsystemd-time-wait-sync\.service\b'
L="$H/factory-runner-luks.service"
LT="$(uval "$L" TimeoutStartSec)"
AW="$(sed -n 's/^ATTACH_WAIT="\${FACTORY_RUNNER_LUKS_TEST_ATTACH_WAIT:-\([0-9]*\)}"$/\1/p' "$H/luks-open.sh")"
ok "$( [ -n "$LT" ] && [ -n "$AW" ] && [ "$LT" -gt "$AW" ]; echo $? )" "UNITS LUKS TimeoutStartSec ($LT) above the attach wait ($AW)"
for k in 'UMask=0077' 'LimitCORE=0' 'RuntimeDirectory=factory-runner-luks' 'RuntimeDirectoryPreserve=yes' 'RestartPreventExitStatus=2 3'; do
  t "UNITS LUKS $k" uhas "$L" "^${k}\$"
done
t "UNITS LUKS After= phase 1" uhas "$L" '^After=.*\bfactory-runner-secrets-base\.service\b'
tn "UNITS LUKS has no PrivateTmp (its mount must reach PID 1's namespace)" uhas "$L" '^PrivateTmp='
C="$H/factory-runner-cloudflared.service"
CEXEC="$(uval "$C" ExecStart)"
t "UNITS cloudflared TimeoutStartSec=60" uhas "$C" '^TimeoutStartSec=60$'
t "UNITS cloudflared User=cloudflared" uhas "$C" '^User=cloudflared$'
t "UNITS cloudflared --metrics on fixed loopback port" grep -qE -- '--metrics 127\.0\.0\.1:20241( |$)' <<< "$CEXEC"
t "UNITS heartbeat reads /ready on the same port" cgrep -qF 'READY_URL="http://127.0.0.1:20241/ready"' "$H/heartbeat.sh"
tn "UNITS cloudflared never takes --token on argv" grep -q -- '--token' <<< "$CEXEC"
t "UNITS cloudflared token via EnvironmentFile" uhas "$C" '^EnvironmentFile=/run/factory-runner/cloudflared\.secrets$'
t "UNITS cloudflared TUNNEL_POST_QUANTUM=true" uhas "$C" '^Environment=TUNNEL_POST_QUANTUM=true$'
t "UNITS cloudflared Requires= phase 2" uhas "$C" '^Requires=factory-runner-secrets\.service$'
t "UNITS cloudflared version pinned" grep -qxF 'CLOUDFLARED_VERSION="2026.10.4"' "$B"
t "UNITS cloudflared sha256 pinned and checked" cgrep -qE '^CLOUDFLARED_SHA256="[0-9a-f]{64}"$' "$B"
t "UNITS cloudflared install fails closed on checksum" cgrep -qF 'sha256sum -c --quiet - || die cloudflared_checksum' "$B"
t "UNITS vector sha256 pinned and checked" cgrep -qF 'sha256sum -c --quiet - || die vector_checksum' "$B"
TM="$H/factory-runner-heartbeat.timer"
t "UNITS heartbeat timer OnUnitActiveSec=60 (F17)" uhas "$TM" '^OnUnitActiveSec=60$'
t "UNITS heartbeat timer first beat" uhas "$TM" '^OnActiveSec=60$'
S="$H/factory-runner-start.service"
SEXEC="$(uval "$S" ExecStart)"
t "UNITS starter queues with --no-block" grep -qF '/usr/bin/systemctl start --no-block ' <<< "$SEXEC"
for u in factory-runner-secrets-base.service factory-runner-luks.service factory-runner-vector.service factory-runner-secrets.service factory-runner.service factory-runner-cloudflared.service factory-runner-heartbeat.timer; do
  t "UNITS starter queues $u" grep -qF " $u" <<< " $SEXEC "
done
t "UNITS starter WantedBy=multi-user.target" uhas "$S" '^WantedBy=multi-user\.target$'
t "UNITS bootstrap first-boot start is --no-block" cgrep -qF 'systemctl start --no-block factory-runner-start.service' "$B"
# every unit file in the dir is installed, and every installed unit exists
UNITS_LIST="$(sed -n 's/^UNITS="\(.*\)"$/\1/p' "$B" | tr ' ' '\n' | sort)"
DIR_UNITS="$(cd "$H" && find . -maxdepth 1 \( -name '*.service' -o -name '*.timer' \) -printf '%f\n' | sort)"
ok "$( [ -n "$UNITS_LIST" ] && [ "$UNITS_LIST" = "$DIR_UNITS" ]; echo $? )" "UNITS bootstrap UNITS list equals the unit files on disk (both directions)"
for s in luks-open.sh secrets-fetch.sh heartbeat.sh; do
  n=$(grep -rhoF "/usr/local/libexec/factory-runner/$s" "$H"/*.service "$H/luks-open.sh" | wc -l || true)
  ok "$((n < 1))" "UNITS $s is referenced at the installed libexec path"
done
t "UNITS bootstrap installs libexec scripts" cgrep -qF 'for s in luks-open.sh secrets-fetch.sh heartbeat.sh; do' "$B"
t "UNITS bootstrap LIBEXEC path" grep -qxF 'LIBEXEC="/usr/local/libexec/factory-runner"' "$B"

# =====================================================================================
# CUSTODY — argv census and file custody (static)
# =====================================================================================
SECRET_RE='TUNNEL_TOKEN|HMAC_SECRET|RUNNER_LUKS_KEY|BETTERSTACK_INGEST_TOKEN|BETTERSTACK_HEARTBEAT_URL|DOPPLER_READ_TOKEN|DOPPLER_TOKEN|--token|dp\.st\.|eyJ|[Bb]earer|/api/v1/heartbeat/'
n=0; hits=""
for u in $SERVICES; do
  while IFS= read -r line; do
    case "$line" in Exec*=*) if grep -qE "$SECRET_RE" <<< "$line"; then n=$((n + 1)); hits="$hits | $u: $line"; fi ;; esac
  done < <(ujoin "$H/$u")
done
ok "$n" "CUSTODY no secret name or value pattern on any Exec* argv" "$hits"
n=0
for s in secrets-fetch.sh heartbeat.sh luks-open.sh; do
  n=$((n + $(sbody "$H/$s" | grep -cE -- '(-H|--header)[[:space:]]+["'"'"']?Authorization' || true)))
done
ok "$n" "CUSTODY no Authorization header on curl argv in any script"
t "CUSTODY Doppler token reaches curl through a config on a pipe" cgrep -qF -- "-K <(printf 'header = \"Authorization: Bearer %s\"\\n' \"\$TOKEN\")" "$H/secrets-fetch.sh"
t "CUSTODY heartbeat URL reaches curl through a config on a pipe" cgrep -qF -- "-K <(printf 'url = \"%s\"\\n' \"\$url\")" "$H/heartbeat.sh"
t "CUSTODY Doppler fetch is https-only and TLS 1.3" cgrep -qE -- "--proto '=https' --tlsv1\.3" "$H/secrets-fetch.sh"
t "CUSTODY token alphabet check before use" cgrep -qF '[[ ! "$TOKEN" =~ ^[A-Za-z0-9._-]{8,512}$ ]]' "$H/secrets-fetch.sh"
# Order on the one atomic-write line: chmod 600, then the content write, then chown, then mv -f.
t "CUSTODY atomic write: mktemp beside target, chmod 600 before content, then mv -f" awk -v a='! chmod 600 ' -v b="! printf '%s' \"\$3\" > \"\$tmp\" " -v c='! chown ' -v d='! mv -f ' \
  'index($0, a) && index($0, d) { n++; if (index($0, a) < index($0, b) && index($0, b) < index($0, c) && index($0, c) < index($0, d)) ok++ } END { exit !(n == 1 && ok == 1) }' "$H/secrets-fetch.sh"
t "CUSTODY atomic write: the temp file is created beside its target" cgrep -qF 'tmp="$(mktemp "${dest}.XXXXXX")" || return 1' "$H/secrets-fetch.sh"
t "CUSTODY LUKS key handed to cryptsetup by printf over a pipe" cgrep -qF "printf '%s' \"\$KEY\" | \"\$R\"/usr/sbin/cryptsetup luksOpen --key-file=- \"\$DEV\" \"\$MAPPER_NAME\" \\" "$H/luks-open.sh"
t "CUSTODY luks-open fetches its own key as a child" cgrep -qF 'KEY="$("$SECRETS_FETCH" --print RUNNER_LUKS_KEY)"' "$H/luks-open.sh"
# env -i shape of the documented cloud-init call: only PATH, HOME and the five non-secret inputs.
# No match yields an empty set, which the equality row below reports as a failure.
ENVI="$(awk '/env -i /,/bootstrap\.sh$/' "$B" | grep -oE '[A-Z_]+=' | sort -u | tr -d '=' | paste -sd' ' || true)"
ok "$( [ "$ENVI" = "FACTORY_RUNNER_BASE_IMAGE_DIGEST FACTORY_RUNNER_BETTERSTACK_INGEST_HOST FACTORY_RUNNER_COMMIT_SHA FACTORY_RUNNER_VOLUME_ID FACTORY_RUNNER_WORKER_ORIGIN HOME PATH" ]; echo $? )" "CUSTODY documented env -i call names only PATH, HOME and the five non-secret inputs" "$ENVI"
READS="$(sbody "$B" | grep -oE '\$\{FACTORY_RUNNER_[A-Z_]+:-' | sort -u | sed 's/^\${//; s/:-$//' | paste -sd' ' || true)"
ok "$( [ "$READS" = "FACTORY_RUNNER_BASE_IMAGE_DIGEST FACTORY_RUNNER_BETTERSTACK_INGEST_HOST FACTORY_RUNNER_COMMIT_SHA FACTORY_RUNNER_VOLUME_ID FACTORY_RUNNER_WORKER_ORIGIN" ]; echo $? )" "CUSTODY bootstrap reads exactly the five documented inputs" "$READS"
tn "CUSTODY bootstrap never sources an env file with set -a" grep -qE 'set -a|^\s*\. ' <(sbody "$B")
t "CUSTODY runner secrets bind-mounted from the per-consumer file" grep -qF 'src=/run/factory-runner/runner.secrets,dst=/run/secrets/runner,readonly' <<< "$EXEC"
t "CUSTODY Vector token via EnvironmentFile" uhas "$H/factory-runner-vector.service" '^EnvironmentFile=/run/factory-runner/vector\.secrets$'
t "CUSTODY runner.conf carries no secret" bash -c 'l="$(grep -F FACTORY_RUNNER_LISTEN_HOST= "$1")"; [ -n "$l" ] && ! grep -qE "HMAC|TOKEN|SECRET=" <<< "$l"' _ "$B"
t "CUSTODY secrets units set UMask=0077" bash -c 'grep -qx "UMask=0077" "$1" && grep -qx "UMask=0077" "$2"' _ "$H/factory-runner-secrets-base.service" "$H/factory-runner-secrets.service"

# =====================================================================================
# SECRETS — secrets-fetch.sh behaviour
# =====================================================================================
SF="$H/secrets-fetch.sh"
SYN_TOKEN="dp.st.stg.SYNTHreadtoken0123456789abcdefXYZ"
SYN_DISPATCH="SYNTHdispatchHmacSecret0123456789abcdefghijklmnop"
SYN_CALLBACK="SYNTHcallbackHmacSecret0123456789abcdefghijklmnop"
SYN_TUNNEL="eyJhIjoiU1lOVEhhY2NvdW50IiwidCI6IlNZTlRIdHVubmVsIiwicyI6IlNZTlRIc2VjcmV0In0="
SYN_INGEST="SYNTHingestToken0123456789"
SYN_HB="https://uptime.betterstack.com/api/v1/heartbeat/SYNTHbeat0123456789"
SYN_LUKS="SYNTHluksKey0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOP"

SFSTUB="$SCRATCH/sf-stubs"
mkstub "$SFSTUB" curl <<'STUB'
printf "curl %s\n" "$*" >> "$STUB_ARGV_LOG"
url="${@: -1}"
case "$url" in
  http://169.254.169.254/hetzner/v1/userdata)
    case " $* " in *" -fsS "*) ;; *) exit 64 ;; esac
    [ -f "$STUB_USERDATA" ] || exit 7
    cat "$STUB_USERDATA"; exit 0 ;;
  "https://api.doppler.com/v3/configs/config/secrets/download?format=json&secrets="*)
    case " $* " in *" --proto =https "*) ;; *) exit 64 ;; esac
    case " $* " in *" --tlsv1.3 "*) ;; *) exit 64 ;; esac
    cfg=""; prev=""; for a in "$@"; do [ "$prev" = -K ] && cfg="$a"; prev="$a"; done
    [ -n "$cfg" ] || exit 64
    cat "$cfg" >> "$STUB_KCFG_LOG"
    printf "%s\n" "${url#*secrets=}" >> "$STUB_NAMES_LOG"
    body="$STUB_DOPPLER_DIR/${url#*secrets=}.json"
    [ -f "$body" ] && cat "$body" || printf "{}"
    printf "\n%s" "${STUB_DOPPLER_CODE:-200}"; exit 0 ;;
  *) exit 64 ;;
esac
STUB
mkstub "$SFSTUB" chown <<'STUB'
printf "chown %s\n" "$*" >> "$STUB_ARGV_LOG"; case "$#" in 2) exit 0 ;; *) exit 64 ;; esac
STUB
mkstub "$SFSTUB" sleep <<'STUB'
exit 0
STUB

ud_gz() { printf '#cloud-config\n# FACTORY_RUNNER_DOPPLER_READ_TOKEN=%s\nruncmd: []\n' "$1" | gzip -9 | base64 -w0; }

sf_fixture() { # name -> sets SFR (fixture root)
  SFR="$SCRATCH/sf-$1"; assert_fixture_dir "$SFR"
  rm -rf "$SFR"; mkdir -p "$SFR/root/run/factory-runner" "$SFR/doppler" "$SFR/root/var/lib/cloud/instances/i-1/scripts" "$SFR/root/var/log"
  ln -s instances/i-1 "$SFR/root/var/lib/cloud/instance"
  : > "$SFR/argv.log"; : > "$SFR/kcfg.log"; : > "$SFR/names.log"
  ud_gz "$SYN_TOKEN" > "$SFR/userdata"
}
sf_json() { # file k v [k v...]
  local f="$1"; shift; python3 -I -c 'import json,sys; a=sys.argv[2:]; json.dump(dict(zip(a[::2],a[1::2])), open(sys.argv[1],"w"))' "$f" "$@"
}
sf_run() { # args...  -> SF_RC, SF_OUT
  SF_RC=0
  SF_OUT="$(env -i PATH="${SF_PATH_PRE:+$SF_PATH_PRE:}$SFSTUB:/usr/bin:/bin" HOME="$SFR" \
    FACTORY_RUNNER_SECRETS_TEST_ROOT="$SFR/root" FACTORY_RUNNER_SECRETS_TEST_POLL_SEC=0 FACTORY_RUNNER_SECRETS_TEST_MAX_ROUNDS=1 \
    STUB_ARGV_LOG="$SFR/argv.log" STUB_KCFG_LOG="$SFR/kcfg.log" STUB_NAMES_LOG="$SFR/names.log" \
    STUB_USERDATA="$SFR/userdata" STUB_DOPPLER_DIR="$SFR/doppler" STUB_DOPPLER_CODE="${SF_CODE:-200}" \
    bash "$SF" "$@" 2>&1)" || SF_RC=$?
}
RUNNER_NAMES="TUNNEL_TOKEN,FACTORY_RUNNER_DISPATCH_HMAC_SECRET,CALLBACK_HMAC_SECRET"
BASE_NAMES="BETTERSTACK_INGEST_TOKEN,BETTERSTACK_HEARTBEAT_URL"
keyset() { sed 's/=.*//' "$1" | sort | paste -sd' '; }

# S1 runner phase, full healthy set -> latch
sf_fixture s1
sf_json "$SFR/doppler/$RUNNER_NAMES.json" TUNNEL_TOKEN "$SYN_TUNNEL" FACTORY_RUNNER_DISPATCH_HMAC_SECRET "$SYN_DISPATCH" CALLBACK_HMAC_SECRET "$SYN_CALLBACK"
sf_run --phase runner
ok "$SF_RC" "SECRETS S1 runner phase latches on the full healthy set (rc=$SF_RC)" "$SF_OUT"
t "SECRETS S1 latched marker" grep -qE '^event=secrets_latched phase=runner round=1$' <<< "$SF_OUT"
ok "$( [ "$(keyset "$SFR/root/run/factory-runner/runner.secrets")" = "CALLBACK_HMAC_SECRET FACTORY_RUNNER_DISPATCH_HMAC_SECRET" ]; echo $? )" "SECRETS S1 runner.secrets key set is the two HMAC secrets"
ok "$( [ "$(keyset "$SFR/root/run/factory-runner/cloudflared.secrets")" = "TUNNEL_TOKEN" ]; echo $? )" "SECRETS S1 cloudflared.secrets key set is TUNNEL_TOKEN"
ok "$( [ "$(stat -c %a "$SFR/root/run/factory-runner/runner.secrets")" = 600 ] && [ "$(stat -c %a "$SFR/root/run/factory-runner/cloudflared.secrets")" = 600 ]; echo $? )" "SECRETS S1 both files are mode 0600"
t "SECRETS S1 runner.secrets chowned to 10001:10001" grep -qE '^chown 10001:10001 .*/run/factory-runner/runner\.secrets\.[A-Za-z0-9]+$' "$SFR/argv.log"
t "SECRETS S1 cloudflared.secrets chowned to cloudflared" grep -qE '^chown cloudflared:cloudflared .*/cloudflared\.secrets\.[A-Za-z0-9]+$' "$SFR/argv.log"
t "SECRETS S1 values written verbatim" grep -qxF "FACTORY_RUNNER_DISPATCH_HMAC_SECRET=$SYN_DISPATCH" "$SFR/root/run/factory-runner/runner.secrets"
ok "$( [ "$(cat "$SFR/names.log")" = "$RUNNER_NAMES" ]; echo $? )" "SECRETS S1 name filter requests exactly the three A3 names"
t "SECRETS S1 positive control: the token IS in the curl config" grep -qxF "header = \"Authorization: Bearer $SYN_TOKEN\"" "$SFR/kcfg.log"
n=0; for v in "$SYN_TOKEN" "$SYN_DISPATCH" "$SYN_CALLBACK" "$SYN_TUNNEL"; do grep -qF -- "$v" "$SFR/argv.log" && n=$((n + 1)); done
ok "$n" "SECRETS S1 argv census: no token or secret value on any recorded argv"
n=0; for f in "$SFR/root/run/factory-runner"/*.secrets.*; do [ -e "$f" ] && n=$((n + 1)); done
ok "$n" "SECRETS S1 no temp file left beside the targets"
# S2 partial set -> no latch
sf_fixture s2
sf_json "$SFR/doppler/$RUNNER_NAMES.json" TUNNEL_TOKEN "$SYN_TUNNEL" FACTORY_RUNNER_DISPATCH_HMAC_SECRET "$SYN_DISPATCH"
sf_run --phase runner
ok "$((SF_RC != 4))" "SECRETS S2 partial set does not latch (rc=$SF_RC)"
t "SECRETS S2 reason secrets_missing" grep -qF 'reason=secrets_missing' <<< "$SF_OUT"
ok "$( [ ! -e "$SFR/root/run/factory-runner/runner.secrets" ] && [ ! -e "$SFR/root/run/factory-runner/cloudflared.secrets" ]; echo $? )" "SECRETS S2 no file written on a partial set"
# S3 short HMAC (31 bytes) -> unhealthy
sf_fixture s3
sf_json "$SFR/doppler/$RUNNER_NAMES.json" TUNNEL_TOKEN "$SYN_TUNNEL" FACTORY_RUNNER_DISPATCH_HMAC_SECRET "$(printf 'a%.0s' $(seq 31))" CALLBACK_HMAC_SECRET "$SYN_CALLBACK"
sf_run --phase runner
ok "$( [ "$SF_RC" -eq 4 ] && grep -qF 'reason=secrets_unhealthy' <<< "$SF_OUT" && [ ! -e "$SFR/root/run/factory-runner/runner.secrets" ]; echo $? )" "SECRETS S3 a 31-byte HMAC secret is not a latch"
# S4 exactly 32 bytes -> latch (boundary)
sf_fixture s4
sf_json "$SFR/doppler/$RUNNER_NAMES.json" TUNNEL_TOKEN "$SYN_TUNNEL" FACTORY_RUNNER_DISPATCH_HMAC_SECRET "$(printf 'a%.0s' $(seq 32))" CALLBACK_HMAC_SECRET "$(printf 'b%.0s' $(seq 32))"
sf_run --phase runner
ok "$SF_RC" "SECRETS S4 32-byte HMAC secrets latch (boundary)" "$SF_OUT"
# S5 equal HMAC secrets -> unhealthy
sf_fixture s5
sf_json "$SFR/doppler/$RUNNER_NAMES.json" TUNNEL_TOKEN "$SYN_TUNNEL" FACTORY_RUNNER_DISPATCH_HMAC_SECRET "$SYN_DISPATCH" CALLBACK_HMAC_SECRET "$SYN_DISPATCH"
sf_run --phase runner
ok "$( [ "$SF_RC" -eq 4 ] && grep -qF 'reason=secrets_unhealthy' <<< "$SF_OUT"; echo $? )" "SECRETS S5 equal HMAC secrets are not a latch"
# S6 401 -> token_rejected
sf_fixture s6
SF_CODE=401 sf_run --phase runner
ok "$( [ "$SF_RC" -eq 4 ] && grep -qE '^<3>event=secrets_waiting phase=runner reason=token_rejected' <<< "$SF_OUT"; echo $? )" "SECRETS S6 a 401 is token_rejected at error level"
# S7 UNMINTED sentinel -> unminted, Doppler never called
sf_fixture s7; ud_gz UNMINTED > "$SFR/userdata"
sf_run --phase base
ok "$( [ "$SF_RC" -eq 4 ] && grep -qF 'reason=unminted' <<< "$SF_OUT" && ! grep -q 'api.doppler.com' "$SFR/argv.log"; echo $? )" "SECRETS S7 UNMINTED reports unminted and never calls Doppler"
# S8 no marker line -> token_absent; S9 two marker lines -> token_absent
sf_fixture s8; printf '#cloud-config\nruncmd: []\n' > "$SFR/userdata"
sf_run --phase base
ok "$( [ "$SF_RC" -eq 4 ] && grep -qF 'reason=token_absent' <<< "$SF_OUT"; echo $? )" "SECRETS S8 no token line is token_absent (plain user_data)"
sf_fixture s9; printf '#cloud-config\n# FACTORY_RUNNER_DOPPLER_READ_TOKEN=%s\n# FACTORY_RUNNER_DOPPLER_READ_TOKEN=%s\n' "$SYN_TOKEN" "$SYN_TOKEN" > "$SFR/userdata"
sf_run --phase base
ok "$( [ "$SF_RC" -eq 4 ] && grep -qF 'reason=token_absent' <<< "$SF_OUT"; echo $? )" "SECRETS S9 an ambiguous (doubled) token line is refused"
sf_fixture s9b; printf '#cloud-config\n# FACTORY_RUNNER_DOPPLER_READ_TOKEN=bad token"x\n' > "$SFR/userdata"
sf_run --phase base
ok "$( [ "$SF_RC" -eq 4 ] && grep -qF 'reason=token_bad_alphabet' <<< "$SF_OUT" && ! grep -q 'api.doppler.com' "$SFR/argv.log"; echo $? )" "SECRETS S9b a token outside the alphabet never reaches curl"
# S10 base phase: files, plain user_data accepted, shred and sweep
sf_fixture s10; printf '#cloud-config\n# FACTORY_RUNNER_DOPPLER_READ_TOKEN=%s\n' "$SYN_TOKEN" > "$SFR/userdata"
sf_json "$SFR/doppler/$BASE_NAMES.json" BETTERSTACK_INGEST_TOKEN "$SYN_INGEST" BETTERSTACK_HEARTBEAT_URL "$SYN_HB"
CI="$SFR/root/var/lib/cloud/instances/i-1"
for f in user-data.txt user-data.txt.i obj.pkl cloud-config.txt scripts/runcmd; do printf 'x %s y\n' "$SYN_TOKEN" > "$CI/$f"; done
printf 'line one\nuser-data had %s here\nline three\n' "$SYN_TOKEN" > "$SFR/root/var/log/cloud-init.log"
printf 'clean\n# FACTORY_RUNNER_DOPPLER_READ_TOKEN=%s\n' "$SYN_TOKEN" > "$SFR/root/var/log/cloud-init-output.log"
sf_run --phase base
ok "$SF_RC" "SECRETS S10 base phase latches on both A1 secrets" "$SF_OUT"
ok "$( [ "$(keyset "$SFR/root/run/factory-runner/vector.secrets")" = "BETTERSTACK_INGEST_TOKEN" ] && [ "$(keyset "$SFR/root/run/factory-runner/heartbeat.secrets")" = "BETTERSTACK_HEARTBEAT_URL" ]; echo $? )" "SECRETS S10 vector and heartbeat files carry one key each"
t "SECRETS S10 heartbeat file owned by the heartbeat user" grep -qE '^chown factory-runner-heartbeat:factory-runner-heartbeat .*/heartbeat\.secrets\.' "$SFR/argv.log"
t "SECRETS S10 vector file owned by vector" grep -qE '^chown vector:vector .*/vector\.secrets\.' "$SFR/argv.log"
ok "$( [ "$(cat "$SFR/names.log")" = "$BASE_NAMES" ]; echo $? )" "SECRETS S10 name filter requests exactly the two A1 names"
n=0; for f in user-data.txt user-data.txt.i obj.pkl cloud-config.txt scripts/runcmd; do [ -e "$CI/$f" ] && n=$((n + 1)); done
ok "$n" "SECRETS S10 every listed cloud-init copy is shredded"
ok "$( ! grep -qF "$SYN_TOKEN" "$SFR/root/var/log/cloud-init.log" && grep -qx 'line one' "$SFR/root/var/log/cloud-init.log" && grep -qx 'line three' "$SFR/root/var/log/cloud-init.log"; echo $? )" "SECRETS S10 token lines removed from cloud-init.log, others kept"
ok "$( ! grep -qF 'FACTORY_RUNNER_DOPPLER_READ_TOKEN' "$SFR/root/var/log/cloud-init-output.log"; echo $? )" "SECRETS S10 marker line removed from cloud-init-output.log"
t "SECRETS S10 clean sweep logs cloud_init_shredded" grep -qF 'event=cloud_init_shredded phase=base' <<< "$SF_OUT"
# S11 a copy outside the list -> shred_incomplete
sf_fixture s11
sf_json "$SFR/doppler/$BASE_NAMES.json" BETTERSTACK_INGEST_TOKEN "$SYN_INGEST" BETTERSTACK_HEARTBEAT_URL "$SYN_HB"
mkdir -p "$SFR/root/var/lib/cloud/data"; printf '%s\n' "$SYN_TOKEN" > "$SFR/root/var/lib/cloud/data/stray"
sf_run --phase base
t "SECRETS S11 a stray copy is reported as shred_incomplete at error level" grep -qE '^<3>event=shred_incomplete phase=base hits=1$' <<< "$SF_OUT"
# S11b the scrub grep fails with rc 2 (read error) -> the original log is kept, never
# replaced by the partial copy, and the failure is logged at error level (CQ-04).
sf_fixture s11b
sf_json "$SFR/doppler/$BASE_NAMES.json" BETTERSTACK_INGEST_TOKEN "$SYN_INGEST" BETTERSTACK_HEARTBEAT_URL "$SYN_HB"
printf 'line one\nuser-data had %s here\n' "$SYN_TOKEN" > "$SFR/root/var/log/cloud-init.log"
GREP2="$SFR/grep2"; mkdir -p "$GREP2"
{ printf '#!/bin/bash\n'
  printf 'if [ "$1" = -v ] && [ "$2" = -F ] && [ "$3" = -f ]; then exit 2; fi\n'
  printf 'for g in /usr/bin/grep /bin/grep; do [ -x "$g" ] && exec "$g" "$@"; done\nexit 2\n'; } > "$GREP2/grep"
chmod +x "$GREP2/grep"
SF_PATH_PRE="$GREP2" sf_run --phase base
ok "$( grep -qF "$SYN_TOKEN" "$SFR/root/var/log/cloud-init.log" && grep -qx 'line one' "$SFR/root/var/log/cloud-init.log"; echo $? )" "SECRETS S11b a grep read error keeps the original log (no truncating replace)"
t "SECRETS S11b the scrub failure is logged at error level" grep -qE '^<3>event=log_scrub_failed file=cloud-init\.log grep_rc=2$' <<< "$SF_OUT"
ok "$( [ -z "$(find "$SFR/root/var/log" -maxdepth 1 -name 'cloud-init.log.*' -print -quit)" ]; echo $? )" "SECRETS S11b no partial copy is left behind"
# S12 heartbeat URL of the wrong shape -> unhealthy, nothing written
sf_fixture s12
sf_json "$SFR/doppler/$BASE_NAMES.json" BETTERSTACK_INGEST_TOKEN "$SYN_INGEST" BETTERSTACK_HEARTBEAT_URL "https://evil.example/beat"
sf_run --phase base
ok "$( [ "$SF_RC" -eq 4 ] && grep -qF 'reason=secrets_unhealthy' <<< "$SF_OUT" && [ ! -e "$SFR/root/run/factory-runner/vector.secrets" ]; echo $? )" "SECRETS S12 an off-host heartbeat URL is refused"
# S13 --print
sf_fixture s13
sf_json "$SFR/doppler/RUNNER_LUKS_KEY.json" RUNNER_LUKS_KEY "$SYN_LUKS"
sf_run --print RUNNER_LUKS_KEY
ok "$( [ "$SF_RC" -eq 0 ] && [ "$SF_OUT" = "$SYN_LUKS" ]; echo $? )" "SECRETS S13 --print emits the value with no newline"
ok "$( ! grep -qF "$SYN_LUKS" "$SFR/argv.log"; echo $? )" "SECRETS S13 LUKS key never on argv"
sf_run --print TUNNEL_TOKEN
ok "$((SF_RC != 2))" "SECRETS S13 --print refuses a name outside the closed set"
sf_run --phase bogus
ok "$((SF_RC != 2))" "SECRETS S14 an unknown phase is refused"
# S15 a 5xx keeps polling with its own reason
sf_fixture s15
SF_CODE=503 sf_run --phase runner
ok "$( [ "$SF_RC" -eq 4 ] && grep -qF 'reason=doppler_status_503' <<< "$SF_OUT"; echo $? )" "SECRETS S15 a 503 is doppler_status_503 and keeps polling"
# S16 (PE-1/ESC-02/DI-10) a stop between mktemp and mv leaves no tempfile. A chown stand-in
# blocks after the secret bytes are in the tempfile; TERM goes to the whole process group (the
# systemd stop shape). The EXIT trap only sees _PENDING_TMP when _atomic_write runs in the main
# shell, never as the tail of a pipeline.
sf_fixture s16
sf_json "$SFR/doppler/$RUNNER_NAMES.json" TUNNEL_TOKEN "$SYN_TUNNEL" FACTORY_RUNNER_DISPATCH_HMAC_SECRET "$SYN_DISPATCH" CALLBACK_HMAC_SECRET "$SYN_CALLBACK"
# The stand-in publishes its parent (the secrets-fetch shell) and its own pid (the sleep it
# execs into) through an atomic rename, so the TERM never depends on a cmdline match (TD-E2-1).
# `setsid -w` keeps $! waitable whether or not setsid had to fork; the wait polls the ready
# file OR that pid's exit, bounded at 60 s, and says which one ended it.
mkstub "$SFR/block" chown <<'STUB'
[ "$#" -eq 2 ] || exit 64
printf '%s %s\n' "$PPID" "$$" > "$STUB_CHOWN_READY.tmp" && mv -f "$STUB_CHOWN_READY.tmp" "$STUB_CHOWN_READY"
exec /usr/bin/sleep 60
STUB
setsid -w env -i PATH="$SFR/block:$SFSTUB:/usr/bin:/bin" HOME="$SFR" \
  FACTORY_RUNNER_SECRETS_TEST_ROOT="$SFR/root" FACTORY_RUNNER_SECRETS_TEST_POLL_SEC=0 FACTORY_RUNNER_SECRETS_TEST_MAX_ROUNDS=1 \
  STUB_ARGV_LOG="$SFR/argv.log" STUB_KCFG_LOG="$SFR/kcfg.log" STUB_NAMES_LOG="$SFR/names.log" \
  STUB_USERDATA="$SFR/userdata" STUB_DOPPLER_DIR="$SFR/doppler" STUB_DOPPLER_CODE=200 STUB_CHOWN_READY="$SFR/chown.ready" \
  bash "$SF" --phase runner > "$SFR/s16.out" 2>&1 &
_sfpid=$!
_why=timeout
for _i in $(seq 1 600); do
  [ -e "$SFR/chown.ready" ] && { _why=ready; break; }
  kill -0 "$_sfpid" 2>/dev/null || { _why=exited; break; }
  /usr/bin/sleep 0.1
done
_sfp=""; _stp=""; [ "$_why" = ready ] && read -r _sfp _stp < "$SFR/chown.ready"
_blocked=1; [ "$_why" = ready ] && [ -n "$_sfp" ] && [ -n "$_stp" ] && _blocked=0
ok "$_blocked" "SECRETS S16 the chown stand-in blocked mid-write (precondition, wait=$_why)" "$(tail -n 5 "$SFR/s16.out" 2>/dev/null)"
_left="$(find "$SFR/root/run/factory-runner" -name '*.secrets.??????' 2>/dev/null | wc -l)"
ok "$(( _left > 0 ? 0 : 1 ))" "SECRETS S16 a tempfile exists while the write is blocked (precondition, n=$_left)"
_sfpg=""; [ -n "$_sfp" ] && _sfpg="$(ps -o pgid= -p "$_sfp" 2>/dev/null | tr -d ' ' || true)"  # || true: a gone pid must not set -e out of the suite
if [ -n "$_sfp" ] && [ "$_sfpg" = "$_sfp" ]; then kill -TERM -- "-$_sfpg" 2>/dev/null || true
else
  if [ -n "$_sfp" ]; then kill -TERM "$_sfp" 2>/dev/null || true; fi
  if [ -n "$_stp" ]; then kill -TERM "$_stp" 2>/dev/null || true; fi
  if [ "$_why" != ready ]; then kill -TERM -- "-$_sfpid" 2>/dev/null || kill -TERM "$_sfpid" 2>/dev/null || true; fi
fi
_sfrc=0; wait "$_sfpid" 2>/dev/null || _sfrc=$?
_left="$(find "$SFR/root/run/factory-runner" -name '*.secrets.??????' 2>/dev/null | wc -l)"
ok "$( [ "$_left" -eq 0 ] && [ "$_sfrc" -ne 0 ]; echo $? )" "SECRETS S16 a TERM mid-write leaves no secret tempfile (left=$_left rc=$_sfrc)"
# S17 (ESC-03) a kill -9 leaves a tempfile no trap removes; the next start sweeps exactly the
# mktemp shape beside its own targets: regular files only, never a symlink or another name.
sf_fixture s17
sf_json "$SFR/doppler/$RUNNER_NAMES.json" TUNNEL_TOKEN "$SYN_TUNNEL" FACTORY_RUNNER_DISPATCH_HMAC_SECRET "$SYN_DISPATCH" CALLBACK_HMAC_SECRET "$SYN_CALLBACK"
_o="$SFR/root/run/factory-runner"
printf 'stale\n' > "$_o/runner.secrets.Ab12Cd"; printf 'stale\n' > "$_o/cloudflared.secrets.Qw34Er"
printf 'keep\n' > "$SFR/keep-target"; ln -s "$SFR/keep-target" "$_o/runner.secrets.Zz99Yy"
printf 'keep\n' > "$_o/runner.secrets.short"; printf 'keep\n' > "$_o/runner.secrets.toolong"; printf 'keep\n' > "$_o/vector.secrets.Base01"
chmod 600 "$_o/runner.secrets.Ab12Cd" "$_o/cloudflared.secrets.Qw34Er"
# ESC2-02: six characters is not the mktemp shape. Outside mktemp's [A-Za-z0-9] alphabet, or not
# the 0600 mode mktemp creates with (a copied `.backup`), the file is not ours and must survive.
printf 'keep\n' > "$_o/runner.secrets.bak-01"; printf 'keep\n' > "$_o/cloudflared.secrets.a.b.cd"
chmod 600 "$_o/runner.secrets.bak-01" "$_o/cloudflared.secrets.a.b.cd"
printf 'keep\n' > "$_o/runner.secrets.backup"; chmod 644 "$_o/runner.secrets.backup"
sf_run --phase runner
ok "$( [ "$SF_RC" -eq 0 ] && [ ! -e "$_o/runner.secrets.Ab12Cd" ] && [ ! -e "$_o/cloudflared.secrets.Qw34Er" ]; echo $? )" "SECRETS S17 a stale mktemp-shaped tempfile beside a target is removed at start (rc=$SF_RC)" "$SF_OUT"
ok "$( [ -L "$_o/runner.secrets.Zz99Yy" ] && [ -f "$SFR/keep-target" ] && [ -f "$_o/runner.secrets.short" ] && [ -f "$_o/runner.secrets.toolong" ]; echo $? )" "SECRETS S17 the sweep spares a symlink and every name outside the mktemp shape"
ok "$( [ -f "$_o/vector.secrets.Base01" ]; echo $? )" "SECRETS S17 the runner phase never sweeps the base phase's targets"
ok "$( [ -f "$_o/runner.secrets.bak-01" ] && [ -f "$_o/cloudflared.secrets.a.b.cd" ]; echo $? )" "SECRETS S17 the sweep spares a six-character suffix outside mktemp's alphabet (ESC2-02)"
ok "$( [ -f "$_o/runner.secrets.backup" ]; echo $? )" "SECRETS S17 the sweep spares a <target>.backup that is not mode 0600 (ESC2-02)"
# S18 (DI-11) the content is an argument computed in the main shell, never a process
# substitution whose exit status bash drops. Empty content installs nothing and fails.
_aw_defs="$(awk '/^assert_fixture_dir\(\) \{/,/^}/; /^_atomic_write\(\) \{/,/^}/' "$SF")"
sf_fixture s18
_o="$SFR/root/run/factory-runner"
_awrc=0
env -i PATH="$SFSTUB:/usr/bin:/bin" STUB_ARGV_LOG="$SFR/argv.log" O="$_o" bash -c "set -euo pipefail; _PENDING_TMP=; $_aw_defs"'
  _atomic_write "$O/runner.secrets" "10001:10001" "" < <(exit 7)' >/dev/null 2>&1 || _awrc=$?
_n="$(find "$_o" -name 'runner.secrets*' 2>/dev/null | wc -l)"
ok "$( [ "$_awrc" -ne 0 ] && [ "$_n" -eq 0 ]; echo $? )" "SECRETS S18 a failed or empty producer fails the write and installs nothing (rc=$_awrc n=$_n)"
_awrc=0
env -i PATH="$SFSTUB:/usr/bin:/bin" STUB_ARGV_LOG="$SFR/argv.log" O="$_o" C=$'K=v\nL=w\n' bash -c "set -euo pipefail; _PENDING_TMP=; $_aw_defs"'
  _atomic_write "$O/runner.secrets" "10001:10001" "$C" < /dev/null' >/dev/null 2>&1 || _awrc=$?
printf 'K=v\nL=w\n' > "$SFR/s18.want"
ok "$( [ "$_awrc" -eq 0 ] && cmp -s "$SFR/s18.want" "$_o/runner.secrets" && [ "$(stat -c %a "$_o/runner.secrets" 2>/dev/null)" = 600 ]; echo $? )" "SECRETS S18 the content argument is installed byte for byte at mode 0600 (rc=$_awrc)"
AW_CALL='^[[:space:]]*_atomic_write "\$OUT_DIR/[a-z]+\.secrets" "[^"]+" "\$[a-z_]+" \|\| \{ REASON=write_failed; return 1; \}$'
_n="$(sbody "$SF" | grep -cE "$AW_CALL" || true)"
ok "$(( _n == 4 ? 0 : 1 ))" "SECRETS S18 all four secret writes pass the content as an argument (n=$_n)"
_n="$(sbody "$SF" | grep -cE '_atomic_write[^|]*< <\(|\|[[:space:]]*_atomic_write' || true)"
ok "$_n" "SECRETS S18 no secret write is fed by a process substitution or a pipe (n=$_n)"
# S19 (PE2-1) both functions that set _PENDING_TMP must run in the main shell, or the EXIT trap misses the
# tempfile. So a call is a whole line of an allowed shape, and the code line before it does not continue into it.
# sf_calls FILE: one line per call, "ok" or "bad: <text>".
sf_calls() {
  sbody "$1" | grep -v '^[[:space:]]*$' | AW_CALL="$AW_CALL" awk '
    /(^|[^A-Za-z0-9_])(_atomic_write|_shred_cloud_init)([^A-Za-z0-9_]|$)/ && !/^(_atomic_write|_shred_cloud_init)\(\) \{$/ {
      good = ($0 ~ ENVIRON["AW_CALL"] || $0 ~ /^[[:space:]]*_shred_cloud_init$/) && prev !~ /[|\\][[:space:]]*$/
      print (good ? "ok" : "bad: " $0)
    }
    { prev = $0 }'
}
# sf_pending_setters FILE: the functions that assign _PENDING_TMP; any line outside a function but the empty init is "top-level".
sf_pending_setters() {
  sbody "$1" | awk '
    /^[A-Za-z_][A-Za-z0-9_]*\(\) *\{/ { fn = $0; sub(/\(.*/, "", fn) }
    /(^|[^A-Za-z0-9_])_PENDING_TMP\+?=/ && !(fn == "" && $0 == "_PENDING_TMP=\"\"") { print (fn == "" ? "top-level" : fn) }
    /^\}/ || /^[A-Za-z_][A-Za-z0-9_]*\(\) *\{.*\}$/ { fn = "" }' | LC_ALL=C sort -u | tr '\n' ' '
}
_c="$(sf_calls "$SF")"
ok "$( [ "$_c" = $'ok\nok\nok\nok\nok' ]; echo $? )" "SECRETS S19 the four _atomic_write calls and the one _shred_cloud_init call run in the main shell" "$_c"
_c="$(sf_pending_setters "$SF")"
ok "$( [ "$_c" = "_atomic_write _shred_cloud_init " ]; echo $? )" "SECRETS S19 only _atomic_write and _shred_cloud_init assign _PENDING_TMP (got: $_c)"
sf_calls_red() { # name sed-program: the edit lands and exactly the one edited call is refused
  local m="$SCRATCH/s19.sh"
  sed -E "$2" "$SF" > "$m"
  _c="$(sf_calls "$m")"
  ok "$( ! cmp -s "$SF" "$m" && [ "$(grep -c '^bad: ' <<< "$_c")" -eq 1 ] && [ "$(grep -c '^ok$' <<< "$_c")" -eq 4 ]; echo $? )" "SECRETS S19 RED fixture: $1" "$_c"
}
sf_calls_red "x | _atomic_write on one line" 's/^  (_atomic_write "[$]OUT_DIR\/vector\.secrets")/  x | \1/'
sf_calls_red "x | _atomic_write split over two lines" 's/^  (_atomic_write "[$]OUT_DIR\/vector\.secrets")/  x |\n  \1/'
sf_calls_red "x | _shred_cloud_init" 's/^  _shred_cloud_init$/  x | _shred_cloud_init/'

# S20 _value reads its input to the end. Returning at the first match closes the pipe on the printf that feeds it, and
# under pipefail that SIGPIPE reads as "secrets_missing" for a complete set. The sleep makes the late write certain.
_vdef="$(sed -n '/^_value() {/,/^}/p' "$SF")"
_vrc=0; _v="$(V="$_vdef" bash -c 'set -euo pipefail; eval "$V"; { printf "A=one=1\n"; sleep 0.3; printf "B=two\n"; } | _value A' 2>/dev/null)" || _vrc=$?
ok "$( [ "$_vrc" -eq 0 ] && [ "$_v" = "one=1" ]; echo $? )" "SECRETS S20 a value found on the first line survives a writer that is still writing (rc=$_vrc, got '$_v')"
_vrc=0; _v="$(V="$_vdef" bash -c 'set -euo pipefail; eval "$V"; printf "A=1\nB=2\n" | _value C' 2>/dev/null)" || _vrc=$?
ok "$( [ "$_vrc" -eq 1 ] && [ -z "$_v" ]; echo $? )" "SECRETS S20 an absent name is still rc 1 with no output (rc=$_vrc)"

# =====================================================================================
# LUKS — Guard 4 (T9)
# =====================================================================================
LO="$H/luks-open.sh"
LB="$(sbody "$LO")"
for b in cryptsetup blkid blockdev mkfs.ext4; do
  t "LUKS $b called by absolute /usr/sbin path" grep -qE "=\"\\\$R/usr/sbin/${b//./\\.}\"\$" <<< "$LB"
done
for b in mount mountpoint udevadm; do
  t "LUKS $b called by absolute /usr/bin path" grep -qE "=\"\\\$R/usr/bin/$b\"\$" <<< "$LB"
done
n=$(grep -cE '(^|[[:space:];|&(])(cryptsetup|blkid|blockdev|mkfs\.ext4|mount|mountpoint|udevadm)[[:space:]]' <<< "$LB" || true)
ok "$n" "LUKS no bare-name call to a device binary"
t "LUKS mkfs uses -O project without quota (ADR-163)" grep -qF '"$MKFS_EXT4" -q -O project "$MAPPER_DEV"' <<< "$LB"
tn "LUKS never enables the quota feature" grep -qE 'quota' <<< "$LB"
t "LUKS mapper name factory-runner-state" grep -qxF 'MAPPER_NAME="factory-runner-state"' "$LO"
# The literal MAPPER=/MOUNT= pair is the mount evidence the encryption-posture lint reads from this
# pinned apparatus (CTO ruling F25); it must name the same mapper and the real mountpoint.
t "LUKS lint mount evidence MAPPER= names MAPPER_NAME" grep -qxF 'MAPPER=/dev/mapper/factory-runner-state' "$LO"
t "LUKS lint mount evidence MOUNT= is the mountpoint" grep -qxF 'MOUNT=/var/lib/factory-runner' "$LO"
t "LUKS acts on the test-root-prefixed mapper and mountpoint" grep -qxF 'MNT="$R$MOUNT"' "$LO"
t "LUKS format rule probes LUKS2 only (a LUKS1 header is refused by blkid)" cgrep -qF '"$CRYPTSETUP" isLuks --type luks2 "$DEV"' "$LO"
t "LUKS opens the by-id Hetzner device" cgrep -qF 'DEV="$R/dev/disk/by-id/scsi-0HC_Volume_${VOLUME_ID}"' "$LO"
t "LUKS sentinel path" grep -qxF 'SENTINEL="$MNT/.luks-mapper"' "$LO"

LTPL="$SCRATCH/luks-tpl"
mkstub "$LTPL/usr/sbin" cryptsetup <<'STUB'
printf "cryptsetup %s\n" "$*" >> "$CALLS"
case "$1" in
  isLuks) [ "$#" -eq 4 ] && [ "$2 $3" = "--type luks2" ] && [ "$4" = "$DEV" ] || exit 64; exit "${STUB_ISLUKS_RC:-0}" ;;
  luksFormat)
    [ "$*" = "luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file=- $DEV" ] || exit 64
    k="$(cat)"; [ "$k" = "$STUB_KEY" ] && echo "stdin_key_ok format" >> "$CALLS"
    exit "${STUB_FORMAT_RC:-0}" ;;
  luksOpen)
    [ "$*" = "luksOpen --key-file=- $DEV factory-runner-state" ] || exit 64
    k="$(cat)"; [ "$k" = "$STUB_KEY" ] && echo "stdin_key_ok open" >> "$CALLS"
    [ "${STUB_OPEN_RC:-0}" -eq 0 ] || exit "$STUB_OPEN_RC"
    : > "$ROOT/dev/mapper/factory-runner-state"; exit 0 ;;
  *) exit 64 ;;
esac
STUB
mkstub "$LTPL/usr/sbin" blkid <<'STUB'
printf "blkid %s\n" "$*" >> "$CALLS"
[ "$#" -eq 5 ] && [ "$1 $2 $3 $4" = "-o value -s TYPE" ] || exit 64
case "$5" in
  "$DEV") [ -n "${STUB_BLKID_DEV_TYPE:-}" ] && echo "$STUB_BLKID_DEV_TYPE"; exit "${STUB_BLKID_DEV_RC:-2}" ;;
  "$ROOT/dev/mapper/factory-runner-state") [ -n "${STUB_BLKID_MAP_TYPE:-}" ] && echo "$STUB_BLKID_MAP_TYPE"; exit "${STUB_BLKID_MAP_RC:-0}" ;;
  *) exit 64 ;;
esac
STUB
mkstub "$LTPL/usr/sbin" blockdev <<'STUB'
printf "blockdev %s\n" "$*" >> "$CALLS"
[ "$*" = "--getsize64 $DEV" ] || exit 64
[ -e "$DEV" ] || exit 1
echo "${STUB_SIZE:-10737418240}"
STUB
mkstub "$LTPL/usr/sbin" mkfs.ext4 <<'STUB'
printf "mkfs.ext4 %s\n" "$*" >> "$CALLS"
[ "$*" = "-q -O project $ROOT/dev/mapper/factory-runner-state" ] || exit 64
exit "${STUB_MKFS_RC:-0}"
STUB
mkstub "$LTPL/usr/bin" mount <<'STUB'
printf "mount %s\n" "$*" >> "$CALLS"
[ "$*" = "-o nodev,nosuid,noexec $ROOT/dev/mapper/factory-runner-state $ROOT/var/lib/factory-runner" ] || exit 64
[ "${STUB_MOUNT_RC:-0}" -eq 0 ] || exit "$STUB_MOUNT_RC"
: > "$ROOT/.mounted"
STUB
mkstub "$LTPL/usr/bin" mountpoint <<'STUB'
printf "mountpoint %s\n" "$*" >> "$CALLS"
[ "$*" = "-q $ROOT/var/lib/factory-runner" ] || exit 64
[ -e "$ROOT/.mounted" ]
STUB
mkstub "$LTPL/usr/bin" udevadm <<'STUB'
[ "$*" = "settle --timeout=10" ] || exit 64; exit 0
STUB
mkstub "$LTPL/usr/local/libexec/factory-runner" secrets-fetch.sh <<'STUB'
printf "secrets-fetch %s\n" "$*" >> "$CALLS"
[ "$*" = "--print RUNNER_LUKS_KEY" ] || exit 64
[ "${STUB_FETCH_RC:-0}" -eq 0 ] || exit "$STUB_FETCH_RC"
printf "%s" "$STUB_KEY"
STUB
LPATHSTUB="$SCRATCH/luks-path"
mkstub "$LPATHSTUB" chown <<'STUB'
printf "chown %s\n" "$*" >> "$CALLS"; [ "$#" -eq 2 ] || exit 64
# STUB_CHOWN_FAIL / STUB_CHMOD_FAIL: an exact first argument (owner or mode) that fails, as EROFS would (CQ-06r).
[ "${STUB_CHOWN_FAIL:-}" != "$1" ] || exit 1
STUB
mkstub "$LPATHSTUB" chmod <<'STUB'
printf "chmod %s\n" "$*" >> "$CALLS"; [ "$#" -eq 2 ] || exit 64
[ "${STUB_CHMOD_FAIL:-}" != "$1" ] || exit 1
STUB

luks_case() { # name; env STUB_* set by caller via LUKS_ENV array
  LR="$SCRATCH/luks-$1"; assert_fixture_dir "$LR"
  rm -rf "$LR"; mkdir -p "$LR"; cp -a "$LTPL/." "$LR/"
  # The mountpoint exists before the run, as bootstrap.sh leaves it (root-owned, mode 0000).
  mkdir -p "$LR/dev/disk/by-id" "$LR/dev/mapper" "$LR/var/lib/factory-runner"
  : > "$LR/calls.log"
  [ "${LUKS_NO_DEVICE:-0}" -eq 1 ] || : > "$LR/dev/disk/by-id/scsi-0HC_Volume_42"
  [ "${LUKS_PRE_SENTINEL:-0}" -eq 1 ] && { mkdir -p "$LR/var/lib/factory-runner"; : > "$LR/var/lib/factory-runner/.luks-mapper"; }
  # A directory where the sentinel goes makes `: > "$SENTINEL"` fail (CQ-06r L9f).
  [ "${LUKS_SENTINEL_IS_DIR:-0}" -eq 1 ] && mkdir -p "$LR/var/lib/factory-runner/.luks-mapper"
  LUKS_RC=0
  LUKS_OUT="$(env -i PATH="$LPATHSTUB:/usr/bin:/bin" ROOT="$LR" CALLS="$LR/calls.log" DEV="$LR/dev/disk/by-id/scsi-0HC_Volume_42" \
    STUB_KEY="$SYN_LUKS" FACTORY_RUNNER_VOLUME_ID=42 FACTORY_RUNNER_LUKS_TEST_ROOT="$LR" FACTORY_RUNNER_LUKS_TEST_ATTACH_WAIT="${LUKS_WAIT:-1}" \
    "${LUKS_ENV[@]}" bash "$LO" 2>&1)" || LUKS_RC=$?
  LCALLS="$(cat "$LR/calls.log")"
}
called() { grep -qE "$1" <<< "$LCALLS"; }

# L1 blank device: isLuks 1 + blkid 2 -> format, mkfs, mount, sentinel
LUKS_ENV=(STUB_ISLUKS_RC=1 STUB_BLKID_DEV_RC=2 STUB_BLKID_MAP_RC=2); luks_case l1
ok "$LUKS_RC" "LUKS L1 blank device (isLuks 1, blkid 2) is formatted and mounted" "$LUKS_OUT"
ok "$( called '^cryptsetup luksFormat --batch-mode --type luks2 --cipher aes-xts-plain64 --key-size 512 --key-file=- ' ; echo $? )" "LUKS L1 luksFormat luks2 aes-xts-plain64 512 from stdin"
ok "$( called '^stdin_key_ok format$' && called '^stdin_key_ok open$'; echo $? )" "LUKS L1 the key reached cryptsetup on stdin for format and open"
ok "$( called '^mkfs\.ext4 -q -O project ' ; echo $? )" "LUKS L1 mkfs ran in the run that formatted"
ok "$( called "^mount -o nodev,nosuid,noexec " ; echo $? )" "LUKS L1 mount args nodev,nosuid,noexec on the mapper"
ok "$( [ -f "$LR/var/lib/factory-runner/.luks-mapper" ]; echo $? )" "LUKS L1 sentinel written after the fresh mkfs"
ok "$( called '^chown 10001:10001 ' ; echo $? )" "LUKS L1 fresh store handed to the runner uid"
ok "$( awk '/^mkfs.ext4 /{a=NR} /^mount /{b=NR} END{exit !(a && b && a < b)}' "$LR/calls.log"; echo $? )" "LUKS L1 mkfs precedes mount"
n=0; grep -qF -- "$SYN_LUKS" "$LR/calls.log" && n=1
ok "$n" "LUKS L1 the key never appears on any recorded argv"
# L2 isLuks 1 + blkid 0 (ext4) -> refuse (mutation 1)
LUKS_ENV=(STUB_ISLUKS_RC=1 STUB_BLKID_DEV_RC=0 STUB_BLKID_DEV_TYPE=ext4); luks_case l2
ok "$( [ "$LUKS_RC" -eq 3 ] && called '^blkid -o value -s TYPE ' && ! called 'luksFormat' && ! called '^mkfs'; echo $? )" "LUKS L2 isLuks 1 with an ext4 signature is refused, never formatted (rc=$LUKS_RC)"
# L3 isLuks 1 + blkid 4 (read error) -> refuse (mutation 3)
LUKS_ENV=(STUB_ISLUKS_RC=1 STUB_BLKID_DEV_RC=4); luks_case l3
ok "$( [ "$LUKS_RC" -eq 3 ] && called '^cryptsetup isLuks ' && ! called 'luksFormat'; echo $? )" "LUKS L3 blkid read error (rc 4) is refused (rc=$LUKS_RC)"
LUKS_ENV=(STUB_ISLUKS_RC=1 STUB_BLKID_DEV_RC=0 STUB_BLKID_DEV_TYPE=crypto_LUKS); luks_case l3b
ok "$( [ "$LUKS_RC" -eq 3 ] && ! called 'luksFormat'; echo $? )" "LUKS L3b damaged header (isLuks 1, blkid crypto_LUKS) is refused"
# L4 must-PASS: existing LUKS opens without formatting
LUKS_PRE_SENTINEL=1 LUKS_ENV=(STUB_ISLUKS_RC=0 STUB_BLKID_MAP_RC=0 STUB_BLKID_MAP_TYPE=ext4); luks_case l4
LUKS_PRE_SENTINEL=0
ok "$( [ "$LUKS_RC" -eq 0 ] && called '^cryptsetup luksOpen --key-file=- ' && ! called 'luksFormat' && ! called '^mkfs' && called '^mount '; echo $? )" "LUKS L4 already-LUKS volume opens and mounts without formatting (rc=$LUKS_RC)" "$LUKS_OUT"
ok "$( ! called '^chown 10001'; echo $? )" "LUKS L4 an existing store keeps its ownership"
# L5 isLuks 0 + opened mapper has no filesystem -> refuse, never mkfs (mutation 6)
LUKS_ENV=(STUB_ISLUKS_RC=0 STUB_BLKID_MAP_RC=2); luks_case l5
ok "$( [ "$LUKS_RC" -ne 0 ] && ! called '^mkfs' && ! called '^mount '; echo $? )" "LUKS L5 existing container with no filesystem exits non-zero without mkfs (rc=$LUKS_RC)"
grep -qF 'reason=existing_container_has_no_filesystem' <<< "$LUKS_OUT"; ok $? "LUKS L5 reason names the damaged store"
# L6 isLuks 4 (device unreadable) -> refuse
LUKS_ENV=(STUB_ISLUKS_RC=4); luks_case l6
ok "$( [ "$LUKS_RC" -eq 3 ] && ! called 'luksFormat' && ! called '^blkid'; echo $? )" "LUKS L6 isLuks rc 4 is refused before any probe"
# L7 size-0 node -> refuse, no cryptsetup
LUKS_ENV=(STUB_SIZE=0); luks_case l7
ok "$( [ "$LUKS_RC" -eq 3 ] && called '^blockdev --getsize64 ' && ! called '^cryptsetup'; echo $? )" "LUKS L7 a size-0 device is refused before cryptsetup (rc=$LUKS_RC)"
# L8 device never appears -> attach wait expires
LUKS_NO_DEVICE=1 LUKS_WAIT=2 LUKS_ENV=(STUB_ISLUKS_RC=1 STUB_BLKID_DEV_RC=2); luks_case l8
LUKS_NO_DEVICE=0; LUKS_WAIT=1
ok "$( [ "$LUKS_RC" -eq 1 ] && ! called '^cryptsetup' && grep -qF 'reason=attach_timeout' <<< "$LUKS_OUT"; echo $? )" "LUKS L8 a failed attach wait exits non-zero without touching cryptsetup (rc=$LUKS_RC)"
# L9 blank + mkfs fails -> non-zero, sentinel absent (mutation 4)
LUKS_ENV=(STUB_ISLUKS_RC=1 STUB_BLKID_DEV_RC=2 STUB_BLKID_MAP_RC=2 STUB_MKFS_RC=1); luks_case l9
ok "$( [ "$LUKS_RC" -ne 0 ] && called '^mkfs' && [ ! -e "$LR/var/lib/factory-runner/.luks-mapper" ]; echo $? )" "LUKS L9 a failed mkfs leaves no sentinel (rc=$LUKS_RC)"
ok "$( [ "$LUKS_RC" -eq 3 ] && grep -qF 'result=refused reason=mkfs_failed_after_luks_format' <<< "$LUKS_OUT"; echo $? )" "LUKS L9b a failed mkfs is terminal (rc 3, named reason), since the next run refuses the container (rc=$LUKS_RC)"
# L9c-e (CQ-06) a failed open or mount after this run's luksFormat is terminal with a named
# reason (the rerun would refuse the container); on an existing container it stays a retry.
LUKS_ENV=(STUB_ISLUKS_RC=1 STUB_BLKID_DEV_RC=2 STUB_OPEN_RC=1); luks_case l9c
ok "$( [ "$LUKS_RC" -eq 3 ] && called 'luksFormat' && grep -qF 'result=refused reason=luks_open_failed_after_luks_format' <<< "$LUKS_OUT"; echo $? )" "LUKS L9c a failed open after a fresh format is terminal (rc=$LUKS_RC)" "$LUKS_OUT"
LUKS_ENV=(STUB_ISLUKS_RC=1 STUB_BLKID_DEV_RC=2 STUB_BLKID_MAP_RC=2 STUB_MOUNT_RC=32); luks_case l9d
ok "$( [ "$LUKS_RC" -eq 3 ] && called '^mkfs' && grep -qF 'result=refused reason=mount_failed_after_luks_format' <<< "$LUKS_OUT"; echo $? )" "LUKS L9d a failed mount after a fresh format is terminal (rc=$LUKS_RC)" "$LUKS_OUT"
LUKS_PRE_SENTINEL=1 LUKS_ENV=(STUB_ISLUKS_RC=0 STUB_BLKID_MAP_RC=0 STUB_BLKID_MAP_TYPE=ext4 STUB_MOUNT_RC=32); luks_case l9e
LUKS_PRE_SENTINEL=0
ok "$( [ "$LUKS_RC" -eq 1 ] && ! called 'luksFormat' && grep -qF 'result=failed reason=mount_failed' <<< "$LUKS_OUT"; echo $? )" "LUKS L9e a failed mount on an existing store stays a retry (rc=$LUKS_RC)" "$LUKS_OUT"
# L9f-i (CQ-06r) the mount-prep and sentinel writes name their failure too, never a bare set -e exit 1:
# terminal after this run's luksFormat, a retry on an existing container.
LUKS_SENTINEL_IS_DIR=1 LUKS_ENV=(STUB_ISLUKS_RC=1 STUB_BLKID_DEV_RC=2 STUB_BLKID_MAP_RC=2); luks_case l9f
LUKS_SENTINEL_IS_DIR=0
ok "$( [ "$LUKS_RC" -eq 3 ] && called 'luksFormat' && grep -qF 'result=refused reason=sentinel_write_failed_after_luks_format' <<< "$LUKS_OUT"; echo $? )" "LUKS L9f a failed sentinel write after a fresh format is terminal (rc=$LUKS_RC)" "$LUKS_OUT"
LUKS_ENV=(STUB_ISLUKS_RC=1 STUB_BLKID_DEV_RC=2 STUB_BLKID_MAP_RC=2 STUB_CHMOD_FAIL=0444); luks_case l9g
ok "$( [ "$LUKS_RC" -eq 3 ] && grep -qF 'result=refused reason=sentinel_chmod_failed_after_luks_format' <<< "$LUKS_OUT"; echo $? )" "LUKS L9g a failed sentinel chmod after a fresh format is terminal (rc=$LUKS_RC)" "$LUKS_OUT"
LUKS_ENV=(STUB_ISLUKS_RC=1 STUB_BLKID_DEV_RC=2 STUB_BLKID_MAP_RC=2 STUB_CHOWN_FAIL=10001:10001); luks_case l9h
ok "$( [ "$LUKS_RC" -eq 3 ] && grep -qF 'result=refused reason=store_chown_failed_after_luks_format' <<< "$LUKS_OUT"; echo $? )" "LUKS L9h a failed store chown after a fresh format is terminal (rc=$LUKS_RC)" "$LUKS_OUT"
LUKS_ENV=(STUB_ISLUKS_RC=1 STUB_BLKID_DEV_RC=2 STUB_BLKID_MAP_RC=2 STUB_CHMOD_FAIL=0000); luks_case l9i
ok "$( [ "$LUKS_RC" -eq 3 ] && ! called '^mount ' && grep -qF 'result=refused reason=mountpoint_chmod_failed_after_luks_format' <<< "$LUKS_OUT"; echo $? )" "LUKS L9i a failed mountpoint chmod after a fresh format is terminal (rc=$LUKS_RC)" "$LUKS_OUT"
LUKS_PRE_SENTINEL=1 LUKS_ENV=(STUB_ISLUKS_RC=0 STUB_BLKID_MAP_RC=0 STUB_BLKID_MAP_TYPE=ext4 STUB_CHOWN_FAIL=0:0); luks_case l9j
LUKS_PRE_SENTINEL=0
ok "$( [ "$LUKS_RC" -eq 1 ] && ! called 'luksFormat' && grep -qF 'result=failed reason=mountpoint_chown_failed' <<< "$LUKS_OUT"; echo $? )" "LUKS L9j a failed mountpoint chown on an existing store stays a retry (rc=$LUKS_RC)" "$LUKS_OUT"
# L10 existing store mounted but sentinel missing -> refuse
LUKS_ENV=(STUB_ISLUKS_RC=0 STUB_BLKID_MAP_RC=0 STUB_BLKID_MAP_TYPE=ext4); luks_case l10
ok "$( [ "$LUKS_RC" -eq 3 ] && grep -qF 'reason=sentinel_absent_on_existing_store' <<< "$LUKS_OUT"; echo $? )" "LUKS L10 an existing store without the sentinel is refused"
# L11 key fetch failure -> retryable, no format
LUKS_ENV=(STUB_ISLUKS_RC=1 STUB_BLKID_DEV_RC=2 STUB_FETCH_RC=1); luks_case l11
ok "$( [ "$LUKS_RC" -eq 1 ] && called '^secrets-fetch --print RUNNER_LUKS_KEY$' && ! called 'luksFormat'; echo $? )" "LUKS L11 a failed key fetch formats nothing (rc=$LUKS_RC)"
# L12 mapper with a foreign filesystem -> refuse
LUKS_ENV=(STUB_ISLUKS_RC=0 STUB_BLKID_MAP_RC=0 STUB_BLKID_MAP_TYPE=xfs); luks_case l12
ok "$( [ "$LUKS_RC" -eq 3 ] && ! called '^mount '; echo $? )" "LUKS L12 a non-ext4 filesystem in the mapper is refused"
# L13 bad volume id never reaches a probe
LUKS_ENV=(FACTORY_RUNNER_VOLUME_ID=../x); luks_case l13
ok "$( [ "$LUKS_RC" -eq 3 ] && [ -z "$LCALLS" ]; echo $? )" "LUKS L13 a malformed volume id is refused before any probe"

# =====================================================================================
# HEARTBEAT (F17, F18)
# =====================================================================================
HB="$H/heartbeat.sh"
HBSTUB="$SCRATCH/hb-stubs"
mkstub "$HBSTUB" curl <<'STUB'
printf "curl %s\n" "$*" >> "$STUB_ARGV_LOG"
last="${@: -1}"
case "$last" in
  http://127.0.0.1:8787/health) printf "%s\n%s" "$STUB_HEALTH_BODY" "$STUB_HEALTH_CODE"; [ "$STUB_HEALTH_CODE" = 000 ] && exit 7; exit 0 ;;
  http://127.0.0.1:20241/ready) printf "%s" "$STUB_READY_CODE"; [ "$STUB_READY_CODE" = 000 ] && exit 7; exit 0 ;;
  /dev/fd/*)
    case " $* " in *" --proto =https "*) ;; *) exit 64 ;; esac
    case " $* " in *" -fsS "*) ;; *) exit 64 ;; esac
    printf "ping %s\n" "$(cat "$last")" >> "$STUB_PING_LOG"; exit "${STUB_PING_RC:-0}" ;;
  *) exit 64 ;;
esac
STUB
HB_DEFAULT_BODY='{"store":"mounted","secrets":"loaded","fresh_store":false,"admission":"0/4","workspace_tmpfs_used_pct":3}'
hb_case() { # name health_code ready_code [with_secret=1]
  HR="$SCRATCH/hb-$1"; assert_fixture_dir "$HR"; rm -rf "$HR"; mkdir -p "$HR/run/factory-runner" "$HR/run/systemd/timesync"
  : > "$HR/argv.log"; : > "$HR/ping.log"
  [ "${4:-1}" -eq 1 ] && printf 'BETTERSTACK_HEARTBEAT_URL=%s\n' "$SYN_HB" > "$HR/run/factory-runner/heartbeat.secrets"
  : > "$HR/run/systemd/timesync/synchronized"
  HB_RC=0
  HB_OUT="$(env -i PATH="$HBSTUB:/usr/bin:/bin" FACTORY_RUNNER_HEARTBEAT_TEST_ROOT="$HR" STUB_ARGV_LOG="$HR/argv.log" STUB_PING_LOG="$HR/ping.log" \
    STUB_HEALTH_CODE="$2" STUB_READY_CODE="$3" STUB_HEALTH_BODY="${HB_BODY:-$HB_DEFAULT_BODY}" \
    STUB_PING_RC="${HB_PING_RC:-0}" bash "$HB" 2>&1)" || HB_RC=$?
}
hb_case h1 200 200
ok "$( [ "$HB_RC" -eq 0 ] && grep -qF 'beat=sent' <<< "$HB_OUT" && grep -qxF "ping url = \"$SYN_HB\"" "$HR/ping.log"; echo $? )" "HEARTBEAT H1 /health 200 and /ready 200 pings" "$HB_OUT"
t "HEARTBEAT H1 one runner_heartbeat line at info" grep -qE '^event=runner_heartbeat level=info health=ok health_http=200 tunnel=ready clock_synced=true store=mounted secrets=loaded fresh_store=false admission=0/4 workspace_tmpfs_used_pct=3 beat=sent$' <<< "$HB_OUT"
ok "$( ! grep -qF 'SYNTHbeat' "$HR/argv.log"; echo $? )" "HEARTBEAT H1 the heartbeat URL is never on argv"
HB_BODY='{"store":"unmounted","secrets":"loaded","fresh_store":true,"admission":"0/4","workspace_tmpfs_used_pct":0}' hb_case h2 503 200
ok "$( [ "$HB_RC" -eq 0 ] && [ ! -s "$HR/ping.log" ] && grep -qF 'health=fail health_http=503 tunnel=ready' <<< "$HB_OUT" && grep -qF 'store=unmounted' <<< "$HB_OUT" && grep -qF 'beat=withheld' <<< "$HB_OUT"; echo $? )" "HEARTBEAT H2 /health 503 withholds the beat and logs the field values" "$HB_OUT"
hb_case h3 200 503
ok "$( [ ! -s "$HR/ping.log" ] && grep -qF 'tunnel=not_ready' <<< "$HB_OUT" && grep -qF 'beat=withheld' <<< "$HB_OUT"; echo $? )" "HEARTBEAT H3 /ready not 200 withholds the beat (tunnel=not_ready)"
hb_case h4 000 000
ok "$( [ ! -s "$HR/ping.log" ] && grep -qF 'health=fail health_http=000 tunnel=not_ready' <<< "$HB_OUT"; echo $? )" "HEARTBEAT H4 both endpoints down withholds the beat"
hb_case h5 200 200 0
ok "$( [ ! -s "$HR/ping.log" ] && grep -qF 'reason=heartbeat_url_unavailable' <<< "$HB_OUT"; echo $? )" "HEARTBEAT H5 no URL file withholds the beat"
HB_PING_RC=22 hb_case h6 200 200
HB_PING_RC=0
ok "$( [ "$HB_RC" -eq 1 ] && grep -qE '^<3>event=runner_heartbeat .*beat=failed curl_rc=22$' <<< "$HB_OUT"; echo $? )" "HEARTBEAT H6 a failed ping logs at error level and fails the unit"
HB_BODY='{"store":"mounted\nINJECTED x=y"}' hb_case h7 200 200
ok "$( [ "$(printf '%s\n' "$HB_OUT" | wc -l)" -eq 1 ] && ! grep -q 'INJECTED x=y' <<< "$HB_OUT"; echo $? )" "HEARTBEAT H7 /health values are sanitised to one line"
# H8 (TS-11/AN-1) store_reason is forwarded when /health carries it, sanitised and capped at 64
# characters (server.ts slices it to 64); absent, the line carries no store_reason key (H1).
HB_BODY='{"store":"check_failed","store_reason":"state_mount_check_failed_eio","secrets":"loaded"}' hb_case h8 503 200
ok "$( grep -qE ' store=check_failed .* store_reason=state_mount_check_failed_eio beat=withheld$' <<< "$HB_OUT"; echo $? )" "HEARTBEAT H8 store_reason is forwarded when present" "$HB_OUT"
_long="state_mount_check_failed_$(printf 'x%.0s' $(seq 1 80))"
HB_BODY="{\"store\":\"check_failed\",\"store_reason\":\"${_long}\\nINJECTED x=y\"}" hb_case h8b 503 200
ok "$( _v="$(grep -oE 'store_reason=[^ ]*' <<< "$HB_OUT")"; [ "$_v" = "store_reason=${_long:0:64}" ] && [ "$(printf '%s\n' "$HB_OUT" | wc -l)" -eq 1 ]; echo $? )" "HEARTBEAT H8 a long store_reason is sanitised and capped at 64" "$HB_OUT"
HB_BODY='{"store":"mounted","store_reason":null}' hb_case h8c 200 200
ok "$( ! grep -qF 'store_reason' <<< "$HB_OUT"; echo $? )" "HEARTBEAT H8 no store_reason key when /health omits it or sends null" "$HB_OUT"

# =====================================================================================
# LOGS — identifiers == include_matches (both directions); scrub fixtures; retention
# =====================================================================================
VT="$H/vector.toml"
EMIT="$( { for u in $SERVICES; do uval "$H/$u" SyslogIdentifier; done
           grep -ohE -- '--log-opt tag=[a-z-]+' "$RUN_UNIT" | sed 's/.*tag=//'
           sbody "$B" | grep -oE 'systemd-cat -t [a-z-]+' | awk '{print $3}'; } | sort -u | paste -sd' ')"
INC="$(awk '/^include_matches\.SYSLOG_IDENTIFIER = \[/{p=1; next} p&&/^\]/{exit} p' "$VT" | grep -oE '"[^"]+"' | tr -d '"' | sort -u | paste -sd' ' || true)"
ok "$( [ -n "$EMIT" ] && [ "$EMIT" = "$INC" ]; echo $? )" "LOGS emitted identifiers equal Vector include_matches" "emit=[$EMIT] include=[$INC]"
ok "$( [ "$INC" = "$SIX_IDENTIFIERS" ]; echo $? )" "LOGS the set is the plan's six names" "$INC"
for name in $INC; do
  # shellcheck disable=SC2086 # word-splitting the space-separated unit list is the intent; names carry no glob characters
  ok "$( printf '%s\n' $EMIT | grep -x "$name" >/dev/null; echo $? )" "LOGS include entry $name has an emitter"
done
# PR-01: PID-1 rows about the runner's units ship through the UNIT arm. The arm must equal
# every .service file under host/ in both directions, and `systemd` must never join the
# identifier list (it would ship every unit's Started/Stopped line).
INC_UNIT="$(awk '/^include_matches\.UNIT = \[/{p=1; next} p&&/^\]/{exit} p' "$VT" | grep -oE '"[^"]+"' | tr -d '"' | sort -u | paste -sd' ' || true)"
HOST_UNITS="$(cd "$H" && find . -maxdepth 1 -name '*.service' -printf '%f\n' | sort -u | paste -sd' ')"
ok "$( [ -n "$INC_UNIT" ] && [ "$INC_UNIT" = "$HOST_UNITS" ]; echo $? )" "LOGS PID-1 UNIT arm equals every host .service file" "unit=[$INC_UNIT] host=[$HOST_UNITS]"
# shellcheck disable=SC2086 # word-splitting the space-separated identifier and unit lists is the intent
ok "$( if grep -qx systemd < <(printf '%s\n' $INC); then echo 1; else echo 0; fi )" "LOGS systemd never joins the SYSLOG_IDENTIFIER list"
t "LOGS allowlist carries the PID-1 UNIT field" cgrep -qF '"unit": .UNIT,' "$VT"
# PR-06: the PID-1 routine-row filter. Its identifier and PRIORITY threshold are read from the
# condition line, and the scrub must take its input from the filter (else the filter is bypassed).
DROP_RULE="$(sed -n 's/^condition = .!((to_string(\.SYSLOG_IDENTIFIER) ?? "") == "\([a-z]*\)" \&\& (to_int(\.PRIORITY) ?? 0) >= \([0-9]\)).$/\1 \2/p' "$VT")"
DROP_IDENT="${DROP_RULE% *}"; DROP_MIN="${DROP_RULE#* }"
t "LOGS the PID-1 routine filter sits between the journald source and the scrub" awk '
  /^\[transforms\.factory_runner_pid1_routine_drop\]$/{f=1; s=0} /^\[transforms\.factory_runner_scrub\]$/{s=1; f=0}
  f && $0 == "inputs = [\"factory_runner_journald\"]"{a=1} s && $0 == "inputs = [\"factory_runner_pid1_routine_drop\"]"{b=1}
  END{exit !(a && b)}' "$VT"
# Emulate the journald source's OR admission over the two include arms, then the filter, for a
# PID-1 row (identifier systemd, a unit, a PRIORITY).
# shellcheck disable=SC2086 # word-splitting the space-separated identifier and unit lists is the intent
admit() { # admit IDENT UNIT PRIORITY -> rc 0 when an include arm matches and the filter keeps it
  grep -qx -- "$1" < <(printf '%s\n' $INC) || grep -qx -- "$2" < <(printf '%s\n' $INC_UNIT) || return 1
  [ -n "$DROP_RULE" ] && [ "$1" = "$DROP_IDENT" ] && [ "$3" -ge "$DROP_MIN" ] && return 1
  return 0
}
t "LOGS a PID-1 'Dependency failed for factory-runner.service' row (PRIORITY 4) is admitted" admit systemd factory-runner.service 4
t "LOGS a PID-1 'Failed to start factory-runner-heartbeat.service' row (PRIORITY 3) is admitted" admit systemd factory-runner-heartbeat.service 3
tn "LOGS a PID-1 'factory-runner-heartbeat.service: Deactivated successfully.' row (PRIORITY 6) is dropped" admit systemd factory-runner-heartbeat.service 6
t "LOGS the runner's own info line (runner_heartbeat, PRIORITY 6) still ships" admit factory-runner-heartbeat factory-runner-heartbeat.service 6
tn "LOGS a PID-1 row about a foreign unit is not admitted" admit systemd ssh.service 3
for u in $SERVICES; do
  if [ "$u" = factory-runner-vector.service ]; then
    tn "LOGS Vector's own unit pins no SyslogIdentifier (never self-shipped)" uhas "$H/$u" '^SyslogIdentifier='
  else
    t "LOGS $u pins a SyslogIdentifier" uhas "$H/$u" '^SyslogIdentifier=[a-z-]+$'
  fi
done
n=$(grep -cE '^type = "journald"$' "$VT" || true); ok "$((n != 1))" "LOGS exactly one source, journald"
tn "LOGS no host_metrics or network collector" grep -qE 'host_metrics|internal_metrics|socket' "$VT"
t "LOGS sink verifies certificates" grep -qxF 'tls.verify_certificate = true' "$VT"
t "LOGS sink targets the per-source ingest host" grep -qxF 'uri = "https://${FACTORY_RUNNER_BETTERSTACK_INGEST_HOST}/"' "$VT"
t "LOGS sink token from env" grep -qxF 'authorization = "Bearer ${BETTERSTACK_INGEST_TOKEN}"' "$VT"
# The only PRIORITY test is the PID-1 filter's condition line (PR-06), scoped to `systemd`.
tn "LOGS no level floor (info ships; PRIORITY only in the systemd-scoped PID-1 filter)" grep -qE 'PRIORITY' <(grep -vE '^[[:space:]]*#' "$VT" | grep -v 'level_priority' | grep -vxF "condition = '!((to_string(.SYSLOG_IDENTIFIER) ?? \"\") == \"systemd\" && (to_int(.PRIORITY) ?? 0) >= 6)'")
J="$H/journald-factory-runner.conf"
for k in 'Storage=volatile' 'RuntimeMaxUse=64M' 'MaxRetentionSec=7day'; do t "LOGS journald $k" grep -qxF "$k" "$J"; done
t "LOGS docker log-driver journald" python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); sys.exit(0 if d.get("log-driver")=="journald" else 1)' "$H/docker-daemon.json"
t "LOGS bootstrap logs through systemd-cat -t factory-runner-boot" cgrep -qF 'systemd-cat -t factory-runner-boot -p info' "$B"

SCRUB_PY='
import re, sys
src = open(sys.argv[1]).read()
rules = re.findall(r"^msg = replace\(msg, r\x27(.*)\x27, \"(.*)\"\)$", src, re.M)
if len(rules) != 5:
    print("rules=%d" % len(rules)); sys.exit(9)
def scrub(m):
    for pat, rep in rules:
        m = re.sub(pat, rep.replace("$${1}", r"\g<1>"), m)
    return m
print(scrub(sys.stdin.read()))
'
scrub() { printf '%s' "$1" | python3 -I -c "$SCRUB_PY" "$VT"; }
# The URL is assembled at runtime so no credential-shaped literal sits in the file (gitleaks
# database-url rule); the scrub sees the same bytes.
o="$(scrub "$(printf 'connect postgres%s//alice:SYNTHpw123@db.internal:5432/x' ':')")"
ok "$( ! grep -q SYNTHpw123 <<< "$o" && grep -qF 'postgres://[redacted]@db.internal' <<< "$o"; echo $? )" "LOGS scrub 1 user:pass@host" "$o"
o="$(scrub "fetch with $SYN_TOKEN failed")"
ok "$( ! grep -q SYNTHreadtoken <<< "$o" && grep -qF 'dp.st.[redacted]' <<< "$o"; echo $? )" "LOGS scrub 2 Doppler dp.st. token" "$o"
o="$(scrub "tunnel token $SYN_TUNNEL rejected")"
ok "$( ! grep -qF "$SYN_TUNNEL" <<< "$o" && ! grep -q 'eyJhIjoi' <<< "$o"; echo $? )" "LOGS scrub 3 eyJ base64 JSON blob" "$o"
o="$(scrub "GET $SYN_HB 200")"
ok "$( ! grep -q SYNTHbeat <<< "$o" && grep -qF '/api/v1/heartbeat/[redacted]' <<< "$o"; echo $? )" "LOGS scrub 4 heartbeat URL path" "$o"
o="$(scrub 'Authorization: Bearer SYNTHbearer.abc-123')"
ok "$( ! grep -q SYNTHbearer <<< "$o"; echo $? )" "LOGS scrub 5 Authorization Bearer" "$o"
o="$(scrub 'event=runner_heartbeat level=info health=ok tunnel=ready beat=sent')"
ok "$( [ "$o" = 'event=runner_heartbeat level=info health=ok tunnel=ready beat=sent' ]; echo $? )" "LOGS scrub must-pass: an ordinary marker line is unchanged"
t "LOGS event rebuilt from an allowlist (no _CMDLINE)" bash -c '! grep -qE "_CMDLINE|_EXE" <(grep -vE "^[[:space:]]*#" "$1") && grep -qF ". = {" "$1"' _ "$VT"

# =====================================================================================
# PROVENANCE (F20) — bootstrap.sh --verify-only
# =====================================================================================
PV="$SCRATCH/prov"; assert_fixture_dir "$PV"; mkdir -p "$PV"
PVSTUB="$SCRATCH/prov-stubs"; mkstub "$PVSTUB" systemd-cat <<'STUB'
cat > /dev/null; exit 0
STUB
gitq() { git -c user.name=t -c user.email=t@invalid -c init.defaultBranch=main -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
gitq init -q "$PV/origin"
printf 'a\n' > "$PV/origin/f"; gitq -C "$PV/origin" add f; gitq -C "$PV/origin" commit -q -m A
PA="$(git -C "$PV/origin" rev-parse HEAD)"
printf 'b\n' > "$PV/origin/f"; gitq -C "$PV/origin" commit -q -am B
PB="$(git -C "$PV/origin" rev-parse HEAD)"
gitq -C "$PV/origin" checkout -q -b side "$PA"; printf 'c\n' > "$PV/origin/f"; gitq -C "$PV/origin" commit -q -am C
PC="$(git -C "$PV/origin" rev-parse HEAD)"
gitq -C "$PV/origin" checkout -q main
gitq clone -q --no-checkout --single-branch --branch main --no-tags "file://$PV/origin" "$PV/clone"
pv_run() { # pin
  PV_RC=0
  PV_OUT="$(env -i PATH="$PVSTUB:/usr/bin:/bin" HOME="$PV" FACTORY_RUNNER_COMMIT_SHA="$1" bash "$B" --verify-only "$PV/clone" 2>&1)" || PV_RC=$?
}
gitq -C "$PV/clone" checkout -q --detach "$PB"; pv_run "$PB"
ok "$PV_RC" "PROVENANCE P1 pin = main tip, HEAD = pin passes" "$PV_OUT"
gitq -C "$PV/clone" checkout -q --detach "$PA"; pv_run "$PA"
ok "$PV_RC" "PROVENANCE P2 an ancestor of main passes" "$PV_OUT"
pv_run "$PB"
ok "$( [ "$PV_RC" -eq 1 ] && grep -qF 'reason=head_not_pin' <<< "$PV_OUT"; echo $? )" "PROVENANCE P3 HEAD different from the pin is refused"
gitq -C "$PV/clone" fetch -q origin "+refs/heads/side:refs/pull/1/head"
gitq -C "$PV/clone" checkout -q --detach "$PC"; pv_run "$PC"
ok "$( [ "$PV_RC" -eq 1 ] && grep -qF 'reason=pin_not_main_ancestor' <<< "$PV_OUT"; echo $? )" "PROVENANCE P4 a pull/fork object off main is refused" "$PV_OUT"
gitq -C "$PV/clone" checkout -q --detach "$PB"; printf 'tampered\n' > "$PV/clone/f"; pv_run "$PB"
ok "$( [ "$PV_RC" -eq 1 ] && grep -qF 'reason=checkout_modified' <<< "$PV_OUT"; echo $? )" "PROVENANCE P5 a modified checkout is refused"
gitq -C "$PV/clone" checkout -q -- f
pv_run "not-a-sha"
ok "$( [ "$PV_RC" -eq 1 ] && grep -qF 'reason=commit_sha_invalid' <<< "$PV_OUT"; echo $? )" "PROVENANCE P6 a malformed pin is refused"
pv_run "0000000000000000000000000000000000000000"
ok "$( [ "$PV_RC" -eq 1 ]; echo $? )" "PROVENANCE P7 an unknown commit is refused"
_r=0; env -i PATH="$PVSTUB:/usr/bin:/bin" bash "$B" surprise >/dev/null 2>&1 || _r=$?
ok "$((_r != 1))" "PROVENANCE P8 bootstrap refuses unexpected arguments"
t "PROVENANCE bootstrap runs verify_provenance before installing anything" awk '/^verify_provenance "\$REPO_DIR" "\$PIN"$/{a=NR} /^_sysuser factory-runner 10001/{b=NR} END{exit !(a && b && a < b)}' "$B"

echo
# 351 unconditional rows (measured): INSTRUMENT 4, SYNTAX 5, NET 50, NFT 12, UNITS 87, CUSTODY 17,
# SECRETS 61, LUKS 50, HEARTBEAT 12, LOGS 44, PROVENANCE 9. Shellcheck adds 4 rows when present (SC_RAN).
# SC_RAN is re-bound here so the floor block stands alone (guard-vacuity-floor mutates only this block).
SC_RAN="${SC_RAN:-0}"
MIN_CASES=$((351 + 4 * SC_RAN))
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'host.test: FAIL (only %d assertions ran; floor %d)\n' "$cases" "$MIN_CASES" >&2; exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf 'host.test: FAIL (accounting: passes+fails=%d != cases=%d)\n' "$((passes + fails))" "$cases" >&2; exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'host.test: FAIL (%d of %d assertions failed)\n' "$fails" "$cases" >&2; exit 1
fi
printf 'host.test: PASS (%d assertions, 0 failed)\n' "$cases"
