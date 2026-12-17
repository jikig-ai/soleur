#!/usr/bin/env bash
# Zero-TOCTOU break-glass full-apply wrapper for apps/web-platform/infra (#14149, ADR-341 D-9(ii)).
#
# Linear fail-closed flow (CTO rulings T1-r, T2-r, T3):
#   1. Refuse shell xtrace / SHELLOPTS=xtrace / TF_LOG* (exit 78) and TF_CLI_ARGS* (exit 2); unset CDPATH.
#   2. Enforce a closed positive CLI flag allow-list (exit 2 on any unknown/forbidden flag or positional)
#      and capture apply-compatible flags (-lock, -lock-timeout, -parallelism, -compact-warnings).
#   3. Resolve symlink-safe INFRA_DIR and REPO_ROOT; verify doppler, terraform, jq, doppler-read.sh, and libs.
#   4. Plan via scripts/lib/doppler-read.sh tfapply (`-out=<private-plan>`) inside a canonicalized umask 077
#      mktemp dir (refused if inside REPO_ROOT) with tf_redact_random_ids output filtering.
#   5. Export JSON offline (`terraform show -json`, stderr redacted), run break_glass_git_data_gate BEFORE
#      prompting, short-circuit cleanly (exit 0) on validated zero-changes plans, and immediately delete
#      plaintext tfplan.json and show.err before waiting on stdin.
#   6. Require literal `yes` on stdin, then apply the exact graded plan file via
#      scripts/lib/doppler-read.sh tfapply with apply-compatible flags and tf_redact_random_ids filtering.
#
# Zero bypass flags or environment variables exist by design.

set -uo pipefail
case "$-" in
  *x*) printf '[FATAL] break-glass-apply.sh: refusing to run under xtrace (exit 78)\n' >&2; exit 78 ;;
esac

if [[ ":${SHELLOPTS:-}:" == *":xtrace:"* ]]; then
  printf '[FATAL] break-glass-apply.sh: refusing to run with SHELLOPTS containing xtrace (exit 78)\n' >&2
  exit 78
fi

while IFS= read -r _env_name; do
  case "$_env_name" in
    TF_LOG|TF_LOG_*)
      if [[ -n "${!_env_name:-}" ]]; then
        printf '[FATAL] break-glass-apply.sh: refusing to run with %s set (prevents unredacted Terraform debug dumps; exit 78)\n' "$_env_name" >&2
        exit 78
      fi
      ;;
    TF_CLI_ARGS|TF_CLI_ARGS_*)
      if [[ -n "${!_env_name:-}" ]]; then
        printf 'break-glass-apply.sh: ABORT — refusing to run with %s set (env-injected Terraform CLI flags are forbidden; exit 2)\n' "$_env_name" >&2
        exit 2
      fi
      ;;
  esac
done < <(compgen -e)

unset CDPATH

_bg_usage() {
  cat <<'EOF'
Usage: break-glass-apply.sh [allowed-terraform-plan-flags...]

Zero-TOCTOU break-glass apply wrapper for apps/web-platform/infra (ADR-341 D-9(ii)).
Delegates Terraform plan and apply through scripts/lib/doppler-read.sh tfapply (the
3-layer R2 + Tier-B + prd_terraform credential chain with RW state credentials), grades
the saved plan with break_glass_git_data_gate before prompting, requires literal 'yes'
on stdin, and applies the exact graded plan file.

Allowed plan-only flags (single or double dash):
  -var NAME=VALUE      | -var=NAME=VALUE
  -target ADDR         | -target=ADDR
  -replace ADDR        | -replace=ADDR
  -refresh=true|false  | -concise

Allowed plan+apply flags (single or double dash; forwarded to both plan and apply):
  -lock-timeout D      | -lock-timeout=D
  -parallelism N       | -parallelism=N
  -lock=true|false     | -compact-warnings
  -no-color            (always enforced on both plan and apply)

Help:
  -h, -help, --help
EOF
}

if [[ $# -eq 1 ]]; then
  case "$1" in
    -h|-help|--help)
      _bg_usage
      exit 0
      ;;
  esac
fi

# Closed positive CLI argument allow-list (fail-closed; never echo -var values on error).
# Populates APPLY_ARGS with apply-compatible flags since Terraform does not persist
# lock/parallelism/compact-warnings flags inside saved plan files.
APPLY_ARGS=()
_bg_validate_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -var|--var|-target|--target|-replace|--replace)
        if [[ $# -lt 2 || -z "$2" ]]; then
          printf 'break-glass-apply.sh: ABORT — flag %q requires a non-empty value (exit 2).\n' "$1" >&2
          return 2
        fi
        shift 2
        ;;
      -lock-timeout|--lock-timeout|-parallelism|--parallelism)
        if [[ $# -lt 2 || -z "$2" ]]; then
          printf 'break-glass-apply.sh: ABORT — flag %q requires a non-empty value (exit 2).\n' "$1" >&2
          return 2
        fi
        APPLY_ARGS+=("$1" "$2")
        shift 2
        ;;
      -var=*|--var=*|-target=*|--target=*|-replace=*|--replace=*)
        local _val="${1#*=}"
        local _flag="${1%%=*}"
        if [[ -z "$_val" ]]; then
          printf 'break-glass-apply.sh: ABORT — flag %q requires a non-empty value (exit 2).\n' "${_flag}=" >&2
          return 2
        fi
        shift 1
        ;;
      -lock-timeout=*|--lock-timeout=*|-parallelism=*|--parallelism=*)
        local _val="${1#*=}"
        local _flag="${1%%=*}"
        if [[ -z "$_val" ]]; then
          printf 'break-glass-apply.sh: ABORT — flag %q requires a non-empty value (exit 2).\n' "${_flag}=" >&2
          return 2
        fi
        APPLY_ARGS+=("$1")
        shift 1
        ;;
      -compact-warnings|--compact-warnings|-lock=true|--lock=true|-lock=false|--lock=false)
        APPLY_ARGS+=("$1")
        shift 1
        ;;
      -no-color|--no-color|-concise|--concise|-refresh=true|--refresh=true|-refresh=false|--refresh=false)
        shift 1
        ;;
      *)
        local _bad_token="${1%%=*}"
        if [[ -z "$1" ]]; then
          _bad_token="<empty>"
        fi
        printf 'break-glass-apply.sh: ABORT — refused CLI argument %q (only allowlisted plan flags are accepted; exit 2).\n' "$_bad_token" >&2
        return 2
        ;;
    esac
  done
  return 0
}

_bg_validate_args "$@" || exit $?

# Resolve BASH_SOURCE[0] through symlinks to pin INFRA_DIR and REPO_ROOT.
_bg_src="${BASH_SOURCE[0]}"
while [[ -L "$_bg_src" ]]; do
  _bg_link_dir="$(cd -P "$(dirname "$_bg_src")" && pwd)" || {
    echo "break-glass-apply.sh: ABORT — failed to resolve script directory." >&2
    exit 1
  }
  _bg_target="$(readlink "$_bg_src")" || {
    echo "break-glass-apply.sh: ABORT — failed to readlink script path." >&2
    exit 1
  }
  if [[ "$_bg_target" == /* ]]; then
    _bg_src="$_bg_target"
  else
    _bg_src="${_bg_link_dir}/${_bg_target}"
  fi
done
SCRIPT_DIR="$(cd -P "$(dirname "$_bg_src")" && pwd)" || {
  echo "break-glass-apply.sh: ABORT — failed to resolve SCRIPT_DIR." >&2
  exit 1
}
INFRA_DIR="$(cd -P "${SCRIPT_DIR}/.." && pwd)" || {
  echo "break-glass-apply.sh: ABORT — failed to resolve INFRA_DIR." >&2
  exit 1
}
REPO_ROOT="$(cd -P "${INFRA_DIR}/../../.." && pwd)" || {
  echo "break-glass-apply.sh: ABORT — failed to resolve REPO_ROOT." >&2
  exit 1
}

if [[ ! -f "${INFRA_DIR}/git-data.tf" ]]; then
  echo "break-glass-apply.sh: ABORT — expected ${INFRA_DIR}/git-data.tf not found." >&2
  exit 1
fi

# Human-presence gate (#8486, ADR-249): source the shared operator-script library
# for its class-2 TTY-only, agent-harness-refusing ack (`soleur_op_ack_or_die`).
unset _SOLEUR_OPERATOR_SCRIPT_LOADED SOLEUR_OP_ACKED
unset -f soleur_op_ack_or_die soleur_op_input_required soleur_op_aborted soleur_op_in_agent_harness
OP_LIB="${REPO_ROOT}/plugins/soleur/scripts/lib/operator-script.sh"
if [[ ! -r "$OP_LIB" ]]; then
  printf 'SOLEUR_BOOTSTRAP_LIB_MISSING path=%s\n' "$OP_LIB"
  exit 64
fi
# shellcheck source=/dev/null
source "$OP_LIB"
[[ ${SOLEUR_OP_LIB_API:-0} -eq 1 ]] || {
  printf 'SOLEUR_BOOTSTRAP_LIB_INCOMPATIBLE need=1 got=%s\n' "${SOLEUR_OP_LIB_API:-0}"
  exit 64
}
if soleur_op_in_agent_harness; then
  soleur_op_input_required "destructive-write-ack(agent-harness-no-typed-ack)" ack
fi
[[ -t 0 ]] || soleur_op_input_required "destructive-write-ack(no-skip-variable-by-design)" ack

command -v terraform >/dev/null 2>&1 || {
  echo "break-glass-apply.sh: ABORT — terraform not found in PATH." >&2
  exit 1
}
command -v jq >/dev/null 2>&1 || {
  echo "break-glass-apply.sh: ABORT — jq not found in PATH." >&2
  exit 1
}
command -v doppler >/dev/null 2>&1 || {
  echo "break-glass-apply.sh: ABORT — doppler not found in PATH (required for Tier-B / R2-O4 credential loading via scripts/lib/doppler-read.sh tfapply)." >&2
  exit 1
}

DOPPLER_READ="${REPO_ROOT}/scripts/lib/doppler-read.sh"
if [[ ! -f "$DOPPLER_READ" ]]; then
  echo "break-glass-apply.sh: ABORT — expected ${DOPPLER_READ} not found." >&2
  exit 1
fi

GATE_LIB="${REPO_ROOT}/tests/scripts/lib/break-glass-git-data-gate.sh"
REDACT_LIB="${REPO_ROOT}/tests/scripts/lib/tf-redact-random-ids.sh"

# shellcheck source=/dev/null
source "$GATE_LIB" || {
  echo "break-glass-apply.sh: ABORT — failed to source ${GATE_LIB}." >&2
  exit 1
}
# shellcheck source=/dev/null
source "$REDACT_LIB" || {
  echo "break-glass-apply.sh: ABORT — failed to source ${REDACT_LIB}." >&2
  exit 1
}

declare -F break_glass_git_data_gate break_glass_plan_has_changes tf_redact_random_ids >/dev/null 2>&1 || {
  echo "break-glass-apply.sh: ABORT — required helper functions missing after sourcing libraries." >&2
  exit 1
}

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

umask 077
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/soleur-break-glass-apply.XXXXXXXX")" || {
  echo "break-glass-apply.sh: ABORT — failed to create private temp directory." >&2
  exit 1
}
chmod 700 "$TMP_DIR" || {
  rm -rf -- "$TMP_DIR"
  echo "break-glass-apply.sh: ABORT — failed to chmod 700 temp directory." >&2
  exit 1
}
TMP_DIR="$(cd -P -- "$TMP_DIR" && pwd)" || {
  echo "break-glass-apply.sh: ABORT — failed to canonicalize temp directory." >&2
  exit 1
}
assert_fixture_dir "$TMP_DIR"
if [[ "$TMP_DIR" == "$REPO_ROOT" || "$TMP_DIR" == "${REPO_ROOT}/"* ]]; then
  rm -rf -- "$TMP_DIR"
  echo "break-glass-apply.sh: ABORT — refusing TMPDIR inside repository checkout (${REPO_ROOT}); plaintext plan artifacts must stay outside the git working tree." >&2
  exit 1
fi

# shellcheck disable=SC2329 # invoked via trap below
_bg_cleanup() {
  if [[ -n "${TMP_DIR:-}" && -d "${TMP_DIR}" ]]; then
    rm -rf -- "${TMP_DIR}"
  fi
}
trap '_bg_cleanup' EXIT
trap '_bg_cleanup; exit 130' INT
trap '_bg_cleanup; exit 143' TERM
trap '_bg_cleanup; exit 129' HUP

PLAN_BIN="${TMP_DIR}/tfplan"
PLAN_JSON="${TMP_DIR}/tfplan.json"
SHOW_ERR="${TMP_DIR}/show.err"

cd "$INFRA_DIR" || {
  echo "break-glass-apply.sh: ABORT — cannot cd to ${INFRA_DIR}." >&2
  exit 1
}

bash "$DOPPLER_READ" tfapply plan -no-color -input=false -out="$PLAN_BIN" "$@" </dev/null 2>&1 | tf_redact_random_ids
pipe_rc=("${PIPESTATUS[@]}")
plan_rc="${pipe_rc[0]}"
redact_rc="${pipe_rc[1]}"

if [[ "$plan_rc" -ne 0 || "$redact_rc" -ne 0 || ! -s "$PLAN_BIN" ]]; then
  echo "break-glass-apply.sh: ABORT — terraform plan failed (plan_rc=${plan_rc}, redact_rc=${redact_rc})." >&2
  if [[ "$plan_rc" -ne 0 ]]; then
    exit "$plan_rc"
  fi
  exit 1
fi

assert_fixture_dir "$PLAN_JSON"
show_rc=0
terraform show -json -no-color "$PLAN_BIN" </dev/null > "$PLAN_JSON" 2> "$SHOW_ERR" || show_rc=$?
if [[ -s "$SHOW_ERR" ]]; then
  tf_redact_random_ids < "$SHOW_ERR" >&2 || true
fi
if [[ "$show_rc" -ne 0 || ! -s "$PLAN_JSON" ]]; then
  echo "break-glass-apply.sh: ABORT — terraform show -json failed (show_rc=${show_rc})." >&2
  exit 1
fi

if ! break_glass_git_data_gate "$PLAN_JSON"; then
  exit 1
fi

hc_rc=0
break_glass_plan_has_changes "$PLAN_JSON" || hc_rc=$?

# Remove plaintext JSON and show stderr immediately after grading so secret-bearing
# plan material does not linger on disk across the indefinite stdin confirmation wait.
rm -f -- "$PLAN_JSON" "$SHOW_ERR"

if [[ "$hc_rc" -eq 1 ]]; then
  echo "break-glass-apply.sh: No changes to apply."
  exit 0
fi
if [[ "$hc_rc" -ne 0 ]]; then
  echo "break-glass-apply.sh: ABORT — could not classify plan changes (malformed output_changes or resource_changes). Refusing to apply." >&2
  exit 1
fi

{
  echo ""
  echo "break-glass-apply.sh: git-data refusal gate PASSED. Review the plan above carefully (also verify inngest, bastion, and app.soleur.ai load balancer per ADR-096 / cf-lb-a-record-gaplessness-verify.md)."
  echo "Only 'yes' will be accepted to approve."
  echo ""
} >&2

soleur_op_ack_or_die "Apply this graded plan to apps/web-platform/infra now? Type 'yes': "

bash "$DOPPLER_READ" tfapply apply -no-color -input=false ${APPLY_ARGS[@]+"${APPLY_ARGS[@]}"} "$PLAN_BIN" </dev/null 2>&1 | tf_redact_random_ids
pipe_rc=("${PIPESTATUS[@]}")
apply_rc="${pipe_rc[0]}"
redact_rc="${pipe_rc[1]}"

if [[ "$apply_rc" -ne 0 || "$redact_rc" -ne 0 ]]; then
  echo "break-glass-apply.sh: ABORT — terraform apply failed (apply_rc=${apply_rc}, redact_rc=${redact_rc})." >&2
  if [[ "$apply_rc" -ne 0 ]]; then
    exit "$apply_rc"
  fi
  exit 1
fi

exit 0
