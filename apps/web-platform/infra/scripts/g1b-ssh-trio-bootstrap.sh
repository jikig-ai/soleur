#!/usr/bin/env bash
# SOLEUR-GENERATED-OPERATOR-SCRIPT v2
#
# Staged operator bootstrap script for G1b (#10582, ADR-241 D10/D11, ADR-264, ADR-320):
#   - Stage O-SSH-1 (`--stage seed`): verify `ssh-bridge` branch policy, hash-equal copy the
#     SSH trio into `soleur-ssh-bridge/prd`, mint `ssh-bridge-read`, and set
#     `DOPPLER_TOKEN_SSH_BRIDGE` on the 4 Tier-B GitHub environments (idempotent on partial
#     `gh secret set` failure without minting duplicate tokens; revokes old token only AFTER
#     all 4 environments succeed).
#   - Pre-PR-C (`--stage mint-ssh-key`): mint a fresh ED25519 keypair in 0700 user state dir
#     (never `/tmp`) and print only the non-secret public key for `local.ci_ssh_public_keys`.
#   - Stage O-SSH-2 (`--stage promote-ssh-key`, `--stage delete-tier-a`): retain `old_priv`
#     with SHA-256 fingerprint, verify PR-C Stage 2 step conclusions via `gh run view --json`,
#     guard against vacuous self-promotion, probe `new_priv` on both `web-1` and `web-2`,
#     write `DEPLOY_SSH_PRIVATE_KEY` byte-exact to `soleur-ssh-bridge/prd` with SHA-256
#     readback, shred `new_priv`, and delete remaining Tier-A SSH trio copies from
#     `soleur/prd_terraform`.
#   - Stage O-SSH-3 (`--stage verify-old-rejected`): fingerprint-verify retained `old_priv`,
#     prove `Permission denied (publickey)` on both `web-1` and `web-2`, then shred `old_priv`.
#
# Usage:
#   bash g1b-ssh-trio-bootstrap.sh --list
#   bash g1b-ssh-trio-bootstrap.sh --stage <name>
#   bash g1b-ssh-trio-bootstrap.sh --stage <name> --apply --plan-digest <digest> [--rotate-token]
#
# Never prints secret values, private keys, tokens, or raw secret digests.
set -euo pipefail

# --- PROLOGUE (must stay ABOVE the `source` line) ----------------------------
case "$-" in
  *x*)
    printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n'
    exit 78
    ;;
esac

unset SSLKEYLOGFILE
set -f

# --- the stage table ---------------------------------------------------------
# SOLEUR-STAGE seed|write|Copies the live SSH trio from soleur/prd_terraform into soleur-ssh-bridge/prd, mints ssh-bridge-read, and sets DOPPLER_TOKEN_SSH_BRIDGE on the four Tier-B GitHub environments.|Delete DOPPLER_TOKEN_SSH_BRIDGE from the four environments, revoke ssh-bridge-read, and clear soleur-ssh-bridge/prd; live workflows still read soleur/prd_terraform until PR-B merges.
# SOLEUR-STAGE mint-ssh-key|write|Generates a fresh ED25519 CI SSH keypair in a 0700 user state directory outside /tmp and prints only the non-secret public key for PR-C.|Shred the local private key file in the state directory; production hosts and Doppler are not modified by this stage.
# SOLEUR-STAGE promote-ssh-key|write|Retains the current SSH private key, verifies the new key authenticates on web-1 and web-2, writes DEPLOY_SSH_PRIVATE_KEY to soleur-ssh-bridge/prd, and shreds the local new private key.|Restore soleur-ssh-bridge/prd DEPLOY_SSH_PRIVATE_KEY from the retained old private key in the state directory while both keys remain authorized on web-1 and web-2.
# SOLEUR-STAGE delete-tier-a|write|Deletes CI_SSH_ACCESS_TOKEN_ID, CI_SSH_ACCESS_TOKEN_SECRET, and any remaining DEPLOY_SSH_PRIVATE_KEY from Tier-A soleur/prd_terraform.|Re-seed the names from soleur-ssh-bridge/prd into soleur/prd_terraform only if a rollback before PR-B is required.
# SOLEUR-STAGE verify-old-rejected|write|Verifies the fingerprint-bound retained old private key is rejected with Permission denied (publickey) on web-1 and web-2, then shreds the retained old key and digest file.|No production state is modified by this stage; if the negative probe fails, the retained key is not shredded and host reconciliation must be inspected.

if [[ "${1:-}" == "--list" ]]; then
  grep -a '^# SOLEUR-STAGE ' "${BASH_SOURCE[0]}" | sed 's/^# SOLEUR-STAGE //' | awk -F'|' '{ printf "SOLEUR_BOOTSTRAP_STAGE_DECL stage=%s class=%s\n", $1, $2 }'
  exit 0
fi

# Canonical copy of assert_fixture_dir from plugins/soleur/test/test-helpers.sh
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

# --- library resolution ------------------------------------------------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"
SOLEUR_OP_LIB_BAKED="${REPO_ROOT}/plugins/soleur/scripts/lib/operator-script.sh"

SOLEUR_OP_LIB="${SOLEUR_OP_LIB:-}"
last_rejected="<no candidate was absolute>"
if [[ -n "$SOLEUR_OP_LIB" && "$SOLEUR_OP_LIB" != /* ]]; then
  last_rejected="$SOLEUR_OP_LIB (SOLEUR_OP_LIB must be an absolute path)"
  SOLEUR_OP_LIB=""
fi
if [[ -n "$SOLEUR_OP_LIB" ]] && ! { [[ -f "$SOLEUR_OP_LIB" && ! -L "$SOLEUR_OP_LIB" && -r "$SOLEUR_OP_LIB" && "${SOLEUR_OP_LIB##*/}" == "operator-script.sh" ]] && grep -aq '^soleur_op_stage_gate()' "$SOLEUR_OP_LIB"; }; then
  last_rejected="$SOLEUR_OP_LIB (SOLEUR_OP_LIB must name a regular readable operator-script.sh that defines the staged gate)"
  SOLEUR_OP_LIB=""
fi
if [[ -z "$SOLEUR_OP_LIB" ]]; then
  for candidate in \
    "${CLAUDE_PLUGIN_ROOT:-/nonexistent}/scripts/lib/operator-script.sh" \
    "$SOLEUR_OP_LIB_BAKED"
  do
    [[ "$candidate" == /* ]] || continue
    if [[ -r "$candidate" ]] && grep -aq '^soleur_op_stage_gate()' "$candidate"; then SOLEUR_OP_LIB="$candidate"; break; fi
    last_rejected="$candidate"
  done
fi

if [[ -z "$SOLEUR_OP_LIB" || ! -r "$SOLEUR_OP_LIB" ]]; then
  printf 'SOLEUR_BOOTSTRAP_LIB_MISSING path=%s\n' "${SOLEUR_OP_LIB:-$last_rejected}"
  printf 'Install or update the Soleur plugin, or set SOLEUR_OP_LIB to the absolute path of the library.\n'
  exit 64
fi
unset last_rejected

# shellcheck source=../../../../plugins/soleur/scripts/lib/operator-script.sh disable=SC1091
source "$SOLEUR_OP_LIB"

[[ ${SOLEUR_OP_LIB_API:-0} -eq 1 ]] || {
  printf 'SOLEUR_BOOTSTRAP_LIB_INCOMPATIBLE need=1 got=%s\n' "${SOLEUR_OP_LIB_API:-0}"
  exit 64
}
declare -F soleur_op_stage_gate >/dev/null 2>&1 || {
  printf 'SOLEUR_BOOTSTRAP_LIB_INCOMPATIBLE need=stage-1 got=%s\n' "${SOLEUR_OP_LIB_API:-0}"
  exit 64
}

# --- configuration -----------------------------------------------------------
readonly GH_REPO="${G1B_GH_REPO:-jikig-ai/soleur}"
readonly TIER_A_PROJECT="soleur"
readonly TIER_A_CONFIG="prd_terraform"
readonly TIER_B_PROJECT="soleur-ssh-bridge"
readonly TIER_B_CONFIG="prd"
readonly TOKEN_NAME="ssh-bridge-read"
readonly SECRET_NAME="DOPPLER_TOKEN_SSH_BRIDGE"
readonly SSH_TRIO_NAMES=(DEPLOY_SSH_PRIVATE_KEY CI_SSH_ACCESS_TOKEN_ID CI_SSH_ACCESS_TOKEN_SECRET)
readonly TARGET_ENVS=(ssh-bridge infra-privileged web-platform-infra-apply workspaces-luks-cutover)
readonly CI_SSH_TF="${G1B_CI_SSH_TF:-${REPO_ROOT}/apps/web-platform/infra/ci-ssh-key.tf}"
readonly SSH_HOSTS=(web-1 web-2)

STATE_DIR="${G1B_STATE_DIR:-${XDG_STATE_HOME:-${HOME:-/nonexistent}/.local/state}/soleur-rotation-10582}"
ENV_FILE="${ENV_FILE:-${STATE_DIR}/.env}"
: "${SOLEUR_BOOTSTRAP_LEDGER:=${STATE_DIR}/bootstrap-runs.jsonl}"
export SOLEUR_BOOTSTRAP_LEDGER

usage() {
  cat <<USAGE
Usage: g1b-ssh-trio-bootstrap.sh --list
       g1b-ssh-trio-bootstrap.sh --stage <name>
       g1b-ssh-trio-bootstrap.sh --stage <name> --apply --plan-digest <digest> [--rotate-token]
       g1b-ssh-trio-bootstrap.sh --reset <KEY> | --help

Stages: seed, mint-ssh-key, promote-ssh-key, delete-tier-a, verify-old-rejected.
There is no run-all mode and no flag that approves a write by itself.

Environment overrides (O-SSH-2 / O-SSH-3):
  G1B_STATE_DIR=<abs-path>       0700 state directory outside /tmp (default: ~/.local/state/soleur-rotation-10582)
  G1B_SSH_CONFIG=<path>          SSH config file routing web-1/web-2 over Cloudflare Tunnel
  G1B_SSH_PROBE_CMD=<cmd>        Optional probe command invoked as <cmd> <host> <key_file>
  G1B_PRC_RUN_ID=<run-id>        Pin a specific apply-web-platform-infra.yml run id for PR-C Stage 2 check
USAGE
}

# --- argument validation -----------------------------------------------------
ORIG_ARGV=("$@")
STAGE=""
APPLY=0
PLAN_DIGEST=""
ROTATE_TOKEN=0
RESET_KEY=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --stage) STAGE="${2:-}"; [[ -n "$STAGE" ]] || { echo "Error: --stage needs a stage name (--list shows them)" >&2; usage >&2; exit 1; }; shift 2 ;;
    --apply) APPLY=1; shift ;;
    --plan-digest) PLAN_DIGEST="${2:-}"; [[ -n "$PLAN_DIGEST" ]] || { echo "Error: --plan-digest needs the digest the plan printed" >&2; usage >&2; exit 1; }; shift 2 ;;
    --rotate-token) ROTATE_TOKEN=1; shift ;;
    --reset) RESET_KEY="${2:-}"; [[ -n "$RESET_KEY" ]] || { echo "Error: --reset needs a KEY" >&2; usage >&2; exit 1; }; shift 2 ;;
    --list) soleur_op_list "${BASH_SOURCE[0]}"; exit 0 ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 1 ;;
  esac
done

# --- refuse /tmp, /private/tmp, /dev/shm, relative paths, or symlinks --------
assert_fixture_dir "$STATE_DIR"
STATE_DIR_RESOLVED="$(readlink -m -- "$STATE_DIR" 2>/dev/null || readlink -f -- "$STATE_DIR" 2>/dev/null || printf '%s' "$STATE_DIR")"
for _sd in "$STATE_DIR" "$STATE_DIR_RESOLVED"; do
  case "$_sd" in
    /tmp|/tmp/*|/private/tmp|/private/tmp/*|/dev/shm|/dev/shm/*)
      printf 'SOLEUR_BOOTSTRAP_BAD_ARG key=G1B_STATE_DIR reason=tmpfs-refused\n'
      printf 'State directory must live outside /tmp, /private/tmp, and /dev/shm (use ~/.local/state/soleur-rotation-10582).\n'
      exit 64
      ;;
  esac
done
unset _sd

# --- credentials file gitignore check ----------------------------------------
env_not_ignored() {
  local dir; dir="$(dirname "$1")"
  git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 1
  ! git -C "$dir" check-ignore -q "$1"
}
ENV_FILE_RESOLVED="$(readlink -f -- "$ENV_FILE" 2>/dev/null || printf '%s' "$ENV_FILE")"
for probe in "$ENV_FILE_RESOLVED" "${ENV_FILE_RESOLVED}.tmp.XXXXXX"; do
  if env_not_ignored "$probe"; then
    printf 'SOLEUR_BOOTSTRAP_ENV_NOT_IGNORED path=%s\n' "$probe"
    printf 'The credentials file would be committed. Add it to .gitignore first.\n'
    exit 64
  fi
done
unset probe

if [[ -n "$RESET_KEY" ]]; then
  soleur_op_env_reset "$ENV_FILE" "$RESET_KEY"
  soleur_op_green "Forgot ${RESET_KEY}. Re-run the stage to be asked for it again."
  exit 0
fi

if [[ -z "$STAGE" ]]; then
  printf 'SOLEUR_BOOTSTRAP_STAGE_REQUIRED\n'
  printf 'Pick one stage with --stage <name>; this script has no run-all mode. The stages are:\n'
  soleur_op_list "${BASH_SOURCE[0]}"
  exit 64
fi

# --- terminal outcome --------------------------------------------------------
SCRIPT_PATH="${SCRIPT_DIR}/$(basename "${BASH_SOURCE[0]}")"
SCRIPT_REAL="$(soleur_approval_realpath "${BASH_SOURCE[0]}")"
CURRENT_STAGE_INDEX=0
CURRENT_STAGE_NAME=""
STAGE_CHANGED=""
mark_changed() { STAGE_CHANGED="${STAGE_CHANGED:+${STAGE_CHANGED}; }$1"; }
on_exit() {
  local rc=$?
  [[ "$rc" -ne 0 && "$CURRENT_STAGE_INDEX" -gt 0 ]] || return 0
  if [[ -n "${SOLEUR_OP_REFUSED:-}" ]]; then
    soleur_op_stage_end "$CURRENT_STAGE_INDEX" "$CURRENT_STAGE_NAME" refused "$rc"
    return 0
  fi
  printf 'SOLEUR_BOOTSTRAP_STAGE_FAILED stage=%s rc=%s\n' "$CURRENT_STAGE_NAME" "$rc"
  if [[ -n "${SOLEUR_OP_WRITE_MAY_HAVE_LANDED:-}" ]]; then
    printf 'Stopped during stage %s. A credential may already have been written — check it and revoke it if you did not mean to. Run the stage again to see where it stands: bash %s --stage %s\n' \
      "$CURRENT_STAGE_NAME" "$SCRIPT_PATH" "$CURRENT_STAGE_NAME"
  elif [[ -n "$STAGE_CHANGED" ]]; then
    printf 'Stopped during stage %s AFTER it may have changed production: %s. Read the lines above before re-running. Run the stage again to see where it stands: bash %s --stage %s\n' \
      "$CURRENT_STAGE_NAME" "$STAGE_CHANGED" "$SCRIPT_PATH" "$CURRENT_STAGE_NAME"
  else
    printf 'Stopped during stage %s. Nothing else was changed. Run the stage again: bash %s --stage %s\n' \
      "$CURRENT_STAGE_NAME" "$SCRIPT_PATH" "$CURRENT_STAGE_NAME"
  fi
  soleur_op_stage_end "$CURRENT_STAGE_INDEX" "$CURRENT_STAGE_NAME" failed "$rc"
}
trap on_exit EXIT

# =============================================================================
# HELPERS
# =============================================================================

ensure_state_dir() {
  assert_fixture_dir "$STATE_DIR"
  if [[ -L "$STATE_DIR" ]]; then
    printf 'Refusing symlink state directory: %s\n' "$STATE_DIR" >&2
    return 1
  fi
  mkdir -p "$STATE_DIR"
  chmod 700 "$STATE_DIR"
}

# write_secret_file <abs-path>: refuses symlinks, removes any stale target, creates 0600 file
# BEFORE writing stdin bytes so no secret ever touches a looser-mode file.
write_secret_file() {
  local dst="$1"
  assert_fixture_dir "$dst"
  if [[ -L "$dst" ]]; then
    printf 'Refusing to write secret to symlink: %s\n' "$dst" >&2
    return 1
  fi
  rm -f -- "$dst"
  (umask 077; : > "$dst")
  chmod 600 "$dst"
  cat > "$dst"
}

shred_file() {
  local p="$1"
  [[ -e "$p" || -L "$p" ]] || return 0
  if [[ ! -L "$p" ]] && command -v shred >/dev/null 2>&1; then
    shred -u -- "$p"
  else
    rm -f -- "$p"
  fi
}

sha256_str() {
  printf '%s' "$1" | soleur_approval_sha256
}

sha256_file() {
  soleur_approval_sha256 < "$1"
}

# doppler_names <project> <config>: newline-separated secret names, rc 1 on unreadable.
doppler_names() {
  local raw=""
  raw="$(doppler secrets --only-names --json -p "$1" -c "$2" 2>/dev/null)" || return 1
  [[ -n "$raw" ]] || return 1
  printf '%s' "$raw" | jq -r 'if type == "object" then keys[] else error("shape") end' 2>/dev/null
}

# doppler_get_exact_x <project> <config> <name>: prints exact secret bytes + trailing sentinel 'x'
# so command substitution preserves trailing newlines (e.g. OpenSSH private keys).
doppler_get_exact_x() {
  local raw=""
  raw="$(doppler secrets get "$3" --plain --raw -p "$1" -c "$2" 2>/dev/null && printf x)" || return 1
  [[ "$raw" != "x" && -n "$raw" ]] || return 1
  printf '%s' "$raw"
}

# doppler_set_verified <project> <config> <name> <value>: stdin write + SHA-256 readback equality.
# Preserves exact bytes (including trailing newlines) and never prints the value or its digest.
doppler_set_verified() {
  local proj="$1" cfg="$2" name="$3" val="$4" want="" rb_x="" rb="" got=""
  want="$(sha256_str "$val")"
  printf '%s' "$val" | doppler secrets set "$name" --silent --no-interactive -p "$proj" -c "$cfg" >/dev/null 2>&1 || return 1
  rb_x="$(doppler_get_exact_x "$proj" "$cfg" "$name")" || return 1
  rb="${rb_x%x}"
  rb_x=""
  got="$(sha256_str "$rb")"
  rb=""
  [[ "$want" == "$got" ]]
}

# doppler_set_file_verified <project> <config> <name> <file>: streams file directly to Doppler stdin
# (preserving exact trailing newline bytes) and verifies SHA-256 readback equality.
doppler_set_file_verified() {
  local proj="$1" cfg="$2" name="$3" src_file="$4" want="" rb_x="" rb="" got=""
  want="$(sha256_file "$src_file")"
  doppler secrets set "$name" --silent --no-interactive -p "$proj" -c "$cfg" < "$src_file" >/dev/null 2>&1 || return 1
  rb_x="$(doppler_get_exact_x "$proj" "$cfg" "$name")" || return 1
  rb="${rb_x%x}"
  rb_x=""
  got="$(sha256_str "$rb")"
  rb=""
  [[ "$want" == "$got" ]]
}

# doppler_token_slugs <project> <config> <token_name>: newline-separated slugs matching token_name.
doppler_token_slugs() {
  local raw=""
  raw="$(doppler configs tokens -p "$1" -c "$2" --json 2>/dev/null)" || return 1
  printf '%s' "${raw:-[]}" | jq -r --arg n "$3" '(. // []) | map(select(.name == $n) | .slug) | .[]' 2>/dev/null
}

# cached_token_is_live <token-file>: rc 0 iff the cached token can list soleur-ssh-bridge/prd.
cached_token_is_live() {
  local f="$1" tok="" rc=0
  [[ -f "$f" && ! -L "$f" && -s "$f" ]] || return 1
  tok="$(cat "$f")"
  [[ -n "$tok" ]] || return 1
  DOPPLER_TOKEN="$tok" doppler secrets --only-names --json -p "$TIER_B_PROJECT" -c "$TIER_B_CONFIG" >/dev/null 2>&1 || rc=$?
  tok=""
  [[ "$rc" -eq 0 ]]
}

# gh_env_has_secret <env> <secret_name>:
#   rc 0 = secret present
#   rc 1 = API succeeded, secret absent
#   rc 2 = gh api failed (caller MUST fail closed, never treat as absent)
gh_env_has_secret() {
  local names="" rc=0
  names="$(gh api "repos/${GH_REPO}/environments/$1/secrets" --paginate --jq '.secrets[].name' 2>/dev/null)" || rc=$?
  if [[ "$rc" -ne 0 ]]; then
    return 2
  fi
  if grep -qxF -- "$2" <<<"$names"; then
    return 0
  fi
  return 1
}

# gh_set_env_secret <env>: reads secret from stdin, writes to literal Tier-B --env (G7d pin).
gh_set_env_secret() {
  case "$1" in
    ssh-bridge)
      gh secret set "$SECRET_NAME" --repo "$GH_REPO" --env ssh-bridge ;;
    infra-privileged)
      gh secret set "$SECRET_NAME" --repo "$GH_REPO" --env infra-privileged ;;
    web-platform-infra-apply)
      gh secret set "$SECRET_NAME" --repo "$GH_REPO" --env web-platform-infra-apply ;;
    workspaces-luks-cutover)
      gh secret set "$SECRET_NAME" --repo "$GH_REPO" --env workspaces-luks-cutover ;;
    *)
      printf 'Refusing non-Tier-B environment: %s\n' "$1" >&2
      return 1 ;;
  esac
}

# check_ssh_bridge_branch_policy: rc 0 iff ssh-bridge enforces custom_branch_policies=true and ONLY branch=main.
check_ssh_bridge_branch_policy() {
  local env_json="" pol_json=""
  env_json="$(gh api "repos/${GH_REPO}/environments/ssh-bridge" 2>/dev/null)" || return 1
  printf '%s' "$env_json" | jq -e '.deployment_branch_policy.custom_branch_policies == true and (.deployment_branch_policy.protected_branches // false) == false' >/dev/null 2>&1 || return 1
  pol_json="$(gh api "repos/${GH_REPO}/environments/ssh-bridge/deployment-branch-policies" 2>/dev/null)" || return 1
  printf '%s' "$pol_json" | jq -e '(.total_count // (.branch_policies | length)) == 1 and (.branch_policies | length) == 1 and .branch_policies[0].name == "main" and .branch_policies[0].type == "branch"' >/dev/null 2>&1 || return 1
}

# tf_second_ci_ssh_pubkey: prints local.ci_ssh_public_keys[1] from CI_SSH_TF if present, else empty.
tf_second_ci_ssh_pubkey() {
  [[ -f "$CI_SSH_TF" ]] || return 0
  grep -q 'ci_ssh_public_keys' "$CI_SSH_TF" || return 0
  awk '/ci_ssh_public_keys[[:space:]]*=/,/\]/' "$CI_SSH_TF" | grep -oE 'ssh-ed25519 [A-Za-z0-9+/=]+' | sed -n '2p' || true
}

# ssh_probe_host <host> <key_file> <expect_mode: accept|reject>
# Uses G1B_SSH_PROBE_CMD hook when provided (for deterministic tests / tunnel wrappers),
# otherwise invokes ssh in BatchMode with IdentitiesOnly=yes.
ssh_probe_host() {
  local host="$1" key_file="$2" expect_mode="$3" out="" rc=0
  if [[ -n "${G1B_SSH_PROBE_CMD:-}" ]]; then
    out="$("$G1B_SSH_PROBE_CMD" "$host" "$key_file" 2>&1)" || rc=$?
  else
    local target="${G1B_SSH_USER:-root}@${host}"
    local -a extra=()
    [[ -z "${G1B_SSH_CONFIG:-}" ]] || extra=(-F "$G1B_SSH_CONFIG")
    out="$(ssh ${extra[@]+"${extra[@]}"} -o BatchMode=yes -o IdentitiesOnly=yes -o ConnectTimeout=15 -i "$key_file" -- "$target" true 2>&1)" || rc=$?
  fi
  if [[ "$expect_mode" == "accept" ]]; then
    if [[ "$rc" -eq 0 ]]; then
      printf 'ssh_probe host=%s expect=accept result=ok\n' "$host"
      return 0
    fi
    printf 'ssh_probe host=%s expect=accept result=failed rc=%s\n' "$host" "$rc"
    return 1
  else
    if [[ "$rc" -ne 0 ]] && grep -qF 'Permission denied (publickey)' <<<"$out"; then
      printf 'ssh_probe host=%s expect=reject result=rejected\n' "$host"
      return 0
    fi
    if [[ "$rc" -eq 0 ]]; then
      printf 'ssh_probe host=%s expect=reject result=unexpected-accept\n' "$host"
    else
      printf 'ssh_probe host=%s expect=reject result=inconclusive rc=%s\n' "$host" "$rc"
    fi
    return 1
  fi
}

# check_prc_stage2_ran: verifies PR-C push-apply Stage 2 completed with ssh_apply_skip=false
# by inspecting structured job/step conclusions via `gh run view --json conclusion,jobs`.
check_prc_stage2_ran() {
  local run_id="${G1B_PRC_RUN_ID:-}" payload=""
  if [[ -z "$run_id" ]]; then
    run_id="$(gh run list --repo "$GH_REPO" --workflow apply-web-platform-infra.yml --branch main --event push --limit 1 --json databaseId,conclusion --jq '.[0] | select(.conclusion == "success") | .databaseId // empty' 2>/dev/null)" || return 1
  fi
  [[ -n "$run_id" ]] || return 1
  payload="$(gh run view "$run_id" --repo "$GH_REPO" --json conclusion,jobs 2>/dev/null)" || return 1
  printf '%s' "$payload" | jq -e '
    .conclusion == "success"
    and any(.jobs[];
      .name == "apply"
      and .conclusion == "success"
      and any(.steps[]; .name == "CF Tunnel SSH bridge (gated)" and .conclusion == "success")
      and any(.steps[]; .name == "Terraform apply (SSH-provisioned resources, over the bridge)" and .conclusion == "success")
      and any(.steps[]; .name == "Notify ops — SSH stage skipped, nothing delivered (#7539)" and .conclusion == "skipped")
    )
  ' >/dev/null 2>&1
}

# =============================================================================
# STAGES
# =============================================================================

# --- Stage 1: seed (O-SSH-1) -------------------------------------------------
plan_seed() {
  soleur_op_require_bins doppler gh
  if ! doppler projects get "$TIER_B_PROJECT" >/dev/null 2>&1; then
    soleur_op_precondition_failed seed pr-a "Doppler project ${TIER_B_PROJECT} is not created yet. Merge and apply PR-A first."
  fi
  if ! check_ssh_bridge_branch_policy; then
    soleur_op_precondition_failed seed pr-a "GitHub environment ssh-bridge does not enforce custom_branch_policies=true with branch_pattern=main only. Merge and apply PR-A first."
  fi
  local ta_names="" tb_names=""
  ta_names="$(doppler_names "$TIER_A_PROJECT" "$TIER_A_CONFIG")" \
    || soleur_op_precondition_failed seed pr-a "Cannot list secrets in ${TIER_A_PROJECT}/${TIER_A_CONFIG}."
  tb_names="$(doppler_names "$TIER_B_PROJECT" "$TIER_B_CONFIG")" \
    || soleur_op_precondition_failed seed pr-a "Cannot list secrets in ${TIER_B_PROJECT}/${TIER_B_CONFIG}."

  local name src_x src_val dst_x dst_val
  for name in "${SSH_TRIO_NAMES[@]}"; do
    if ! grep -qxF -- "$name" <<<"$ta_names"; then
      if grep -qxF -- "$name" <<<"$tb_names"; then
        continue
      fi
      soleur_op_precondition_failed seed pr-a "Required secret ${name} is absent from both ${TIER_A_PROJECT}/${TIER_A_CONFIG} and ${TIER_B_PROJECT}/${TIER_B_CONFIG}."
    fi
    src_x="$(doppler_get_exact_x "$TIER_A_PROJECT" "$TIER_A_CONFIG" "$name")" \
      || soleur_op_precondition_failed seed pr-a "Cannot read ${name} from ${TIER_A_PROJECT}/${TIER_A_CONFIG}."
    src_val="${src_x%x}"
    src_x=""
    dst_val=""
    if grep -qxF -- "$name" <<<"$tb_names"; then
      dst_x="$(doppler_get_exact_x "$TIER_B_PROJECT" "$TIER_B_CONFIG" "$name" || true)"
      dst_val="${dst_x%x}"
      dst_x=""
    fi
    if [[ -z "$dst_val" || "$(sha256_str "$src_val")" != "$(sha256_str "$dst_val")" ]]; then
      soleur_op_plan_op copy-secret "${TIER_B_PROJECT}/${TIER_B_CONFIG}:${name}"
    fi
    src_val="" dst_val=""
  done

  local slugs="" env="" missing_envs=() has_rc=0
  slugs="$(doppler_token_slugs "$TIER_B_PROJECT" "$TIER_B_CONFIG" "$TOKEN_NAME")" \
    || soleur_op_precondition_failed seed pr-a "Cannot list Doppler service tokens on ${TIER_B_PROJECT}/${TIER_B_CONFIG}."

  for env in "${TARGET_ENVS[@]}"; do
    if [[ "$ROTATE_TOKEN" == "1" ]]; then
      missing_envs+=("$env")
    else
      has_rc=0
      gh_env_has_secret "$env" "$SECRET_NAME" || has_rc=$?
      if [[ "$has_rc" -eq 2 ]]; then
        soleur_op_precondition_failed seed pr-a "Cannot query GitHub environment secrets on ${env} (gh api error); refusing to plan token mint or rotation."
      elif [[ "$has_rc" -ne 0 ]]; then
        missing_envs+=("$env")
      fi
    fi
  done

  local cached_token="${STATE_DIR}/ssh-bridge-read.token"
  if [[ "$ROTATE_TOKEN" == "1" || -z "$slugs" ]]; then
    soleur_op_plan_op mint-token "${TIER_B_PROJECT}/${TIER_B_CONFIG}:${TOKEN_NAME}"
    for env in "${TARGET_ENVS[@]}"; do
      soleur_op_plan_op set-env-secret "${env}:${SECRET_NAME}"
    done
    if [[ -n "$slugs" ]]; then
      soleur_op_plan_op revoke-prior-token "${TIER_B_PROJECT}/${TIER_B_CONFIG}:${TOKEN_NAME}"
    fi
  elif [[ "${#missing_envs[@]}" -gt 0 ]]; then
    if cached_token_is_live "$cached_token"; then
      for env in "${missing_envs[@]}"; do
        soleur_op_plan_op set-env-secret "${env}:${SECRET_NAME}"
      done
    else
      soleur_op_plan_op mint-token "${TIER_B_PROJECT}/${TIER_B_CONFIG}:${TOKEN_NAME}"
      for env in "${TARGET_ENVS[@]}"; do
        soleur_op_plan_op set-env-secret "${env}:${SECRET_NAME}"
      done
      soleur_op_plan_op revoke-prior-token "${TIER_B_PROJECT}/${TIER_B_CONFIG}:${TOKEN_NAME}"
    fi
  elif [[ -e "$cached_token" || -L "$cached_token" ]]; then
    soleur_op_plan_op shred-cached-token "$cached_token"
  fi
}

apply_seed() {
  soleur_op_require_bins doppler gh
  ensure_state_dir
  local ta_names="" tb_names="" name src_x src_val dst_x dst_val
  ta_names="$(doppler_names "$TIER_A_PROJECT" "$TIER_A_CONFIG")"
  tb_names="$(doppler_names "$TIER_B_PROJECT" "$TIER_B_CONFIG")"

  for name in "${SSH_TRIO_NAMES[@]}"; do
    grep -qxF -- "$name" <<<"$ta_names" || continue
    src_x="$(doppler_get_exact_x "$TIER_A_PROJECT" "$TIER_A_CONFIG" "$name")"
    src_val="${src_x%x}"
    src_x=""
    dst_val=""
    if grep -qxF -- "$name" <<<"$tb_names"; then
      dst_x="$(doppler_get_exact_x "$TIER_B_PROJECT" "$TIER_B_CONFIG" "$name" || true)"
      dst_val="${dst_x%x}"
      dst_x=""
    fi
    if [[ -z "$dst_val" || "$(sha256_str "$src_val")" != "$(sha256_str "$dst_val")" ]]; then
      mark_changed "copied ${name} to ${TIER_B_PROJECT}/${TIER_B_CONFIG}"
      if ! doppler_set_verified "$TIER_B_PROJECT" "$TIER_B_CONFIG" "$name" "$src_val"; then
        src_val="" dst_val=""
        printf 'Failed to write or hash-verify %s in %s/%s.\n' "$name" "$TIER_B_PROJECT" "$TIER_B_CONFIG"
        return 1
      fi
      printf 'seed_copy name=%s target=%s/%s verify=sha256-equal\n' "$name" "$TIER_B_PROJECT" "$TIER_B_CONFIG"
    fi
    src_val="" dst_val=""
  done

  local slugs="" slug="" env="" missing_envs=() has_rc=0
  slugs="$(doppler_token_slugs "$TIER_B_PROJECT" "$TIER_B_CONFIG" "$TOKEN_NAME")"
  for env in "${TARGET_ENVS[@]}"; do
    if [[ "$ROTATE_TOKEN" == "1" ]]; then
      missing_envs+=("$env")
    else
      has_rc=0
      gh_env_has_secret "$env" "$SECRET_NAME" || has_rc=$?
      if [[ "$has_rc" -eq 2 ]]; then
        printf 'Cannot query GitHub environment secrets on %s (gh api error); aborting before any token mutation.\n' "$env"
        return 1
      elif [[ "$has_rc" -ne 0 ]]; then
        missing_envs+=("$env")
      fi
    fi
  done

  local cached_token="${STATE_DIR}/ssh-bridge-read.token"
  local tok="" envs_to_write=() revoke_after=0
  if [[ "$ROTATE_TOKEN" == "1" || -z "$slugs" ]] || { [[ "${#missing_envs[@]}" -gt 0 ]] && ! cached_token_is_live "$cached_token"; }; then
    mark_changed "minted ${TOKEN_NAME} on ${TIER_B_PROJECT}/${TIER_B_CONFIG}"
    tok="$(doppler configs tokens create "$TOKEN_NAME" -p "$TIER_B_PROJECT" -c "$TIER_B_CONFIG" --access read --plain 2>/dev/null)" || return 1
    [[ -n "$tok" ]] || return 1
    printf '%s' "$tok" | write_secret_file "$cached_token"
    envs_to_write=("${TARGET_ENVS[@]}")
    if [[ -n "$slugs" ]]; then
      revoke_after=1
    fi
  elif [[ "${#missing_envs[@]}" -gt 0 ]]; then
    tok="$(cat "$cached_token")"
    [[ -n "$tok" ]] || return 1
    envs_to_write=("${missing_envs[@]}")
  elif [[ -e "$cached_token" || -L "$cached_token" ]]; then
    shred_file "$cached_token"
    printf 'seed_cached_token status=shredded\n'
  fi

  if [[ "${#envs_to_write[@]}" -gt 0 ]]; then
    for env in "${envs_to_write[@]}"; do
      mark_changed "set ${SECRET_NAME} on environment ${env}"
      if ! printf '%s' "$tok" | gh_set_env_secret "$env" >/dev/null 2>&1; then
        tok=""
        printf 'Failed to set %s on environment %s; cached token retained for idempotent retry without minting a duplicate.\n' "$SECRET_NAME" "$env"
        return 1
      fi
      printf 'seed_env_secret env=%s name=%s status=ok\n' "$env" "$SECRET_NAME"
    done
    tok=""
    # Revoke prior token slugs ONLY AFTER all 4 GitHub environments carry the new token
    # (zero outage on partial failure; fail loud if revoke fails).
    if [[ "$revoke_after" -eq 1 && -n "$slugs" ]]; then
      mark_changed "revoked prior ${TOKEN_NAME} tokens on ${TIER_B_PROJECT}/${TIER_B_CONFIG}"
      while IFS= read -r slug; do
        [[ -n "$slug" ]] || continue
        if ! doppler configs tokens revoke "$slug" -p "$TIER_B_PROJECT" -c "$TIER_B_CONFIG" >/dev/null 2>&1; then
          printf 'Failed to revoke prior %s token slug=%s on %s/%s.\n' "$TOKEN_NAME" "$slug" "$TIER_B_PROJECT" "$TIER_B_CONFIG"
          return 1
        fi
        printf 'seed_token_revoke slug=%s status=revoked\n' "$slug"
      done <<<"$slugs"
    fi
    shred_file "$cached_token"
  fi
}

# --- Stage 2: mint-ssh-key (Pre-PR-C) ----------------------------------------
plan_mint_ssh_key() {
  local priv="${STATE_DIR}/new_priv" pub="${STATE_DIR}/new_pub" derived="" second_pub=""
  second_pub="$(tf_second_ci_ssh_pubkey)"
  if [[ -f "$priv" && -f "$pub" ]]; then
    derived="$(ssh-keygen -y -f "$priv" 2>/dev/null | awk '{print $1 " " $2}' || true)"
    if [[ -n "$derived" && "$derived" == "$(awk '{print $1 " " $2}' "$pub")" ]]; then
      if [[ -n "$second_pub" && "$second_pub" != "$derived" ]]; then
        soleur_op_precondition_failed mint-ssh-key mint-ssh-key "Existing new_priv public key does not match local.ci_ssh_public_keys[1] in ci-ssh-key.tf."
      fi
      return 0
    fi
  elif [[ -n "$second_pub" ]]; then
    soleur_op_precondition_failed mint-ssh-key mint-ssh-key "local.ci_ssh_public_keys[1] is already committed in ci-ssh-key.tf, but local new_priv is missing at ${priv}; cannot re-mint a matching private key (mint a new pair and update ci-ssh-key.tf via PR-C2)."
  fi
  soleur_op_plan_op mint-ed25519-key "$priv"
}

apply_mint_ssh_key() {
  ensure_state_dir
  local priv="${STATE_DIR}/new_priv" pub="${STATE_DIR}/new_pub" derived="" pub_line=""
  shred_file "$priv"
  rm -f -- "${priv}.pub" "$pub"
  mark_changed "minted new ED25519 keypair under ${STATE_DIR}"
  ssh-keygen -t ed25519 -N "" -C "soleur-ci-ssh-10582" -f "$priv" >/dev/null 2>&1
  chmod 600 "$priv"
  derived="$(ssh-keygen -y -f "$priv" 2>/dev/null | awk '{print $1 " " $2}')"
  pub_line="$(awk '{print $1 " " $2}' "${priv}.pub")"
  [[ -n "$derived" && "$derived" == "$pub_line" ]] || { shred_file "$priv"; return 1; }
  printf '%s\n' "$derived" | write_secret_file "$pub"
  rm -f -- "${priv}.pub"
  printf 'mint_ssh_key_public=%s\n' "$derived"
}

# --- Stage 3: promote-ssh-key (O-SSH-2) --------------------------------------
plan_promote_ssh_key() {
  soleur_op_require_bins doppler gh
  if [[ -z "${G1B_SSH_PROBE_CMD:-}" ]]; then soleur_op_require_bins ssh; fi
  local new_priv="${STATE_DIR}/new_priv" new_pub="${STATE_DIR}/new_pub"
  if [[ ! -f "$new_priv" || ! -s "$new_priv" ]]; then
    soleur_op_precondition_failed promote-ssh-key mint-ssh-key "Local new_priv is missing at ${new_priv}. Run --stage mint-ssh-key first (or confirm promotion already finished)."
  fi
  if [[ ! -f "$new_pub" || ! -s "$new_pub" ]]; then
    soleur_op_precondition_failed promote-ssh-key mint-ssh-key "Local new_pub is missing at ${new_pub}. Run --stage mint-ssh-key first."
  fi
  local derived="" pub_rec="" second_pub="" cur_x="" cur_val=""
  derived="$(ssh-keygen -y -f "$new_priv" 2>/dev/null | awk '{print $1 " " $2}' || true)"
  pub_rec="$(awk '{print $1 " " $2}' "$new_pub")"
  if [[ -z "$derived" || "$derived" != "$pub_rec" ]]; then
    soleur_op_precondition_failed promote-ssh-key mint-ssh-key "Local new_priv does not match new_pub; refusing promotion."
  fi
  second_pub="$(tf_second_ci_ssh_pubkey)"
  if [[ -n "$second_pub" && "$second_pub" != "$derived" ]]; then
    soleur_op_precondition_failed promote-ssh-key mint-ssh-key "Local new_priv public key does not match local.ci_ssh_public_keys[1] in ci-ssh-key.tf; refusing promotion."
  fi
  cur_x="$(doppler_get_exact_x "$TIER_B_PROJECT" "$TIER_B_CONFIG" DEPLOY_SSH_PRIVATE_KEY)" \
    || soleur_op_precondition_failed promote-ssh-key seed "Cannot read current DEPLOY_SSH_PRIVATE_KEY from ${TIER_B_PROJECT}/${TIER_B_CONFIG}."
  cur_val="${cur_x%x}"
  cur_x=""
  if [[ "$(sha256_file "$new_priv")" == "$(sha256_str "$cur_val")" ]]; then
    cur_val=""
    soleur_op_precondition_failed promote-ssh-key mint-ssh-key "Local new_priv is identical to current DEPLOY_SSH_PRIVATE_KEY in ${TIER_B_PROJECT}/${TIER_B_CONFIG}; refusing vacuous self-promotion."
  fi
  cur_val=""
  if ! check_prc_stage2_ran; then
    soleur_op_precondition_failed promote-ssh-key pr-c "PR-C Stage 2 apply-web-platform-infra.yml push run has not confirmed completed SSH bridge + Stage-2 apply with skip-notify skipped on main."
  fi
  soleur_op_plan_op retain-old-ssh-key "${STATE_DIR}/old_priv"
  soleur_op_plan_op probe-new-ssh-key "$(IFS=,; printf '%s' "${SSH_HOSTS[*]}")"
  soleur_op_plan_op promote-ssh-key "${TIER_B_PROJECT}/${TIER_B_CONFIG}:DEPLOY_SSH_PRIVATE_KEY"
  soleur_op_plan_op shred-new-priv "$new_priv"
}

apply_promote_ssh_key() {
  soleur_op_require_bins doppler gh
  if [[ -z "${G1B_SSH_PROBE_CMD:-}" ]]; then soleur_op_require_bins ssh; fi
  ensure_state_dir
  local new_priv="${STATE_DIR}/new_priv" new_pub="${STATE_DIR}/new_pub"
  local old_priv="${STATE_DIR}/old_priv" old_sha="${STATE_DIR}/old_priv.sha256"
  local cur_x="" cur_val="" derived="" pub_rec="" second_pub="" host=""

  # 0. Re-verify key identity & non-vacuous rotation before any mutation.
  derived="$(ssh-keygen -y -f "$new_priv" 2>/dev/null | awk '{print $1 " " $2}' || true)"
  pub_rec="$(awk '{print $1 " " $2}' "$new_pub")"
  [[ -n "$derived" && "$derived" == "$pub_rec" ]] || { printf 'new_priv/new_pub mismatch; refusing promotion.\n'; return 1; }
  second_pub="$(tf_second_ci_ssh_pubkey)"
  if [[ -n "$second_pub" && "$second_pub" != "$derived" ]]; then
    printf 'new_priv does not match local.ci_ssh_public_keys[1]; refusing promotion.\n'
    return 1
  fi
  cur_x="$(doppler_get_exact_x "$TIER_B_PROJECT" "$TIER_B_CONFIG" DEPLOY_SSH_PRIVATE_KEY)"
  cur_val="${cur_x%x}"
  cur_x=""
  if [[ "$(sha256_file "$new_priv")" == "$(sha256_str "$cur_val")" ]]; then
    cur_val=""
    printf 'new_priv matches current Doppler DEPLOY_SSH_PRIVATE_KEY; refusing vacuous self-promotion.\n'
    return 1
  fi

  # 1. Retain current known-good key + fingerprint before any probe or Doppler write.
  if [[ ! -f "$old_priv" || ! -f "$old_sha" ]]; then
    printf '%s' "$cur_val" | write_secret_file "$old_priv"
    sha256_file "$old_priv" | write_secret_file "$old_sha"
    cur_val=""
    printf 'promote_retain_old status=retained\n'
  else
    cur_val=""
    [[ "$(sha256_file "$old_priv")" == "$(cat "$old_sha")" ]] || {
      printf 'Retained old_priv fingerprint mismatch; refusing promotion.\n'
      return 1
    }
  fi

  # 2. Verify PR-C Stage 2 ran with ssh_apply_skip=false.
  check_prc_stage2_ran || {
    printf 'PR-C Stage 2 verification failed; refusing promotion.\n'
    return 1
  }

  # 3. Probe new_priv on BOTH web-1 and web-2 before touching Doppler.
  for host in "${SSH_HOSTS[@]}"; do
    if ! ssh_probe_host "$host" "$new_priv" accept; then
      printf 'Pre-promotion SSH probe with new_priv failed on %s; refusing Doppler write.\n' "$host"
      return 1
    fi
  done

  # 4. Stream new_priv directly to Doppler (preserving exact bytes incl. trailing \n) + SHA-256 readback.
  mark_changed "wrote new DEPLOY_SSH_PRIVATE_KEY to ${TIER_B_PROJECT}/${TIER_B_CONFIG}"
  if ! doppler_set_file_verified "$TIER_B_PROJECT" "$TIER_B_CONFIG" DEPLOY_SSH_PRIVATE_KEY "$new_priv"; then
    SOLEUR_OP_WRITE_MAY_HAVE_LANDED=1
    printf 'Failed to write or SHA-256 verify DEPLOY_SSH_PRIVATE_KEY in %s/%s; retained old_priv available for rollback.\n' "$TIER_B_PROJECT" "$TIER_B_CONFIG"
    return 1
  fi
  printf 'promote_ssh_key target=%s/%s name=DEPLOY_SSH_PRIVATE_KEY verify=sha256-equal\n' "$TIER_B_PROJECT" "$TIER_B_CONFIG"

  # 5. Immediately shred local new_priv after verified Doppler readback.
  shred_file "$new_priv"
  printf 'promote_shred_new status=shredded\n'
}

# --- Stage 4: delete-tier-a (O-SSH-2 Step 5) ---------------------------------
plan_delete_tier_a() {
  soleur_op_require_bins doppler
  local tb_names="" ta_names="" name
  tb_names="$(doppler_names "$TIER_B_PROJECT" "$TIER_B_CONFIG")" \
    || soleur_op_precondition_failed delete-tier-a seed "Cannot list ${TIER_B_PROJECT}/${TIER_B_CONFIG}; refuse Tier-A deletion."
  for name in "${SSH_TRIO_NAMES[@]}"; do
    grep -qxF -- "$name" <<<"$tb_names" \
      || soleur_op_precondition_failed delete-tier-a seed "${name} is missing from ${TIER_B_PROJECT}/${TIER_B_CONFIG}; refuse Tier-A deletion."
  done
  ta_names="$(doppler_names "$TIER_A_PROJECT" "$TIER_A_CONFIG")" \
    || soleur_op_precondition_failed delete-tier-a seed "Cannot list ${TIER_A_PROJECT}/${TIER_A_CONFIG}."
  for name in "${SSH_TRIO_NAMES[@]}"; do
    if grep -qxF -- "$name" <<<"$ta_names"; then
      soleur_op_plan_op delete-secret "${TIER_A_PROJECT}/${TIER_A_CONFIG}:${name}"
    fi
  done
}

apply_delete_tier_a() {
  soleur_op_require_bins doppler
  local ta_names="" name remaining=""
  ta_names="$(doppler_names "$TIER_A_PROJECT" "$TIER_A_CONFIG")"
  for name in "${SSH_TRIO_NAMES[@]}"; do
    if grep -qxF -- "$name" <<<"$ta_names"; then
      mark_changed "deleted ${name} from ${TIER_A_PROJECT}/${TIER_A_CONFIG}"
      doppler secrets delete "$name" -p "$TIER_A_PROJECT" -c "$TIER_A_CONFIG" --yes >/dev/null 2>&1
      printf 'delete_tier_a name=%s source=%s/%s status=deleted\n' "$name" "$TIER_A_PROJECT" "$TIER_A_CONFIG"
    fi
  done
  ta_names="$(doppler_names "$TIER_A_PROJECT" "$TIER_A_CONFIG")"
  remaining="$(printf '%s\n' "$ta_names" | grep -E '^(CI_SSH_ACCESS_TOKEN_|DEPLOY_SSH_PRIVATE_KEY)' || true)"
  if [[ -n "$remaining" ]]; then
    printf 'Tier-A deletion incomplete; remaining SSH trio names found in %s/%s.\n' "$TIER_A_PROJECT" "$TIER_A_CONFIG"
    return 1
  fi
  printf 'delete_tier_a verify=absent remaining=0\n'
}

# --- Stage 5: verify-old-rejected (O-SSH-3 Step 2) ---------------------------
plan_verify_old_rejected() {
  if [[ -z "${G1B_SSH_PROBE_CMD:-}" ]]; then soleur_op_require_bins ssh; fi
  local old_priv="${STATE_DIR}/old_priv" old_sha="${STATE_DIR}/old_priv.sha256"
  if [[ ! -f "$old_priv" || ! -f "$old_sha" ]]; then
    soleur_op_precondition_failed verify-old-rejected promote-ssh-key "Retained old_priv or its SHA-256 fingerprint file is missing under ${STATE_DIR}."
  fi
  if [[ "$(sha256_file "$old_priv")" != "$(cat "$old_sha")" ]]; then
    soleur_op_precondition_failed verify-old-rejected promote-ssh-key "Retained old_priv SHA-256 does not match its recorded fingerprint; refusing negative probe."
  fi
  local host=""
  for host in "${SSH_HOSTS[@]}"; do
    soleur_op_plan_op negative-probe-old-key "$host"
  done
  soleur_op_plan_op shred-old-priv "$old_priv"
}

apply_verify_old_rejected() {
  if [[ -z "${G1B_SSH_PROBE_CMD:-}" ]]; then soleur_op_require_bins ssh; fi
  local old_priv="${STATE_DIR}/old_priv" old_sha="${STATE_DIR}/old_priv.sha256" host=""
  [[ -f "$old_priv" && -f "$old_sha" ]] || return 1
  if [[ "$(sha256_file "$old_priv")" != "$(cat "$old_sha")" ]]; then
    printf 'Retained old_priv SHA-256 mismatch before negative probe; refusing.\n'
    return 1
  fi
  for host in "${SSH_HOSTS[@]}"; do
    if ! ssh_probe_host "$host" "$old_priv" reject; then
      printf 'Negative probe failed on %s: old_priv was not cleanly rejected with Permission denied (publickey); keeping retained key for inspection.\n' "$host"
      return 1
    fi
  done
  mark_changed "shredded retained old_priv after verified rejection on web-1 and web-2"
  shred_file "$old_priv"
  shred_file "$old_sha"
  printf 'verify_old_rejected status=ok shredded=true\n'
}

# --- the dispatcher: one stage per invocation --------------------------------
dispatch_stage() {
  local stage="$1" class fn impact rollback flags="" n
  if ! class="$(soleur_op_stage_field "${BASH_SOURCE[0]}" "$stage" 2)"; then
    printf 'SOLEUR_BOOTSTRAP_UNKNOWN_STAGE stage=%s\n' "$stage"
    printf 'That stage is not declared by this script. The stages are:\n'
    soleur_op_list "${BASH_SOURCE[0]}"
    exit 64
  fi
  fn="${stage//-/_}"
  CURRENT_STAGE_INDEX=1; CURRENT_STAGE_NAME="$stage"; STAGE_CHANGED=""
  soleur_op_stage_begin 1 "$stage"
  case "$class" in
    read)
      "read_${fn}"
      soleur_op_stage_ok "$stage" 0
      ;;
    write)
      impact="$(soleur_op_stage_field "${BASH_SOURCE[0]}" "$stage" 3)"
      rollback="$(soleur_op_stage_field "${BASH_SOURCE[0]}" "$stage" 4)"
      [[ "$ROTATE_TOKEN" == "1" ]] && flags="rotate-token"
      soleur_op_plan_begin
      "plan_${fn}"
      n="$(soleur_op_plan_count)"
      if [[ "$APPLY" -ne 1 ]]; then
        soleur_op_plan_emit "$SCRIPT_REAL" "$stage" "$ROTATE_TOKEN"
        if [[ "$n" -eq 0 ]]; then soleur_op_stage_ok "$stage" 0; fi
      elif [[ "$n" -eq 0 ]]; then
        soleur_op_stage_ok "$stage" 0
      else
        if [[ -z "$PLAN_DIGEST" ]]; then
          printf 'SOLEUR_BOOTSTRAP_PLAN_DIGEST_REQUIRED stage=%s\n' "$stage"
          printf 'Run the stage without --apply first, then run the apply command exactly as the plan printed it.\n'
          SOLEUR_OP_REFUSED=1
          exit 64
        fi
        local computed
        computed="$(soleur_op_plan_digest "$SCRIPT_REAL" "$stage" "$flags" "$impact" "$rollback")"
        soleur_op_stage_gate "$SCRIPT_REAL" "$stage" "$computed" "$PLAN_DIGEST" "$impact" "$rollback" "${ORIG_ARGV[@]}"
        "apply_${fn}"
        soleur_op_stage_ok "$stage" 1 "$SOLEUR_OP_APPROVAL"
      fi
      ;;
    *)
      printf 'SOLEUR_BOOTSTRAP_UNKNOWN_STAGE stage=%s\n' "$stage"
      exit 64
      ;;
  esac
  soleur_op_stage_end 1 "$stage" ok 0
  CURRENT_STAGE_INDEX=0; CURRENT_STAGE_NAME=""; STAGE_CHANGED=""
}

main() {
  soleur_op_require_bins grep mktemp printenv sed date od id stat cut tr awk find jq ssh-keygen
  soleur_op_ledger_init 1 "g1b-ssh-trio-bootstrap.sh"
  dispatch_stage "$STAGE"
}

main "$@"
