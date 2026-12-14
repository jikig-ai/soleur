#!/usr/bin/env bash
# Unit & mutation suite for apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh (#14198).
#
# Property under test:
#   The helper calls `terraform untaint -no-color hcloud_primary_ip.git_data_v4` if and only if
#   remote state parses as valid Terraform v4 JSON whose single root-managed, non-deposed,
#   non-indexed `hcloud_primary_ip.git_data_v4` instance has `status == "tainted"` and valid
#   `soleur-git-data-ipv4` attributes (`ipv4`, numeric `id`, strict 0-255 IPv4 `ip_address`,
#   `auto_delete == false`, `delete_protection == true`, `labels["soleur-role"] == "git-data"`).
#   Every other error, malformed state, unexpected CLI argument, or xtrace run fails closed
#   without invoking `terraform untaint` and without printing raw state JSON to stdout/stderr.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SUT="$SCRIPT_DIR/untaint-git-data-primary-ip.sh"

export TMPDIR="${TMPDIR:-/var/tmp}"
ROOT="$(mktemp -d)" || { echo "FATAL: mktemp failed" >&2; exit 2; }
cleanup() {
  if [[ -n "${ROOT:-}" && "${ROOT}" == /* ]]; then
    rm -rf -- "$ROOT"
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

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

echo "untaint-git-data-primary-ip.test.sh"

# Instrument self-test (ADR-193): both helpers must move their counters before any case runs.
( _p="$PASS"; _f="$FAIL"; ok x >/dev/null; bad x >/dev/null; [[ "$PASS" -eq $((_p + 1)) && "$FAIL" -eq $((_f + 1)) ]] ) \
  || { printf 'FATAL: harness self-test: ok()/bad() do not record verdicts\n' >&2; exit 1; }

if [[ ! -x "$SUT" ]]; then
  printf '  FAIL: SUT not found or not executable at %s\n' "$SUT"
  exit 1
fi

# run_case <label> <want-rc> <want-untaint-count> <state-json> <pull-rc> <untaint-rc> <check-mode> [sut-args...]
# check-mode:
#   untaint_ok | noop | refuse | refuse_no_leak | errored_tfstate | zero_tf_calls
run_case() {
  local label="$1" want_rc="$2" want_untaint="$3" state_json="$4" pull_rc="$5" untaint_rc="$6" mode="$7"
  shift 7
  local d rc=0 untaint_calls total_calls tmp_leftovers
  CASES=$((CASES + 1))
  d="$(mktemp -d "$ROOT/case.XXXXXX")" || { echo "FATAL: mktemp failed" >&2; exit 2; }
  assert_fixture_dir "$d"
  mkdir -p "$d/bin" "$d/work" "$d/tmp"
  printf '%s' "$state_json" > "$d/state.json"

  cat > "$d/bin/terraform" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s %s\n' "${0##*/}" "$*" >> "$STUB_CALLS"
if [[ "${1:-}" == "state" && "${2:-}" == "pull" ]]; then
  if [[ "${STUB_PULL_RC:-0}" -ne 0 ]]; then
    printf 'simulated state pull error\n' >&2
    exit "${STUB_PULL_RC}"
  fi
  cat "$STUB_STATE_FILE"
  exit 0
fi
if [[ "${1:-}" == "untaint" ]]; then
  if [[ "${STUB_CREATE_ERRORED_TFSTATE:-0}" == "1" ]]; then
    printf '{"secret_token":"SENSITIVE_STATE_MARKER"}\n' > errored.tfstate
  fi
  if [[ "${STUB_UNTAINT_RC:-0}" -ne 0 ]]; then
    printf 'simulated untaint error\n' >&2
    exit "${STUB_UNTAINT_RC}"
  fi
  printf 'Resource instance hcloud_primary_ip.git_data_v4 has been successfully untainted.\n'
  exit 0
fi
printf 'unexpected terraform subcommand: %s\n' "$*" >&2
exit 99
EOF
  chmod +x "$d/bin/terraform"

  local create_errored="0"
  if [[ "$mode" == "errored_tfstate" ]]; then
    create_errored="1"
  fi
  local bash_flag="-e"
  if [[ -n "${XFLAG:-}" ]]; then
    bash_flag="$XFLAG"
  fi

  if (
    cd "$d/work" \
      && STUB_CALLS="$d/calls" \
         STUB_STATE_FILE="$d/state.json" \
         STUB_PULL_RC="$pull_rc" \
         STUB_UNTAINT_RC="$untaint_rc" \
         STUB_CREATE_ERRORED_TFSTATE="$create_errored" \
         RUNNER_TEMP="$d/tmp" \
         CI="true" \
         TF_CMD_TIMEOUT_S="10" \
         PATH="$d/bin:$PATH" \
         bash --noprofile --norc "$bash_flag" "$SUT" "$@"
  ) </dev/null >"$d/out" 2>"$d/err"; then
    rc=0
  else
    rc=$?
  fi

  if [[ "$rc" -ne "$want_rc" ]]; then
    bad "$label: rc=$rc, want $want_rc (err=$(tr '\n' ' ' < "$d/err"))"
    return
  fi

  if [[ -f "$d/calls" ]]; then
    untaint_calls="$(grep -c '^terraform untaint -no-color hcloud_primary_ip\.git_data_v4$' "$d/calls" || true)"
    total_calls="$(wc -l < "$d/calls" | tr -d ' ')"
  else
    untaint_calls=0
    total_calls=0
  fi

  if [[ "$untaint_calls" -ne "$want_untaint" ]]; then
    bad "$label: untaint_calls=$untaint_calls, want $want_untaint"
    return
  fi

  tmp_leftovers="$(find "$d/tmp" -mindepth 1 | wc -l | tr -d ' ')"
  if [[ "$tmp_leftovers" -ne 0 ]]; then
    bad "$label: leaked $tmp_leftovers tempfile(s) in RUNNER_TEMP"
    return
  fi

  case "$mode" in
    untaint_ok)
      if ! grep -q '^untaint-git-data-primary-ip: state=tainted_valid id=170018211 ip=5\.222\.97\.125 action=untaint$' "$d/out"; then
        bad "$label: missing action=untaint stdout marker"; return
      fi
      if ! grep -q '^untaint-git-data-primary-ip: state=tainted_valid id=170018211 ip=5\.222\.97\.125 outcome=ok$' "$d/out"; then
        bad "$label: missing outcome=ok stdout marker"; return
      fi
      if grep -q 'SENSITIVE_STATE_MARKER' "$d/out" "$d/err"; then
        bad "$label: leaked raw state JSON to stdout/stderr"; return
      fi
      ;;
    noop)
      if ! grep -q '^untaint-git-data-primary-ip: state=\(absent\|clean\) action=noop$' "$d/out"; then
        bad "$label: missing action=noop stdout marker"; return
      fi
      ;;
    refuse)
      if ! grep -q '^::error::untaint-git-data-primary-ip:' "$d/err"; then
        bad "$label: missing ::error:: stderr marker"; return
      fi
      ;;
    refuse_no_leak)
      if ! grep -q '^::error::untaint-git-data-primary-ip:' "$d/err"; then
        bad "$label: missing ::error:: stderr marker"; return
      fi
      if grep -q 'SENSITIVE_STATE_MARKER' "$d/out" "$d/err"; then
        bad "$label: leaked malformed state fragment to stdout/stderr"; return
      fi
      ;;
    errored_tfstate)
      if [[ -e "$d/work/errored.tfstate" ]]; then
        bad "$label: errored.tfstate was not removed on CI untaint failure"; return
      fi
      if ! grep -q '^::error::untaint-git-data-primary-ip: terraform untaint failed' "$d/err"; then
        bad "$label: missing untaint failure ::error::"; return
      fi
      ;;
    zero_tf_calls)
      if [[ "$total_calls" -ne 0 ]]; then
        bad "$label: expected 0 terraform calls, got $total_calls"; return
      fi
      if ! grep -q '^::error::untaint-git-data-primary-ip:' "$d/err"; then
        bad "$label: missing ::error:: stderr marker"; return
      fi
      ;;
  esac

  ok "$label"
}

VALID_TAINTED_STR_ID='{"version":4,"serial":2978,"resources":[{"mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"status":"tainted","attributes":{"id":"170018211","ip_address":"5.222.97.125","name":"soleur-git-data-ipv4","type":"ipv4","auto_delete":false,"delete_protection":true,"labels":{"soleur-role":"git-data"},"secret_sentinel":"SENSITIVE_STATE_MARKER"}}]}]}'
VALID_TAINTED_INT_ID='{"version":4,"serial":2978,"resources":[{"mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"status":"tainted","attributes":{"id":170018211,"ip_address":"5.222.97.125","name":"soleur-git-data-ipv4","type":"ipv4","auto_delete":false,"delete_protection":true,"labels":{"soleur-role":"git-data"},"secret_sentinel":"SENSITIVE_STATE_MARKER"}}]}]}'
CLEAN_STATE='{"version":4,"serial":2979,"resources":[{"mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"attributes":{"id":"170018211","ip_address":"5.222.97.125","name":"soleur-git-data-ipv4","type":"ipv4","auto_delete":false,"delete_protection":true,"labels":{"soleur-role":"git-data"}}}]}]}'
ABSENT_STATE='{"version":4,"serial":2970,"resources":[{"mode":"managed","type":"hcloud_firewall","name":"other","instances":[{}]}]}'
NON_ROOT_AND_DATA='{"version":4,"serial":2978,"resources":[{"mode":"data","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"status":"tainted","attributes":{"id":"170018211"}}]},{"module":"module.other","mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"status":"tainted","attributes":{"id":"170018211"}}]}]}'

# Cases 1-5: valid untaint, clean no-op, absent no-op, non-canonical integer id, non-root/data ignored
run_case "1: valid tainted state (string id) untaints once and cleans tempfile" 0 1 "$VALID_TAINTED_STR_ID" 0 0 untaint_ok
run_case "2: clean state (status omitted) no-ops with zero untaint calls" 0 0 "$CLEAN_STATE" 0 0 noop
run_case "3: absent resource no-ops with zero untaint calls" 0 0 "$ABSENT_STATE" 0 0 noop
run_case "4: non-canonical integer id 170018211 untaints once" 0 1 "$VALID_TAINTED_INT_ID" 0 0 untaint_ok
run_case "5: data source and child-module siblings ignored when root absent" 0 0 "$NON_ROOT_AND_DATA" 0 0 noop

# Cases 6-13: attribute safety rejections
run_case "6: out-of-range ip_address 999.999.999.999 refuses" 1 0 '{"version":4,"resources":[{"mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"status":"tainted","attributes":{"id":"170018211","ip_address":"999.999.999.999","name":"soleur-git-data-ipv4","type":"ipv4","auto_delete":false,"delete_protection":true,"labels":{"soleur-role":"git-data"}}}]}]}' 0 0 refuse
run_case "7: trailing-newline ip_address refuses (\\A...\\z anchor)" 1 0 '{"version":4,"resources":[{"mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"status":"tainted","attributes":{"id":"170018211","ip_address":"5.222.97.125\n","name":"soleur-git-data-ipv4","type":"ipv4","auto_delete":false,"delete_protection":true,"labels":{"soleur-role":"git-data"}}}]}]}' 0 0 refuse
run_case "8: zero id refuses" 1 0 '{"version":4,"resources":[{"mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"status":"tainted","attributes":{"id":"0","ip_address":"5.222.97.125","name":"soleur-git-data-ipv4","type":"ipv4","auto_delete":false,"delete_protection":true,"labels":{"soleur-role":"git-data"}}}]}]}' 0 0 refuse
run_case "9: trailing-newline id refuses (\\A...\\z anchor)" 1 0 '{"version":4,"resources":[{"mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"status":"tainted","attributes":{"id":"170018211\n","ip_address":"5.222.97.125","name":"soleur-git-data-ipv4","type":"ipv4","auto_delete":false,"delete_protection":true,"labels":{"soleur-role":"git-data"}}}]}]}' 0 0 refuse
run_case "10: wrong resource name refuses" 1 0 '{"version":4,"resources":[{"mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"status":"tainted","attributes":{"id":"170018211","ip_address":"5.222.97.125","name":"wrong-ip","type":"ipv4","auto_delete":false,"delete_protection":true,"labels":{"soleur-role":"git-data"}}}]}]}' 0 0 refuse
run_case "11: auto_delete=true refuses" 1 0 '{"version":4,"resources":[{"mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"status":"tainted","attributes":{"id":"170018211","ip_address":"5.222.97.125","name":"soleur-git-data-ipv4","type":"ipv4","auto_delete":true,"delete_protection":true,"labels":{"soleur-role":"git-data"}}}]}]}' 0 0 refuse
run_case "12: delete_protection=false refuses" 1 0 '{"version":4,"resources":[{"mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"status":"tainted","attributes":{"id":"170018211","ip_address":"5.222.97.125","name":"soleur-git-data-ipv4","type":"ipv4","auto_delete":false,"delete_protection":false,"labels":{"soleur-role":"git-data"}}}]}]}' 0 0 refuse
run_case "13: wrong labels[soleur-role] refuses" 1 0 '{"version":4,"resources":[{"mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"status":"tainted","attributes":{"id":"170018211","ip_address":"5.222.97.125","name":"soleur-git-data-ipv4","type":"ipv4","auto_delete":false,"delete_protection":true,"labels":{"soleur-role":"web"}}}]}]}' 0 0 refuse

# Cases 14-20: corrupt / unexpected state shape rejections
run_case "14: 0-byte state pull refuses" 1 0 '' 0 0 refuse
run_case "15: malformed state JSON refuses with zero state leak on stderr" 1 0 '{"secret":"SENSITIVE_STATE_MARKER",broken' 0 0 refuse_no_leak
run_case "16: non-v4 state version refuses" 1 0 '{"version":3,"resources":[]}' 0 0 refuse
run_case "17: non-string status (status: false) refuses" 1 0 '{"version":4,"resources":[{"mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"status":false,"attributes":{"id":"170018211"}}]}]}' 0 0 refuse
run_case "18: deposed instance refuses" 1 0 '{"version":4,"resources":[{"mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"deposed":"deadbeef","status":"tainted","attributes":{"id":"170018211","ip_address":"5.222.97.125","name":"soleur-git-data-ipv4","type":"ipv4","auto_delete":false,"delete_protection":true,"labels":{"soleur-role":"git-data"}}}]}]}' 0 0 refuse
run_case "19: indexed instance refuses" 1 0 '{"version":4,"resources":[{"mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"index_key":0,"status":"tainted","attributes":{"id":"170018211","ip_address":"5.222.97.125","name":"soleur-git-data-ipv4","type":"ipv4","auto_delete":false,"delete_protection":true,"labels":{"soleur-role":"git-data"}}}]}]}' 0 0 refuse
run_case "20: multi-instance (second follows compliant first) refuses" 1 0 '{"version":4,"resources":[{"mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"status":"tainted","attributes":{"id":"170018211","ip_address":"5.222.97.125","name":"soleur-git-data-ipv4","type":"ipv4","auto_delete":false,"delete_protection":true,"labels":{"soleur-role":"git-data"}}},{"status":"tainted","attributes":{"id":"999999","ip_address":"5.222.97.126","name":"other","type":"ipv4","auto_delete":false,"delete_protection":true,"labels":{"soleur-role":"git-data"}}}]}]}' 0 0 refuse

# Cases 21-24: backend failures, CLI arg refusal, xtrace refusal
run_case "21: terraform state pull failure exits 1 with zero untaint calls" 1 0 "$VALID_TAINTED_STR_ID" 1 0 refuse
run_case "22: terraform untaint failure under CI=true exits 1 and removes errored.tfstate" 1 1 "$VALID_TAINTED_STR_ID" 0 1 errored_tfstate
run_case "23: unexpected positional CLI arg exits 64 with zero terraform calls" 64 0 "$VALID_TAINTED_STR_ID" 0 0 zero_tf_calls foo
XFLAG=-x run_case "24: bash -x xtrace exits 78 with zero terraform calls" 78 0 "$VALID_TAINTED_STR_ID" 0 0 zero_tf_calls

if [[ $((PASS + FAIL)) -ne "$CASES" ]]; then
  printf '[FATAL] accounting conservation failed: PASS(%d) + FAIL(%d) != CASES(%d)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi

UNTAINT_MIN_CASES=24
if [[ "$CASES" -lt "$UNTAINT_MIN_CASES" ]]; then
  printf '[FATAL] anti-vacuity floor: only %d case(s) ran, expected >= %d.\n' "$CASES" "$UNTAINT_MIN_CASES" >&2
  exit 1
fi

echo "=== untaint-git-data-primary-ip: $PASS passed, $FAIL failed ($CASES cases) ==="
[[ "$FAIL" -eq 0 ]]
