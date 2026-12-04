#!/usr/bin/env bash
# Write gate for sync-ci-ssh-access-token.sh (#13331).
#
# The script writes two CF Access service-token credentials into Doppler prd_terraform. Before
# #13331 a bare invocation performed that write, so a report-only review seat that executed every
# path listed in a baseline file wrote to production. The property under test: the script writes
# ONLY when argv is exactly `--apply`. Every other argv exits 64 (or 0 for --help) having called
# neither terraform nor doppler, and an xtrace run exits 78 before anything is read.
#
# rc alone is never the verdict for a refusal: a gate that called doppler first and exited 64
# afterwards would satisfy it. Every stub appends its argv to one calls file, and a refusal row
# requires that file to be empty.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$SCRIPT_DIR/sync-ci-ssh-access-token.sh"
[[ -r "$SUT" ]] || { echo "FATAL: SUT not found at $SUT" >&2; exit 2; }

export TMPDIR="${TMPDIR:-/var/tmp}"
ROOT="$(mktemp -d)" || { echo "FATAL: mktemp failed" >&2; exit 2; }
trap 'rm -rf "$ROOT"' EXIT INT TERM

PASS=0; FAIL=0; CASES=0
ok()  { PASS=$((PASS + 1)); printf '  PASS: %s\n' "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  FAIL: %s\n' "$1"; }

# Canonical fixture-dir guard (byte-identical to plugins/soleur/test/test-helpers.sh); the relative-path
# ratchet recognises only this executed statement before a write into a fixture root.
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

# run_case <label> <want-rc> <calls: empty|doppler-writes> [args...]
# Runs the SUT from a fresh fixture worktree root (it requires apps/web-platform/infra/ under
# CWD) with terraform and doppler stubbed on PATH.
run_case() {
  local label="$1" want="$2" calls="$3" d rc=0 t; shift 3
  CASES=$((CASES + 1))
  d="$(mktemp -d "$ROOT/case.XXXXXX")" || { echo "FATAL: mktemp failed" >&2; exit 2; }
  assert_fixture_dir "$d"
  mkdir -p "$d/bin" "$d/apps/web-platform/infra"
  for t in terraform doppler; do
    cat > "$d/bin/$t" <<'EOF'
#!/usr/bin/env bash
# Drain a piped secret (doppler) so the producer never takes SIGPIPE; the SUT's own stdin is /dev/null.
[ -t 0 ] || timeout 5 cat >/dev/null
printf '%s %s\n' "${0##*/}" "$*" >> "$STUB_CALLS"
case "$*" in
  *"-raw ci_ssh_access_service_token_client_id"*) printf 'fixture-client-id' ;;
  *"-raw ci_ssh_access_service_token_client_secret"*) printf 'fixture-client-secret' ;;
esac
exit 0
EOF
    chmod +x "$d/bin/$t"
  done
  ( cd "$d" && STUB_CALLS="$d/calls" PATH="$d/bin:$PATH" bash ${XFLAG:-} "$SUT" "$@" ) </dev/null >"$d/out" 2>"$d/err" || rc=$?
  if [[ "$rc" -ne "$want" ]]; then bad "$label: rc=$rc, want $want"; return; fi
  case "$calls" in
    empty)
      if [[ -s "$d/calls" ]]; then bad "$label: called $(head -1 "$d/calls")"; return; fi ;;
    doppler-writes)
      if [[ "$(grep -c '^doppler secrets set' "$d/calls" 2>/dev/null || true)" -ne 2 ]]; then
        bad "$label: expected two doppler secrets-set writes"; return
      fi ;;
  esac
  if [[ "$want" -eq 64 ]] && ! grep -qi usage "$d/err"; then bad "$label: no usage on stderr"; return; fi
  if [[ "$want" -eq 0 && "$calls" == empty ]] && ! grep -qi usage "$d/out"; then bad "$label: no usage on stdout"; return; fi
  ok "$label"
}

echo "sync-ci-ssh-access-token.test.sh"

# Instrument self-test: both helpers must move their counters, or no verdict below is real.
( _p="$PASS"; _f="$FAIL"; ok x >/dev/null; bad x >/dev/null; [[ "$PASS" -eq $((_p + 1)) && "$FAIL" -eq $((_f + 1)) ]] ) \
  || { printf 'FATAL: harness self-test: ok()/bad() do not record verdicts\n' >&2; exit 1; }

run_case "no args refuses with 64 and calls nothing" 64 empty
run_case "unknown arg refuses with 64 and calls nothing" 64 empty --bogus
run_case "--apply plus an extra arg refuses with 64" 64 empty --apply extra
run_case "--help prints usage and calls nothing" 0 empty --help
run_case "-h prints usage and calls nothing" 0 empty -h
run_case "--apply performs both doppler writes" 0 doppler-writes --apply
XFLAG=-x run_case "--apply under xtrace refuses with 78 before reading" 78 empty --apply

SYNC_GATE_MIN_CASES=7
if [[ "$CASES" -lt "$SYNC_GATE_MIN_CASES" ]]; then
  printf '[FATAL] anti-vacuity floor: only %d case(s) ran, expected >= %d.\n' "$CASES" "$SYNC_GATE_MIN_CASES" >&2
  exit 1
fi

echo "=== sync-ci-ssh-access-token: $PASS passed, $FAIL failed ($CASES cases) ==="
[[ "$FAIL" -eq 0 ]]
