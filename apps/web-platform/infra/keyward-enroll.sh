#!/bin/bash
# (B-2, #13890, ADR-341) keyward enroll on the git-data host. Run by keyward-enroll@.service as
# `--birth` (the only path that reads the LUKS key: started --no-block by the cloud-init runcmd
# after luks_open) or `--reprint` (every later boot: the no-secret D3 reprint).
#
# WHAT IT EMITS. Exactly one row per run through git-data-emit: keyward_enroll_ok (info, the
# enroll fields + keyslots, the values the replace job's readback prints for ack-recovery) or
# keyward_enroll (error, class reason status op rc). Never a fatal: an enroll failure leaves the
# host on the Doppler path, which still opens the volume, so it must not reach
# git-data-boot-fatal. A reprint without enrolled.json exits 0 silently: an unenrolled later
# boot is already signalled by the reopen's exit-19 local_not_enrolled row (C3).
#
# THE KEY. Only the birth path reads it, and only inside `doppler run`'s child shell: the pipe
# lives INSIDE that `sh -c`, so the key expands in the child and never in this process. The
# inner sh is dash (no pipefail, no PIPESTATUS), so the pipeline's status is keyward-host's and
# an EPIPE on the writer never changes it; `doppler run` exits with that status. Every
# keyward-host call starts with `env -i PATH=... HOME=/nonexistent` (D1): the binary reads no
# environment variable, and the unit's env carries DOPPLER_TOKEN, which a deny list leaked.
#
# op TAG on every failure row: binary_absent | binary_mismatch (the pin, checked before every
# run: P3 holds on every boot, not only at the birth download) | doppler (Doppler's own exit 1;
# keyward-host never exits 1) | enroll (keyward-host exit 2, 10-19, or a signal) | parse (no
# well-formed keyward_enroll line for this label) | wrapper (a malformed input).
#
# TEST SEAMS (KEYWARD_ENROLL_*) are env-overridable so keyward-enroll.test.sh can run this
# against stubs; production sets none (the suite reds on a unit that does).
set -uo pipefail
case "$-" in
  *x*) printf '[FATAL] refusing to trace: the birth path pipes the LUKS key\n' >&2; exit 78 ;;
esac

MODE="${1:-}"
MODE_NAME="${MODE#--}"
KW_BIN="${KEYWARD_ENROLL_BIN:-/usr/local/bin/keyward-host}"
DOPPLER="${KEYWARD_ENROLL_DOPPLER:-/usr/local/bin/doppler}"
STATE_FILE="${KEYWARD_ENROLL_STATE:-/var/lib/keyward/enrolled.json}"
ID_FILE="${KEYWARD_ENROLL_INSTANCE_ID:-/var/lib/cloud/data/instance-id}"
RUN="${KEYWARD_ENROLL_RUNDIR:-/run/keyward-enroll-${MODE_NAME:-none}}"
case "$RUN" in
  */..|*/../*|/|//|/.) printf '[FATAL] run dir %s is degenerate; refusing\n' "$RUN" >&2; exit 2 ;;
  /*) : ;;
  *) printf '[FATAL] run dir %s is not absolute; refusing\n' "$RUN" >&2; exit 2 ;;
esac
OUT="${RUN:?}/enroll.out"
ERR="${RUN:?}/enroll.err"
mkdir -p "${RUN:?}" 2>/dev/null || true
: > "$OUT" 2>/dev/null || OUT=/dev/null
: > "$ERR" 2>/dev/null || ERR=/dev/null

SERVER_ID="$(head -c 32 "$ID_FILE" 2>/dev/null | tr -d '[:space:]')"
[[ "$SERVER_ID" =~ ^[0-9]{1,20}$ ]] || SERVER_ID=unknown
LABEL="${KEYWARD_LABEL:-}"
SWAP=unknown
if _sw="$(swapon --show=NAME --noheadings 2>/dev/null)"; then
  if [ -n "$_sw" ]; then SWAP=present; else SWAP=absent; fi
fi
EMITTED=0
OP=wrapper
DETAIL=""

# One failure row per run, whatever path reaches it (the TERM trap included).
# fail_row class reason status op rc; a TERM before keyward-host runs (rc unset) is rc=none.
fail_row() {
  [ "$EMITTED" -eq 0 ] || return 0
  EMITTED=1
  git-data-emit "git-data keyward enroll FAILED class=$1 reason=$2" keyward_enroll error "$DETAIL" \
    "label=${LABEL:-unset}" "server_id=$SERVER_ID" "mode=${MODE_NAME:-none}" "class=$1" "reason=$2" \
    "status=$3" "op=$4" "rc=${5:-none}" "swap=$SWAP" || true
}
# shellcheck disable=SC2329  # invoked from the TERM trap
on_term() { fail_row signal sigterm 0 "$OP" "${rc+143}"; exit 143; }
trap on_term TERM

case "$MODE" in
  --birth|--reprint) : ;;
  *) fail_row wrapper bad_mode 0 wrapper none; exit 2 ;;
esac

# A later boot never reads the key: without a completed enrollment there is nothing to reprint.
if [ "$MODE" = --reprint ] && [ ! -f "$STATE_FILE" ]; then
  exit 0
fi

[[ "$LABEL" =~ ^[a-z][a-z0-9-]{0,30}$ ]] || { fail_row wrapper label_invalid 0 wrapper none; exit 1; }
DEV="${GIT_DATA_LUKS_DEV:-}"
[[ "$DEV" =~ ^/dev/disk/by-id/scsi-0HC_Volume_[0-9]+$ ]] || { fail_row wrapper device_invalid 0 wrapper none; exit 1; }
if [ ! -x "$KW_BIN" ]; then fail_row wrapper binary_absent 0 binary_absent none; exit 1; fi
_sha="$(sha256sum "$KW_BIN" 2>/dev/null | cut -d' ' -f1)"
if [ -z "$_sha" ] || [ "$_sha" != "${KEYWARD_HOST_SHA256:-}" ]; then
  fail_row wrapper binary_mismatch 0 binary_mismatch none; exit 1
fi

rc=0
OP=enroll
if [ "$MODE" = --birth ]; then
  [[ "${GIT_DATA_DOPPLER_CONFIG:-}" =~ ^[a-z0-9_]+$ ]] || { fail_row wrapper config_invalid 0 wrapper none; exit 1; }
  # The child script, verbatim. $1..$3 are the binary, the label and the device.
  INNER=$(cat <<'EOF'
printf '%s' "$GIT_DATA_LUKS_KEY" | /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/nonexistent "$1" enroll --label "$2" --device "$3" --deadline 1500s
EOF
)
  "$DOPPLER" run --project soleur --config "$GIT_DATA_DOPPLER_CONFIG" --only-secrets GIT_DATA_LUKS_KEY --no-fallback -- \
    /bin/sh -c "$INNER" keyward-enroll "$KW_BIN" "$LABEL" "$DEV" >"$OUT" 2>"$ERR" || rc=$?
else
  /usr/bin/env -i PATH=/usr/sbin:/usr/bin:/sbin:/bin HOME=/nonexistent "$KW_BIN" enroll --label "$LABEL" --device "$DEV" --deadline 1500s </dev/null >"$OUT" 2>"$ERR" || rc=$?
fi

if [ "$rc" -ne 0 ]; then
  # keyward-host never exits 1, so a 1 is Doppler failing before the binary ran.
  if [ "$rc" -eq 1 ] && [ "$MODE" = --birth ]; then fail_row doppler doppler_failed 0 doppler 1; exit 1; fi
  if [ "$rc" -ge 128 ]; then fail_row signal "signal_$((rc - 128))" 0 enroll "$rc"; exit 1; fi
  # The outcome is the LAST non-warn class line (warn lines may precede and follow it).
  # Whole line, wire.FormatLine's shape; under env -i no ` var=` env-refusal line can occur.
  _line="$(grep -E '^keyward-host: class=[a-z_]+ reason=[a-z0-9_]+ status=[0-9]{1,3} op=[a-z_]+$' "$ERR" 2>/dev/null | grep -v '^keyward-host: class=warn ' | tail -n 1)"
  _class="$(printf '%s' "$_line" | sed -nE 's/^keyward-host: class=([a-z_]+) .*/\1/p')"
  _reason="$(printf '%s' "$_line" | sed -nE 's/^keyward-host: class=[a-z_]+ reason=([a-z0-9_]+).*/\1/p')"
  _status="$(printf '%s' "$_line" | sed -nE 's/.* status=([0-9]{1,3})( .*|$)/\1/p')"
  [ -n "$_class" ] || { _class=unparsed; _reason=no_class_line; }
  DETAIL="$_line"
  fail_row "$_class" "${_reason:-no_class_line}" "${_status:-0}" enroll "$rc"
  exit 1
fi

# Success: the keyward_enroll line for THIS label, every field shape-checked (never escrow).
OP=parse
_ev="$(grep -E '^\{"event":"keyward_enroll",' "$OUT" 2>/dev/null | tail -n 1)"
_f() { printf '%s' "$_ev" | sed -nE "s/.*\"$1\":\"?([^\",}]*)\"?[,}].*/\1/p"; }
F_LABEL="$(_f label)"; F_FP="$(_f host_key_fp)"; F_R="$(_f r_sha256)"; F_AGE="$(_f age_r_sha256)"; F_KEK="$(_f kek_version)"
if [ -z "$_ev" ] || [ "$F_LABEL" != "$LABEL" ] || [[ ! "$F_FP" =~ ^[0-9a-f]{16}$ ]] \
   || [[ ! "$F_R" =~ ^[0-9a-f]{64}$ ]] || [[ ! "$F_AGE" =~ ^[0-9a-f]{64}$ ]] || [[ ! "$F_KEK" =~ ^[0-9]{1,9}$ ]]; then
  fail_row wrapper no_enroll_line 0 parse 0
  exit 1
fi

# Active keyslot count from the LUKS2 JSON header (no key read). ~29 slots is where a correct R
# can no longer open inside OpenGrace, so 16 or more warns (risk 6).
KEYSLOTS="$(cryptsetup luksDump --dump-json-metadata "$DEV" 2>/dev/null \
  | python3 -I -c 'import json,sys; print(len(json.load(sys.stdin)["keyslots"]))' 2>/dev/null)"
[[ "$KEYSLOTS" =~ ^[0-9]{1,3}$ ]] || KEYSLOTS=unknown
WARN=()
if [ "$KEYSLOTS" != unknown ] && [ "$KEYSLOTS" -ge 16 ]; then
  WARN=("kw_warn=1"); DETAIL="keyslots=$KEYSLOTS >= 16: retire stale slots before about 29"
fi
if [ "$SWAP" = present ]; then
  WARN=("kw_warn=1"); DETAIL="${DETAIL:+$DETAIL; }swap present: R and the key may reach disk"
fi
EMITTED=1
git-data-emit "git-data keyward enroll ok" keyward_enroll_ok info "$DETAIL" \
  "label=$LABEL" "server_id=$SERVER_ID" "mode=$MODE_NAME" "host_key_fp=$F_FP" "r_sha256=$F_R" \
  "age_r_sha256=$F_AGE" "kek_version=$F_KEK" "keyslots=$KEYSLOTS" "swap=$SWAP" "${WARN[@]}" || true
exit 0
