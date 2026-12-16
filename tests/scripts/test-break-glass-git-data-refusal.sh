#!/usr/bin/env bash
# Hermetic unit, behavioral, static-wiring, and mutation test suite for the
# break-glass full-apply git-data mechanical refusal (#14149, ADR-341 D-9(ii)).
#
# Covers:
#   Part A — break_glass_git_data_gate & break_glass_plan_has_changes (TS-1, TS-2, TS-3, TS-6)
#   Part B — apps/web-platform/infra/scripts/break-glass-apply.sh (TS-4, TS-5, TS-6, TS-7)
#   Part C — Printed break-glass text parity + Guard 1 (M1-M5) & Guard 2 (M1-M4) mutations (TS-8)
#
# Stubbing discipline: stubs ONLY `terraform` in a private temp PATH dir (never jq, grep,
# awk, doppler, or tf_redact_random_ids) and prefixes all test helpers `_bg_*`.

set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${DIR}/../.." && pwd)"
GATE_LIB="${ROOT}/tests/scripts/lib/break-glass-git-data-gate.sh"
WRAPPER="${ROOT}/apps/web-platform/infra/scripts/break-glass-apply.sh"
APPLY_WF="${ROOT}/.github/workflows/apply-web-platform-infra.yml"
DEPLOY_FIX_WF="${ROOT}/.github/workflows/apply-deploy-pipeline-fix.yml"
BIRTH_RUNBOOK="${ROOT}/knowledge-base/engineering/operations/runbooks/web-host-birth.md"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/test-break-glass-git-data-refusal.XXXXXXXX")"
trap 'rm -rf -- "$TMP"' EXIT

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
  if [[ -n "$outputs_json" ]]; then
    printf '{"format_version":"1.2","resource_changes":%s,"output_changes":%s}\n' \
      "$changes_json" "$outputs_json" > "$out_file"
  else
    printf '{"format_version":"1.2","resource_changes":%s}\n' "$changes_json" > "$out_file"
  fi
}

_bg_rc_entry() {
  local addr="$1" rtype="$2" rname="$3" actions="$4" extra_change="${5:-}" extra_top="${6:-}"
  local esc_addr="${addr//\"/\\\"}" esc_type="${rtype//\"/\\\"}" esc_name="${rname//\"/\\\"}"
  local change_obj
  if [[ -n "$extra_change" ]]; then
    change_obj="{\"actions\":${actions},\"before\":{\"user_data\":\"SENTINEL_BEFORE_SECRET_991\"},\"after\":{\"user_data\":\"SENTINEL_AFTER_SECRET_992\"},${extra_change}}"
  else
    change_obj="{\"actions\":${actions},\"before\":{\"user_data\":\"SENTINEL_BEFORE_SECRET_991\"},\"after\":{\"user_data\":\"SENTINEL_AFTER_SECRET_992\"}}"
  fi
  local top_fields="\"address\":\"${esc_addr}\""
  if [[ -n "$rtype" ]]; then
    top_fields="${top_fields},\"type\":\"${esc_type}\""
  fi
  if [[ -n "$rname" ]]; then
    top_fields="${top_fields},\"name\":\"${esc_name}\""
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
  local label="$1" plan_file="$2" want_rc="$3"
  local out rc=0
  out="$(
    # shellcheck source=/dev/null
    source "$GATE_LIB"
    break_glass_plan_has_changes "$plan_file" 2>&1
  )" || rc=$?
  if [[ "$rc" -eq "$want_rc" ]]; then
    _bg_pass "$label"
  else
    _bg_fail "${label} (want rc=${want_rc})" "$rc" "$out"
  fi
}

# Create a stub `terraform` in a dedicated temp bin dir.
# Stub env vars:
#   BG_STUB_LOG         path to record every terraform invocation
#   BG_STUB_PLAN_JSON   path to JSON emitted by `terraform show -json`
#   BG_STUB_PLAN_BYTES  exact token written into `-out=<file>` by `terraform plan`
#   BG_STUB_PLAN_RC     exit code for `terraform plan` (default 0)
#   BG_STUB_SHOW_RC     exit code for `terraform show` (default 0)
#   BG_STUB_APPLY_RC    exit code for `terraform apply` (default 0)
#   BG_STUB_PLAN_OUT    optional extra stdout from `terraform plan`
#   BG_STUB_SHOW_ERR    optional stderr from `terraform show`
#   BG_STUB_APPLY_OUT   optional extra stdout from `terraform apply`
_bg_make_tf_stub() {
  local bin_dir="$1"
  mkdir -p "$bin_dir"
  cat <<'EOF' > "${bin_dir}/terraform"
#!/usr/bin/env bash
set -uo pipefail
sub="${1:-}"
shift || true
printf 'CALL %s %s\n' "$sub" "$*" >> "${BG_STUB_LOG:?}"
case "$sub" in
  plan)
    out_file=""
    for arg in "$@"; do
      case "$arg" in
        -out=*) out_file="${arg#-out=}" ;;
      esac
    done
    if [[ -n "${BG_STUB_PLAN_OUT:-}" ]]; then
      printf '%s\n' "$BG_STUB_PLAN_OUT"
    fi
    if [[ -n "$out_file" && "${BG_STUB_PLAN_RC:-0}" -eq 0 ]]; then
      printf '%s\n' "${BG_STUB_PLAN_BYTES:-PLAN_PAYLOAD_TOKEN}" > "$out_file"
      printf 'PLAN_OUT_PATH=%s\n' "$out_file" >> "$BG_STUB_LOG"
    fi
    exit "${BG_STUB_PLAN_RC:-0}"
    ;;
  show)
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
    plan_arg=""
    for arg in "$@"; do
      plan_arg="$arg"
    done
    if [[ -n "${BG_STUB_APPLY_OUT:-}" ]]; then
      printf '%s\n' "$BG_STUB_APPLY_OUT"
    fi
    if [[ -f "$plan_arg" ]]; then
      printf 'APPLY_PLAN_PATH=%s\n' "$plan_arg" >> "$BG_STUB_LOG"
      printf 'APPLY_PLAN_BYTES=%s\n' "$(cat "$plan_arg")" >> "$BG_STUB_LOG"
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

printf '\n=== Part A: break_glass_git_data_gate & break_glass_plan_has_changes ===\n'

# Pre-check gate file exists and is sourced-only (0644, no shebang)
if [[ -f "$GATE_LIB" && ! -x "$GATE_LIB" && "$(head -n 1 "$GATE_LIB")" == "# shellcheck shell=bash" ]]; then
  _bg_pass "gate library exists, is non-executable (sourced-only), and starts with shellcheck directive"
else
  _bg_fail "gate library missing, executable, or wrong line 1" "1" "$(ls -la "$GATE_LIB" 2>&1 || true)"
fi

if [[ -f "$GATE_LIB" ]]; then
  # TS-2: clean plans pass
  _p="$TMP/clean-absent.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' 'web' '["create"]')]"
  _bg_assert_gate "TS-2a: unrelated web-2 create with git-data absent passes" "$_p" 0 "PASS"

  _p="$TMP/clean-noop-read.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]'),$(_bg_rc_entry 'hcloud_volume.git_data_luks' 'hcloud_volume' 'git_data_luks' '["read"]'),$(_bg_rc_entry 'hcloud_primary_ip.git_data_v4' 'hcloud_primary_ip' 'git_data_v4' '["no-op"]'),$(_bg_rc_entry 'random_password.git_data_luks' 'random_password' 'git_data_luks' '["no-op"]'),$(_bg_rc_entry 'doppler_secret.git_data_luks_key' 'doppler_secret' 'git_data_luks_key' '["no-op"]'),$(_bg_rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' 'web' '["create"]')]"
  _bg_assert_gate "TS-2b: all 5 protected no-op/read alongside web-2 create passes" "$_p" 0 "PASS"

  # TS-2c: multi-member ordering (compliant first protected entry + mutating second)
  _p="$TMP/multi-order.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]'),$(_bg_rc_entry 'hcloud_primary_ip.git_data_v4' 'hcloud_primary_ip' 'git_data_v4' '["update"]')]"
  _bg_assert_gate "TS-2c: compliant first protected entry followed by mutating second refuses" "$_p" 1 "hcloud_primary_ip.git_data_v4"

  # TS-1: all 5 protected resources across replace/create/update/delete/forget/mixed/unknown
  _protected_specs=(
    "hcloud_server.git_data|hcloud_server|git_data"
    "hcloud_volume.git_data_luks|hcloud_volume|git_data_luks"
    "hcloud_primary_ip.git_data_v4|hcloud_primary_ip|git_data_v4"
    "random_password.git_data_luks|random_password|git_data_luks"
    "doppler_secret.git_data_luks_key|doppler_secret|git_data_luks_key"
  )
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

  # TS-1 import, moved-in, moved-out, indexed, module-prefixed (with and without type/name), deposed
  _p="$TMP/ts1-import.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_primary_ip.git_data_v4' 'hcloud_primary_ip' 'git_data_v4' '["no-op"]' '"importing":{"id":"SENTINEL_IMPORT_SECRET_993"}')]"
  _bg_assert_gate "TS-1: import on protected resource with actions=[no-op] refuses without leaking importing.id" "$_p" 1 "hcloud_primary_ip.git_data_v4"

  _p="$TMP/ts1-moved-out.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.other' 'hcloud_server' 'other' '["no-op"]' '' '"previous_address":"hcloud_server.git_data"')]"
  _bg_assert_gate "TS-1: moved out of protected resource refuses" "$_p" 1 "hcloud_server.git_data"

  _p="$TMP/ts1-moved-in.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]' '' '"previous_address":"hcloud_server.legacy"')]"
  _bg_assert_gate "TS-1: moved into protected resource refuses" "$_p" 1 "hcloud_server.git_data"

  _p="$TMP/ts1-indexed.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_volume.git_data_luks[0]' 'hcloud_volume' 'git_data_luks' '["delete","create"]')]"
  _bg_assert_gate "TS-1: indexed protected resource refuses" "$_p" 1 "hcloud_volume.git_data_luks[0]"

  _p="$TMP/ts1-module-typed.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'module.git_data.hcloud_volume.git_data_luks' 'hcloud_volume' 'git_data_luks' '["update"]')]"
  _bg_assert_gate "TS-1: module-prefixed protected resource (typed) refuses" "$_p" 1 "module.git_data.hcloud_volume.git_data_luks"

  _p="$TMP/ts1-module-addr-only.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'module.git_data.hcloud_volume.git_data_luks' '' '' '["update"]')]"
  _bg_assert_gate "TS-1: module-prefixed protected resource (address-only) refuses" "$_p" 1 "module.git_data.hcloud_volume.git_data_luks"

  _p="$TMP/ts1-deposed.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]'),$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["delete"]' '' '"deposed":"abcd1234"')]"
  _bg_assert_gate "TS-1: deposed delete alongside live no-op refuses" "$_p" 1 "deposed"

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
     && "$_cpo_err" == *"Do NOT bypass this refusal by running raw terraform apply"* \
     && "$_cpo_err" == *"apply_target=git-data-host-replace"* \
     && "$_cpo_err" == *"served_repos=0"* \
     && "$_cpo_err" == *"removed {}"* ]]; then
    _bg_pass "TS-1 CPO C1: ABORT stderr forbids raw terraform apply bypass and differentiates all recovery routes"
  else
    _bg_fail "TS-1 CPO C1: ABORT stderr missing required CPO C1 copy" "$_cpo_rc" "$_cpo_err"
  fi

  # TS-3: fail-closed malformed / unaddressed plan inputs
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

  # TS-6 unit arms: break_glass_plan_has_changes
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
  _bg_assert_has_changes "TS-6u7: array output_changes returns 2 (malformed)" "$_p" 2

  _p="$TMP/hc-bad-out-scalar.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]')]" '42'
  _bg_assert_has_changes "TS-6u8: scalar output_changes returns 2 (malformed)" "$_p" 2

  _p="$TMP/hc-bad-out-entry.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]')]" '{"ip":42}'
  _bg_assert_has_changes "TS-6u9: scalar output_changes entry returns 2 (malformed)" "$_p" 2

  _p="$TMP/hc-bad-out-empty-act.json"
  _bg_mk_plan "$_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]')]" '{"ip":{"actions":[]}}'
  _bg_assert_has_changes "TS-6u10: empty output_changes actions returns 2 (malformed)" "$_p" 2
fi

printf '\n=== Part B: apps/web-platform/infra/scripts/break-glass-apply.sh ===\n'

STUB_BIN="${TMP}/stub-bin"
_bg_make_tf_stub "$STUB_BIN"

if [[ -x "$WRAPPER" ]]; then
  _bg_pass "wrapper script exists and is executable"
else
  _bg_fail "wrapper script missing or not executable" "1" "$WRAPPER"
fi

if [[ -x "$WRAPPER" ]]; then
  _bg_run_wrapper() {
    local workdir="$1" stdin_data="$2" plan_json="$3" log_file="$4"
    shift 4
    local wrapper_cmd="$WRAPPER"
    if [[ "$workdir" == "SYMLINK" ]]; then
      workdir="$ROOT"
      wrapper_cmd="${TMP}/break-glass-link.sh"
      ln -sf "$WRAPPER" "$wrapper_cmd"
    fi
    : > "$log_file"
    (
      cd "$workdir" || exit 98
      env \
        -u TF_CLI_ARGS -u TF_CLI_ARGS_plan -u TF_CLI_ARGS_apply -u TF_CLI_ARGS_show \
        -u TF_LOG -u TF_LOG_CORE -u TF_LOG_PROVIDER -u TF_LOG_PATH \
        PATH="${STUB_BIN}:${PATH}" \
        TMPDIR="${TMP}/run-tmp" \
        BG_STUB_LOG="$log_file" \
        BG_STUB_PLAN_JSON="$plan_json" \
        BG_STUB_PLAN_BYTES="EXACT_PLAN_BYTES_42" \
        BG_STUB_PLAN_RC="${BG_TEST_PLAN_RC:-0}" \
        BG_STUB_SHOW_RC="${BG_TEST_SHOW_RC:-0}" \
        BG_STUB_APPLY_RC="${BG_TEST_APPLY_RC:-0}" \
        BG_STUB_PLAN_OUT="${BG_TEST_PLAN_OUT:-}" \
        BG_STUB_SHOW_ERR="${BG_TEST_SHOW_ERR:-}" \
        BG_STUB_APPLY_OUT="${BG_TEST_APPLY_OUT:-}" \
        bash "$wrapper_cmd" "$@"
    ) <<<"$stdin_data" 2>&1
  }

  mkdir -p "${TMP}/run-tmp"

  # TS-4: refusal precedes confirmation and apply across all 5 resources + import + moved
  _ts4_cases=(
    "hcloud_server.git_data|hcloud_server|git_data|[\"delete\",\"create\"]||"
    "hcloud_volume.git_data_luks|hcloud_volume|git_data_luks|[\"update\"]||"
    "hcloud_primary_ip.git_data_v4|hcloud_primary_ip|git_data_v4|[\"delete\"]||"
    "random_password.git_data_luks|random_password|git_data_luks|[\"delete\",\"create\"]||"
    "doppler_secret.git_data_luks_key|doppler_secret|git_data_luks_key|[\"update\"]||"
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
    _out="$(_bg_run_wrapper "$ROOT/apps/web-platform/infra" "yes" "$_p" "$_log" -var "image_name=ghcr.io/jikig-ai/soleur-web-platform@sha256:abc")" || _rc=$?
    _leftovers="$(find "${TMP}/run-tmp" -mindepth 1 -maxdepth 1 2>/dev/null || true)"
    _log_txt="$(cat "$_log")"
    if [[ "$_rc" -ne 0 && "$_log_txt" == *"CALL plan "* && "$_log_txt" == *"CALL show "* && "$_log_txt" != *"CALL apply"* && "$_out" != *"Enter a value:"* && -z "$_leftovers" ]]; then
      _bg_pass "TS-4.${_t4i}: refusal on ${_addr} ${_act} aborts before prompt/apply and cleans TMPDIR"
    else
      _bg_fail "TS-4.${_t4i}: refusal failed on ${_addr}" "$_rc" "LOG=${_log_txt} LEFTOVERS=${_leftovers} OUT=${_out}"
    fi
  done

  # TS-5: zero-TOCTOU happy path from infra dir, repo root, and symlink
  _clean_p="${TMP}/ts5-clean.json"
  _bg_mk_plan "$_clean_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]'),$(_bg_rc_entry 'hcloud_server.web["web-2"]' 'hcloud_server' 'web' '["create"]')]"
  for _mode in "$ROOT/apps/web-platform/infra" "$ROOT" "SYMLINK"; do
    _log="${TMP}/ts5-happy-$(echo "$_mode" | tr '/ ' '__').log"
    _out=""
    _rc=0
    _out="$(_bg_run_wrapper "$_mode" "yes" "$_clean_p" "$_log" -var "image_name=ghcr.io/jikig-ai/soleur-web-platform@sha256:abc")" || _rc=$?
    _plan_path="$(awk -F= '/^PLAN_OUT_PATH=/{print $2; exit}' "$_log")"
    _apply_path="$(awk -F= '/^APPLY_PLAN_PATH=/{print $2; exit}' "$_log")"
    _apply_bytes="$(awk -F= '/^APPLY_PLAN_BYTES=/{print $2; exit}' "$_log")"
    _leftovers="$(find "${TMP}/run-tmp" -mindepth 1 -maxdepth 1 2>/dev/null || true)"
    if [[ "$_rc" -eq 0 && -n "$_plan_path" && "$_plan_path" == "$_apply_path" && "$_apply_bytes" == "EXACT_PLAN_BYTES_42" && -z "$_leftovers" ]]; then
      _bg_pass "TS-5 happy path (${_mode}): applies exact graded plan bytes and cleans TMPDIR"
    else
      _bg_fail "TS-5 happy path (${_mode})" "$_rc" "plan=${_plan_path} apply=${_apply_path} bytes=${_apply_bytes} leftovers=${_leftovers} out=${_out}"
    fi
  done

  # TS-5 confirmation cancellation matrix (no, empty, YES, yes please, yes without newline, EOF)
  _cancel_inputs=("no" "" "YES" "yes please")
  _ci=0
  for _ans in "${_cancel_inputs[@]}"; do
    _ci=$((_ci + 1))
    _log="${TMP}/ts5-cancel-${_ci}.log"
    _out=""
    _rc=0
    _out="$(_bg_run_wrapper "$ROOT" "$_ans" "$_clean_p" "$_log")" || _rc=$?
    _log_txt="$(cat "$_log")"
    if [[ "$_rc" -ne 0 && "$_log_txt" != *"CALL apply"* ]]; then
      _bg_pass "TS-5 cancel (${_ans:-<empty>}): exits non-zero and never calls terraform apply"
    else
      _bg_fail "TS-5 cancel (${_ans:-<empty>})" "$_rc" "LOG=${_log_txt} OUT=${_out}"
    fi
  done

  # yes without trailing newline (EOF) and empty EOF
  for _eof_case in "eof-empty" "eof-yes-no-nl"; do
    _log="${TMP}/ts5-${_eof_case}.log"
    : > "$_log"
    _out=""
    _rc=0
    if [[ "$_eof_case" == "eof-empty" ]]; then
      _out="$(
        cd "$ROOT" || exit 98
        env -u TF_CLI_ARGS -u TF_CLI_ARGS_plan -u TF_CLI_ARGS_apply -u TF_CLI_ARGS_show \
            -u TF_LOG -u TF_LOG_CORE -u TF_LOG_PROVIDER -u TF_LOG_PATH \
            PATH="${STUB_BIN}:${PATH}" TMPDIR="${TMP}/run-tmp" \
            BG_STUB_LOG="$_log" BG_STUB_PLAN_JSON="$_clean_p" \
            bash "$WRAPPER" </dev/null 2>&1
      )" || _rc=$?
    else
      _out="$(
        cd "$ROOT" || exit 98
        printf 'yes' | env -u TF_CLI_ARGS -u TF_CLI_ARGS_plan -u TF_CLI_ARGS_apply -u TF_CLI_ARGS_show \
            -u TF_LOG -u TF_LOG_CORE -u TF_LOG_PROVIDER -u TF_LOG_PATH \
            PATH="${STUB_BIN}:${PATH}" TMPDIR="${TMP}/run-tmp" \
            BG_STUB_LOG="$_log" BG_STUB_PLAN_JSON="$_clean_p" \
            bash "$WRAPPER" 2>&1
      )" || _rc=$?
    fi
    _log_txt="$(cat "$_log")"
    if [[ "$_rc" -ne 0 && "$_log_txt" != *"CALL apply"* ]]; then
      _bg_pass "TS-5 ${_eof_case}: exits non-zero and never calls terraform apply"
    else
      _bg_fail "TS-5 ${_eof_case}" "$_rc" "LOG=${_log_txt} OUT=${_out}"
    fi
  done

  # TS-6 integration: zero-changes short-circuit and malformed output_changes fail-closed
  _noop_p="${TMP}/ts6-noop.json"
  _bg_mk_plan "$_noop_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]')]"
  _log="${TMP}/ts6-noop.log"
  _out=""
  _rc=0
  _out="$(_bg_run_wrapper "$ROOT" "" "$_noop_p" "$_log")" || _rc=$?
  _log_txt="$(cat "$_log")"
  if [[ "$_rc" -eq 0 && "$_out" == *"No changes to apply"* && "$_log_txt" != *"CALL apply"* && "$_out" != *"Enter a value:"* ]]; then
    _bg_pass "TS-6i1: zero-changes plan short-circuits exit 0 without prompt or apply"
  else
    _bg_fail "TS-6i1: zero-changes short-circuit failed" "$_rc" "LOG=${_log_txt} OUT=${_out}"
  fi

  _bad_out_p="${TMP}/ts6-bad-out.json"
  _bg_mk_plan "$_bad_out_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]')]" '[]'
  _log="${TMP}/ts6-bad-out.log"
  _out=""
  _rc=0
  _out="$(_bg_run_wrapper "$ROOT" "yes" "$_bad_out_p" "$_log")" || _rc=$?
  _log_txt="$(cat "$_log")"
  if [[ "$_rc" -ne 0 && "$_log_txt" != *"CALL apply"* ]]; then
    _bg_pass "TS-6i2: malformed output_changes aborts non-zero without apply"
  else
    _bg_fail "TS-6i2: malformed output_changes did not fail closed" "$_rc" "LOG=${_log_txt} OUT=${_out}"
  fi

  # TS-7: refused CLI flags, TF_CLI_ARGS*, xtrace, TF_LOG*, valid flags, -h/--help, redaction
  _refused_flag_cases=(
    "-auto-approve"
    "-auto-approve=true"
    "--auto-approve"
    "-out=x"
    "-destroy"
    "-chdir=/tmp"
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
    _out="$(_bg_run_wrapper "$ROOT" "yes" "$_clean_p" "$_log" "$_flag")" || _rc=$?
    _log_txt="$(cat "$_log")"
    if [[ "$_rc" -eq 2 && -z "$_log_txt" ]]; then
      _bg_pass "TS-7 flag refusal (${_flag}): exits 2 before calling terraform"
    else
      _bg_fail "TS-7 flag refusal (${_flag})" "$_rc" "LOG=${_log_txt} OUT=${_out}"
    fi
  done

  # Multi-arg refused forms: -out x, -- tfplan, empty ""
  for _mcase in "out-split" "dd-plan" "empty-arg"; do
    _log="${TMP}/ts7-${_mcase}.log"
    _out=""
    _rc=0
    case "$_mcase" in
      out-split) _out="$(_bg_run_wrapper "$ROOT" "yes" "$_clean_p" "$_log" -out x)" || _rc=$? ;;
      dd-plan)   _out="$(_bg_run_wrapper "$ROOT" "yes" "$_clean_p" "$_log" -- tfplan)" || _rc=$? ;;
      empty-arg) _out="$(_bg_run_wrapper "$ROOT" "yes" "$_clean_p" "$_log" "")" || _rc=$? ;;
    esac
    _log_txt="$(cat "$_log")"
    if [[ "$_rc" -eq 2 && -z "$_log_txt" ]]; then
      _bg_pass "TS-7 multi-arg refusal (${_mcase}): exits 2 before calling terraform"
    else
      _bg_fail "TS-7 multi-arg refusal (${_mcase})" "$_rc" "LOG=${_log_txt} OUT=${_out}"
    fi
  done

  # TF_CLI_ARGS* refusal (exit 2)
  _log="${TMP}/ts7-tfcli.log"
  : > "$_log"
  _out=""
  _rc=0
  _out="$(
    cd "$ROOT" || exit 98
    env -u TF_LOG -u TF_LOG_CORE -u TF_LOG_PROVIDER -u TF_LOG_PATH \
        TF_CLI_ARGS_plan="-destroy" \
        PATH="${STUB_BIN}:${PATH}" TMPDIR="${TMP}/run-tmp" \
        BG_STUB_LOG="$_log" BG_STUB_PLAN_JSON="$_clean_p" \
        bash "$WRAPPER" <<<"yes" 2>&1
  )" || _rc=$?
  if [[ "$_rc" -eq 2 && ! -s "$_log" ]]; then
    _bg_pass "TS-7 TF_CLI_ARGS_plan refusal: exits 2 before calling terraform"
  else
    _bg_fail "TS-7 TF_CLI_ARGS_plan refusal" "$_rc" "OUT=${_out}"
  fi

  # xtrace (bash -x), SHELLOPTS=xtrace, TF_LOG=DEBUG -> exit 78 before calling terraform
  for _xcase in "bash-x" "shellopts-xtrace" "tf-log"; do
    _log="${TMP}/ts7-${_xcase}.log"
    : > "$_log"
    _out=""
    _rc=0
    case "$_xcase" in
      bash-x)
        _out="$(
          cd "$ROOT" || exit 98
          env -u TF_CLI_ARGS -u TF_CLI_ARGS_plan -u TF_CLI_ARGS_apply -u TF_CLI_ARGS_show \
              -u TF_LOG -u TF_LOG_CORE -u TF_LOG_PROVIDER -u TF_LOG_PATH \
              PATH="${STUB_BIN}:${PATH}" TMPDIR="${TMP}/run-tmp" \
              BG_STUB_LOG="$_log" BG_STUB_PLAN_JSON="$_clean_p" \
              bash -x "$WRAPPER" <<<"yes" 2>&1
        )" || _rc=$?
        ;;
      shellopts-xtrace)
        _out="$(
          cd "$ROOT" || exit 98
          env -u TF_CLI_ARGS -u TF_CLI_ARGS_plan -u TF_CLI_ARGS_apply -u TF_CLI_ARGS_show \
              -u TF_LOG -u TF_LOG_CORE -u TF_LOG_PROVIDER -u TF_LOG_PATH \
              SHELLOPTS="xtrace" \
              PATH="${STUB_BIN}:${PATH}" TMPDIR="${TMP}/run-tmp" \
              BG_STUB_LOG="$_log" BG_STUB_PLAN_JSON="$_clean_p" \
              bash "$WRAPPER" <<<"yes" 2>&1
        )" || _rc=$?
        ;;
      tf-log)
        _out="$(
          cd "$ROOT" || exit 98
          env -u TF_CLI_ARGS -u TF_CLI_ARGS_plan -u TF_CLI_ARGS_apply -u TF_CLI_ARGS_show \
              TF_LOG="DEBUG" \
              PATH="${STUB_BIN}:${PATH}" TMPDIR="${TMP}/run-tmp" \
              BG_STUB_LOG="$_log" BG_STUB_PLAN_JSON="$_clean_p" \
              bash "$WRAPPER" <<<"yes" 2>&1
        )" || _rc=$?
        ;;
    esac
    if [[ "$_rc" -eq 78 && ! -s "$_log" ]]; then
      _bg_pass "TS-7 ${_xcase}: exits 78 before calling terraform"
    else
      _bg_fail "TS-7 ${_xcase}" "$_rc" "OUT=${_out}"
    fi
  done

  # Valid passthrough flags + -h / --help
  _log="${TMP}/ts7-valid-flags.log"
  _out=""
  _rc=0
  _out="$(_bg_run_wrapper "$ROOT" "yes" "$_clean_p" "$_log" -var "foo=-bar" -var="image_name=ghcr.io/x@sha256:abc" -var-file="x.tfvars" -target='hcloud_server.web["web-2"]' -no-color -lock=false)" || _rc=$?
  _log_txt="$(cat "$_log")"
  if [[ "$_rc" -eq 0 && "$_log_txt" == *"-var foo=-bar"* && "$_log_txt" == *"-var=image_name=ghcr.io/x@sha256:abc"* && "$_log_txt" == *"-lock=false"* ]]; then
    _bg_pass "TS-7 valid passthrough flags forwarded verbatim to terraform plan"
  else
    _bg_fail "TS-7 valid passthrough flags" "$_rc" "LOG=${_log_txt} OUT=${_out}"
  fi

  for _hflag in "-h" "--help"; do
    _log="${TMP}/ts7-help-${_hflag}.log"
    _out=""
    _rc=0
    _out="$(_bg_run_wrapper "$ROOT" "" "$_clean_p" "$_log" "$_hflag")" || _rc=$?
    if [[ "$_rc" -eq 0 && "$_out" == *"Usage:"* && ! -s "$_log" ]]; then
      _bg_pass "TS-7 ${_hflag}: prints usage and exits 0 without invoking terraform"
    else
      _bg_fail "TS-7 ${_hflag}" "$_rc" "OUT=${_out}"
    fi
  done

  # Redaction across plan, show stderr, and apply
  _log="${TMP}/ts7-redact.log"
  _out=""
  _rc=0
  _out="$(
    BG_TEST_PLAN_OUT="random_id.test_plan: Refreshing state... [id=SUPERSECRETPLAN123]" \
    BG_TEST_SHOW_ERR="random_id.test_show: Warning [id=SUPERSECRETSHOW456]" \
    BG_TEST_APPLY_OUT="random_id.test_apply: Creation complete [id=SUPERSECRETAPPLY789]" \
    _bg_run_wrapper "$ROOT" "yes" "$_clean_p" "$_log"
  )" || _rc=$?
  if [[ "$_rc" -eq 0 \
     && "$_out" == *"[id=<redacted>]"* \
     && "$_out" != *"SUPERSECRETPLAN123"* \
     && "$_out" != *"SUPERSECRETSHOW456"* \
     && "$_out" != *"SUPERSECRETAPPLY789"* ]]; then
    _bg_pass "TS-7 redaction: random_id IDs in plan, show stderr, and apply are redacted"
  else
    _bg_fail "TS-7 redaction" "$_rc" "OUT=${_out}"
  fi
fi

printf '\n=== Part C: Static wiring parity & Guard 1 / Guard 2 mutations (TS-8) ===\n'

_bg_check_apply_wf_wiring() {
  local wf_file="$1"
  local chain_block
  chain_block="$(awk '/PINNED-IMAGE CHAIN/,/UNWEDGE \(immediate\)/' "$wf_file")"
  [[ -n "$chain_block" ]] || { echo "missing PINNED-IMAGE CHAIN block"; return 1; }
  [[ "$chain_block" == *"bash scripts/break-glass-apply.sh"* ]] || { echo "missing break-glass-apply.sh in PINNED-IMAGE CHAIN"; return 1; }
  if [[ "$chain_block" == *"terraform apply "* ]]; then
    echo "raw terraform apply still present in PINNED-IMAGE CHAIN"
    return 1
  fi
  [[ "$chain_block" == *"host-image-coherence-preflight.sh"* ]] || { echo "T15 preflight line missing"; return 1; }
  return 0
}

_bg_check_deploy_fix_wiring() {
  local wf_file="$1"
  local routing_line
  routing_line="$(awk '/ROUTING — do NOT re-run/' "$wf_file")"
  [[ -n "$routing_line" ]] || { echo "missing ROUTING line"; return 1; }
  [[ "$routing_line" == *"apps/web-platform/infra/scripts/break-glass-apply.sh"* ]] || { echo "missing break-glass-apply.sh in ROUTING"; return 1; }
  return 0
}

_bg_check_birth_runbook_wiring() {
  local md_file="$1"
  local sec4 sec2
  sec4="$(awk '/^### 4\. Apply with the pin/,/^### 5\./' "$md_file")"
  sec2="$(awk '/^### 2\. Verify image\/apply coherence/,/^### 3\./' "$md_file")"
  [[ -n "$sec4" ]] || { echo "missing section 4"; return 1; }
  [[ "$sec4" == *"bash scripts/break-glass-apply.sh"* ]] || { echo "missing break-glass-apply.sh in section 4"; return 1; }
  if [[ "$sec4" == *"terraform apply -var"* ]]; then
    echo "raw terraform apply still present in section 4"
    return 1
  fi
  [[ "$sec2" == *"host-image-coherence-preflight.sh"* ]] || { echo "T15 section 2 line missing"; return 1; }
  return 0
}

_w_err=""
if _w_err="$(_bg_check_apply_wf_wiring "$APPLY_WF")"; then
  _bg_pass "TS-8a: apply-web-platform-infra.yml PINNED-IMAGE CHAIN routes through break-glass-apply.sh and preserves T15"
else
  _bg_fail "TS-8a: apply-web-platform-infra.yml wiring" "1" "$_w_err"
fi

if _w_err="$(_bg_check_deploy_fix_wiring "$DEPLOY_FIX_WF")"; then
  _bg_pass "TS-8b: apply-deploy-pipeline-fix.yml ROUTING names break-glass-apply.sh"
else
  _bg_fail "TS-8b: apply-deploy-pipeline-fix.yml wiring" "1" "$_w_err"
fi

if _w_err="$(_bg_check_birth_runbook_wiring "$BIRTH_RUNBOOK")"; then
  _bg_pass "TS-8c: web-host-birth.md section 4 routes through break-glass-apply.sh and preserves section 2"
else
  _bg_fail "TS-8c: web-host-birth.md wiring" "1" "$_w_err"
fi

# Guard 1 & Guard 2 mutation tests against scratch copies
if [[ -f "$GATE_LIB" && -x "$WRAPPER" ]]; then
  cp "$ROOT/tests/scripts/lib/plan-gate-preamble.sh" "${TMP}/plan-gate-preamble.sh"
  # Guard 1 M1: weaken negative predicate to positive list -> forget/import slips past mutated gate (proving our test catches it)
  _m_gate="${TMP}/m1-gate.sh"
  sed 's/def is_non_mutating:/def is_non_mutating: (.change.actions | any(. == "create" or . == "update" or . == "delete") | not); def _orig_unused:/' "$GATE_LIB" > "$_m_gate"
  _m_p="$TMP/m1-forget.json"
  _bg_mk_plan "$_m_p" "[$(_bg_rc_entry 'hcloud_volume.git_data_luks' 'hcloud_volume' 'git_data_luks' '["forget"]')]"
  _m_rc=0
  ( # shellcheck source=/dev/null
    source "$_m_gate"; break_glass_git_data_gate "$_m_p" >/dev/null 2>&1 ) || _m_rc=$?
  _real_rc=0
  ( # shellcheck source=/dev/null
    source "$GATE_LIB"; break_glass_git_data_gate "$_m_p" >/dev/null 2>&1 ) || _real_rc=$?
  if [[ "$_m_rc" -eq 0 && "$_real_rc" -ne 0 ]]; then
    _bg_pass "Guard 1 M1: weakened positive-list mutation passes forget while real gate refuses (killed)"
  else
    _bg_fail "Guard 1 M1 mutation did not discriminate" "mut=$_m_rc real=$_real_rc" ""
  fi

  # Guard 1 M2: strip plan_gate_assert_readable / plan_gate_assert_classifiable -> empty actions slips past mutated gate
  _m_gate="${TMP}/m2-gate.sh"
  sed -e 's/^  plan_gate_assert_readable/# stripped_readable/' -e 's/^  plan_gate_assert_classifiable/# stripped_classifiable/' "$GATE_LIB" > "$_m_gate"
  _m_p="$TMP/m2-empty-act.json"
  printf '{"format_version":"1.2","resource_changes":[{"address":"hcloud_server.web[0]","change":{"actions":[]}}]}\n' > "$_m_p"
  _m_rc=0
  ( # shellcheck source=/dev/null
    source "$_m_gate"; break_glass_git_data_gate "$_m_p" >/dev/null 2>&1 ) || _m_rc=$?
  _real_rc=0
  ( # shellcheck source=/dev/null
    source "$GATE_LIB"; break_glass_git_data_gate "$_m_p" >/dev/null 2>&1 ) || _real_rc=$?
  if [[ "$_m_rc" -eq 0 && "$_real_rc" -ne 0 ]]; then
    _bg_pass "Guard 1 M2: stripped preamble mutation passes empty actions [] while real gate refuses (killed)"
  else
    _bg_fail "Guard 1 M2 mutation did not discriminate" "mut=$_m_rc real=$_real_rc" ""
  fi

  # Guard 1 M3: stop at first matching resource -> second mutating protected resource slips past mutated gate
  _m_gate="${TMP}/m3-gate.sh"
  sed 's/\.resource_changes\[\]/[(.resource_changes[0])][]/g' "$GATE_LIB" > "$_m_gate"
  _m_p="$TMP/m3-second.json"
  _bg_mk_plan "$_m_p" "[$(_bg_rc_entry 'hcloud_server.git_data' 'hcloud_server' 'git_data' '["no-op"]'),$(_bg_rc_entry 'hcloud_primary_ip.git_data_v4' 'hcloud_primary_ip' 'git_data_v4' '["update"]')]"
  _m_rc=0
  ( # shellcheck source=/dev/null
    source "$_m_gate"; break_glass_git_data_gate "$_m_p" >/dev/null 2>&1 ) || _m_rc=$?
  _real_rc=0
  ( # shellcheck source=/dev/null
    source "$GATE_LIB"; break_glass_git_data_gate "$_m_p" >/dev/null 2>&1 ) || _real_rc=$?
  if [[ "$_m_rc" -eq 0 && "$_real_rc" -ne 0 ]]; then
    _bg_pass "Guard 1 M3: first-entry-only mutation misses second protected entry while real gate refuses (killed)"
  else
    _bg_fail "Guard 1 M3 mutation did not discriminate" "mut=$_m_rc real=$_real_rc" ""
  fi

  # Guard 1 M4: drop .previous_address matcher -> moved-out resource slips past mutated gate
  _m_gate="${TMP}/m4-gate.sh"
  # shellcheck disable=SC2016 # literal jq $r token in sed pattern
  sed 's/or addr_matches(\.previous_address \/\/ ""; \$r)//g' "$GATE_LIB" > "$_m_gate"
  _m_p="$TMP/m4-moved.json"
  _bg_mk_plan "$_m_p" "[$(_bg_rc_entry 'hcloud_server.other' 'hcloud_server' 'other' '["no-op"]' '' '"previous_address":"hcloud_server.git_data"')]"
  _m_rc=0
  ( # shellcheck source=/dev/null
    source "$_m_gate"; break_glass_git_data_gate "$_m_p" >/dev/null 2>&1 ) || _m_rc=$?
  _real_rc=0
  ( # shellcheck source=/dev/null
    source "$GATE_LIB"; break_glass_git_data_gate "$_m_p" >/dev/null 2>&1 ) || _real_rc=$?
  if [[ "$_m_rc" -eq 0 && "$_real_rc" -ne 0 ]]; then
    _bg_pass "Guard 1 M4: dropped previous_address matcher misses moved-out resource while real gate refuses (killed)"
  else
    _bg_fail "Guard 1 M4 mutation did not discriminate" "mut=$_m_rc real=$_real_rc" ""
  fi

  # Guard 1 M5: drop random_password.git_data_luks from protected list -> mutating it slips past mutated gate
  _m_gate="${TMP}/m5-gate.sh"
  sed 's/\["random_password", "git_data_luks"\],//g' "$GATE_LIB" > "$_m_gate"
  _m_p="$TMP/m5-passphrase.json"
  _bg_mk_plan "$_m_p" "[$(_bg_rc_entry 'random_password.git_data_luks' 'random_password' 'git_data_luks' '["delete","create"]')]"
  _m_rc=0
  ( # shellcheck source=/dev/null
    source "$_m_gate"; break_glass_git_data_gate "$_m_p" >/dev/null 2>&1 ) || _m_rc=$?
  _real_rc=0
  ( # shellcheck source=/dev/null
    source "$GATE_LIB"; break_glass_git_data_gate "$_m_p" >/dev/null 2>&1 ) || _real_rc=$?
  if [[ "$_m_rc" -eq 0 && "$_real_rc" -ne 0 ]]; then
    _bg_pass "Guard 1 M5: dropped random_password.git_data_luks misses passphrase rotation while real gate refuses (killed)"
  else
    _bg_fail "Guard 1 M5 mutation did not discriminate" "mut=$_m_rc real=$_real_rc" ""
  fi

  # Guard 2 M1 & M2: weaken break_glass_git_data_gate refusal in scratch copy of wrapper (inside fake repo root so relative paths resolve)
  _m_wrap_dir="${TMP}/m-repo/apps/web-platform/infra/scripts"
  mkdir -p "$_m_wrap_dir" "${TMP}/m-repo/tests/scripts/lib"
  cp "$ROOT/apps/web-platform/infra/git-data.tf" "${TMP}/m-repo/apps/web-platform/infra/git-data.tf"
  cp "$GATE_LIB" "${TMP}/m-repo/tests/scripts/lib/break-glass-git-data-gate.sh"
  cp "$ROOT/tests/scripts/lib/plan-gate-preamble.sh" "${TMP}/m-repo/tests/scripts/lib/plan-gate-preamble.sh"
  cp "$ROOT/tests/scripts/lib/tf-redact-random-ids.sh" "${TMP}/m-repo/tests/scripts/lib/tf-redact-random-ids.sh"

  # M2: neutralize gate exit check in wrapper
  # shellcheck disable=SC2016 # literal $PLAN_JSON token in sed pattern
  sed 's/if ! break_glass_git_data_gate "\$PLAN_JSON"; then/if false; then/' "$WRAPPER" > "${_m_wrap_dir}/break-glass-apply.sh"
  chmod +x "${_m_wrap_dir}/break-glass-apply.sh"
  _m_p="$TMP/g2-m2.json"
  _bg_mk_plan "$_m_p" "[$(_bg_rc_entry 'hcloud_volume.git_data_luks' 'hcloud_volume' 'git_data_luks' '["delete"]')]"
  _m_log="$TMP/g2-m2.log"
  : > "$_m_log"
  _m_rc=0
  (
    cd "${TMP}/m-repo" || exit 98
    env -u TF_CLI_ARGS -u TF_CLI_ARGS_plan -u TF_CLI_ARGS_apply -u TF_CLI_ARGS_show \
        -u TF_LOG -u TF_LOG_CORE -u TF_LOG_PROVIDER -u TF_LOG_PATH \
        PATH="${STUB_BIN}:${PATH}" TMPDIR="${TMP}/run-tmp" \
        BG_STUB_LOG="$_m_log" BG_STUB_PLAN_JSON="$_m_p" \
        bash "${_m_wrap_dir}/break-glass-apply.sh" <<<"yes" >/dev/null 2>&1
  ) || _m_rc=$?
  if [[ "$_m_rc" -eq 0 && "$(cat "$_m_log")" == *"CALL apply"* ]]; then
    _bg_pass "Guard 2 M2: weakened gate-check mutation reaches terraform apply while real wrapper refuses (killed)"
  else
    _bg_fail "Guard 2 M2 mutation did not discriminate" "$_m_rc" "$(cat "$_m_log")"
  fi

  # Guard 2 M1: reorder prompt/apply before gate in wrapper
  python3 - "$WRAPPER" "${_m_wrap_dir}/break-glass-apply.sh" <<'PY'
import sys
src = open(sys.argv[1]).read()
mut = src.replace('if ! break_glass_git_data_gate "$PLAN_JSON"; then\n  exit 1\nfi', '# reordered out')
mut += '\nbreak_glass_git_data_gate "$PLAN_JSON" || exit 1\n'
open(sys.argv[2], "w").write(mut)
PY
  chmod +x "${_m_wrap_dir}/break-glass-apply.sh"
  _m_log="$TMP/g2-m1.log"
  : > "$_m_log"
  _m_rc=0
  (
    cd "${TMP}/m-repo" || exit 98
    env -u TF_CLI_ARGS -u TF_CLI_ARGS_plan -u TF_CLI_ARGS_apply -u TF_CLI_ARGS_show \
        -u TF_LOG -u TF_LOG_CORE -u TF_LOG_PROVIDER -u TF_LOG_PATH \
        PATH="${STUB_BIN}:${PATH}" TMPDIR="${TMP}/run-tmp" \
        BG_STUB_LOG="$_m_log" BG_STUB_PLAN_JSON="$_m_p" \
        bash "${_m_wrap_dir}/break-glass-apply.sh" <<<"yes" >/dev/null 2>&1
  ) || _m_rc=$?
  if [[ "$(cat "$_m_log")" == *"CALL apply"* ]]; then
    _bg_pass "Guard 2 M1: reordered gate-after-apply mutation invokes apply while real wrapper refuses first (killed)"
  else
    _bg_fail "Guard 2 M1 mutation did not discriminate" "$_m_rc" "$(cat "$_m_log")"
  fi

  # Guard 2 M3: revert workflow/runbook to raw terraform apply -> static parity checker flips RED
  _m_wf="${TMP}/m3-apply.yml"
  sed 's|bash scripts/break-glass-apply.sh|terraform apply|g' "$APPLY_WF" > "$_m_wf"
  if ! _bg_check_apply_wf_wiring "$_m_wf" >/dev/null 2>&1; then
    _bg_pass "Guard 2 M3a: reverted apply-web-platform-infra.yml caught by static wiring checker (killed)"
  else
    _bg_fail "Guard 2 M3a: static wiring checker missed reverted apply-web-platform-infra.yml" "0" ""
  fi

  _m_rb="${TMP}/m3-birth.md"
  sed 's|bash scripts/break-glass-apply.sh|terraform apply|g' "$BIRTH_RUNBOOK" > "$_m_rb"
  if ! _bg_check_birth_runbook_wiring "$_m_rb" >/dev/null 2>&1; then
    _bg_pass "Guard 2 M3b: reverted web-host-birth.md caught by static wiring checker (killed)"
  else
    _bg_fail "Guard 2 M3b: static wiring checker missed reverted web-host-birth.md" "0" ""
  fi

  # Guard 2 M4: weaken CLI allow-list in wrapper to allow -auto-approve -> mutant invokes terraform
  sed 's/-no-color|--no-color|-compact-warnings/-auto-approve|-no-color|--no-color|-compact-warnings/' "$WRAPPER" > "${_m_wrap_dir}/break-glass-apply.sh"
  chmod +x "${_m_wrap_dir}/break-glass-apply.sh"
  _m_log="$TMP/g2-m4.log"
  : > "$_m_log"
  _m_rc=0
  (
    cd "${TMP}/m-repo" || exit 98
    env -u TF_CLI_ARGS -u TF_CLI_ARGS_plan -u TF_CLI_ARGS_apply -u TF_CLI_ARGS_show \
        -u TF_LOG -u TF_LOG_CORE -u TF_LOG_PROVIDER -u TF_LOG_PATH \
        PATH="${STUB_BIN}:${PATH}" TMPDIR="${TMP}/run-tmp" \
        BG_STUB_LOG="$_m_log" BG_STUB_PLAN_JSON="$_clean_p" \
        bash "${_m_wrap_dir}/break-glass-apply.sh" -auto-approve <<<"yes" >/dev/null 2>&1
  ) || _m_rc=$?
  if [[ "$_m_rc" -eq 0 && -s "$_m_log" ]]; then
    _bg_pass "Guard 2 M4: weakened allow-list mutation lets -auto-approve invoke terraform while real wrapper exits 2 (killed)"
  else
    _bg_fail "Guard 2 M4 mutation did not discriminate" "$_m_rc" "$(cat "$_m_log")"
  fi
fi

# Self-contained anti-vacuity assertion floor (ADR-193, guard-vacuity-floor.test.sh).
# Never routes through _bg_pass/_bg_fail so deleting or weakening helpers cannot hide drops.
_ran=$((passes + fails))
if [[ "$_ran" -lt 125 ]]; then
  printf '  FAIL ANTI-VACUITY: only %d assertions ran, floor is 125.\n' "$_ran"
  exit 1
fi
printf '  ok   anti-vacuity floor: %d assertions ran (floor 125)\n' "$_ran"

printf '\n=== %d passed, %d failed ===\n\n' "$passes" "$fails"
[[ "$fails" -eq 0 ]]
