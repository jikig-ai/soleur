#!/usr/bin/env bash
# Hermetic unit, behavioral, HCL-parity, static-wiring, and mutation test suite for the
# break-glass full-apply git-data mechanical refusal (#14149, ADR-341 D-9(ii)).
#
# Threat model: accidental regression and CLI/env flag misuse on break-glass full applies
# (raw terraform apply and direct doppler-read.sh tfapply apply are stated ADR-341 residuals).
#
# Covers:
#   Part A — break_glass_git_data_gate (11 protected resources, CTO T2-r) & break_glass_plan_has_changes
#   Part B — apps/web-platform/infra/scripts/break-glass-apply.sh through real scripts/lib/doppler-read.sh tfapply
#   Part C — HCL declaration parity, printed break-glass text parity, & Guard 1 (M1-M5) / Guard 2 (M1-M4) mutations
#
# Stubbing discipline: stubs ONLY `terraform` and `doppler` in a private temp PATH dir
# (never jq, grep, awk, or tf_redact_random_ids) and prefixes all test helpers `_bg_*`.

set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${DIR}/../.." && pwd)"
GATE_LIB="${ROOT}/tests/scripts/lib/break-glass-git-data-gate.sh"
WRAPPER="${ROOT}/apps/web-platform/infra/scripts/break-glass-apply.sh"
APPLY_WF="${ROOT}/.github/workflows/apply-web-platform-infra.yml"
DEPLOY_FIX_WF="${ROOT}/.github/workflows/apply-deploy-pipeline-fix.yml"
DRIFT_WF="${ROOT}/.github/workflows/scheduled-terraform-drift.yml"
BIRTH_RUNBOOK="${ROOT}/knowledge-base/engineering/operations/runbooks/web-host-birth.md"
RECOVERY_RUNBOOK="${ROOT}/knowledge-base/engineering/operations/runbooks/fresh-host-bootstrap-recovery.md"
CUTOVER_RUNBOOK="${ROOT}/knowledge-base/engineering/operations/runbooks/git-data-luks-cutover-5274.md"
RECUT_RUNBOOK="${ROOT}/knowledge-base/engineering/operations/runbooks/registry-luks-recut-6929.md"

TMP="$(mktemp -d)"
trap 'rm -rf -- "$TMP"' EXIT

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

passes=0
fails=0

_bg_pass() {
  passes=$((passes + 1))
  printf '  ok   %s\n' "$1"
}

_bg_fail() {
  fails=$((fails + 1))
  printf '  FAIL %s\n' "$1"
  printf '       rc=%s\n' "${2:-?}"
  printf '       out=%s\n' "${3:-}"
}

# Instrument self-test (ADR-193): verify pass/fail helpers advance their counters.
_bg_self_test() {
  local p0="$passes" f0="$fails"
  _bg_pass "instrument self-test pass probe" >/dev/null
  _bg_fail "instrument self-test fail probe" "1" "probe" >/dev/null
  if [[ "$passes" -ne $((p0 + 1)) || "$fails" -ne $((f0 + 1)) ]]; then
    printf 'FATAL: test instrument counters failed to advance (passes %d->%d, fails %d->%d)\n' \
      "$p0" "$passes" "$f0" "$fails" >&2
    exit 1
  fi
  passes="$p0"
  fails="$f0"
}
_bg_self_test

_bg_mk_plan() {
  local out_file="$1"
  local changes_json="$2"
  local outputs_json="${3:-}"
  assert_fixture_dir "$out_file"
  if [[ -n "$outputs_json" ]]; then
    printf '{"format_version":"1.2","resource_changes":%s,"output_changes":%s}\n' \
      "$changes_json" "$outputs_json" > "$out_file"
  else
    printf '{"format_version":"1.2","resource_changes":%s}\n' "$changes_json" > "$out_file"
  fi
}

_bg_rc_entry() {
  local addr="$1" rtype="$2" rname="$3" actions="$4" extra_change="${5:-}" extra_top="${6:-}"
  local q_addr q_type q_name
  q_addr="$(jq -Rn --arg s "$addr" '$s')"
  local change_obj
  if [[ -n "$extra_change" ]]; then
    change_obj="{\"actions\":${actions},\"before\":{\"user_data\":\"SENTINEL_BEFORE_SECRET_991\"},\"after\":{\"user_data\":\"SENTINEL_AFTER_SECRET_992\"},${extra_change}}"
  else
    change_obj="{\"actions\":${actions},\"before\":{\"user_data\":\"SENTINEL_BEFORE_SECRET_991\"},\"after\":{\"user_data\":\"SENTINEL_AFTER_SECRET_992\"}}"
  fi
  local top_fields="\"address\":${q_addr}"
  if [[ -n "$rtype" ]]; then
    q_type="$(jq -Rn --arg s "$rtype" '$s')"
    top_fields="${top_fields},\"type\":${q_type}"
  fi
  if [[ -n "$rname" ]]; then
    q_name="$(jq -Rn --arg s "$rname" '$s')"
    top_fields="${top_fields},\"name\":${q_name}"
  fi
  if [[ -n "$extra_top" ]]; then
    top_fields="${top_fields},${extra_top}"
  fi
  printf '{%s,"change":%s}' "$top_fields" "$change_obj"
}

_bg_assert_gate() {
  local label="$1" plan_file="$2" want_rc="$3" needle="${4:-}"
  local stdout_file="${TMP}/gate.out" stderr_file="${TMP}/gate.err" rc=0
  (
    # shellcheck source=/dev/null
    source "$GATE_LIB"
    break_glass_git_data_gate "$plan_file"
  ) >"$stdout_file" 2>"$stderr_file" || rc=$?
  local out err combined
  out="$(cat "$stdout_file")"
  err="$(cat "$stderr_file")"
  combined="${out}${err}"
  if [[ "$combined" == *"SENTINEL_BEFORE_SECRET_991"* \
     || "$combined" == *"SENTINEL_AFTER_SECRET_992"* \
     || "$combined" == *"SENTINEL_IMPORT_SECRET_993"* ]]; then
    _bg_fail "${label} (secret sentinel leaked into output)" "$rc" "$combined"
    return
  fi
  if [[ "$want_rc" -eq 0 ]]; then
    if [[ "$rc" -eq 0 && ( -z "$needle" || "$out" == *"$needle"* ) ]]; then
      _bg_pass "$label"
    else
      _bg_fail "${label} (want rc=0 stdout containing '${needle}')" "$rc" "STDOUT=${out} STDERR=${err}"
    fi
  else
    if [[ "$rc" -ne 0 && ( -z "$needle" || "$err" == *"$needle"* ) ]]; then
      _bg_pass "$label"
    else
      _bg_fail "${label} (want rc!=0 stderr containing '${needle}')" "$rc" "STDOUT=${out} STDERR=${err}"
    fi
  fi
}

_bg_assert_has_changes() {
  local label="$1" plan_file="$2" want_rc="$3" needle="${4:-}"
  local out rc=0
  out="$(
    # shellcheck source=/dev/null
    source "$GATE_LIB"
    break_glass_plan_has_changes "$plan_file" 2>&1
  )" || rc=$?
  if [[ "$rc" -eq "$want_rc" && ( -z "$needle" || "$out" == *"$needle"* ) ]]; then
    _bg_pass "$label"
  else
    _bg_fail "${label} (want rc=${want_rc} needle='${needle}')" "$rc" "$out"
  fi
}

# Create stub `terraform` and `doppler` binaries in a dedicated temp bin dir so
# break-glass-apply.sh exercises the real scripts/lib/doppler-read.sh tfapply chain.
_bg_make_stubs() {
  local bin_dir="$1"
  assert_fixture_dir "$bin_dir"
  mkdir -p "$bin_dir"

  cat <<'EOF' > "${bin_dir}/doppler"
#!/usr/bin/env bash
set -uo pipefail
case "${1:-}" in
  secrets)
    shift
    case "${1:-}" in
      --only-names)
        printf 'DOPPLER_NAMES %s\n' "$*" >> "${BG_STUB_LOG:?}"
        printf '{"CF_API_TOKEN_R2":{},"CF_API_TOKEN_R2_SOLEUR":{},"DOPPLER_PROJECT":{},"DOPPLER_CONFIG":{},"DOPPLER_ENVIRONMENT":{}}\n'
        exit 0
        ;;
      get)
        shift
        name="${1:-}"
        printf 'DOPPLER_GET %s\n' "$name" >> "${BG_STUB_LOG:?}"
        printf 'STUB_%s_VAL\n' "$name"
        exit 0
        ;;
    esac
    ;;
  run)
    shift
    proj="" cfg=""
    while [[ $# -gt 0 ]]; do
      case "$1" in
        --) shift; break ;;
        -p) proj="$2"; shift 2 ;;
        -c) cfg="$2"; shift 2 ;;
        --preserve-env) shift ;;
        --name-transformer) shift 2 ;;
        *) shift ;;
      esac
    done
    printf 'DOPPLER_RUN %s/%s\n' "$proj" "$cfg" >> "${BG_STUB_LOG:?}"
    exec "$@"
    ;;
esac
printf 'DOPPLER_UNEXPECTED %s\n' "$*" >> "${BG_STUB_LOG:?}"
exit 97
EOF
  chmod +x "${bin_dir}/doppler"

  cat <<'EOF' > "${bin_dir}/terraform"
#!/usr/bin/env bash
set -uo pipefail
sub="${1:-}"
shift || true
printf 'CALL %s %s\n' "$sub" "$*" >> "${BG_STUB_LOG:?}"
printf 'PWD_%s=%s\n' "$sub" "$PWD" >> "${BG_STUB_LOG:?}"
case "$sub" in
  plan)
    out_file="" has_nocolor=0 has_input_false=0
    for arg in "$@"; do
      case "$arg" in
        -out=*) out_file="${arg#-out=}" ;;
        -no-color) has_nocolor=1 ;;
        -input=false) has_input_false=1 ;;
      esac
    done
    printf 'PLAN_FLAGS nocolor=%d input_false=%d\n' "$has_nocolor" "$has_input_false" >> "${BG_STUB_LOG:?}"
    if [[ -n "${BG_STUB_PLAN_OUT:-}" ]]; then
      printf '%s\n' "$BG_STUB_PLAN_OUT"
    fi
    if [[ -n "$out_file" && "${BG_STUB_PLAN_RC:-0}" -eq 0 ]]; then
      printf '%s\n' "${BG_STUB_PLAN_BYTES:-PLAN_PAYLOAD_TOKEN}" > "$out_file"
      printf 'PLAN_OUT_PATH=%s\n' "$out_file" >> "$BG_STUB_LOG"
      plan_dir="$(dirname "$out_file")"
      printf 'PLAN_DIR_MODE=%s\n' "$(stat -c '%a' "$plan_dir" 2>/dev/null || stat -f '%Lp' "$plan_dir" 2>/dev/null || echo unknown)" >> "$BG_STUB_LOG"
    fi
    exit "${BG_STUB_PLAN_RC:-0}"
    ;;
  show)
    has_json=0 has_nocolor=0 show_plan=""
    for arg in "$@"; do
      case "$arg" in
        -json) has_json=1 ;;
        -no-color) has_nocolor=1 ;;
        -*) ;;
        *) show_plan="$arg" ;;
      esac
    done
    printf 'SHOW_FLAGS json=%d nocolor=%d\n' "$has_json" "$has_nocolor" >> "${BG_STUB_LOG:?}"
    printf 'SHOW_PLAN_PATH=%s\n' "$show_plan" >> "${BG_STUB_LOG:?}"
    if [[ -n "${BG_STUB_SHOW_ERR:-}" ]]; then
      printf '%s\n' "$BG_STUB_SHOW_ERR" >&2
    fi
    if [[ "${BG_STUB_SHOW_RC:-0}" -ne 0 ]]; then
      exit "${BG_STUB_SHOW_RC}"
    fi
    cat "${BG_STUB_PLAN_JSON:?}"
    exit 0
    ;;
  apply)
    has_nocolor=0 has_input_false=0 plan_arg=""
    for arg in "$@"; do
      case "$arg" in
        -no-color) has_nocolor=1 ;;
        -input=false) has_input_false=1 ;;
        -*) ;;
        *) plan_arg="$arg" ;;
      esac
    done
    printf 'APPLY_FLAGS nocolor=%d input_false=%d\n' "$has_nocolor" "$has_input_false" >> "${BG_STUB_LOG:?}"
    if [[ -n "${BG_STUB_APPLY_OUT:-}" ]]; then
      printf '%s\n' "$BG_STUB_APPLY_OUT"
    fi
    if [[ -f "$plan_arg" ]]; then
      printf 'APPLY_PLAN_PATH=%s\n' "$plan_arg" >> "$BG_STUB_LOG"
      printf 'APPLY_PLAN_BYTES=%s\n' "$(cat "$plan_arg")" >> "$BG_STUB_LOG"
      pdir="$(dirname "$plan_arg")"
      if [[ -e "${pdir}/tfplan.json" || -e "${pdir}/show.err" ]]; then
        printf 'APPLY_PLAINTEXT_LEFTOVER=yes\n' >> "$BG_STUB_LOG"
      else
        printf 'APPLY_PLAINTEXT_LEFTOVER=no\n' >> "$BG_STUB_LOG"
      fi
    else
      printf 'APPLY_PLAN_MISSING=%s\n' "$plan_arg" >> "$BG_STUB_LOG"
    fi
    exit "${BG_STUB_APPLY_RC:-0}"
    ;;
  *)
    printf 'UNEXPECTED_SUBCOMMAND=%s\n' "$sub" >> "$BG_STUB_LOG"
    exit 99
    ;;
esac
EOF
  chmod +x "${bin_dir}/terraform"
}

# Reusable clean-env runner for break-glass-apply.sh (scrubs all host TF_LOG*/TF_CLI_ARGS*/CDPATH
# dynamically via compgen -e and isolates TMPDIR per invocation unless overridden via BG_TEST_TMPDIR).
_bg_exec_wrapper() {
  local wrapper_path="$1" workdir="$2" stdin_mode="$3" stdin_data="$4" plan_json="$5" log_file="$6"
  shift 6
  assert_fixture_dir "$log_file"
  local run_tmp="${BG_TEST_TMPDIR:-}"
  local owns_tmp=0
  if [[ -z "$run_tmp" ]]; then
    run_tmp="$(mktemp -d)"
    owns_tmp=1
  fi
  : > "$log_file"
  : > "${log_file}.leftovers"
  local rc=0
  (
    cd "$workdir" || exit 98
    while IFS= read -r _ev; do
      case "$_ev" in
        TF_CLI_ARGS|TF_CLI_ARGS_*|TF_LOG|TF_LOG_*|CDPATH|CLAUDECODE|CLAUDE_CODE_ENTRYPOINT|OPENCODE) unset "$_ev" ;;
      esac
    done < <(compgen -e)
    export PATH="${STUB_BIN}:${PATH}"
    export TMPDIR="$run_tmp"
    export BG_STUB_LOG="$log_file"
    export BG_STUB_PLAN_JSON="$plan_json"
    export BG_STUB_PLAN_BYTES="EXACT_PLAN_BYTES_42"
    export BG_STUB_PLAN_RC="${BG_TEST_PLAN_RC:-0}"
    export BG_STUB_SHOW_RC="${BG_TEST_SHOW_RC:-0}"
    export BG_STUB_APPLY_RC="${BG_TEST_APPLY_RC:-0}"
    export BG_STUB_PLAN_OUT="${BG_TEST_PLAN_OUT:-}"
    export BG_STUB_SHOW_ERR="${BG_TEST_SHOW_ERR:-}"
    export BG_STUB_APPLY_OUT="${BG_TEST_APPLY_OUT:-}"
    local env_cmd=(env)
    if [[ -n "${BG_TEST_EXTRA_ENV_NAME:-}" ]]; then
      env_cmd+=("${BG_TEST_EXTRA_ENV_NAME}=${BG_TEST_EXTRA_ENV_VAL:-}")
    fi
    if [[ -n "${BG_TEST_CDPATH:-}" ]]; then
      env_cmd+=("CDPATH=${BG_TEST_CDPATH}")
    fi
    local bash_opts=()
    if [[ "${BG_TEST_XTRACE:-0}" == "1" ]]; then
      bash_opts+=("-x")
    fi
    case "$stdin_mode" in
      devnull) "${env_cmd[@]}" bash ${bash_opts[@]+"${bash_opts[@]}"} "$wrapper_path" "$@" </dev/null ;;
      raw)     printf '%s' "$stdin_data" | "${env_cmd[@]}" bash ${bash_opts[@]+"${bash_opts[@]}"} "$wrapper_path" "$@" ;;
      pty-eof)
        python3 - "$stdin_data" "${env_cmd[@]}" bash ${bash_opts[@]+"${bash_opts[@]}"} "$wrapper_path" "$@" <<'PY'
import os, pty, select, subprocess, sys, time
argv = sys.argv[2:]
mfd, sfd = pty.openpty()
proc = subprocess.Popen(argv, stdin=sfd, stdout=sfd, stderr=sfd, close_fds=True)
os.close(sfd)
out = bytearray()
sent = False
deadline = time.monotonic() + 20.0
while time.monotonic() < deadline:
    r, _, _ = select.select([mfd], [], [], 0.05)
    if r:
        try:
            chunk = os.read(mfd, 4096)
        except OSError:
            break
        if not chunk:
            break
        out.extend(chunk)
        if not sent and b"Type 'yes':" in out:
            os.write(mfd, b"\x04")
            sent = True
    elif proc.poll() is not None:
        break
os.close(mfd)
rc = proc.wait(timeout=5)
sys.stdout.buffer.write(out)
sys.exit(rc)
PY
        ;;
      *)
        python3 - "$stdin_data" "${env_cmd[@]}" bash ${bash_opts[@]+"${bash_opts[@]}"} "$wrapper_path" "$@" <<'PY'
import os, pty, select, subprocess, sys, time
reply = sys.argv[1]
argv = sys.argv[2:]
mfd, sfd = pty.openpty()
proc = subprocess.Popen(argv, stdin=sfd, stdout=sfd, stderr=sfd, close_fds=True)
os.close(sfd)
out = bytearray()
sent = False
deadline = time.monotonic() + 20.0
while time.monotonic() < deadline:
    r, _, _ = select.select([mfd], [], [], 0.05)
    if r:
        try:
            chunk = os.read(mfd, 4096)
        except OSError:
            break
        if not chunk:
            break
        out.extend(chunk)
        if not sent and b"Type 'yes':" in out:
            os.write(mfd, (reply + "\n").encode("utf-8"))
            sent = True
    elif proc.poll() is not None:
        break
os.close(mfd)
rc = proc.wait(timeout=5)
sys.stdout.buffer.write(out)
sys.exit(rc)
PY
        ;;
    esac
  ) 2>&1 || rc=$?
  if [[ "$owns_tmp" -eq 1 ]]; then
    find "$run_tmp" -mindepth 1 -maxdepth 1 2>/dev/null > "${log_file}.leftovers" || true
    rm -rf -- "$run_tmp"
  fi
  return "$rc"
}

printf '\n=== Part A: break_glass_git_data_gate (11 protected resources) & break_glass_plan_has_changes ===\n'

if [[ -f "$GATE_LIB" && ! -x "$GATE_LIB" && "$(head -n 1 "$GATE_LIB")" == "# shellcheck shell=bash" ]]; then
  _bg_pass "gate library exists, is non-executable (sourced-only), and starts with shellcheck directive"
else
  _bg_fail "gate library missing, executable, or wrong line 1" "1" "$(ls -la "$GATE_LIB" 2>&1 || true)"
fi

# Protected 11-resource table (CTO T2-r)
_protected_specs=(
  "hcloud_server.git_data|hcloud_server|git_data"
  "hcloud_volume.git_data_luks|hcloud_volume|git_data_luks"
  "hcloud_volume_attachment.git_data_luks|hcloud_volume_attachment|git_data_luks"
  "hcloud_primary_ip.git_data_v4|hcloud_primary_ip|git_data_v4"
  "hcloud_server_network.git_data|hcloud_server_network|git_data"
  "hcloud_firewall.git_data|hcloud_firewall|git_data"
  "hcloud_firewall_attachment.git_data|hcloud_firewall_attachment|git_data"
  "random_password.git_data_luks|random_password|git_data_luks"
  "doppler_secret.git_data_luks_key|doppler_secret|git_data_luks_key"
  "doppler_service_token.git_data|doppler_service_token|git_data"
  "doppler_config.git_data_prd|doppler_config|git_data_prd"
)

if [[ -f "$GATE_LIB" ]]; then
  # TS-2: clean plans pass (absent, all 11 no-op/read, non-protected git_data* siblings allowed)
  _p="$TMP/clean-absent.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' 'web' '["create"]')]"
  _bg_assert_gate "TS-2a: unrelated web-2 create with git-data absent passes" "$_p" 0 "PASS"

  _all_noop=""
  for _spec in "${_protected_specs[@]}"; do
    IFS='|' read -r _addr _type _name <<< "$_spec"
    _all_noop+="${_all_noop:+,}$(_bg_rc_entry "$_addr" "$_type" "$_name" '["no-op"]')"
  done
  _p="$TMP/clean-all-11-noop.json"
  _bg_mk_plan "$_p" "[${_all_noop},$(_bg_rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' 'web' '["create"]')]"
  _bg_assert_gate "TS-2b: all 11 protected no-op alongside web-2 create passes" "$_p" 0 "11 protected resources"

  _p="$TMP/clean-nonprotected-siblings.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'betteruptime_heartbeat.git_data_prd' 'betteruptime_heartbeat' 'git_data_prd' '["update"]'),$(_bg_rc_entry 'doppler_secret.git_data_betterstack_logs_token' 'doppler_secret' 'git_data_betterstack_logs_token' '["update"]')]"
  _bg_assert_gate "TS-2c: intentionally excluded git-data Better Stack siblings pass" "$_p" 0 "PASS"

  _p="$TMP/multi-order.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]'),$(_bg_rc_entry 'hcloud_primary_ip.git_data_v4' 'hcloud_primary_ip' 'git_data_v4' '["update"]')]"
  _bg_assert_gate "TS-2d: compliant first protected entry followed by mutating second refuses" "$_p" 1 "hcloud_primary_ip.git_data_v4"

  # TS-1: all 11 protected resources across replace/create/update/delete/forget/mixed/unknown
  _mutating_actions=(
    '["delete","create"]'
    '["create","delete"]'
    '["create"]'
    '["update"]'
    '["delete"]'
    '["forget"]'
    '["no-op","delete"]'
    '["future-verb"]'
  )
  _idx=0
  for _spec in "${_protected_specs[@]}"; do
    IFS='|' read -r _addr _type _name <<< "$_spec"
    for _act in "${_mutating_actions[@]}"; do
      _idx=$((_idx + 1))
      _p="$TMP/ts1-${_idx}.json"
      _bg_mk_plan "$_p" "[$(_bg_rc_entry "$_addr" "$_type" "$_name" "$_act")]"
      _bg_assert_gate "TS-1: ${_addr} ${_act} refuses" "$_p" 1 "$_addr"
    done
  done

  # TS-1 import, moved-in, moved-out, indexed (address-only too), module-prefixed/indexed (address-only too), deposed, control-char sanitization
  _p="$TMP/ts1-import.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_primary_ip.git_data_v4' 'hcloud_primary_ip' 'git_data_v4' '["no-op"]' '"importing":{"id":"SENTINEL_IMPORT_SECRET_993"}')]"
  _bg_assert_gate "TS-1: import on protected resource with actions=[no-op] refuses without leaking importing.id" "$_p" 1 "hcloud_primary_ip.git_data_v4"

  _p="$TMP/ts1-moved-out.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.other' 'hcloud_server' 'other' '["no-op"]' '' '"previous_address":"hcloud_server.git_data"')]"
  _bg_assert_gate "TS-1: moved out of protected resource refuses" "$_p" 1 "hcloud_server.git_data"

  _p="$TMP/ts1-moved-in.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]' '' '"previous_address":"hcloud_server.legacy"')]"
  _bg_assert_gate "TS-1: moved into protected resource refuses" "$_p" 1 "hcloud_server.git_data"

  _p="$TMP/ts1-indexed-addr-only.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_volume.git_data_luks[0]' '' '' '["delete","create"]')]"
  _bg_assert_gate "TS-1: address-only indexed protected resource refuses (startswith arm)" "$_p" 1 "hcloud_volume.git_data_luks[0]"

  _p="$TMP/ts1-module-addr-only.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'module.git_data.hcloud_volume.git_data_luks' '' '' '["update"]')]"
  _bg_assert_gate "TS-1: address-only module-prefixed protected resource refuses (endswith arm)" "$_p" 1 "module.git_data.hcloud_volume.git_data_luks"

  _p="$TMP/ts1-module-indexed-addr-only.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'module.git_data.hcloud_volume.git_data_luks[0]' '' '' '["update"]')]"
  _bg_assert_gate "TS-1: address-only module-indexed protected resource refuses (contains arm)" "$_p" 1 "module.git_data.hcloud_volume.git_data_luks[0]"
  _bg_assert_gate "TS-1: the refusal explains a pending volume update (#14762)" "$_p" 1 "A pending in-place UPDATE of hcloud_volume.git_data_luks"

  _p="$TMP/ts1-deposed.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]'),$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["delete"]' '' '"deposed":"abcd1234"')]"
  _bg_assert_gate "TS-1: deposed delete alongside live no-op refuses" "$_p" 1 "deposed"

  # Control-char sanitization in gate stderr (security-sentinel P3-2)
  _p="$TMP/ts1-ctrl-char.json"
  printf '{"format_version":"1.2","resource_changes":[{"address":"hcloud_server.git_data\\u001b[31m","type":"hcloud_server","name":"git_data","change":{"actions":["delete"]}}]}\n' > "$_p"
  _ctrl_err=""
  _ctrl_rc=0
  _ctrl_err="$(
    # shellcheck source=/dev/null
    source "$GATE_LIB"
    break_glass_git_data_gate "$_p" 2>&1 >/dev/null
  )" || _ctrl_rc=$?
  _esc_byte=$'\033'
  if [[ "$_ctrl_rc" -ne 0 && "$_ctrl_err" == *"hcloud_server.git_data?[31m"* && "$_ctrl_err" != *"${_esc_byte}"* ]]; then
    _bg_pass "TS-1 control-char sanitization: ESC byte stripped from gate ABORT stderr"
  else
    _bg_fail "TS-1 control-char sanitization failed" "$_ctrl_rc" "$_ctrl_err"
  fi

  # TS-1 CPO Condition C1 stderr copy verification
  _p="$TMP/ts1-cpo-copy.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["delete","create"]')]"
  _cpo_err=""
  _cpo_rc=0
  _cpo_err="$(
    # shellcheck source=/dev/null
    source "$GATE_LIB"
    break_glass_git_data_gate "$_p" 2>&1 >/dev/null
  )" || _cpo_rc=$?
  if [[ "$_cpo_rc" -ne 0 \
     && "$_cpo_err" == *"Do NOT bypass this refusal by running raw terraform apply or doppler-read.sh tfapply directly"* \
     && "$_cpo_err" == *"apply_target=git-data-host-replace"* \
     && "$_cpo_err" == *"served_repos=0"* \
     && "$_cpo_err" == *"removed {}"* ]]; then
    _bg_pass "TS-1 CPO C1: ABORT stderr forbids raw/tfapply bypass and differentiates all recovery routes"
  else
    _bg_fail "TS-1 CPO C1: ABORT stderr missing required CPO C1 copy" "$_cpo_rc" "$_cpo_err"
  fi

  # TS-3: fail-closed malformed / unaddressed / boolean-false plan inputs
  _zero_arg_err=""
  _zero_arg_rc=0
  _zero_arg_err="$(
    set -u
    # shellcheck source=/dev/null
    source "$GATE_LIB"
    break_glass_git_data_gate 2>&1
  )" || _zero_arg_rc=$?
  if [[ "$_zero_arg_rc" -ne 0 && "$_zero_arg_err" == *"ABORT"* ]]; then
    _bg_pass "TS-3a: 0 args under set -u fails closed with ABORT"
  else
    _bg_fail "TS-3a: 0 args under set -u did not fail closed" "$_zero_arg_rc" "$_zero_arg_err"
  fi

  _bg_assert_gate "TS-3b: empty path fails closed" "" 1 "ABORT"
  _bg_assert_gate "TS-3c: missing file fails closed" "$TMP/does-not-exist.json" 1 "ABORT"

  printf 'not valid json{{{\n' > "$TMP/bad.json"
  _bg_assert_gate "TS-3d: invalid JSON fails closed" "$TMP/bad.json" 1 "ABORT"

  printf '{"format_version":"1.2","resource_changes":null}\n' > "$TMP/null-rc.json"
  _bg_assert_gate "TS-3e: resource_changes null fails closed" "$TMP/null-rc.json" 1 "ABORT"

  printf '{"format_version":"1.2"}\n' > "$TMP/missing-rc.json"
  _bg_assert_gate "TS-3f: missing resource_changes fails closed" "$TMP/missing-rc.json" 1 "ABORT"

  printf '{"format_version":"1.2","resource_changes":[{"address":"hcloud_server.git_data","change":{"actions":[]}}]}\n' > "$TMP/empty-act.json"
  _bg_assert_gate "TS-3g: empty actions [] fails closed" "$TMP/empty-act.json" 1 "ABORT"

  printf '{"format_version":"1.2","resource_changes":[{"address":"hcloud_server.git_data","change":42}]}\n' > "$TMP/scalar-change.json"
  _bg_assert_gate "TS-3h: scalar .change fails closed" "$TMP/scalar-change.json" 1 "ABORT"

  printf '{"format_version":"1.2","resource_changes":[{"address":"hcloud_server.git_data","change":{"actions":[["delete"]]}}]}\n' > "$TMP/nested-act.json"
  _bg_assert_gate "TS-3i: nested actions [[\"delete\"]] fails closed" "$TMP/nested-act.json" 1 "ABORT"

  printf '{"format_version":"1.2","resource_changes":[{"type":"hcloud_server","name":"web","change":{"actions":["no-op"]}}]}\n' > "$TMP/no-addr.json"
  _bg_assert_gate "TS-3j: missing .address fails closed" "$TMP/no-addr.json" 1 "ABORT"

  printf '{"format_version":"1.2","resource_changes":[{"address":123,"change":{"actions":["no-op"]}}]}\n' > "$TMP/nonstring-addr.json"
  _bg_assert_gate "TS-3k: non-string .address fails closed" "$TMP/nonstring-addr.json" 1 "ABORT"

  printf '{"format_version":"1.2","resource_changes":[{"address":"","change":{"actions":["no-op"]}}]}\n' > "$TMP/empty-addr.json"
  _bg_assert_gate "TS-3k2: empty string .address fails closed" "$TMP/empty-addr.json" 1 "ABORT"

  printf '{"format_version":"1.2","resource_changes":[{"address":"hcloud_server.web","type":false,"name":"web","change":{"actions":["no-op"]}}]}\n' > "$TMP/bool-type.json"
  _bg_assert_gate "TS-3l: boolean false .type fails closed (no jq // null coalescing)" "$TMP/bool-type.json" 1 "ABORT"

  printf '{"format_version":"1.2","resource_changes":[{"address":"hcloud_server.web","type":"hcloud_server","name":false,"change":{"actions":["no-op"]}}]}\n' > "$TMP/bool-name.json"
  _bg_assert_gate "TS-3m: boolean false .name fails closed" "$TMP/bool-name.json" 1 "ABORT"

  printf '{"format_version":"1.2","resource_changes":[{"address":"hcloud_server.web","previous_address":false,"change":{"actions":["no-op"]}}]}\n' > "$TMP/bool-prev.json"
  _bg_assert_gate "TS-3n: boolean false .previous_address fails closed" "$TMP/bool-prev.json" 1 "ABORT"

  printf '{"format_version":"1.2","resource_changes":[{"address":"hcloud_server.git_data","type":"hcloud_server","name":"git_data","change":{"actions":["no-op"],"importing":false}}]}\n' > "$TMP/bool-import.json"
  _bg_assert_gate "TS-3o: boolean false .change.importing fails closed" "$TMP/bool-import.json" 1 "hcloud_server.git_data"

  # CDPATH immunity when sourcing break-glass-git-data-gate.sh
  _cd_rc=0
  (
    export CDPATH="$TMP"
    # shellcheck source=/dev/null
    source "$GATE_LIB"
    break_glass_git_data_gate "$TMP/clean-absent.json" >/dev/null 2>&1
  ) || _cd_rc=$?
  if [[ "$_cd_rc" -eq 0 ]]; then
    _bg_pass "TS-3p: sourcing break-glass-git-data-gate.sh is immune to exported CDPATH"
  else
    _bg_fail "TS-3p: exported CDPATH broke break-glass-git-data-gate.sh" "$_cd_rc" ""
  fi

  # TS-6 unit arms: break_glass_plan_has_changes (including stderr ABORT diagnostic on rc=2)
  _p="$TMP/hc-noop.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]'),$(_bg_rc_entry 'hcloud_volume.git_data_luks' 'hcloud_volume' 'git_data_luks' '["read"]')]"
  _bg_assert_has_changes "TS-6u1: pure no-op/read with absent output_changes returns 1 (none)" "$_p" 1

  _p="$TMP/hc-noop-out.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]')]" '{"ip":{"actions":["no-op"]}}'
  _bg_assert_has_changes "TS-6u2: pure no-op resource and no-op output_changes returns 1 (none)" "$_p" 1

  _p="$TMP/hc-null-out.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]')]" 'null'
  _bg_assert_has_changes "TS-6u3: pure no-op resource and null output_changes returns 1 (none)" "$_p" 1

  _p="$TMP/hc-import-only.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_firewall.web' 'hcloud_firewall' 'web' '["no-op"]' '"importing":{"id":"99"}')]"
  _bg_assert_has_changes "TS-6u4: import-only non-protected resource returns 0 (changes)" "$_p" 0

  _p="$TMP/hc-moved-only.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_firewall.web_new' 'hcloud_firewall' 'web_new' '["no-op"]' '' '"previous_address":"hcloud_firewall.web_old"')]"
  _bg_assert_has_changes "TS-6u5: moved-only non-protected resource returns 0 (changes)" "$_p" 0

  _p="$TMP/hc-out-change.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]')]" '{"ip":{"actions":["update"]}}'
  _bg_assert_has_changes "TS-6u6: mutating output_changes returns 0 (changes)" "$_p" 0

  _p="$TMP/hc-bad-out-arr.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]')]" '[]'
  _bg_assert_has_changes "TS-6u7: array output_changes returns 2 with ABORT diagnostic" "$_p" 2 "ABORT"

  _p="$TMP/hc-bad-out-scalar.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]')]" '42'
  _bg_assert_has_changes "TS-6u8: scalar output_changes returns 2 with ABORT diagnostic" "$_p" 2 "ABORT"

  _p="$TMP/hc-bad-out-entry.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]')]" '{"ip":42}'
  _bg_assert_has_changes "TS-6u9: scalar output_changes entry returns 2 with ABORT diagnostic" "$_p" 2 "ABORT"

  _p="$TMP/hc-bad-out-empty-act.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]')]" '{"ip":{"actions":[]}}'
  _bg_assert_has_changes "TS-6u10: empty output_changes actions returns 2 with ABORT diagnostic" "$_p" 2 "ABORT"
fi

printf '\n=== Part B: apps/web-platform/infra/scripts/break-glass-apply.sh (real doppler-read.sh tfapply chain) ===\n'

STUB_BIN="${TMP}/stub-bin"
_bg_make_stubs "$STUB_BIN"

if [[ -x "$WRAPPER" ]]; then
  _bg_pass "wrapper script exists and is executable"
else
  _bg_fail "wrapper script missing or not executable" "1" "$WRAPPER"
fi

if [[ -x "$WRAPPER" ]]; then
  # TS-4: refusal precedes confirmation and apply across all 11 protected resources + import + moved
  _ts4_cases=(
    "hcloud_server.git_data|hcloud_server|git_data|[\"delete\",\"create\"]||"
    "hcloud_volume.git_data_luks|hcloud_volume|git_data_luks|[\"update\"]||"
    "hcloud_volume_attachment.git_data_luks|hcloud_volume_attachment|git_data_luks|[\"delete\"]||"
    "hcloud_primary_ip.git_data_v4|hcloud_primary_ip|git_data_v4|[\"delete\"]||"
    "hcloud_server_network.git_data|hcloud_server_network|git_data|[\"delete\"]||"
    "hcloud_firewall.git_data|hcloud_firewall|git_data|[\"update\"]||"
    "hcloud_firewall_attachment.git_data|hcloud_firewall_attachment|git_data|[\"delete\"]||"
    "random_password.git_data_luks|random_password|git_data_luks|[\"delete\",\"create\"]||"
    "doppler_secret.git_data_luks_key|doppler_secret|git_data_luks_key|[\"update\"]||"
    "doppler_service_token.git_data|doppler_service_token|git_data|[\"delete\",\"create\"]||"
    "doppler_config.git_data_prd|doppler_config|git_data_prd|[\"delete\"]||"
    "hcloud_primary_ip.git_data_v4|hcloud_primary_ip|git_data_v4|[\"no-op\"]|\"importing\":{\"id\":\"99\"}|"
    "hcloud_server.other|hcloud_server|other|[\"no-op\"]||\"previous_address\":\"hcloud_server.git_data\""
  )
  _t4i=0
  for _c in "${_ts4_cases[@]}"; do
    _t4i=$((_t4i + 1))
    IFS='|' read -r _addr _type _name _act _ec _et <<< "$_c"
    _p="${TMP}/ts4-${_t4i}.json"
    _log="${TMP}/ts4-${_t4i}.log"
    _bg_mk_plan "$_p" "[$(_bg_rc_entry "$_addr" "$_type" "$_name" "$_act" "$_ec" "$_et")]"
    _out=""
    _rc=0
    _out="$(_bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "yes" "$_p" "$_log" -var "image_name=ghcr.io/jikig-ai/soleur-web-platform@sha256:abc")" || _rc=$?
    _log_txt="$(cat "$_log")"
    _leftovers="$(cat "${_log}.leftovers")"
    if [[ "$_rc" -ne 0 && "$_log_txt" == *"CALL plan "* && "$_log_txt" == *"CALL show "* && "$_log_txt" != *"CALL apply"* && "$_out" != *"Enter a value:"* && -z "$_leftovers" ]]; then
      _bg_pass "TS-4.${_t4i}: refusal on ${_addr} ${_act} aborts before prompt/apply and cleans TMPDIR"
    else
      _bg_fail "TS-4.${_t4i}: refusal failed on ${_addr}" "$_rc" "LOG=${_log_txt} LEFTOVERS=${_leftovers} OUT=${_out}"
    fi
  done

  # TS-5: zero-TOCTOU happy path from infra dir, repo root, and symlink — pins doppler-read.sh 3-layer chain,
  # PWD==apps/web-platform/infra, SHOW_PLAN_PATH==PLAN_OUT_PATH==APPLY_PLAN_PATH, flags, 0700 mode, and plaintext cleanup
  _clean_p="${TMP}/ts5-clean.json"
  _bg_mk_plan "$_clean_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]'),$(_bg_rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' 'web' '["create"]')]"
  _link_wrapper="${TMP}/break-glass-link.sh"
  ln -sf "$WRAPPER" "$_link_wrapper"
  for _mode in "infra" "root" "symlink"; do
    _wpath="$WRAPPER"
    _wdir="$ROOT"
    case "$_mode" in
      infra)   _wdir="$ROOT/apps/web-platform/infra" ;;
      root)    _wdir="$ROOT" ;;
      symlink) _wpath="$_link_wrapper"; _wdir="$ROOT" ;;
    esac
    _log="${TMP}/ts5-happy-${_mode}.log"
    _out=""
    _rc=0
    _out="$(_bg_exec_wrapper "$_wpath" "$_wdir" "line" "yes" "$_clean_p" "$_log" -var "image_name=ghcr.io/jikig-ai/soleur-web-platform@sha256:abc")" || _rc=$?
    _plan_path="$(awk -F= '/^PLAN_OUT_PATH=/{print $2; exit}' "$_log")"
    _show_path="$(awk -F= '/^SHOW_PLAN_PATH=/{print $2; exit}' "$_log")"
    _apply_path="$(awk -F= '/^APPLY_PLAN_PATH=/{print $2; exit}' "$_log")"
    _apply_bytes="$(awk -F= '/^APPLY_PLAN_BYTES=/{print $2; exit}' "$_log")"
    _plan_pwd="$(awk -F= '/^PWD_plan=/{print $2; exit}' "$_log")"
    _show_pwd="$(awk -F= '/^PWD_show=/{print $2; exit}' "$_log")"
    _apply_pwd="$(awk -F= '/^PWD_apply=/{print $2; exit}' "$_log")"
    _dir_mode="$(awk -F= '/^PLAN_DIR_MODE=/{print $2; exit}' "$_log")"
    _plain_left="$(awk -F= '/^APPLY_PLAINTEXT_LEFTOVER=/{print $2; exit}' "$_log")"
    _log_txt="$(cat "$_log")"
    _leftovers="$(cat "${_log}.leftovers")"
    if [[ "$_rc" -eq 0 \
       && -n "$_plan_path" \
       && "$_plan_path" == "$_show_path" \
       && "$_plan_path" == "$_apply_path" \
       && "$_apply_bytes" == "EXACT_PLAN_BYTES_42" \
       && "$_plan_pwd" == "$ROOT/apps/web-platform/infra" \
       && "$_show_pwd" == "$ROOT/apps/web-platform/infra" \
       && "$_apply_pwd" == "$ROOT/apps/web-platform/infra" \
       && "$_dir_mode" == "700" \
       && "$_plain_left" == "no" \
       && "$_log_txt" == *"DOPPLER_RUN soleur-r2-account-tokens/prd"* \
       && "$_log_txt" == *"DOPPLER_RUN soleur-infra-privileged/prd"* \
       && "$_log_txt" == *"DOPPLER_RUN soleur/prd_terraform"* \
       && "$_log_txt" == *"PLAN_FLAGS nocolor=1 input_false=1"* \
       && "$_log_txt" == *"SHOW_FLAGS json=1 nocolor=1"* \
       && "$_log_txt" == *"APPLY_FLAGS nocolor=1 input_false=1"* \
       && -z "$_leftovers" ]]; then
      _bg_pass "TS-5 happy path (${_mode}): exact 3-layer doppler-read chain, zero-TOCTOU plan/show/apply, 0700 dir, plaintext scrubbed"
    else
      _bg_fail "TS-5 happy path (${_mode})" "$_rc" "plan=${_plan_path} show=${_show_path} apply=${_apply_path} pwds=${_plan_pwd}|${_show_pwd}|${_apply_pwd} mode=${_dir_mode} plain=${_plain_left} log=${_log_txt} out=${_out}"
    fi
  done

  # TS-5 apply-scoped flag forwarding (-lock=false, -lock-timeout, -parallelism, -compact-warnings)
  _log="${TMP}/ts5-apply-flags.log"
  _out=""
  _rc=0
  _out="$(_bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "yes" "$_clean_p" "$_log" -var "foo=-bar" -lock=false -lock-timeout=30s -parallelism 4 -compact-warnings)" || _rc=$?
  _apply_call="$(awk '/^CALL apply /{print; exit}' "$_log")"
  _plan_call="$(awk '/^CALL plan /{print; exit}' "$_log")"
  if [[ "$_rc" -eq 0 \
     && "$_plan_call" == *"-var foo=-bar"* \
     && "$_apply_call" == *"-lock=false"* \
     && "$_apply_call" == *"-lock-timeout=30s"* \
     && "$_apply_call" == *"-parallelism 4"* \
     && "$_apply_call" == *"-compact-warnings"* \
     && "$_apply_call" != *"-var"* ]]; then
    _bg_pass "TS-5 apply-scoped flags forwarded to terraform apply while plan-only flags stay on plan"
  else
    _bg_fail "TS-5 apply-scoped flag forwarding" "$_rc" "plan=${_plan_call} apply=${_apply_call} out=${_out}"
  fi

  # TS-5 non-zero plan/show/apply error propagation
  _log="${TMP}/ts5-plan-rc.log"
  _out=""
  _rc=0
  _out="$(BG_TEST_PLAN_RC=2 _bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "yes" "$_clean_p" "$_log")" || _rc=$?
  if [[ "$_rc" -eq 2 && "$(cat "$_log")" != *"CALL apply"* ]]; then
    _bg_pass "TS-5 non-zero terraform plan rc=2 propagates without calling apply"
  else
    _bg_fail "TS-5 plan rc=2 propagation" "$_rc" "$_out"
  fi

  _log="${TMP}/ts5-show-rc.log"
  _out=""
  _rc=0
  _out="$(BG_TEST_SHOW_RC=3 _bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "yes" "$_clean_p" "$_log")" || _rc=$?
  if [[ "$_rc" -ne 0 && "$(cat "$_log")" != *"CALL apply"* ]]; then
    _bg_pass "TS-5 non-zero terraform show rc=3 aborts without calling apply"
  else
    _bg_fail "TS-5 show rc=3 abort" "$_rc" "$_out"
  fi

  _log="${TMP}/ts5-apply-rc.log"
  _out=""
  _rc=0
  _out="$(BG_TEST_APPLY_RC=4 _bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "yes" "$_clean_p" "$_log")" || _rc=$?
  if [[ "$_rc" -eq 4 ]]; then
    _bg_pass "TS-5 non-zero terraform apply rc=4 propagates"
  else
    _bg_fail "TS-5 apply rc=4 propagation" "$_rc" "$_out"
  fi

  # TS-5 CDPATH immunity + relative TMPDIR canonicalization + repo-inside TMPDIR refusal
  _log="${TMP}/ts5-cdpath.log"
  _out=""
  _rc=0
  _out="$(BG_TEST_CDPATH="$TMP" _bg_exec_wrapper "scripts/break-glass-apply.sh" "$ROOT/apps/web-platform/infra" "line" "yes" "$_clean_p" "$_log")" || _rc=$?
  if [[ "$_rc" -eq 0 && "$(cat "$_log")" == *"CALL apply"* ]]; then
    _bg_pass "TS-5 CDPATH immunity: relative bash scripts/break-glass-apply.sh succeeds under exported CDPATH"
  else
    _bg_fail "TS-5 CDPATH immunity" "$_rc" "$_out"
  fi

  _rel_parent="${TMP}/bg-rel-parent"
  mkdir -p "${_rel_parent}/reltmp"
  _log="${TMP}/ts5-reltmp.log"
  _out=""
  _rc=0
  _out="$(BG_TEST_TMPDIR="reltmp" _bg_exec_wrapper "$WRAPPER" "$_rel_parent" "line" "yes" "$_clean_p" "$_log")" || _rc=$?
  _rel_left="$(find "${_rel_parent}/reltmp" -mindepth 1 -maxdepth 1 2>/dev/null || true)"
  if [[ "$_rc" -eq 0 && "$(cat "$_log")" == *"CALL apply"* && -z "$_rel_left" ]]; then
    _bg_pass "TS-5 relative TMPDIR canonicalizes before cd INFRA_DIR and cleans up"
  else
    _bg_fail "TS-5 relative TMPDIR" "$_rc" "left=${_rel_left} out=${_out}"
  fi

  _in_repo_tmp="${ROOT}/.soleur/tmp-bg-test-$$"
  mkdir -p "$_in_repo_tmp"
  _log="${TMP}/ts5-inrepo-tmp.log"
  _out=""
  _rc=0
  _out="$(BG_TEST_TMPDIR="$_in_repo_tmp" _bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "yes" "$_clean_p" "$_log")" || _rc=$?
  _in_repo_left="$(find "$_in_repo_tmp" -mindepth 1 -maxdepth 1 2>/dev/null || true)"
  rmdir "$_in_repo_tmp" 2>/dev/null || rm -rf -- "$_in_repo_tmp"
  if [[ "$_rc" -ne 0 && "$_out" == *"refusing TMPDIR inside repository checkout"* && ! -s "$_log" && -z "$_in_repo_left" ]]; then
    _bg_pass "TS-5 TMPDIR inside repo checkout refused before terraform and cleaned up"
  else
    _bg_fail "TS-5 TMPDIR inside repo checkout" "$_rc" "left=${_in_repo_left} out=${_out}"
  fi

  # TS-5 confirmation cancellation matrix (no, empty, YES, yes please, yes without newline, EOF)
  _cancel_inputs=("no" "" "YES" "yes please")
  _ci=0
  for _ans in "${_cancel_inputs[@]}"; do
    _ci=$((_ci + 1))
    _log="${TMP}/ts5-cancel-${_ci}.log"
    _out=""
    _rc=0
    _out="$(_bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "$_ans" "$_clean_p" "$_log")" || _rc=$?
    if [[ "$_rc" -ne 0 && "$(cat "$_log")" != *"CALL apply"* ]]; then
      _bg_pass "TS-5 cancel (${_ans:-<empty>}): exits non-zero and never calls terraform apply"
    else
      _bg_fail "TS-5 cancel (${_ans:-<empty>})" "$_rc" "LOG=$(cat "$_log") OUT=${_out}"
    fi
  done

  for _notty_case in "devnull" "raw"; do
    _log="${TMP}/ts5-notty-${_notty_case}.log"
    _out=""
    _rc=0
    _out="$(_bg_exec_wrapper "$WRAPPER" "$ROOT" "$_notty_case" "yes" "$_clean_p" "$_log")" || _rc=$?
    if [[ "$_rc" -eq 64 && "$_out" == *"SOLEUR_BOOTSTRAP_INPUT_REQUIRED"* && ! -s "$_log" ]]; then
      _bg_pass "TS-5 non-TTY (${_notty_case}): exits 64 (SOLEUR_BOOTSTRAP_INPUT_REQUIRED) with zero doppler/terraform calls"
    else
      _bg_fail "TS-5 non-TTY (${_notty_case})" "$_rc" "LOG=$(cat "$_log") OUT=${_out}"
    fi
  done

  _log="${TMP}/ts5-pty-eof.log"
  _out=""
  _rc=0
  _out="$(_bg_exec_wrapper "$WRAPPER" "$ROOT" "pty-eof" "" "$_clean_p" "$_log")" || _rc=$?
  if [[ "$_rc" -ne 0 && "$(cat "$_log")" != *"CALL apply"* ]]; then
    _bg_pass "TS-5 PTY EOF: exits non-zero and never calls terraform apply"
  else
    _bg_fail "TS-5 PTY EOF" "$_rc" "LOG=$(cat "$_log") OUT=${_out}"
  fi

  _log="${TMP}/ts5-agent-harness.log"
  _out=""
  _rc=0
  _out="$(BG_TEST_EXTRA_ENV_NAME="CLAUDECODE" BG_TEST_EXTRA_ENV_VAL="1" _bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "yes" "$_clean_p" "$_log")" || _rc=$?
  if [[ "$_rc" -eq 64 && "$_out" == *"SOLEUR_BOOTSTRAP_INPUT_REQUIRED"* && ! -s "$_log" ]]; then
    _bg_pass "TS-5 agent harness (CLAUDECODE=1 even on PTY): exits 64 with zero doppler/terraform calls"
  else
    _bg_fail "TS-5 agent harness refusal" "$_rc" "LOG=$(cat "$_log") OUT=${_out}"
  fi

  # TS-6 integration: zero-changes short-circuit and malformed output_changes fail-closed
  _noop_p="${TMP}/ts6-noop.json"
  _bg_mk_plan "$_noop_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]')]"
  _log="${TMP}/ts6-noop.log"
  _out=""
  _rc=0
  _out="$(_bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "" "$_noop_p" "$_log")" || _rc=$?
  if [[ "$_rc" -eq 0 && "$_out" == *"No changes to apply"* && "$(cat "$_log")" != *"CALL apply"* && "$_out" != *"Apply this graded plan"* ]]; then
    _bg_pass "TS-6i1: zero-changes plan short-circuits exit 0 without prompt or apply"
  else
    _bg_fail "TS-6i1: zero-changes short-circuit failed" "$_rc" "OUT=${_out}"
  fi

  _bad_out_p="${TMP}/ts6-bad-out.json"
  _bg_mk_plan "$_bad_out_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]')]" '[]'
  _log="${TMP}/ts6-bad-out.log"
  _out=""
  _rc=0
  _out="$(_bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "yes" "$_bad_out_p" "$_log")" || _rc=$?
  if [[ "$_rc" -ne 0 && "$(cat "$_log")" != *"CALL apply"* ]]; then
    _bg_pass "TS-6i2: malformed output_changes aborts non-zero without apply"
  else
    _bg_fail "TS-6i2: malformed output_changes did not fail closed" "$_rc" "OUT=${_out}"
  fi

  # TS-7: refused CLI flags (with stderr + non-leakage assertion), TF_CLI_ARGS*, xtrace, TF_LOG*, empty TF_LOG, valid flags, -h/--help, 3-stream redaction
  _refused_flag_cases=(
    "-auto-approve"
    "-auto-approve=SECRET_ARG_LEAK_771"
    "--auto-approve"
    "-out=x"
    "-destroy"
    "-chdir=/tmp"
    "-var""-file=inert.tfvars"
    "-input=true"
    "-json"
    "-refresh-only"
    "-detailed-exitcode"
    "-state=x"
    "-backup=x"
    "-no-color=false"
    "--"
    "tfplan"
    "-foo"
    "-var="
    "-var"
  )
  _fi=0
  for _flag in "${_refused_flag_cases[@]}"; do
    _fi=$((_fi + 1))
    _log="${TMP}/ts7-flag-${_fi}.log"
    _out=""
    _rc=0
    _out="$(_bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "yes" "$_clean_p" "$_log" "$_flag")" || _rc=$?
    if [[ "$_rc" -eq 2 && ! -s "$_log" && "$_out" == *"ABORT"* && "$_out" != *"SECRET_ARG_LEAK_771"* ]]; then
      _bg_pass "TS-7 flag refusal (${_flag%%=*}): exits 2 with ABORT and no value leak before terraform"
    else
      _bg_fail "TS-7 flag refusal (${_flag})" "$_rc" "OUT=${_out}"
    fi
  done

  for _mcase in "out-split" "dd-plan" "empty-arg"; do
    _log="${TMP}/ts7-${_mcase}.log"
    _out=""
    _rc=0
    case "$_mcase" in
      out-split) _out="$(_bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "yes" "$_clean_p" "$_log" -out x)" || _rc=$? ;;
      dd-plan)   _out="$(_bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "yes" "$_clean_p" "$_log" -- tfplan)" || _rc=$? ;;
      empty-arg) _out="$(_bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "yes" "$_clean_p" "$_log" "")" || _rc=$? ;;
    esac
    if [[ "$_rc" -eq 2 && ! -s "$_log" && "$_out" == *"ABORT"* ]]; then
      _bg_pass "TS-7 multi-arg refusal (${_mcase}): exits 2 before calling terraform"
    else
      _bg_fail "TS-7 multi-arg refusal (${_mcase})" "$_rc" "OUT=${_out}"
    fi
  done

  # TF_CLI_ARGS* variants (bare, _plan, _apply) -> exit 2 with env name in stderr
  for _tfenv in "TF_CLI_ARGS" "TF_CLI_ARGS_plan" "TF_CLI_ARGS_apply"; do
    _log="${TMP}/ts7-${_tfenv}.log"
    _out=""
    _rc=0
    _out="$(BG_TEST_EXTRA_ENV_NAME="$_tfenv" BG_TEST_EXTRA_ENV_VAL="-destroy" _bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "yes" "$_clean_p" "$_log")" || _rc=$?
    if [[ "$_rc" -eq 2 && ! -s "$_log" && "$_out" == *"${_tfenv}"* ]]; then
      _bg_pass "TS-7 ${_tfenv} refusal: exits 2 naming var before calling terraform"
    else
      _bg_fail "TS-7 ${_tfenv} refusal" "$_rc" "OUT=${_out}"
    fi
  done

  # xtrace, SHELLOPTS=xtrace, TF_LOG, TF_LOG_CORE -> exit 78; empty TF_LOG="" -> allowed
  _log="${TMP}/ts7-bashx.log"
  _out=""
  _rc=0
  _out="$(BG_TEST_XTRACE=1 _bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "yes" "$_clean_p" "$_log")" || _rc=$?
  if [[ "$_rc" -eq 78 && ! -s "$_log" && "$_out" == *"xtrace"* ]]; then
    _bg_pass "TS-7 bash -x: exits 78 before calling terraform"
  else
    _bg_fail "TS-7 bash -x" "$_rc" "OUT=${_out}"
  fi

  for _xenv in "SHELLOPTS:xtrace" "TF_LOG:DEBUG" "TF_LOG_CORE:TRACE"; do
    _k="${_xenv%%:*}"
    _v="${_xenv#*:}"
    _log="${TMP}/ts7-${_k}.log"
    _out=""
    _rc=0
    _out="$(BG_TEST_EXTRA_ENV_NAME="$_k" BG_TEST_EXTRA_ENV_VAL="$_v" _bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "yes" "$_clean_p" "$_log")" || _rc=$?
    if [[ "$_rc" -eq 78 && ! -s "$_log" && ( "$_out" == *"${_k}"* || ( "$_k" == "SHELLOPTS" && "$_out" == *"xtrace"* ) ) ]]; then
      _bg_pass "TS-7 ${_k}=${_v}: exits 78 before calling terraform"
    else
      _bg_fail "TS-7 ${_k}=${_v}" "$_rc" "OUT=${_out}"
    fi
  done

  _log="${TMP}/ts7-empty-tflog.log"
  _out=""
  _rc=0
  _out="$(BG_TEST_EXTRA_ENV_NAME="TF_LOG" BG_TEST_EXTRA_ENV_VAL="" _bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "yes" "$_clean_p" "$_log")" || _rc=$?
  if [[ "$_rc" -eq 0 && "$(cat "$_log")" == *"CALL apply"* ]]; then
    _bg_pass "TS-7 empty TF_LOG='' is accepted (does not false-refuse)"
  else
    _bg_fail "TS-7 empty TF_LOG=''" "$_rc" "OUT=${_out}"
  fi

  for _hflag in "-h" "--help"; do
    _log="${TMP}/ts7-help-${_hflag}.log"
    _out=""
    _rc=0
    _out="$(_bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "" "$_clean_p" "$_log" "$_hflag")" || _rc=$?
    if [[ "$_rc" -eq 0 && "$_out" == *"Usage:"* && ! -s "$_log" ]]; then
      _bg_pass "TS-7 ${_hflag}: prints usage and exits 0 without invoking terraform"
    else
      _bg_fail "TS-7 ${_hflag}" "$_rc" "OUT=${_out}"
    fi
  done

  # Independent 3-stream redaction verification (test-design-reviewer P2-1)
  _log="${TMP}/ts7-redact.log"
  _out=""
  _rc=0
  _out="$(
    BG_TEST_PLAN_OUT="PLAN_STREAM_MARKER random_id.test_plan: Refreshing state... [id=SUPERSECRETPLAN123]" \
    BG_TEST_SHOW_ERR="SHOW_STREAM_MARKER random_id.test_show: Warning [id=SUPERSECRETSHOW456]" \
    BG_TEST_APPLY_OUT="APPLY_STREAM_MARKER random_id.test_apply: Creation complete [id=SUPERSECRETAPPLY789]" \
    _bg_exec_wrapper "$WRAPPER" "$ROOT" "line" "yes" "$_clean_p" "$_log"
  )" || _rc=$?
  if [[ "$_rc" -eq 0 \
     && "$_out" == *"PLAN_STREAM_MARKER random_id.test_plan: Refreshing state... [id=<redacted>]"* \
     && "$_out" == *"SHOW_STREAM_MARKER random_id.test_show: Warning [id=<redacted>]"* \
     && "$_out" == *"APPLY_STREAM_MARKER random_id.test_apply: Creation complete [id=<redacted>]"* \
     && "$_out" != *"SUPERSECRETPLAN123"* \
     && "$_out" != *"SUPERSECRETSHOW456"* \
     && "$_out" != *"SUPERSECRETAPPLY789"* ]]; then
    _bg_pass "TS-7 redaction: all 3 streams (plan, show stderr, apply) independently redacted"
  else
    _bg_fail "TS-7 3-stream redaction" "$_rc" "OUT=${_out}"
  fi
fi

printf '\n=== Part C: HCL parity, static wiring parity & Guard 1 / Guard 2 mutations (TS-8) ===\n'

# Static HCL declaration parity (architecture-strategist P2-2): every resource in protected_pairs
# must resolve to an actual `resource "<type>" "<name>"` declaration in apps/web-platform/infra/.
_hcl_missing=""
for _spec in "${_protected_specs[@]}"; do
  IFS='|' read -r _addr _type _name <<< "$_spec"
  _hcl_pattern="^resource \"${_type}\" \"${_name}\"[[:space:]]*\\{"
  if ! grep -Eq "$_hcl_pattern" \
       "$ROOT/apps/web-platform/infra/git-data.tf" \
       "$ROOT/apps/web-platform/infra/git-data-luks.tf" \
       "$ROOT/apps/web-platform/infra/git-data-primary-ip.tf" \
       "$ROOT/apps/web-platform/infra/network.tf"; then
    _hcl_missing+="${_hcl_missing:+, }${_addr}"
  fi
done
if [[ -z "$_hcl_missing" ]]; then
  _bg_pass "TS-8 HCL parity: all 11 protected resources declare matching resource blocks in git-data*.tf / network.tf"
else
  _bg_fail "TS-8 HCL parity missing declarations" "1" "$_hcl_missing"
fi

_bg_check_apply_wf_wiring() {
  local wf_file="$1"
  local chain_block reg_line luks_line
  chain_block="$(awk '/PINNED-IMAGE CHAIN/,/UNWEDGE \(immediate\)/' "$wf_file")"
  [[ -n "$chain_block" ]] || { echo "missing PINNED-IMAGE CHAIN block"; return 1; }
  [[ "$chain_block" == *"bash apps/web-platform/infra/scripts/break-glass-apply.sh"* ]] || { echo "missing break-glass-apply.sh in PINNED-IMAGE CHAIN"; return 1; }
  if [[ "$chain_block" == *"terraform apply"* ]]; then
    echo "raw terraform apply still present in PINNED-IMAGE CHAIN"
    return 1
  fi
  if [[ "$chain_block" == *"doppler run -p soleur -c prd_terraform --name-transformer tf-var -- bash"* ]]; then
    echo "broken single-loader prd_terraform wrapper still present in PINNED-IMAGE CHAIN"
    return 1
  fi
  [[ "$chain_block" == *"host-image-coherence-preflight.sh"* ]] || { echo "T15 preflight line missing"; return 1; }
  reg_line="$(awk '/hcloud_server\.registry →/' "$wf_file")"
  [[ "$reg_line" == *"break-glass-apply.sh"* ]] || { echo "hcloud_server.registry HALT missing break-glass-apply.sh"; return 1; }
  luks_line="$(awk '/luks_key_touched=1 →/' "$wf_file")"
  [[ "$luks_line" == *"break-glass-apply.sh"* ]] || { echo "registry_luks_recut luks_key_touched=1 missing break-glass-apply.sh"; return 1; }
  return 0
}

_bg_check_deploy_fix_wiring() {
  local wf_file="$1"
  local routing_line
  routing_line="$(awk '/ROUTING — do NOT re-run/' "$wf_file")"
  [[ -n "$routing_line" ]] || { echo "missing ROUTING line"; return 1; }
  [[ "$routing_line" == *"bash apps/web-platform/infra/scripts/break-glass-apply.sh"* ]] || { echo "missing break-glass-apply.sh in ROUTING"; return 1; }
  if [[ "$routing_line" == *"terraform apply"* ]]; then
    echo "raw terraform apply still present in ROUTING"
    return 1
  fi
  return 0
}

_bg_check_drift_wf_wiring() {
  local wf_file="$1"
  local wp_block
  wp_block="$(awk '/MATRIX_DIR" == "apps\/web-platform\/infra"/,/^[[:space:]]*WEB_PLATFORM_STEP$/' "$wf_file")"
  [[ -n "$wp_block" ]] || { echo "missing apps/web-platform/infra branch in scheduled-terraform-drift.yml"; return 1; }
  [[ "$wp_block" == *"bash apps/web-platform/infra/scripts/break-glass-apply.sh"* ]] || { echo "missing break-glass-apply.sh in scheduled-terraform-drift.yml"; return 1; }
  return 0
}

_bg_check_birth_runbook_wiring() {
  local md_file="$1"
  local sec4 sec2
  sec4="$(awk '/^### 4\. Apply with the pin/,/^### 5\./' "$md_file")"
  sec2="$(awk '/^### 2\. Verify image\/apply coherence/,/^### 3\./' "$md_file")"
  [[ -n "$sec4" ]] || { echo "missing section 4"; return 1; }
  [[ "$sec4" == *"bash apps/web-platform/infra/scripts/break-glass-apply.sh"* ]] || { echo "missing break-glass-apply.sh in section 4"; return 1; }
  if [[ "$sec4" == *"terraform apply"* ]]; then
    echo "raw terraform apply still present in section 4"
    return 1
  fi
  if [[ "$sec4" == *"doppler run -p soleur -c prd_terraform"* ]]; then
    echo "broken single-loader prd_terraform still present in section 4"
    return 1
  fi
  [[ "$sec2" == *"host-image-coherence-preflight.sh"* ]] || { echo "T15 section 2 line missing"; return 1; }
  return 0
}

_bg_check_sibling_runbooks() {
  local rec="$1" cut="$2" recut="$3"
  local line_rec
  line_rec="$(awk '/The break-glass PINNED-IMAGE CHAIN/,/the apply this step forbids/' "$rec")"
  [[ "$line_rec" == *"break-glass-apply.sh"* && "$line_rec" != *"terraform apply"* ]] || { echo "fresh-host-bootstrap-recovery.md not updated"; return 1; }
  local line_cut
  line_cut="$(awk '/Untargeted local applies are out of bounds/,/Between merge and O4/' "$cut")"
  [[ "$line_cut" == *"break-glass-apply.sh"* ]] || { echo "git-data-luks-cutover-5274.md not updated"; return 1; }
  local line_recut
  line_recut="$(awk '/luks_key_touched=1/' "$recut")"
  [[ "$line_recut" == *"break-glass-apply.sh"* ]] || { echo "registry-luks-recut-6929.md not updated"; return 1; }
  return 0
}

_w_err=""
if _w_err="$(_bg_check_apply_wf_wiring "$APPLY_WF")"; then
  _bg_pass "TS-8a: apply-web-platform-infra.yml routes all break-glass apply lines through break-glass-apply.sh and preserves T15"
else
  _bg_fail "TS-8a: apply-web-platform-infra.yml wiring" "1" "$_w_err"
fi

if _w_err="$(_bg_check_deploy_fix_wiring "$DEPLOY_FIX_WF")"; then
  _bg_pass "TS-8b: apply-deploy-pipeline-fix.yml ROUTING routes through break-glass-apply.sh with no raw terraform apply"
else
  _bg_fail "TS-8b: apply-deploy-pipeline-fix.yml wiring" "1" "$_w_err"
fi

if _w_err="$(_bg_check_drift_wf_wiring "$DRIFT_WF")"; then
  _bg_pass "TS-8c: scheduled-terraform-drift.yml routes apps/web-platform/infra drift to break-glass-apply.sh"
else
  _bg_fail "TS-8c: scheduled-terraform-drift.yml wiring" "1" "$_w_err"
fi

if _w_err="$(_bg_check_birth_runbook_wiring "$BIRTH_RUNBOOK")"; then
  _bg_pass "TS-8d: web-host-birth.md section 4 routes through break-glass-apply.sh with no raw apply or single-loader and preserves section 2"
else
  _bg_fail "TS-8d: web-host-birth.md wiring" "1" "$_w_err"
fi

if _w_err="$(_bg_check_sibling_runbooks "$RECOVERY_RUNBOOK" "$CUTOVER_RUNBOOK" "$RECUT_RUNBOOK")"; then
  _bg_pass "TS-8e: sibling runbooks (fresh-host-bootstrap-recovery, git-data-luks-cutover, registry-luks-recut) name break-glass-apply.sh"
else
  _bg_fail "TS-8e: sibling runbook wiring" "1" "$_w_err"
fi

# Guard 1 & Guard 2 mutation tests against scratch copies (with cmp -s landing checks)
_bg_run_gate_mutant() {
  local label="$1" mut_file="$2" plan_file="$3" want_real_needle="$4"
  if cmp -s "$GATE_LIB" "$mut_file"; then
    _bg_fail "${label} (mutation failed to land: mutant identical to real gate)" "1" ""
    return
  fi
  local m_rc=0 r_rc=0 r_err=""
  ( # shellcheck source=/dev/null
    source "$mut_file"; break_glass_git_data_gate "$plan_file" >/dev/null 2>&1 ) || m_rc=$?
  r_err="$(
    # shellcheck source=/dev/null
    source "$GATE_LIB"; break_glass_git_data_gate "$plan_file" 2>&1 >/dev/null
  )" || r_rc=$?
  if [[ "$m_rc" -eq 0 && "$r_rc" -ne 0 && "$r_err" == *"$want_real_needle"* ]]; then
    _bg_pass "${label} (killed)"
  else
    _bg_fail "${label} did not discriminate" "mut=${m_rc} real=${r_rc}" "$r_err"
  fi
}

if [[ -f "$GATE_LIB" && -x "$WRAPPER" ]]; then
  cp "$ROOT/tests/scripts/lib/plan-gate-preamble.sh" "${TMP}/plan-gate-preamble.sh"

  # Guard 1 M1: weaken negative predicate to positive list -> forget slips past mutated gate
  _m_gate="${TMP}/m1-gate.sh"
  sed 's/def is_non_mutating:/def is_non_mutating: (.change.actions | any(. == "create" or . == "update" or . == "delete") | not); def _orig_unused:/' "$GATE_LIB" > "$_m_gate"
  _m_p="$TMP/m1-forget.json"
  _bg_mk_plan "$_m_p" "[$(_bg_rc_entry 'hcloud_volume.git_data_luks' 'hcloud_volume' 'git_data_luks' '["forget"]')]"
  _bg_run_gate_mutant "Guard 1 M1: positive-list mutation passes forget while real gate refuses" "$_m_gate" "$_m_p" "hcloud_volume.git_data_luks"

  # Guard 1 M2a: strip plan_gate_assert_readable -> object-typed resource_changes: {} passes classifiable+main jq while real gate refuses via readable preamble
  _m_gate="${TMP}/m2a-gate.sh"
  sed 's/^  plan_gate_assert_readable/# stripped_readable/' "$GATE_LIB" > "$_m_gate"
  _m_p="$TMP/m2a-obj.json"
  printf '{"format_version":"1.2","resource_changes":{}}\n' > "$_m_p"
  _bg_run_gate_mutant "Guard 1 M2a: stripped readable preamble passes object resource_changes while real gate refuses" "$_m_gate" "$_m_p" "resource_changes array"

  # Guard 1 M2b: strip plan_gate_assert_classifiable -> empty actions [] slips past mutated gate
  _m_gate="${TMP}/m2b-gate.sh"
  sed 's/^  plan_gate_assert_classifiable/# stripped_classifiable/' "$GATE_LIB" > "$_m_gate"
  _m_p="$TMP/m2b-empty-act.json"
  printf '{"format_version":"1.2","resource_changes":[{"address":"hcloud_server.web[0]","change":{"actions":[]}}]}\n' > "$_m_p"
  _bg_run_gate_mutant "Guard 1 M2b: stripped classifiable preamble passes actions=[] while real gate refuses" "$_m_gate" "$_m_p" "unclassifiable plan entry"

  # Guard 1 M3: stop at first matching resource -> second mutating protected resource slips past mutated gate
  _m_gate="${TMP}/m3-gate.sh"
  sed 's/\.resource_changes\[\]/[(.resource_changes[0])][]/g' "$GATE_LIB" > "$_m_gate"
  _m_p="$TMP/m3-second.json"
  _bg_mk_plan "$_m_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]'),$(_bg_rc_entry 'hcloud_primary_ip.git_data_v4' 'hcloud_primary_ip' 'git_data_v4' '["update"]')]"
  _bg_run_gate_mutant "Guard 1 M3: first-entry-only mutation misses second protected entry while real gate refuses" "$_m_gate" "$_m_p" "hcloud_primary_ip.git_data_v4"

  # Guard 1 M4: drop .previous_address matcher -> moved-out resource slips past mutated gate
  _m_gate="${TMP}/m4-gate.sh"
  # shellcheck disable=SC2016 # literal jq $r token in sed pattern
  sed 's/or addr_matches((if (\.previous_address | type) == "string" then \.previous_address else "" end); \$r)//g' "$GATE_LIB" > "$_m_gate"
  _m_p="$TMP/m4-moved.json"
  _bg_mk_plan "$_m_p" "[$(_bg_rc_entry 'hcloud_server.other' 'hcloud_server' 'other' '["no-op"]' '' '"previous_address":"hcloud_server.git_data"')]"
  _bg_run_gate_mutant "Guard 1 M4: dropped previous_address matcher misses moved-out resource while real gate refuses" "$_m_gate" "$_m_p" "hcloud_server.git_data"

  # Guard 1 M5: drop random_password.git_data_luks from protected list -> mutating it slips past mutated gate
  _m_gate="${TMP}/m5-gate.sh"
  sed 's/\["random_password", "git_data_luks"\],//g' "$GATE_LIB" > "$_m_gate"
  _m_p="$TMP/m5-passphrase.json"
  _bg_mk_plan "$_m_p" "[$(_bg_rc_entry 'random_password.git_data_luks' 'random_password' 'git_data_luks' '["delete","create"]')]"
  _bg_run_gate_mutant "Guard 1 M5: dropped random_password.git_data_luks misses passphrase rotation while real gate refuses" "$_m_gate" "$_m_p" "random_password.git_data_luks"

  # Guard 2 scratch repo (mirrors layout including scripts/lib/doppler-read.sh & scripts/derive-app-domain-base.sh)
  _m_repo="${TMP}/m-repo"
  _m_wrap_dir="${_m_repo}/apps/web-platform/infra/scripts"
  mkdir -p "$_m_wrap_dir" "${_m_repo}/tests/scripts/lib" "${_m_repo}/scripts/lib" "${_m_repo}/plugins/soleur/scripts/lib"
  cp "$ROOT/apps/web-platform/infra/git-data.tf" "${_m_repo}/apps/web-platform/infra/git-data.tf"
  cp "$ROOT/apps/web-platform/infra/variables.tf" "${_m_repo}/apps/web-platform/infra/variables.tf"
  cp "$ROOT/scripts/lib/doppler-read.sh" "${_m_repo}/scripts/lib/doppler-read.sh"
  cp "$ROOT/scripts/derive-app-domain-base.sh" "${_m_repo}/scripts/derive-app-domain-base.sh"
  cp "$ROOT/plugins/soleur/scripts/lib/operator-script.sh" "${_m_repo}/plugins/soleur/scripts/lib/operator-script.sh"
  cp "$GATE_LIB" "${_m_repo}/tests/scripts/lib/break-glass-git-data-gate.sh"
  cp "$ROOT/tests/scripts/lib/plan-gate-preamble.sh" "${_m_repo}/tests/scripts/lib/plan-gate-preamble.sh"
  cp "$ROOT/tests/scripts/lib/tf-redact-random-ids.sh" "${_m_repo}/tests/scripts/lib/tf-redact-random-ids.sh"

  _m_p="$TMP/g2-vol-del.json"
  _bg_mk_plan "$_m_p" "[$(_bg_rc_entry 'hcloud_volume.git_data_luks' 'hcloud_volume' 'git_data_luks' '["delete"]')]"

  # Guard 2 M1: genuinely reorder gate AFTER apply (before terminal exit 0) and keep PLAN_JSON intact so gate runs post-apply!
  python3 - "$WRAPPER" "${_m_wrap_dir}/break-glass-apply.sh" <<'PY'
import sys
src = open(sys.argv[1]).read()
old_gate = 'if ! break_glass_git_data_gate "$PLAN_JSON"; then\n  exit 1\nfi'
old_rm = 'rm -f -- "$PLAN_JSON" "$SHOW_ERR"'
old_exit = '\nexit 0\n'
assert old_gate in src and old_rm in src and src.endswith(old_exit)
mut = src.replace(old_gate, '# M1 reordered gate after apply', 1)
mut = mut.replace(old_rm, '# M1 kept PLAN_JSON for post-apply gate', 1)
mut = mut[:-len(old_exit)] + '\nbreak_glass_git_data_gate "$PLAN_JSON" || exit 1\nexit 0\n'
open(sys.argv[2], "w").write(mut)
PY
  chmod +x "${_m_wrap_dir}/break-glass-apply.sh"
  _m_log="$TMP/g2-m1.log"
  _m_rc=0
  _bg_exec_wrapper "${_m_wrap_dir}/break-glass-apply.sh" "$_m_repo" "line" "yes" "$_m_p" "$_m_log" >/dev/null || _m_rc=$?
  if [[ "$_m_rc" -ne 0 && "$(cat "$_m_log")" == *"CALL apply"* ]]; then
    _bg_pass "Guard 2 M1: reordered gate-after-apply mutation invokes apply then fails gate (rc!=0) while real wrapper refuses before apply (killed)"
  else
    _bg_fail "Guard 2 M1 mutation did not discriminate" "$_m_rc" "$(cat "$_m_log")"
  fi

  # Guard 2 M2: neutralize gate exit check in wrapper -> reaches apply and exits 0
  # shellcheck disable=SC2016 # literal $PLAN_JSON token in sed pattern
  sed 's/if ! break_glass_git_data_gate "\$PLAN_JSON"; then/if false; then/' "$WRAPPER" > "${_m_wrap_dir}/break-glass-apply.sh"
  chmod +x "${_m_wrap_dir}/break-glass-apply.sh"
  _m_log="$TMP/g2-m2.log"
  _m_rc=0
  _bg_exec_wrapper "${_m_wrap_dir}/break-glass-apply.sh" "$_m_repo" "line" "yes" "$_m_p" "$_m_log" >/dev/null || _m_rc=$?
  if ! cmp -s "$WRAPPER" "${_m_wrap_dir}/break-glass-apply.sh" && [[ "$_m_rc" -eq 0 && "$(cat "$_m_log")" == *"CALL apply"* ]]; then
    _bg_pass "Guard 2 M2: weakened gate-check mutation reaches terraform apply and exits 0 while real wrapper refuses (killed)"
  else
    _bg_fail "Guard 2 M2 mutation did not discriminate" "$_m_rc" "$(cat "$_m_log")"
  fi

  # Guard 2 M3a/M3b/M3c: test raw-`terraform apply` denylist while break-glass-apply.sh stays present!
  _m_wf="${TMP}/m3a-apply.yml"
  python3 - "$APPLY_WF" "$_m_wf" <<'PY'
import sys
src = open(sys.argv[1]).read()
needle = 'bash apps/web-platform/infra/scripts/break-glass-apply.sh -var image_name='
assert needle in src
mut = src.replace(needle, needle + '"$PINNED" || terraform apply -var x=1 # ', 1)
open(sys.argv[2], "w").write(mut)
PY
  _m3_err=""
  if ! _m3_err="$(_bg_check_apply_wf_wiring "$_m_wf")" && [[ "$_m3_err" == *"raw terraform apply"* ]]; then
    _bg_pass "Guard 2 M3a: appended raw terraform apply in apply-web-platform-infra.yml trips raw-apply denylist (killed)"
  else
    _bg_fail "Guard 2 M3a: raw-apply denylist did not fire" "1" "$_m3_err"
  fi

  _m_rb="${TMP}/m3b-birth.md"
  python3 - "$BIRTH_RUNBOOK" "$_m_rb" <<'PY'
import sys
src = open(sys.argv[1]).read()
needle = 'bash apps/web-platform/infra/scripts/break-glass-apply.sh -var image_name="$PINNED"'
assert needle in src
mut = src.replace(needle, needle + '\nterraform apply -var image_name="$PINNED"', 1)
open(sys.argv[2], "w").write(mut)
PY
  if ! _m3_err="$(_bg_check_birth_runbook_wiring "$_m_rb")" && [[ "$_m3_err" == *"raw terraform apply"* ]]; then
    _bg_pass "Guard 2 M3b: appended raw terraform apply in web-host-birth.md trips raw-apply denylist (killed)"
  else
    _bg_fail "Guard 2 M3b: raw-apply denylist did not fire" "1" "$_m3_err"
  fi

  _m_df="${TMP}/m3c-deploy-fix.yml"
  python3 - "$DEPLOY_FIX_WF" "$_m_df" <<'PY'
import sys
src = open(sys.argv[1]).read()
needle = 'bash apps/web-platform/infra/scripts/break-glass-apply.sh'
assert needle in src
mut = src.replace(needle, needle + ' or terraform apply', 1)
open(sys.argv[2], "w").write(mut)
PY
  if ! _m3_err="$(_bg_check_deploy_fix_wiring "$_m_df")" && [[ "$_m3_err" == *"raw terraform apply"* ]]; then
    _bg_pass "Guard 2 M3c: raw terraform apply in apply-deploy-pipeline-fix.yml trips raw-apply denylist (killed)"
  else
    _bg_fail "Guard 2 M3c: raw-apply denylist did not fire" "1" "$_m3_err"
  fi

  # Guard 2 M4: weaken CLI allow-list in wrapper to allow -auto-approve -> mutant invokes terraform
  sed 's/-no-color|--no-color|-concise/-auto-approve|-no-color|--no-color|-concise/' "$WRAPPER" > "${_m_wrap_dir}/break-glass-apply.sh"
  chmod +x "${_m_wrap_dir}/break-glass-apply.sh"
  _m_log="$TMP/g2-m4.log"
  _m_rc=0
  _bg_exec_wrapper "${_m_wrap_dir}/break-glass-apply.sh" "$_m_repo" "line" "yes" "$_clean_p" "$_m_log" -auto-approve >/dev/null || _m_rc=$?
  if ! cmp -s "$WRAPPER" "${_m_wrap_dir}/break-glass-apply.sh" && [[ "$_m_rc" -eq 0 && -s "$_m_log" ]]; then
    _bg_pass "Guard 2 M4: weakened allow-list mutation lets -auto-approve invoke terraform while real wrapper exits 2 (killed)"
  else
    _bg_fail "Guard 2 M4 mutation did not discriminate" "$_m_rc" "$(cat "$_m_log")"
  fi
fi

# Self-contained anti-vacuity assertion floor (ADR-193, guard-vacuity-floor.test.sh).
# Never routes through _bg_pass/_bg_fail so deleting or weakening helpers cannot hide drops.
_ran=$((passes + fails))
if [[ "$_ran" -lt 200 ]]; then
  printf '  FAIL ANTI-VACUITY: only %d assertions ran, floor is 200.\n' "$_ran" >&2
  exit 1
fi
printf '  ok   anti-vacuity floor: %d assertions ran (floor 200)\n' "$_ran"

printf '\n=== %d passed, %d failed ===\n\n' "$passes" "$fails"
[[ "$fails" -eq 0 ]]
