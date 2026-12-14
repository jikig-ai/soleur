#!/usr/bin/env bash
# Unit & mutation suite for apps/web-platform/infra/scripts/untaint-git-data-primary-ip.sh (#14198).
#
# Property under test:
#   The helper calls `terraform untaint -no-color hcloud_primary_ip.git_data_v4` if and only if
#   remote state parses as a single Terraform v4 JSON document whose single root-managed,
#   non-deposed, non-indexed `hcloud_primary_ip.git_data_v4` instance has `status == "tainted"`
#   and valid unassigned `soleur-git-data-ipv4` attributes (`ipv4`, numeric `id`, strict 0-255
#   IPv4 `ip_address`, `auto_delete == false`, `delete_protection == true`, unassigned
#   `assignee_id`/`assignee_type`, `labels["soleur-role"] == "git-data"`).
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

VALID_TAINTED_STR_ID='{"version":4,"serial":2978,"resources":[{"mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"status":"tainted","attributes":{"id":"170018211","ip_address":"5.222.97.125","name":"soleur-git-data-ipv4","type":"ipv4","assignee_id":0,"assignee_type":"unassigned","auto_delete":false,"delete_protection":true,"labels":{"soleur-role":"git-data"},"secret_sentinel":"SENSITIVE_STATE_MARKER"}}]}]}'

mutate_state() {
  jq -c "$1" <<< "$VALID_TAINTED_STR_ID"
}

# run_case <label> <want-rc> <want-untaint-count> <state-json> <pull-rc> <untaint-rc> <mode> <want-msg> [sut-args...]
# mode: untaint_ok | noop | refuse | refuse_no_leak | errored_tfstate | errored_symlink | errored_non_ci | zero_tf_calls
run_case() {
  local label="$1" want_rc="$2" want_untaint="$3" state_json="$4" pull_rc="$5" untaint_rc="$6" mode="$7" want_msg="$8"
  shift 8
  local d rc=0 untaint_calls exact_untaint_calls total_calls tmp_leftovers
  CASES=$((CASES + 1))
  d="$(mktemp -d "$ROOT/case.XXXXXX")" || { echo "FATAL: mktemp failed" >&2; exit 2; }
  assert_fixture_dir "$d"
  mkdir -p "$d/bin" "$d/work" "$d/tmp"
  printf '%s' "$state_json" > "$d/state.json"

  cat > "$d/bin/terraform" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s %s\n' "${0##*/}" "$*" >> "$STUB_CALLS"
if [[ $# -eq 2 && "$1" == "state" && "$2" == "pull" ]]; then
  if [[ "${STUB_PULL_RC:-0}" -ne 0 ]]; then
    printf 'simulated state pull error\n' >&2
    exit "${STUB_PULL_RC}"
  fi
  cat "$STUB_STATE_FILE"
  exit 0
fi
if [[ $# -eq 3 && "$1" == "untaint" && "$2" == "-no-color" && "$3" == "hcloud_primary_ip.git_data_v4" ]]; then
  if [[ "${STUB_CREATE_ERRORED_TFSTATE:-0}" == "1" ]]; then
    printf '{"secret_token":"SENSITIVE_STATE_MARKER"}\n' > errored.tfstate
  elif [[ "${STUB_CREATE_ERRORED_TFSTATE:-0}" == "symlink" ]]; then
    printf 'target\n' > "$STUB_LINK_TARGET"
    ln -s "$STUB_LINK_TARGET" errored.tfstate
  fi
  if [[ "${STUB_UNTAINT_RC:-0}" -ne 0 ]]; then
    printf 'simulated untaint error\n' >&2
    exit "${STUB_UNTAINT_RC}"
  fi
  printf 'Resource instance hcloud_primary_ip.git_data_v4 has been successfully untainted.\n'
  exit 0
fi
printf 'unexpected terraform invocation (%d args): %s\n' "$#" "$*" >&2
exit 64
EOF
  chmod +x "$d/bin/terraform"

  local create_errored="0"
  local ci_val="${CASE_CI-true}"
  local timeout_val="${CASE_TIMEOUT_S-10}"
  case "$mode" in
    errored_tfstate|errored_non_ci) create_errored="1" ;;
    errored_symlink) create_errored="symlink" ;;
  esac
  if [[ "$mode" == "errored_non_ci" ]]; then
    ci_val=""
  fi
  local bash_flag="-e"
  if [[ -n "${XFLAG:-}" ]]; then
    bash_flag="$XFLAG"
  fi

  if (
    cd "$d/work" \
      && STUB_CALLS="$d/calls" \
         STUB_STATE_FILE="$d/state.json" \
         STUB_LINK_TARGET="$d/symlink-target" \
         STUB_PULL_RC="$pull_rc" \
         STUB_UNTAINT_RC="$untaint_rc" \
         STUB_CREATE_ERRORED_TFSTATE="$create_errored" \
         RUNNER_TEMP="$d/tmp" \
         CI="$ci_val" \
         TF_CMD_TIMEOUT_S="$timeout_val" \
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
    untaint_calls="$(grep -c '^terraform untaint' "$d/calls" || true)"
    exact_untaint_calls="$(grep -c '^terraform untaint -no-color hcloud_primary_ip\.git_data_v4$' "$d/calls" || true)"
    total_calls="$(wc -l < "$d/calls" | tr -d ' ')"
  else
    untaint_calls=0
    exact_untaint_calls=0
    total_calls=0
  fi

  if [[ "$untaint_calls" -ne "$want_untaint" || "$exact_untaint_calls" -ne "$want_untaint" ]]; then
    bad "$label: untaint_calls=$untaint_calls exact=$exact_untaint_calls, want $want_untaint"
    return
  fi

  tmp_leftovers="$(find "$d/tmp" -mindepth 1 | wc -l | tr -d ' ')"
  if [[ "$tmp_leftovers" -ne 0 ]]; then
    bad "$label: leaked $tmp_leftovers tempfile(s) in RUNNER_TEMP"
    return
  fi

  case "$mode" in
    untaint_ok)
      if ! grep -Fq "untaint-git-data-primary-ip: state=tainted_valid ${want_msg} action=untaint" "$d/out"; then
        bad "$label: missing action=untaint (${want_msg}) on stdout"; return
      fi
      if ! grep -Fq "untaint-git-data-primary-ip: state=tainted_valid ${want_msg} outcome=ok" "$d/out"; then
        bad "$label: missing outcome=ok (${want_msg}) on stdout"; return
      fi
      if grep -q 'SENSITIVE_STATE_MARKER' "$d/out" "$d/err"; then
        bad "$label: leaked raw state JSON to stdout/stderr"; return
      fi
      ;;
    noop)
      if ! grep -Fq "untaint-git-data-primary-ip: ${want_msg}" "$d/out"; then
        bad "$label: missing '${want_msg}' on stdout (got: $(cat "$d/out"))"; return
      fi
      ;;
    refuse)
      if ! grep -Fq "$want_msg" "$d/err"; then
        bad "$label: missing '${want_msg}' on stderr (got: $(cat "$d/err"))"; return
      fi
      ;;
    refuse_no_leak)
      if ! grep -Fq "$want_msg" "$d/err"; then
        bad "$label: missing '${want_msg}' on stderr"; return
      fi
      if grep -q 'SENSITIVE_STATE_MARKER' "$d/out" "$d/err"; then
        bad "$label: leaked malformed state fragment to stdout/stderr"; return
      fi
      ;;
    errored_tfstate)
      if [[ -e "$d/work/errored.tfstate" ]]; then
        bad "$label: errored.tfstate was not removed on CI untaint failure"; return
      fi
      if ! grep -Fq "$want_msg" "$d/err"; then
        bad "$label: missing '${want_msg}' on stderr"; return
      fi
      ;;
    errored_symlink)
      if [[ ! -L "$d/work/errored.tfstate" ]]; then
        bad "$label: symlink errored.tfstate must not be unlinked"; return
      fi
      if ! grep -Fq "$want_msg" "$d/err"; then
        bad "$label: missing '${want_msg}' on stderr"; return
      fi
      ;;
    errored_non_ci)
      if [[ ! -f "$d/work/errored.tfstate" ]]; then
        bad "$label: regular errored.tfstate must be preserved when CI is unset"; return
      fi
      if ! grep -Fq "$want_msg" "$d/err"; then
        bad "$label: missing '${want_msg}' on stderr"; return
      fi
      ;;
    zero_tf_calls)
      if [[ "$total_calls" -ne 0 ]]; then
        bad "$label: expected 0 terraform calls, got $total_calls"; return
      fi
      if ! grep -Fq "$want_msg" "$d/err"; then
        bad "$label: missing '${want_msg}' on stderr"; return
      fi
      ;;
  esac

  ok "$label"
}

CLEAN_STATE='{"version":4,"serial":2979,"resources":[{"mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"attributes":{"id":"170018211","ip_address":"5.222.97.125","name":"soleur-git-data-ipv4","type":"ipv4","auto_delete":false,"delete_protection":true,"labels":{"soleur-role":"git-data"}}}]}]}'
ABSENT_STATE='{"version":4,"serial":2970,"resources":[{"mode":"managed","type":"hcloud_firewall","name":"other","instances":[{}]}]}'
NON_ROOT_AND_DATA='{"version":4,"serial":2978,"resources":[{"mode":"data","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"status":"tainted","attributes":{"id":"170018211"}}]},{"module":"module.other","mode":"managed","type":"hcloud_primary_ip","name":"git_data_v4","instances":[{"status":"tainted","attributes":{"id":"170018211"}}]}]}'

# Cases 1-6: valid untaint, clean no-op, absent no-op, integer id, alternate id/ip, non-root/data ignored
run_case "1: valid tainted state (string id) untaints once and cleans tempfile" 0 1 "$VALID_TAINTED_STR_ID" 0 0 untaint_ok "id=170018211 ip=5.222.97.125"
run_case "2: clean state (status omitted) no-ops as state=clean" 0 0 "$CLEAN_STATE" 0 0 noop "state=clean action=noop"
run_case "3: absent resource no-ops as state=absent" 0 0 "$ABSENT_STATE" 0 0 noop "state=absent action=noop"
run_case "4: non-canonical integer id 170018211 untaints once" 0 1 "$(mutate_state '.resources[0].instances[0].attributes.id = 170018211')" 0 0 untaint_ok "id=170018211 ip=5.222.97.125"
run_case "5: alternate valid id/ip logs matching id and ip" 0 1 "$(mutate_state '.resources[0].instances[0].attributes |= (.id = "998877" | .ip_address = "10.20.30.40" | .assignee_id = null | .assignee_type = null)')" 0 0 untaint_ok "id=998877 ip=10.20.30.40"
run_case "6: data source and child-module siblings ignored when root absent" 0 0 "$NON_ROOT_AND_DATA" 0 0 noop "state=absent action=noop"

# Cases 7-17: attribute & unassigned-IP safety rejections
run_case "7: out-of-range ip_address 999.999.999.999 refuses" 1 0 "$(mutate_state '.resources[0].instances[0].attributes.ip_address = "999.999.999.999"')" 0 0 refuse "verdict=tainted_invalid_attrs"
run_case "8: trailing-newline ip_address refuses (\\A...\\z anchor)" 1 0 "$(mutate_state '.resources[0].instances[0].attributes.ip_address = "5.222.97.125\n"')" 0 0 refuse "verdict=tainted_invalid_attrs"
run_case "9: zero id refuses" 1 0 "$(mutate_state '.resources[0].instances[0].attributes.id = "0"')" 0 0 refuse "verdict=tainted_invalid_attrs"
run_case "10: trailing-newline id refuses (\\A...\\z anchor)" 1 0 "$(mutate_state '.resources[0].instances[0].attributes.id = "170018211\n"')" 0 0 refuse "verdict=tainted_invalid_attrs"
run_case "11: wrong resource name refuses" 1 0 "$(mutate_state '.resources[0].instances[0].attributes.name = "wrong-ip"')" 0 0 refuse "verdict=tainted_invalid_attrs"
run_case "12: wrong type ipv6 refuses" 1 0 "$(mutate_state '.resources[0].instances[0].attributes.type = "ipv6"')" 0 0 refuse "verdict=tainted_invalid_attrs"
run_case "13: auto_delete=true refuses" 1 0 "$(mutate_state '.resources[0].instances[0].attributes.auto_delete = true')" 0 0 refuse "verdict=tainted_invalid_attrs"
run_case "14: delete_protection=false refuses" 1 0 "$(mutate_state '.resources[0].instances[0].attributes.delete_protection = false')" 0 0 refuse "verdict=tainted_invalid_attrs"
run_case "15: wrong labels[soleur-role] refuses" 1 0 "$(mutate_state '.resources[0].instances[0].attributes.labels["soleur-role"] = "web"')" 0 0 refuse "verdict=tainted_invalid_attrs"
run_case "16: attached primary IP (assignee_type=server, assignee_id=12345) refuses" 1 0 "$(mutate_state '.resources[0].instances[0].attributes |= (.assignee_type = "server" | .assignee_id = 12345)')" 0 0 refuse "verdict=tainted_invalid_attrs"
run_case "17: non-zero assignee_id with unassigned type refuses" 1 0 "$(mutate_state '.resources[0].instances[0].attributes.assignee_id = 12345')" 0 0 refuse "verdict=tainted_invalid_attrs"

# Cases 18-28: corrupt / unexpected state shape rejections
run_case "18: 0-byte state pull refuses" 1 0 '' 0 0 refuse "terraform state pull returned empty output"
run_case "19: malformed state JSON refuses with zero state leak on stderr" 1 0 '{"secret":"SENSITIVE_STATE_MARKER",broken' 0 0 refuse_no_leak "failed to parse state JSON"
run_case "20: multi-document JSON stream refuses" 1 0 "${VALID_TAINTED_STR_ID}"$'\n''{"version":4,"resources":[]}' 0 0 refuse "verdict=invalid_state"
run_case "21: non-v4 state version refuses" 1 0 '{"version":3,"resources":[]}' 0 0 refuse "verdict=invalid_state"
run_case "22: non-string status (status: false) refuses" 1 0 "$(mutate_state '.resources[0].instances[0].status = false')" 0 0 refuse "verdict=bad_status"
run_case "23: unknown status string refuses" 1 0 "$(mutate_state '.resources[0].instances[0].status = "other"')" 0 0 refuse "verdict=bad_status"
run_case "24: empty status string refuses" 1 0 "$(mutate_state '.resources[0].instances[0].status = ""')" 0 0 refuse "verdict=bad_status"
run_case "25: deposed instance refuses" 1 0 "$(mutate_state '.resources[0].instances[0].deposed = "deadbeef"')" 0 0 refuse "verdict=deposed"
run_case "26: indexed instance refuses" 1 0 "$(mutate_state '.resources[0].instances[0].index_key = 0')" 0 0 refuse "verdict=indexed"
run_case "27: multi-instance (second follows compliant first) refuses" 1 0 "$(mutate_state '.resources[0].instances += [{"status":"tainted","attributes":{"id":"999999","ip_address":"5.222.97.126","name":"other","type":"ipv4","auto_delete":false,"delete_protection":true,"labels":{"soleur-role":"git-data"}}}]')" 0 0 refuse "verdict=multi_instance"
run_case "28: duplicate root resource blocks refuses" 1 0 "$(mutate_state '.resources += [.resources[0]]')" 0 0 refuse "verdict=multi_resource"

# Cases 29-35: backend failures, errored.tfstate edge cases, CLI/env/xtrace hardening
run_case "29: terraform state pull failure exits 1 with zero untaint calls" 1 0 "$VALID_TAINTED_STR_ID" 1 0 refuse "terraform state pull failed (exit 1)"
run_case "30: terraform untaint failure under CI=true exits 1 and removes errored.tfstate" 1 1 "$VALID_TAINTED_STR_ID" 0 1 errored_tfstate "terraform untaint failed (exit 1)"
run_case "31: symlink errored.tfstate is never unlinked on CI untaint failure" 1 1 "$VALID_TAINTED_STR_ID" 0 1 errored_symlink "terraform untaint failed (exit 1)"
run_case "32: regular errored.tfstate preserved when CI is unset" 1 1 "$VALID_TAINTED_STR_ID" 0 1 errored_non_ci "terraform untaint failed (exit 1)"
CASE_TIMEOUT_S=abc run_case "33: invalid TF_CMD_TIMEOUT_S exits 1 with zero terraform calls" 1 0 "$VALID_TAINTED_STR_ID" 0 0 zero_tf_calls "invalid TF_CMD_TIMEOUT_S"
run_case "34: unexpected positional CLI arg exits 64 with zero terraform calls" 64 0 "$VALID_TAINTED_STR_ID" 0 0 zero_tf_calls "unexpected arguments" foo
XFLAG=-x run_case "35: bash -x xtrace exits 78 with zero terraform calls" 78 0 "$VALID_TAINTED_STR_ID" 0 0 zero_tf_calls "xtrace refused"

if [[ $((PASS + FAIL)) -ne "$CASES" ]]; then
  printf '[FATAL] accounting conservation failed: PASS(%d) + FAIL(%d) != CASES(%d)\n' "$PASS" "$FAIL" "$CASES" >&2
  exit 1
fi

UNTAINT_MIN_CASES=35
if [[ "$CASES" -lt "$UNTAINT_MIN_CASES" ]]; then
  printf '[FATAL] anti-vacuity floor: only %d case(s) ran, expected >= %d.\n' "$CASES" "$UNTAINT_MIN_CASES" >&2
  exit 1
fi

echo "=== untaint-git-data-primary-ip: $PASS passed, $FAIL failed ($CASES cases) ==="
[[ "$FAIL" -eq 0 ]]
