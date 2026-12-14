#!/usr/bin/env bash
# keyward-enroll.test.sh — B-2 (#13890, ADR-341): the git-data host's keyward enroll wrapper
# (keyward-enroll.sh) and its hardened template unit (keyward-enroll@.service).
#
# Two arms:
#   STATIC  — predicates over the wrapper, the unit, and the reopen unit it must mirror. Every
#             predicate is a property a later edit could silently drop: the key's only allowed
#             form (Guard 5), the `env -i` prefix on every keyward-host call (D1), the Doppler
#             argv shared with the reopen unit, the RuntimeMaxSec arithmetic (A4), the unit's
#             property list.
#   RUNTIME — the wrapper is run against stubs: a `doppler` that injects a per-run key only
#             into its child, a `keyward-host` that records its argv, its STARTING environment
#             (/proc/$$/environ) and its stdin, plus `cryptsetup`, `swapon` and `git-data-emit`.
#             Every keyward-host exit code the wrapper must classify runs as its own row.
#
# Every key, recipient and hash here is synthesized per run (cq-test-fixtures-synthesized-only);
# nothing reads $KEYWARD_HOME, ~/.config/keyward or any operator key file.
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$DIR/keyward-enroll.sh"
UNIT="$DIR/keyward-enroll@.service"
REOPEN_UNIT="$DIR/git-data-luks-reopen.service"
CLOUD_INIT="$DIR/cloud-init-git-data.yml"

passes=0
fails=0
cases=0
pass() { passes=$((passes + 1)); }
fail() { fails=$((fails + 1)); echo "FAIL: $1" >&2; [ -n "${2:-}" ] && echo "      $2" >&2; }
ok() { cases=$((cases + 1)); if [ "$1" -eq 0 ]; then pass; else fail "$2" "${3:-}"; fi; }

for f in "$SCRIPT" "$UNIT" "$REOPEN_UNIT" "$CLOUD_INIT"; do
  [ -f "$f" ] || { echo "FAIL: missing $f" >&2; exit 1; }
done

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
SCRATCH="$(mktemp -d -t kwenroll.XXXXXXXX)"
assert_fixture_dir "$SCRATCH"
trap 'assert_fixture_dir "$SCRATCH"; rm -rf "$SCRATCH"' EXIT

# Comment lines dropped the way the module's rationale strip drops them (`#!` survives).
strip() { grep -vE '^[[:space:]]*#([^!]|$)' "$1"; }
BODY="$SCRATCH/script.body"; strip "$SCRIPT" > "$BODY"
UBODY="$SCRATCH/unit.body"; strip "$UNIT" > "$UBODY"
RBODY="$SCRATCH/reopen.body"; strip "$REOPEN_UNIT" > "$RBODY"

# =====================================================================================
# STATIC — the wrapper
# =====================================================================================
ok "$(grep -qxF '#!/bin/bash' < <(head -n1 "$SCRIPT"); echo $?)" "W1 the wrapper is bash"
ok "$(grep -qxE 'set -uo pipefail' "$BODY"; echo $?)" "W2 the wrapper runs under set -uo pipefail"
n=$(grep -cE '(^|[[:space:]])(set|(ba)?sh)[[:space:]]+-[a-z]*x|xtrace|BASH_XTRACEFD' "$BODY" || true)
ok "$((n != 0))" "W3 no xtrace in the wrapper (it would print the expanded key to journald) (got $n)"
ok "$(grep -qE "^[[:space:]]*\\*x\\*\\)" "$BODY"; echo $?)" "W3b the wrapper refuses to run under an inherited xtrace"
# Guard 5: the key's only allowed form, on every non-comment line that EXPANDS it.
_kbad=$(grep -nE '\$+\{?GIT_DATA_LUKS_KEY' "$BODY" \
  | grep -vE "printf '%s' \"\\\$GIT_DATA_LUKS_KEY\" \\|" | grep -c . || true)
_kgood=$(grep -cE "printf '%s' \"\\\$GIT_DATA_LUKS_KEY\" \\|" "$BODY" || true)
ok "$((_kbad != 0))" "W4 GIT_DATA_LUKS_KEY is expanded only as printf '%s' \"\$GIT_DATA_LUKS_KEY\" | (Guard 5; offenders: $_kbad)"
ok "$((_kgood != 1))" "W4b exactly one key expansion exists (the birth pipe) (got $_kgood)"
# D1: every keyward-host call starts with the env -i allowlist. Counted, both sides, so a
# second compliant call cannot mask a non-compliant one.
_ENVI='/usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/nonexistent '
_calls=$(grep -cE '"\$(KW_BIN|1)" enroll ' "$BODY" || true)
_good=$(grep -cF -- "$_ENVI" "$BODY" || true)
_goodcalls=$(grep -E '"\$(KW_BIN|1)" enroll ' "$BODY" | grep -cF -- "$_ENVI" || true)
ok "$([ "$_calls" -eq 2 ] && [ "$_goodcalls" -eq 2 ] && [ "$_good" -eq 2 ]; echo $?)" "W5 both keyward-host calls (birth, reprint) carry the env -i PATH/HOME prefix (calls=$_calls compliant=$_goodcalls prefixes=$_good)"
n=$(grep -cE '(^|[[:space:]])env[[:space:]]+-u' "$BODY" || true)
ok "$((n != 0))" "W6 no env -u deny list (D1: it leaked DOPPLER_TOKEN) (got $n)"
# The reopen unit's exact Doppler flags, read FROM the reopen unit so the two cannot drift.
_dflags=$(grep -oE 'doppler run --project soleur --config "\$GIT_DATA_DOPPLER_CONFIG" [^/]* -- ' "$RBODY" | sed -n '1p' | sed 's/^doppler run //')
ok "$([ -n "$_dflags" ]; echo $?)" "W7a the reopen unit's Doppler flags were extracted (got '$_dflags')"
# K1.2: minus BETTERSTACK_LOGS_TOKEN — the wrapper emits outside `doppler run`, so the token is unused there.
_dflags_kw="${_dflags/ --only-secrets BETTERSTACK_LOGS_TOKEN/}"
ok "$([ "$_dflags_kw" != "$_dflags" ] && grep -qF -- "\"\$DOPPLER\" run $_dflags_kw" "$BODY"; echo $?)" "W7 birth runs under the reopen unit's Doppler argv minus the Better Stack token"
n=$(grep -c 'BETTERSTACK_LOGS_TOKEN' "$BODY" || true)
ok "$((n != 0))" "W7b the birth doppler run injects no BETTERSTACK_LOGS_TOKEN (got $n)"
_dl=$(grep -cE -- '--deadline 1500s' "$BODY" || true)
ok "$((_dl != 2))" "W8 both enroll calls pass --deadline 1500s explicitly (got $_dl)"
_rmax=$(grep -oE '^RuntimeMaxSec=[0-9]+$' "$UBODY" | cut -d= -f2)
ok "$([ -n "$_rmax" ] && [ $((1500 + 55 + 5 + 53)) -le "${_rmax:-0}" ]; echo $?)" "W8b 1500 (enroll) + 55 (doppler) + 5 (luksDump) + 53 (one emission) = $((1500 + 55 + 5 + 53)) <= RuntimeMaxSec (${_rmax:-?})"
ok "$(grep -qF '</dev/null' < <(grep -E '"\$KW_BIN" enroll ' "$BODY"); echo $?)" "W9 the reprint call reads </dev/null (no key on the per-boot path)"
ok "$(grep -qE '^[[:space:]]*trap [a-z_]+ TERM$' "$BODY"; echo $?)" "W10 the wrapper traps TERM (RuntimeMaxSec expiry emits a row)"
ok "$(grep -qF '/var/lib/cloud/data/instance-id' "$BODY"; echo $?)" "W11 server_id comes from the cloud-init instance id (S4)"
ok "$(grep -qF 'luksDump --dump-json-metadata' "$BODY"; echo $?)" "W12 keyslots come from the luksDump JSON header (no key read)"
ok "$(grep -qE '"event":"keyward_enroll",' "$BODY"; echo $?)" "W13 the parser anchors on the keyward_enroll event (never keyward_escrow)"
n=$(grep -c 'keyward_escrow' "$BODY" || true)
ok "$((n != 0))" "W13b the wrapper never reads a keyward_escrow line (got $n)"
_stages=$(grep -oE 'git-data-emit "[^"]*" [a-z_]+ (info|error)' "$BODY" | awk '{print $(NF-1)" "$NF}' | sort -u | tr '\n' ';')
ok "$([ "$_stages" = "keyward_enroll error;keyward_enroll_ok info;" ]; echo $?)" "W14 the wrapper emits exactly keyward_enroll (error) and keyward_enroll_ok (info) (got '$_stages')"
n=$(grep -cE 'git-data-emit .*(fatal|warning)' "$BODY" || true)
ok "$((n != 0))" "W15 enroll failures stay off git-data-boot-fatal (no fatal/warning emit) (got $n)"

# =====================================================================================
# STATIC — the unit
# =====================================================================================
unit_has() { grep -qxF -- "$2" "$1"; echo $?; }
for line in 'Type=exec' 'RuntimeMaxSec=1700' 'Restart=no' 'ExecStart=/usr/local/bin/keyward-enroll.sh --%i' \
            'WantedBy=multi-user.target' 'RuntimeDirectory=keyward-enroll-%i' 'RuntimeDirectoryMode=0700'; do
  ok "$(unit_has "$UBODY" "$line")" "U-$line"
done
ok "$(grep -qE '^After=.*(^|[[:space:]=])git-data-luks-reopen\.service([[:space:]]|$)' "$UBODY"; echo $?)" "U-After= names git-data-luks-reopen.service"
for bad in '^Requires=' '^BindsTo=' '^TimeoutStartSec=' '^LimitMEMLOCK=' '^MemoryMax=' '^User=' '^Type=oneshot'; do
  n=$(grep -cE "$bad" "$UBODY" || true)
  ok "$((n != 0))" "U-absent $bad (A4 / plan §3)"
done
# The reopen unit's lines, mirrored byte for byte.
for line in 'Environment=HOME=/root' 'EnvironmentFile=-/etc/default/git-data-doppler' 'LimitCORE=0' \
            'NoNewPrivileges=yes' 'PrivateTmp=yes' 'UMask=0077'; do
  ok "$([ "$(unit_has "$RBODY" "$line")" -eq 0 ] && [ "$(unit_has "$UBODY" "$line")" -eq 0 ]; echo $?)" "U-mirror '$line' is in BOTH the reopen unit and the enroll unit"
done
n=$(grep -c 'KEYWARD_ENROLL_' "$UBODY" || true)
ok "$((n != 0))" "U-no test seam (KEYWARD_ENROLL_*) is set by the unit (got $n)"
# Census: no second path to a property list (security review).
_CENSUS='systemd-run|--setenv|systemctl[^;|]*[[:space:]]-E[[:space:]]|Environment=DOPPLER'
for f in "$UBODY" "$BODY"; do
  n=$(grep -cE "$_CENSUS" "$f" || true)
  ok "$((n != 0))" "U-census no systemd-run/--setenv/-E/Environment=DOPPLER in $(basename "$f") (got $n)"
done
_rc_body="$(awk '/^runcmd:/{f=1} f' "$CLOUD_INIT" | grep -vE '^[[:space:]]*#')"
n=$(grep -cE "$_CENSUS" <<<"$_rc_body" || true)
ok "$((n != 0))" "U-census no systemd-run/--setenv/-E/Environment=DOPPLER in the cloud-init runcmd (got $n)"
_sid_l1='    _kw_sid=$(cat /var/lib/cloud/data/instance-id 2>/dev/null) || _kw_sid=unknown'
_sid_l2='    [ -n "$_kw_sid" ] || _kw_sid=unknown'
ok "$(grep -qxF "$_sid_l1" <<<"$_rc_body" && grep -qxF "$_sid_l2" <<<"$_rc_body"; echo $?)" "U-sid the launch item reads server_id from the cloud-init instance id, falling back to unknown"
# U-sid-exec (FR-DI4): the two lines run under sh -e: absent or empty instance-id -> unknown, never server_id=.
_sid_run() {  # $1 = fixture path; prints the resolved _kw_sid
  sh -ec "$(printf '%s\n%s\n' "$_sid_l1" "$_sid_l2" | sed "s#/var/lib/cloud/data/instance-id#$1#")"$'\n''printf %s "$_kw_sid"' 2>/dev/null
}
: > "$SCRATCH/sid-empty"; printf '424242\n' > "$SCRATCH/sid-ok"
ok "$([ "$(_sid_run "$SCRATCH/sid-absent")" = unknown ] && [ "$(_sid_run "$SCRATCH/sid-empty")" = unknown ] && [ "$(_sid_run "$SCRATCH/sid-ok")" = 424242 ]; echo $?)" \
  "U-sid-exec absent -> unknown, empty -> unknown, 424242 -> 424242 (got $(_sid_run "$SCRATCH/sid-absent")/$(_sid_run "$SCRATCH/sid-empty")/$(_sid_run "$SCRATCH/sid-ok"))"
ok "$(grep -qxF '    systemctl start --no-block keyward-enroll@birth.service || /usr/local/bin/git-data-emit "git-data keyward enroll launch FAILED" keyward_enroll error "" "reason=launch_failed" "op=launch" "mode=birth" "label=${keyward_label}" "server_id=$_kw_sid" || true' <<<"$_rc_body"; echo $?)" \
  "U-birth the runcmd starts keyward-enroll@birth.service --no-block and emits keyward_enroll (label=, server_id=) on a launch failure"
ok "$(grep -qxF '        "$_kwe_err" "reason=reprint_enable_failed" "op=launch" "mode=reprint" "label=${keyward_label}" "server_id=$_kw_sid" || true' <<<"$_rc_body"; echo $?)" "U-reprint-row the reprint enable failure row carries label= and server_id= (K1.1)"
ok "$(grep -qxF '      /usr/local/bin/git-data-emit "git-data keyward reprint unit failed to enable" keyward_enroll error \' <<<"$_rc_body"; echo $?)" "U-reprint-stage the reprint enable failure row is stage keyward_enroll, level error (FR-T3)"
ok "$(grep -qF -- ' --proto =https --proto-redir =https ' < <(grep -E '^      env -i .* curl -fsSL ' <<<"$_rc_body"); echo $?)" "U-proto gd_fetch's curl refuses non-https, redirects included (K1.5)"
# K1.8: the birth enroll is launched only after the luks_open stage formatted and opened the volume.
_l_open=$(grep -nxF '    STAGE=luks_open' <<<"$_rc_body" | cut -d: -f1)
_l_kw=$(grep -nF 'systemctl start --no-block keyward-enroll@birth.service' <<<"$_rc_body" | cut -d: -f1)
ok "$([ -n "$_l_open" ] && [ "$(printf '%s\n' "$_l_kw" | grep -c .)" -eq 1 ] && [ "$_l_kw" -gt "$_l_open" ]; echo $?)" "U-order the birth enroll launch follows STAGE=luks_open in the runcmd (luks_open@${_l_open:-?} enroll@${_l_kw:-?})"
ok "$(grep -qE '^    _kwe_err="\$\(systemctl enable keyward-enroll@reprint\.service 2>&1\)" \|\| _kwe_rc=\$\?$' <<<"$_rc_body"; echo $?)" "U-reprint the runcmd enables keyward-enroll@reprint.service (no --now)"
if command -v systemd-analyze >/dev/null 2>&1; then
  assert_fixture_dir "$SCRATCH"; mkdir -p "$SCRATCH/units"
  cp "${UNIT:?}" "$SCRATCH/units/keyward-enroll@.service"
  ln -sf "keyward-enroll@.service" "$SCRATCH/units/keyward-enroll@reprint.service"
  out=$(systemd-analyze verify "$SCRATCH/units/keyward-enroll@reprint.service" 2>&1 || true)
  # The ExecStart binary is not installed on the runner; that one line is expected, nothing else is.
  n=$(printf '%s\n' "$out" | grep -E 'keyward-enroll@[^:]*\.service:' | grep -vc 'Command /usr/local/bin/keyward-enroll.sh is not executable' || true)
  ok "$((n != 0))" "U-verify systemd-analyze verify is clean over keyward-enroll@reprint.service" "$out"
fi

# =====================================================================================
# RUNTIME — stubs
# =====================================================================================
mkdir -p "$SCRATCH/bin" "$SCRATCH/kw"
STUB_PRELUDE='#!/bin/bash
case "${FX-}" in /*) : ;; *) printf "FATAL(stub): FX is not absolute\n" >&2; exit 2 ;; esac
printf "%s|%s\n" "$(basename "$0")" "$*" >> "${FX:?}/calls.log"
'
mkstub() { { printf '%s' "$STUB_PRELUDE"; cat; } > "$SCRATCH/bin/$1"; chmod +x "$SCRATCH/bin/$1"; }
mkstub git-data-emit <<'EOF'
m="${1:-}"; st="${2:-}"; lv="${3:-}"; d="${4:-}"
if [ -n "$d" ] && [ -r "$d" ] && [ -s "$d" ]; then d=$(tr '\n' ' ' < "$d"); fi
if [ "$#" -ge 4 ]; then shift 4; else shift "$#"; fi
printf '%s\n' "$m|$st|$lv|${d}|$*" >> "$FX/emit.log"
exit 0
EOF
mkstub cryptsetup <<'EOF'
case "$1" in
  luksDump)
    n=$(cat "$FX/keyslots" 2>/dev/null || echo 2)
    printf '{\n  "keyslots":{\n'
    i=0; while [ "$i" -lt "$n" ]; do [ "$i" -gt 0 ] && printf ',\n'; printf '    "%s":{\n      "type":"luks2"\n    }' "$i"; i=$((i + 1)); done
    printf '\n  },\n  "segments":{}\n}\n' ;;
  *) echo "unexpected cryptsetup $*" >&2; exit 98 ;;
esac
EOF
mkstub swapon <<'EOF'
[ -f "$FX/swap" ] && cat "$FX/swap"; exit 0
EOF
# Pass-through, except R11b parks it so a TERM lands inside the wrapper's own checks.
mkstub sha256sum <<'EOF'
[ -f "$FX/sha_sleep" ] && { : > "$FX/sha.started"; sleep 30; }
exec /usr/bin/sha256sum "$@"
EOF
# The doppler stub: the key exists ONLY inside its child, exactly as `doppler run` injects it.
cat > "$SCRATCH/doppler" <<'EOF'
#!/bin/bash
printf '%s\n' "$*" > "$FX/doppler.argv"
[ -n "${GIT_DATA_LUKS_KEY:-}" ] && echo 1 > "$FX/key_in_caller"
case "$(cat "$FX/doppler_mode" 2>/dev/null || echo ok)" in
  fail) echo "Doppler Error: Unable to download secrets" >&2; exit 1 ;;
esac
while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do shift; done; shift
GIT_DATA_LUKS_KEY="$(cat "$FX/key")" BETTERSTACK_LOGS_TOKEN=bs-stub-token exec "$@"
EOF
chmod +x "$SCRATCH/doppler"
# The keyward-host stub runs under `env -i`, so FX cannot reach it through the environment: it
# reads the current fixture from a pointer file whose ABSOLUTE path is baked in here.
cat > "$SCRATCH/kw/keyward-host" <<EOF
#!/bin/bash
FX=\$(cat "$SCRATCH/kw/fx")
printf '%s\n' "\$*" > "\$FX/kw.argv"
tr '\\0' '\\n' < /proc/\$\$/environ | cut -d= -f1 | LC_ALL=C sort | tr '\\n' ' ' > "\$FX/kw.envkeys"
[ -f "\$FX/kw_noread" ] || cat > "\$FX/kw.stdin"
[ -f "\$FX/kw_sleep" ] && sleep "\$(cat "\$FX/kw_sleep")"
[ -f "\$FX/kw_stdout" ] && cat "\$FX/kw_stdout"
[ -f "\$FX/kw_stderr" ] && cat "\$FX/kw_stderr" >&2
[ -f "\$FX/kw_kill" ] && kill -KILL \$\$
exit "\$(cat "\$FX/kw_rc" 2>/dev/null || echo 0)"
EOF
chmod +x "$SCRATCH/kw/keyward-host"
KW_SHA=$(sha256sum "$SCRATCH/kw/keyward-host" | cut -d' ' -f1)

HFP=0123456789abcdef
RSHA=$(printf 'r-%s' "$$" | sha256sum | cut -d' ' -f1)
ASHA=$(printf 'age-r-%s' "$$" | sha256sum | cut -d' ' -f1)
DEVP=/dev/disk/by-id/scsi-0HC_Volume_100000002
FX=""
new_fixture() {
  assert_fixture_dir "$SCRATCH"
  FX="$SCRATCH/fx-$1"; assert_fixture_dir "$FX"
  rm -rf "$FX"; mkdir -p "$FX/run"
  : > "$FX/calls.log"; : > "$FX/emit.log"
  printf '%s' "$FX" > "$SCRATCH/kw/fx"
  # A per-run key, never a real one.
  printf 'kw-test-key-%s-%s' "$$" "$1" > "$FX/key"
  printf '123456789\n' > "$FX/instance-id"
  export FX
}
good_event() {  # $1 = label
  printf '{"event":"keyward_escrow","label":"%s","host_key_fp":"%s","r_sha256":"%s","age_r_sha256":"%s","kek_version":3}\n' "$1" "$HFP" "$RSHA" "$ASHA"
  printf '{"event":"keyward_enroll","label":"%s","host_key_fp":"%s","r_sha256":"%s","age_r_sha256":"%s","kek_version":3}\n' "$1" "$HFP" "$RSHA" "$ASHA"
}
run_wrapper() {  # $1 = mode flag; production env shape + the seams
  ( env -i PATH="$SCRATCH/bin:/usr/bin:/bin" HOME=/root FX="$FX" \
    DOPPLER_TOKEN=dp.st.stub-token-should-never-reach-keyward \
    BETTERSTACK_LOGS_TOKEN=bs-caller-token \
    GIT_DATA_LUKS_DEV="${DEV_OVERRIDE:-$DEVP}" GIT_DATA_DOPPLER_CONFIG=prd_git_data \
    KEYWARD_LABEL="${LABEL_OVERRIDE:-prd}" KEYWARD_HOST_SHA256="${SHA_OVERRIDE:-$KW_SHA}" \
    KEYWARD_ENROLL_BIN="${BIN_OVERRIDE:-$SCRATCH/kw/keyward-host}" KEYWARD_ENROLL_DOPPLER="$SCRATCH/doppler" \
    KEYWARD_ENROLL_STATE="$FX/enrolled.json" KEYWARD_ENROLL_INSTANCE_ID="$FX/instance-id" \
    KEYWARD_ENROLL_RUNDIR="$FX/run" \
    bash "$SCRIPT" "$1" > "$FX/stdout" 2> "$FX/stderr"; exit $? ) 2>/dev/null
}
rows() { grep -c . "$FX/emit.log" || true; }
row_has() { grep -qE "(^|[| ])$1([ |]|$)" "$FX/emit.log"; echo $?; }
key_absent() { ! grep -arqF --exclude=kw.stdin --exclude=key -- "$(cat "$FX/key")" "$FX" 2>/dev/null; echo $?; }

# --- R1: reprint without enrolled.json → exit 0 silently, no key read, no binary -----------
new_fixture r1
run_wrapper --reprint; rc=$?
ok "$rc" "R1 reprint without enrolled.json exits 0 (rc=$rc)" "$(cat "$FX/stderr")"
ok "$([ ! -s "$FX/emit.log" ]; echo $?)" "R1 …and emits nothing (an unenrolled later boot is the reopen's exit-19 row, C3)"
ok "$([ ! -e "$FX/kw.argv" ] && [ ! -e "$FX/doppler.argv" ]; echo $?)" "R1 …and calls neither keyward-host nor doppler"

# --- R2: reprint with enrolled.json → binary </dev/null, one keyward_enroll_ok -------------
new_fixture r2; echo '{}' > "$FX/enrolled.json"; good_event prd > "$FX/kw_stdout"
run_wrapper --reprint; rc=$?
ok "$rc" "R2 reprint exits 0 (rc=$rc)" "$(cat "$FX/stderr")"
ok "$([ "$(cat "$FX/kw.argv" 2>/dev/null)" = "enroll --label prd --device $DEVP --deadline 1500s" ]; echo $?)" "R2 argv is exactly enroll --label prd --device <pin> --deadline 1500s" "got: $(cat "$FX/kw.argv" 2>/dev/null)"
ok "$([ -e "$FX/kw.stdin" ] && [ ! -s "$FX/kw.stdin" ]; echo $?)" "R2 the reprint's stdin is empty (</dev/null)"
ok "$([ ! -e "$FX/doppler.argv" ]; echo $?)" "R2 the reprint never runs doppler (no key on the per-boot path)"
ok "$([ "$(rows)" -eq 1 ] && grep -q '|keyward_enroll_ok|info|' "$FX/emit.log"; echo $?)" "R2 exactly one keyward_enroll_ok info row" "$(cat "$FX/emit.log")"
for t in label=prd "host_key_fp=$HFP" "r_sha256=$RSHA" "age_r_sha256=$ASHA" kek_version=3 keyslots=2 server_id=123456789 mode=reprint swap=absent; do
  ok "$(row_has "$t")" "R2 tag $t"
done
ok "$([ "$(row_has kw_warn=1)" -ne 0 ]; echo $?)" "R2 no kw_warn with 2 keyslots and no swap"

# --- R3: birth success → key only on the binary's stdin, environ exactly {HOME, PATH} -------
new_fixture r3; good_event prd > "$FX/kw_stdout"
run_wrapper --birth; rc=$?
ok "$rc" "R3 birth exits 0 (rc=$rc)" "$(cat "$FX/stderr") $(cat "$FX/emit.log")"
ok "$(grep -q '^run --project soleur --config prd_git_data --only-secrets GIT_DATA_LUKS_KEY --no-fallback -- /bin/sh -c ' "$FX/doppler.argv" 2>/dev/null; echo $?)" "R3 doppler ran with the key-only argv and a /bin/sh -c child" "got: $(cat "$FX/doppler.argv" 2>/dev/null)"
ok "$([ ! -e "$FX/key_in_caller" ]; echo $?)" "R3 the key was NOT in the wrapper's own environment (only doppler's child has it)"
ok "$([ "$(cat "$FX/kw.stdin" 2>/dev/null)" = "$(cat "$FX/key")" ]; echo $?)" "R3 the key reached keyward-host on stdin, byte for byte (non-empty)"
ok "$([ "$(cat "$FX/kw.envkeys" 2>/dev/null)" = "HOME PATH " ]; echo $?)" "R3 keyward-host's STARTING environ is exactly {HOME, PATH} — DOPPLER_TOKEN, GIT_DATA_LUKS_KEY, BETTERSTACK_LOGS_TOKEN all stripped (D1)" "got: $(cat "$FX/kw.envkeys" 2>/dev/null)"
ok "$(grep -q -- "--label prd --device $DEVP --deadline 1500s" "$FX/kw.argv"; echo $?)" "R3 birth argv carries the label, the pin and --deadline 1500s"
ok "$([ "$(rows)" -eq 1 ] && grep -q '|keyward_enroll_ok|info|' "$FX/emit.log" && [ "$(row_has mode=birth)" -eq 0 ]; echo $?)" "R3 exactly one keyward_enroll_ok row, mode=birth" "$(cat "$FX/emit.log")"
ok "$(key_absent)" "R3 the key appears in NO artifact other than the binary's stdin record" "$(grep -arlF --exclude=kw.stdin --exclude=key -- "$(cat "$FX/key")" "$FX" 2>/dev/null)"

# --- R4: EPIPE — the binary exits before reading stdin → its rc, not the writer's ---------
new_fixture r4
head -c 100000 /dev/zero | tr '\0' 'k' > "$FX/key"   # > the 64 KiB pipe buffer, < MAX_ARG_STRLEN
touch "$FX/kw_noread"; echo 17 > "$FX/kw_rc"
printf 'keyward-host: class=recipient reason=absent status=0 op=enroll\n' > "$FX/kw_stderr"
run_wrapper --birth; rc=$?
ok "$((rc == 0))" "R4 an early binary exit fails the wrapper (rc=$rc)"
ok "$([ "$(rows)" -eq 1 ] && grep -q '|keyward_enroll|error|' "$FX/emit.log"; echo $?)" "R4 exactly one keyward_enroll error row" "$(cat "$FX/emit.log")"
for t in rc=17 class=recipient reason=absent op=enroll; do ok "$(row_has "$t")" "R4 tag $t (the binary's result, not a pipe failure)" "$(cat "$FX/emit.log")"; done
ok "$([ "$(row_has rc=141)" -ne 0 ]; echo $?)" "R4 rc is never the writer's SIGPIPE (141)"
# R4b (K1.2): the row's detail is the extracted class line only, never the child's raw stderr.
new_fixture r4b; echo 17 > "$FX/kw_rc"
printf 'some-child-output-%s\nkeyward-host: class=recipient reason=absent status=0 op=enroll\n' "$$" > "$FX/kw_stderr"
run_wrapper --birth
ok "$(grep -qF '|keyward-host: class=recipient reason=absent status=0 op=enroll|' "$FX/emit.log"; echo $?)" "R4b the detail is the class line" "$(cat "$FX/emit.log")"
ok "$(! grep -qF "some-child-output-$$" "$FX/emit.log"; echo $?)" "R4b the child's other stderr never reaches the row" "$(cat "$FX/emit.log")"

# --- R5: Doppler's own failure → op=doppler, binary never ran ------------------------------
new_fixture r5; echo fail > "$FX/doppler_mode"
run_wrapper --birth; rc=$?
ok "$((rc == 0))" "R5 doppler failure fails the wrapper (rc=$rc)"
ok "$([ ! -e "$FX/kw.argv" ]; echo $?)" "R5 keyward-host never ran"
for t in op=doppler rc=1; do ok "$(row_has "$t")" "R5 tag $t" "$(cat "$FX/emit.log")"; done

# --- R6/R7: missing or mismatched binary → refuse before Doppler --------------------------
new_fixture r6; BIN_OVERRIDE="$SCRATCH/kw/absent" run_wrapper --birth; rc=$?
ok "$((rc == 0))" "R6 missing binary fails the wrapper (rc=$rc)"
ok "$(row_has op=binary_absent)" "R6 op=binary_absent" "$(cat "$FX/emit.log")"
ok "$(row_has rc=none)" "R6 rc=none: no binary ran (K1.4)" "$(cat "$FX/emit.log")"
ok "$([ ! -e "$FX/doppler.argv" ]; echo $?)" "R6 doppler never ran (no key fetched for a binary that is not there)"
new_fixture r7; SHA_OVERRIDE="$(printf 'other' | sha256sum | cut -d' ' -f1)" run_wrapper --birth; rc=$?
ok "$((rc == 0))" "R7 mismatched binary fails the wrapper (rc=$rc)"
ok "$(row_has op=binary_mismatch)" "R7 op=binary_mismatch (P3: the pin is checked before every run)" "$(cat "$FX/emit.log")"
ok "$(row_has rc=none)" "R7 rc=none: no binary ran (K1.4)" "$(cat "$FX/emit.log")"
ok "$([ ! -e "$FX/kw.argv" ] && [ ! -e "$FX/doppler.argv" ]; echo $?)" "R7 neither the binary nor doppler ran"
new_fixture r7b; echo '{}' > "$FX/enrolled.json"; SHA_OVERRIDE="$(printf 'other' | sha256sum | cut -d' ' -f1)" run_wrapper --reprint; rc=$?
ok "$(row_has op=binary_mismatch)" "R7b the reprint checks the pin too" "$(cat "$FX/emit.log")"

# --- R8: rc 0 without a keyward_enroll line → op=parse ------------------------------------
new_fixture r8; good_event prd | grep keyward_escrow > "$FX/kw_stdout"
run_wrapper --birth; rc=$?
ok "$((rc == 0))" "R8 no keyward_enroll line fails the wrapper (rc=$rc)"
ok "$(row_has op=parse)" "R8 op=parse (an escrow line alone is never read)" "$(cat "$FX/emit.log")"
new_fixture r8b; good_event rehearsal > "$FX/kw_stdout"
run_wrapper --birth; rc=$?
ok "$(row_has op=parse)" "R8b an event for ANOTHER label is a parse failure, never an ok row" "$(cat "$FX/emit.log")"
new_fixture r8c; good_event prd | sed 's/"r_sha256":"[0-9a-f]*"/"r_sha256":"zz"/g' > "$FX/kw_stdout"
run_wrapper --birth; rc=$?
ok "$(row_has op=parse)" "R8c a malformed r_sha256 is a parse failure" "$(cat "$FX/emit.log")"

# --- R9: every keyward-host failure exit is classified from its last class line ------------
_codes_ran=0
for code in 2 10 11 12 13 14 15 16 17 18 19; do
  case "$code" in
    2) cls=usage ;; 10) cls=pq_refused ;; 11) cls=tls_cert ;; 12) cls=network ;; 13) cls=upstream ;;
    14) cls=terminal ;; 15) cls=no_window ;; 16) cls=cryptsetup ;; 17) cls=recipient ;; 18) cls=state ;; 19) cls=unenrolled ;;
  esac
  new_fixture "r9-$code"; echo "$code" > "$FX/kw_rc"
  printf 'keyward-host: class=warn reason=retry_network status=0 op=enroll\nkeyward-host: class=%s reason=r%s status=403 op=enroll\nkeyward-host: class=warn reason=swap_present status=0 op=enroll\n' "$cls" "$code" > "$FX/kw_stderr"
  run_wrapper --birth; rc=$?
  ok "$((rc == 0))" "R9[$code] fails the wrapper (rc=$rc)"
  ok "$([ "$(rows)" -eq 1 ]; echo $?)" "R9[$code] exactly one row" "$(cat "$FX/emit.log")"
  for t in "class=$cls" "reason=r$code" status=403 op=enroll "rc=$code"; do ok "$(row_has "$t")" "R9[$code] tag $t" "$(cat "$FX/emit.log")"; done
  _codes_ran=$((_codes_ran + 1))
done
ok "$((_codes_ran != 11))" "R9 all 11 failure codes ran (got $_codes_ran)"
new_fixture r9-noline; echo 14 > "$FX/kw_rc"; printf 'panic: runtime error\n' > "$FX/kw_stderr"
run_wrapper --birth
ok "$([ "$(row_has class=unparsed)" -eq 0 ] && [ "$(row_has reason=no_class_line)" -eq 0 ]; echo $?)" "R9 no class line → class=unparsed reason=no_class_line" "$(cat "$FX/emit.log")"
# K1.6: the strict class-line regex is the only filter; no copy of transport.go's class list.
new_fixture r9-unknown; echo 14 > "$FX/kw_rc"; printf 'keyward-host: class=bogus reason=x status=0 op=enroll\n' > "$FX/kw_stderr"
run_wrapper --birth
ok "$(grep -qE '(^| )class=bogus( |$)' < <(awk -F'|' '{print $NF}' "$FX/emit.log"); echo $?)" "R9 a well-formed class line passes through verbatim as the class tag (K1.6)" "$(cat "$FX/emit.log")"
# R9c (FR-X5): the class line is anchored whole (wire.FormatLine): a line with trailing text is
# not the outcome and never reaches the row.
new_fixture r9c; echo 14 > "$FX/kw_rc"
printf 'keyward-host: class=recipient reason=absent status=0 op=enroll\nkeyward-host: class=terminal reason=boom status=0 op=enroll trailing-%s\n' "$$" > "$FX/kw_stderr"
run_wrapper --birth
ok "$([ "$(row_has class=recipient)" -eq 0 ] && ! grep -qF "trailing-$$" "$FX/emit.log"; echo $?)" "R9c a class line with trailing text is skipped; the last whole line decides" "$(cat "$FX/emit.log")"
n=$(grep -cE 'pq_refused|tls_cert|no_window' "$BODY" || true)
ok "$((n != 0))" "R9 the wrapper carries no copy of the producer's class allowlist (got $n)"

# --- R10: signal death of the binary → class=signal ---------------------------------------
new_fixture r10; touch "$FX/kw_kill"
run_wrapper --birth; rc=$?
ok "$((rc == 0))" "R10 a killed binary fails the wrapper (rc=$rc)"
ok "$([ "$(row_has class=signal)" -eq 0 ] && [ "$(row_has rc=137)" -eq 0 ]; echo $?)" "R10 rc >= 128 → class=signal rc=137" "$(cat "$FX/emit.log")"

# --- R11: RuntimeMaxSec expiry (SIGTERM to the cgroup) → one sigterm row -------------------
new_fixture r11; echo 30 > "$FX/kw_sleep"
( env -i PATH="$SCRATCH/bin:/usr/bin:/bin" HOME=/root FX="$FX" GIT_DATA_LUKS_DEV="$DEVP" GIT_DATA_DOPPLER_CONFIG=prd_git_data \
    KEYWARD_LABEL=prd KEYWARD_HOST_SHA256="$KW_SHA" KEYWARD_ENROLL_BIN="$SCRATCH/kw/keyward-host" \
    KEYWARD_ENROLL_DOPPLER="$SCRATCH/doppler" KEYWARD_ENROLL_STATE="$FX/enrolled.json" \
    KEYWARD_ENROLL_INSTANCE_ID="$FX/instance-id" KEYWARD_ENROLL_RUNDIR="$FX/run" \
    setsid bash "$SCRIPT" --birth > "$FX/stdout" 2> "$FX/stderr" & echo $! > "$FX/pid"; wait ) 2>/dev/null &
_bg=$!
for _i in $(seq 1 50); do [ -s "$FX/kw.argv" ] && break; sleep 0.1; done
_pg=$(cat "$FX/pid" 2>/dev/null)
[ -n "$_pg" ] && kill -TERM -- "-$_pg" 2>/dev/null
wait "$_bg" 2>/dev/null
ok "$([ "$(rows)" -eq 1 ]; echo $?)" "R11 a TERM to the unit's process group emits exactly one row" "$(cat "$FX/emit.log")"
ok "$([ "$(row_has class=signal)" -eq 0 ] && [ "$(row_has reason=sigterm)" -eq 0 ] && grep -q '|keyward_enroll|error|' "$FX/emit.log"; echo $?)" "R11 …keyward_enroll error class=signal reason=sigterm (any TERM, not only RuntimeMaxSec, K1.3)" "$(cat "$FX/emit.log")"
ok "$([ "$(row_has op=enroll)" -eq 0 ] && [ "$(row_has rc=143)" -eq 0 ]; echo $?)" "R11 a TERM while keyward-host runs carries op=enroll rc=143" "$(cat "$FX/emit.log")"
# R11b (FR-Q6): a TERM in the wrapper's own checks (the pin's sha256sum) carries op=wrapper rc=none.
new_fixture r11b; touch "$FX/sha_sleep"
( env -i PATH="$SCRATCH/bin:/usr/bin:/bin" HOME=/root FX="$FX" GIT_DATA_LUKS_DEV="$DEVP" GIT_DATA_DOPPLER_CONFIG=prd_git_data \
    KEYWARD_LABEL=prd KEYWARD_HOST_SHA256="$KW_SHA" KEYWARD_ENROLL_BIN="$SCRATCH/kw/keyward-host" \
    KEYWARD_ENROLL_DOPPLER="$SCRATCH/doppler" KEYWARD_ENROLL_STATE="$FX/enrolled.json" \
    KEYWARD_ENROLL_INSTANCE_ID="$FX/instance-id" KEYWARD_ENROLL_RUNDIR="$FX/run" \
    setsid bash "$SCRIPT" --birth > "$FX/stdout" 2> "$FX/stderr" & echo $! > "$FX/pid"; wait ) 2>/dev/null &
_bg=$!
for _i in $(seq 1 50); do [ -e "$FX/sha.started" ] && break; sleep 0.1; done
_pg=$(cat "$FX/pid" 2>/dev/null)
[ -n "$_pg" ] && kill -TERM -- "-$_pg" 2>/dev/null
wait "$_bg" 2>/dev/null
ok "$([ "$(rows)" -eq 1 ] && [ "$(row_has reason=sigterm)" -eq 0 ] && [ "$(row_has op=wrapper)" -eq 0 ] && [ "$(row_has rc=none)" -eq 0 ] && [ ! -e "$FX/kw.argv" ]; echo $?)" \
  "R11b a TERM before keyward-host runs emits one sigterm row with op=wrapper rc=none" "$(cat "$FX/emit.log")"

# --- R12/R13: hygiene → kw_warn=1 --------------------------------------------------------
new_fixture r12; good_event prd > "$FX/kw_stdout"; echo 16 > "$FX/keyslots"
run_wrapper --birth
ok "$([ "$(row_has keyslots=16)" -eq 0 ] && [ "$(row_has kw_warn=1)" -eq 0 ]; echo $?)" "R12 keyslots=16 → kw_warn=1 (risk 6)" "$(cat "$FX/emit.log")"
ok "$(grep -q 'keyslots=16 >= 16' "$FX/emit.log"; echo $?)" "R12 the detail names the keyslot count"
new_fixture r12b; good_event prd > "$FX/kw_stdout"; echo 15 > "$FX/keyslots"
run_wrapper --birth
ok "$([ "$(row_has kw_warn=1)" -ne 0 ]; echo $?)" "R12b keyslots=15 → no kw_warn (threshold is 16)"
new_fixture r13; good_event prd > "$FX/kw_stdout"; echo /swap.img > "$FX/swap"
run_wrapper --birth
ok "$([ "$(row_has swap=present)" -eq 0 ] && [ "$(row_has kw_warn=1)" -eq 0 ]; echo $?)" "R13 swap present → swap=present kw_warn=1" "$(cat "$FX/emit.log")"

# --- R14: server_id shape ----------------------------------------------------------------
new_fixture r14; good_event prd > "$FX/kw_stdout"; printf 'i-not-hetzner\n' > "$FX/instance-id"
run_wrapper --birth
ok "$(row_has server_id=unknown)" "R14 a non-numeric instance id is reported as server_id=unknown" "$(cat "$FX/emit.log")"

# --- R15: an unknown mode is refused loudly ----------------------------------------------
new_fixture r15; run_wrapper --bogus; rc=$?
ok "$((rc == 0))" "R15 an unknown mode exits non-zero (rc=$rc)"
ok "$([ ! -e "$FX/kw.argv" ] && [ ! -e "$FX/doppler.argv" ]; echo $?)" "R15 …and runs nothing"
ok "$(row_has reason=bad_mode)" "R15 …and emits keyward_enroll reason=bad_mode" "$(cat "$FX/emit.log")"
ok "$(row_has rc=none)" "R15 rc=none (K1.4)" "$(cat "$FX/emit.log")"

# --- R16: the label comes from KEYWARD_LABEL (the rehearsal render enrolls as rehearsal) ---
new_fixture r16; good_event rehearsal > "$FX/kw_stdout"
LABEL_OVERRIDE=rehearsal run_wrapper --birth; rc=$?
ok "$rc" "R16 a rehearsal label enrolls (rc=$rc)" "$(cat "$FX/emit.log")"
ok "$(grep -q -- '--label rehearsal ' "$FX/kw.argv"; echo $?)" "R16 --label is \$KEYWARD_LABEL, not a literal"
new_fixture r16b; LABEL_OVERRIDE='prd;x' run_wrapper --birth; rc=$?
ok "$((rc == 0))" "R16b a malformed label is refused (rc=$rc)"
ok "$([ ! -e "$FX/doppler.argv" ]; echo $?)" "R16b …before any key is fetched"
ok "$(row_has rc=none)" "R16b rc=none (K1.4)" "$(cat "$FX/emit.log")"

# =====================================================================================
# Instrument self-test + floor
# =====================================================================================
_can_p0=$passes; _can_f0=$fails
pass
fail "CANARY — instrument self-test, not a real failure" 2>/dev/null
if [ "$passes" -ne $((_can_p0 + 1)) ] || [ "$fails" -ne $((_can_f0 + 1)) ]; then
  echo "FAIL CANARY: pass()/fail() did not each move their counter by one" >&2
  exit 1
fi
passes=$_can_p0; fails=$_can_f0

MIN_ASSERTIONS=150
total=$((passes + fails))
if [ "$cases" -lt "$MIN_ASSERTIONS" ]; then
  printf 'FAIL: ran only %s assertion call sites (floor %s) — suite did not execute fully\n' "$cases" "$MIN_ASSERTIONS" >&2
  exit 1
fi
if [ "$cases" -ne "$total" ]; then
  printf 'FAIL: call sites (%s) and verdicts (%s) disagree — an ok() reached neither pass nor fail\n' "$cases" "$total" >&2
  exit 1
fi
echo "keyward-enroll: ${passes} passed, ${fails} failed (${total} assertions)"
exit $(( fails > 0 ))
