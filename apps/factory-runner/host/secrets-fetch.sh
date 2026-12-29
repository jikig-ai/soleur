#!/bin/bash
# secrets-fetch.sh: the factory-runner host's only Doppler reader (ADR-352 D2, plan T17(a)).
# Runs as root. Three modes:
#
#   --phase base    factory-runner-secrets-base.service (phase 1, every boot). Polls every 60 s
#                   until the A1 secrets exist: BETTERSTACK_INGEST_TOKEN and
#                   BETTERSTACK_HEARTBEAT_URL. Writes /run/factory-runner/vector.secrets (owner
#                   vector) and heartbeat.secrets (owner factory-runner-heartbeat). Then shreds
#                   every on-disk cloud-init copy of user_data and sweeps /var/lib/cloud and
#                   /var/log for the read token as a fixed string (logs shred_incomplete on a hit).
#   --phase runner  factory-runner-secrets.service (phase 2). Polls every 60 s until the three A3
#                   secrets exist AND are healthy: TUNNEL_TOKEN, FACTORY_RUNNER_DISPATCH_HMAC_SECRET
#                   and CALLBACK_HMAC_SECRET, both HMAC secrets >= 32 bytes and different. A partial
#                   or unhealthy set is NOT a latch. Writes runner.secrets (owner 10001, bind-mounted
#                   into the container at /run/secrets/runner) and cloudflared.secrets (owner
#                   cloudflared, the unit's EnvironmentFile=).
#   --print NAME    one shot, for luks-open.sh: prints one secret's value to stdout with no
#                   newline. NAME is a closed set (RUNNER_LUKS_KEY only).
#
# THE READ TOKEN. It is read from the Hetzner metadata endpoint into memory on each run (the
# nftables table admits only uid 0 there). The keyless cloud-init render carries it on exactly
# one comment line, templated by runner-cloud-init.yml:
#     # FACTORY_RUNNER_DOPPLER_READ_TOKEN=<token>
# The sentinel value UNMINTED (the reviewed, credential-free plan) is reported as `unminted`.
# The token reaches curl only through a config on a pipe (`-K <(printf ...)`), never argv, after
# an alphabet check (web-probes-token-rotation-verify.sh precedent). Every write goes through
# _atomic_write (ci-deploy.sh shape: mktemp beside the target, chmod 600 before any byte, mv -f).
#
# Each fetch names only its secrets through the download API's `secrets` filter ("Comma-delimited
# list of secrets to include in the download", docs.doppler.com/reference/secrets-download).
# Output file format: one NAME=value line per secret.
#
# Wait markers name distinct reasons: unminted, token_absent, token_bad_alphabet,
# metadata_unreachable, token_rejected, doppler_unreachable, doppler_status_<code>, bad_response,
# secrets_missing, secrets_unhealthy.
#
# Test seams (host.test.sh only; no unit sets them, host.test.sh asserts that):
#   FACTORY_RUNNER_SECRETS_TEST_ROOT        prefix for /run, /var/lib/cloud and /var/log paths
#   FACTORY_RUNNER_SECRETS_TEST_POLL_SEC    poll interval (default 60)
#   FACTORY_RUNNER_SECRETS_TEST_MAX_ROUNDS  stop after N rounds (default: never)
set -euo pipefail
umask 077

R="${FACTORY_RUNNER_SECRETS_TEST_ROOT:-}"
case "$R" in
  "") ;;
  /*) case "$R" in */../*|*/..) echo "<3>event=secrets_fetch reason=bad_test_root" >&2; exit 2 ;; esac ;;
  *) echo "<3>event=secrets_fetch reason=bad_test_root" >&2; exit 2 ;;
esac
POLL_SEC="${FACTORY_RUNNER_SECRETS_TEST_POLL_SEC:-60}"
MAX_ROUNDS="${FACTORY_RUNNER_SECRETS_TEST_MAX_ROUNDS:-0}"
[[ "$POLL_SEC" =~ ^[0-9]{1,4}$ ]] || exit 2
[[ "$MAX_ROUNDS" =~ ^[0-9]{1,6}$ ]] || exit 2

# The one in-flight tempfile (a secret or a log copy, beside its target). The EXIT trap removes
# it if the unit is stopped between mktemp and mv, so no partial secret copy outlives the run.
# That holds only while _atomic_write runs in THIS shell: every caller passes the content as an
# argument (`_atomic_write DEST OWNER "$content"`), never as the tail of a pipeline, whose
# subshell would set its own copy of _PENDING_TMP (PE-1/ESC-02), nor fed from a process
# substitution, whose exit status bash drops (DI-11).
# A SIGKILL runs no trap; _sweep_stale removes that residue at the next start (ESC-03).
_PENDING_TMP=""
trap '[ -n "$_PENDING_TMP" ] && rm -f "$_PENDING_TMP" 2>/dev/null; :' EXIT
trap 'exit 143' TERM
trap 'exit 130' INT

OUT_DIR="$R/run/factory-runner"
METADATA_URL="http://169.254.169.254/hetzner/v1/userdata"
DOPPLER_DOWNLOAD="https://api.doppler.com/v3/configs/config/secrets/download?format=json&secrets="
TOKEN_MARKER="# FACTORY_RUNNER_DOPPLER_READ_TOKEN="
MIN_HMAC_BYTES=32

# The canonical path guard, byte-identical to plugins/soleur/test/test-helpers.sh
# (fixture-dir-operand-assert.test.sh compares every copy). It refuses an empty, relative,
# root or synthetic-fs path before any write. Every path here is absolute by construction
# (the only variable part is the empty-or-absolute test-root prefix); this proves it at the
# write instead of trusting the construction.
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

marker() { printf 'event=%s %s\n' "$1" "${*:2}"; }
errmark() { printf '<3>event=%s %s\n' "$1" "${*:2}"; }

TOKEN=""
REASON=""

# Reads user_data (base64-of-gzip as Terraform's base64gzip delivers it, or plain) and sets
# TOKEN. The decoded document never lands in a variable or a file: it flows through a pipe.
_read_token() {
  local ud
  TOKEN=""
  ud="$(curl --disable --noproxy '*' -fsS --max-time 10 "$METADATA_URL" 2>/dev/null)" || { REASON=metadata_unreachable; return 1; }
  local lines
  lines="$( { printf '%s' "$ud" | base64 -d 2>/dev/null | gzip -dc 2>/dev/null || printf '%s\n' "$ud"; } \
    | grep -F -- "$TOKEN_MARKER" || true)"
  ud=""
  local count
  count="$(printf '%s' "$lines" | grep -c . || true)"
  if [ "$count" -ne 1 ]; then lines=""; REASON=token_absent; return 1; fi
  TOKEN="${lines#"$TOKEN_MARKER"}"
  lines=""
  if [ "$TOKEN" = "UNMINTED" ]; then TOKEN=""; REASON=unminted; return 1; fi
  if [[ ! "$TOKEN" =~ ^[A-Za-z0-9._-]{8,512}$ ]]; then TOKEN=""; REASON=token_bad_alphabet; return 1; fi
  return 0
}

# Downloads the named secrets into DL_OUT (NAME=value lines). Sets REASON. Never call it in a
# command substitution: REASON and DL_OUT are globals and a subshell would drop them.
# Return: 0 all present; 1 fetch failure; 3 some missing (DL_OUT empty).
DL_OUT=""
_download() {
  local names="$1" resp code body rc=0
  DL_OUT=""
  resp="$(curl --disable --noproxy '*' -sS --max-time 20 --proto '=https' --tlsv1.3 \
    -K <(printf 'header = "Authorization: Bearer %s"\n' "$TOKEN") \
    -w '\n%{http_code}' "${DOPPLER_DOWNLOAD}${names}" 2>/dev/null)" || rc=$?
  if [ "$rc" -ne 0 ]; then REASON=doppler_unreachable; return 1; fi
  code="${resp##*$'\n'}"
  body="${resp%$'\n'*}"
  resp=""
  case "$code" in
    200) : ;;
    401|403) REASON=token_rejected; body=""; return 1 ;;
    *) REASON="doppler_status_${code//[^0-9]/}"; body=""; return 1 ;;
  esac
  local out prc=0
  out="$(printf '%s' "$body" | python3 -I -c '
import json, re, sys
names = sys.argv[1].split(",")
try:
    doc = json.load(sys.stdin)
except Exception:
    sys.exit(4)
if not isinstance(doc, dict):
    sys.exit(4)
missing = [n for n in names if not isinstance(doc.get(n), str) or doc.get(n) == ""]
if missing:
    sys.stderr.write("missing=" + ",".join(missing) + "\n")
    sys.exit(3)
for n in names:
    v = doc[n]
    if re.search(r"[\x00-\x1f\x7f]", v):
        sys.exit(5)
    sys.stdout.write(n + "=" + v + "\n")
' "$names" 2>/dev/null)" || prc=$?
  body=""
  case "$prc" in
    0) DL_OUT="$out"; out=""; return 0 ;;
    3) REASON=secrets_missing; return 3 ;;
    *) REASON=bad_response; return 1 ;;
  esac
}

# _atomic_write DEST OWNER CONTENT. mktemp beside the target, chmod 600 before any byte is
# written, chown, then mv -f, so a reader never sees a partial or wide file. CONTENT is an
# argument the caller built in this shell with a checked `printf -v`, never a process
# substitution or pipe whose exit status bash drops (DI-11); the builtin printf writes it
# (no exec, so no secret in any argv) and its status is checked. Empty content is refused.
_atomic_write() {
  local dest="$1" owner="$2" tmp
  [ -n "${3-}" ] || return 1
  assert_fixture_dir "$dest"
  tmp="$(mktemp "${dest}.XXXXXX")" || return 1
  _PENDING_TMP="$tmp"
  assert_fixture_dir "$tmp"
  if ! chmod 600 "$tmp" || ! printf '%s' "$3" > "$tmp" || ! chown "$owner" "$tmp" || ! mv -f "$tmp" "$dest"; then
    rm -f "$tmp" 2>/dev/null || true
    _PENDING_TMP=""
    return 1
  fi
  _PENDING_TMP=""
}

# _value NAME  (NAME=value lines on stdin) -> value on stdout
# It reads to the end of its input: returning at the match would close the pipe while the caller's printf still writes,
# and pipefail would turn that SIGPIPE into a false "secrets_missing".
_value() {
  local n="$1" line out="" found=1
  while IFS= read -r line; do
    if [ "$found" -ne 0 ] && [ "${line%%=*}" = "$n" ]; then out="${line#*=}"; found=0; fi
  done
  [ "$found" -eq 0 ] || return 1
  printf '%s' "$out"
}

# Per-boot shred of every on-disk cloud-init copy of user_data (the Hetzner datasource
# re-crawls metadata each boot, so a first-boot-only shred would not hold). Best effort on
# ext4 because of its journal; the encryption posture block says so.
_shred_cloud_init() {
  local f
  shopt -s nullglob
  for f in "$R"/var/lib/cloud/instance/user-data.txt* \
           "$R"/var/lib/cloud/instances/*/user-data.txt* \
           "$R"/var/lib/cloud/instance/obj.pkl "$R"/var/lib/cloud/instances/*/obj.pkl \
           "$R"/var/lib/cloud/instance/cloud-config.txt "$R"/var/lib/cloud/instances/*/cloud-config.txt \
           "$R"/var/lib/cloud/instance/scripts/runcmd "$R"/var/lib/cloud/instances/*/scripts/runcmd; do
    if [ -f "$f" ] && [ ! -L "$f" ]; then shred --remove --zero --iterations=1 "$f" 2>/dev/null || true; fi
  done
  for f in "$R"/var/log/cloud-init.log "$R"/var/log/cloud-init-output.log; do
    [ -f "$f" ] || continue
    assert_fixture_dir "$f"
    local tmp
    tmp="$(mktemp "${f}.XXXXXX")" || continue
    _PENDING_TMP="$tmp"
    assert_fixture_dir "$tmp"
    chmod 600 "$tmp" || { rm -f "$tmp"; continue; }
    # Drop every line carrying the token (fixed string, read from a pipe, never argv) or the marker.
    # grep rc 1 only means every line matched (nothing kept); rc >= 2 is a read or write
    # error, and the partial copy must never replace the original (CQ-04): keep the log,
    # drop the copy, and log the failure. The final hit count below still reports the token.
    local grc=0
    grep -v -F -f <(printf '%s\n%s\n' "$TOKEN" "$TOKEN_MARKER") "$f" > "$tmp" || grc=$?
    if [ "$grc" -ge 2 ]; then
      rm -f "$tmp"
      errmark log_scrub_failed "file=${f##*/} grep_rc=${grc}"
      continue
    fi
    shred --zero --iterations=1 "$f" 2>/dev/null || true
    mv -f "$tmp" "$f" || rm -f "$tmp"
    _PENDING_TMP=""
  done
  shopt -u nullglob
  local hits
  hits="$(grep -rlF -f <(printf '%s\n' "$TOKEN") "$R/var/lib/cloud" "$R/var/log" 2>/dev/null | grep -c . || true)"
  if [ "${hits:-0}" -gt 0 ]; then
    errmark shred_incomplete "phase=base hits=${hits}"
  else
    marker cloud_init_shredded "phase=base"
  fi
}

_round_base() {
  local got ingest hb vec hbs
  _read_token || return 1
  _download "BETTERSTACK_INGEST_TOKEN,BETTERSTACK_HEARTBEAT_URL" || return 1
  got="$DL_OUT"; DL_OUT=""
  ingest="$(printf '%s\n' "$got" | _value BETTERSTACK_INGEST_TOKEN)" || { REASON=secrets_missing; return 1; }
  hb="$(printf '%s\n' "$got" | _value BETTERSTACK_HEARTBEAT_URL)" || { REASON=secrets_missing; return 1; }
  got=""
  if [[ ! "$ingest" =~ ^[A-Za-z0-9._-]{8,256}$ ]] \
     || [[ ! "$hb" =~ ^https://uptime\.betterstack\.com/api/v1/heartbeat/[A-Za-z0-9]{8,128}$ ]]; then
    REASON=secrets_unhealthy; return 1
  fi
  printf -v vec 'BETTERSTACK_INGEST_TOKEN=%s\n' "$ingest" || { REASON=write_failed; return 1; }
  printf -v hbs 'BETTERSTACK_HEARTBEAT_URL=%s\n' "$hb" || { REASON=write_failed; return 1; }
  ingest=""; hb=""
  _atomic_write "$OUT_DIR/vector.secrets" "vector:vector" "$vec" || { REASON=write_failed; return 1; }
  _atomic_write "$OUT_DIR/heartbeat.secrets" "factory-runner-heartbeat:factory-runner-heartbeat" "$hbs" || { REASON=write_failed; return 1; }
  vec=""; hbs=""
  _shred_cloud_init
  return 0
}

_round_runner() {
  local got tunnel dispatch callback run cfd
  _read_token || return 1
  _download "TUNNEL_TOKEN,FACTORY_RUNNER_DISPATCH_HMAC_SECRET,CALLBACK_HMAC_SECRET" || return 1
  got="$DL_OUT"; DL_OUT=""
  tunnel="$(printf '%s\n' "$got" | _value TUNNEL_TOKEN)" || { REASON=secrets_missing; return 1; }
  dispatch="$(printf '%s\n' "$got" | _value FACTORY_RUNNER_DISPATCH_HMAC_SECRET)" || { REASON=secrets_missing; return 1; }
  callback="$(printf '%s\n' "$got" | _value CALLBACK_HMAC_SECRET)" || { REASON=secrets_missing; return 1; }
  got=""
  # The latch is the FULL health predicate: all three present, both HMAC secrets at least
  # 32 bytes and different from each other. Exit 0 with a partial set is never a latch.
  if [ "$(printf '%s' "$dispatch" | wc -c)" -lt "$MIN_HMAC_BYTES" ] \
     || [ "$(printf '%s' "$callback" | wc -c)" -lt "$MIN_HMAC_BYTES" ] \
     || [ "$dispatch" = "$callback" ] \
     || [[ ! "$tunnel" =~ ^[A-Za-z0-9+/=_-]{32,4096}$ ]]; then
    dispatch=""; callback=""; tunnel=""
    REASON=secrets_unhealthy; return 1
  fi
  printf -v run 'FACTORY_RUNNER_DISPATCH_HMAC_SECRET=%s\nCALLBACK_HMAC_SECRET=%s\n' "$dispatch" "$callback" || { REASON=write_failed; return 1; }
  printf -v cfd 'TUNNEL_TOKEN=%s\n' "$tunnel" || { REASON=write_failed; return 1; }
  dispatch=""; callback=""; tunnel=""
  _atomic_write "$OUT_DIR/runner.secrets" "10001:10001" "$run" || { REASON=write_failed; return 1; }
  _atomic_write "$OUT_DIR/cloudflared.secrets" "cloudflared:cloudflared" "$cfd" || { REASON=write_failed; return 1; }
  run=""; cfd=""
  return 0
}

# _sweep_stale PHASE: remove a tempfile a SIGKILL (stop-timeout escalation, OOM killer) left
# beside one of THIS phase's targets. Exactly the mktemp shape: `<target>.` plus six characters
# of mktemp's [A-Za-z0-9] alphabet (ESC2-02), a regular file, never a symlink, and mode 0600
# (mktemp creates 0600, so a copied `<target>.backup` keeps its own mode and survives). A
# 0600 alphanumeric six-character name is indistinguishable from a tempfile and is removed.
# The other phase's targets are never touched.
_sweep_stale() {
  local t f
  local -r a='[A-Za-z0-9]'
  case "$1" in
    base) set -- "$OUT_DIR/vector.secrets" "$OUT_DIR/heartbeat.secrets" "$R/var/log/cloud-init.log" "$R/var/log/cloud-init-output.log" ;;
    runner) set -- "$OUT_DIR/runner.secrets" "$OUT_DIR/cloudflared.secrets" ;;
    *) return 0 ;;
  esac
  shopt -s nullglob
  for t in "$@"; do
    for f in "$t".$a$a$a$a$a$a; do
      if [ -f "$f" ] && [ ! -L "$f" ] && [ "$(stat -c %a -- "$f" 2>/dev/null)" = 600 ]; then
        assert_fixture_dir "$f"
        if rm -f "$f"; then marker stale_tempfile_removed "target=${t##*/}"; fi
      fi
    done
  done
  shopt -u nullglob
}

_poll() {
  local phase="$1" round=0
  [ -d "$OUT_DIR" ] || { errmark secrets_fetch "phase=${phase} reason=out_dir_missing"; exit 1; }
  _sweep_stale "$phase"
  while :; do
    round=$((round + 1))
    REASON=""
    if "_round_${phase}"; then
      TOKEN=""
      marker secrets_latched "phase=${phase} round=${round}"
      return 0
    fi
    TOKEN=""
    case "$REASON" in
      token_rejected|token_bad_alphabet|bad_response|write_failed) errmark secrets_waiting "phase=${phase} reason=${REASON} round=${round}" ;;
      *) marker secrets_waiting "phase=${phase} reason=${REASON:-unknown} round=${round}" ;;
    esac
    if [ "$MAX_ROUNDS" -gt 0 ] && [ "$round" -ge "$MAX_ROUNDS" ]; then exit 4; fi
    sleep "$POLL_SEC"
  done
}

case "${1:-}" in
  --phase)
    case "${2:-}" in
      base|runner) _poll "$2" ;;
      *) echo "usage: secrets-fetch.sh --phase base|runner | --print RUNNER_LUKS_KEY" >&2; exit 2 ;;
    esac
    ;;
  --print)
    case "${2:-}" in
      RUNNER_LUKS_KEY) : ;;
      *) echo "usage: --print accepts RUNNER_LUKS_KEY only" >&2; exit 2 ;;
    esac
    _read_token || { errmark secrets_print "name=$2 reason=${REASON}" >&2; exit 1; }
    _download "$2" || { TOKEN=""; errmark secrets_print "name=$2 reason=${REASON}" >&2; exit 1; }
    got="$DL_OUT"; DL_OUT=""
    TOKEN=""
    printf '%s\n' "$got" | _value "$2"
    got=""
    ;;
  *) echo "usage: secrets-fetch.sh --phase base|runner | --print RUNNER_LUKS_KEY" >&2; exit 2 ;;
esac
