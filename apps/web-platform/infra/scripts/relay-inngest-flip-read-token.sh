#!/usr/bin/env bash
# SOLEUR-GENERATED-OPERATOR-SCRIPT v2
#
# relay-inngest-flip-read-token.sh: the owner-gated relay that copies the inngest flip-read token
# into Tier B (#12158, #9927 step D2-3 PR 1; ADR-241 D2; durable home beside the root it serves,
# ADR-228 amendment log, precedent g1b-ssh-trio-bootstrap.sh).
#
# WHAT IT DOES. doppler_service_token.inngest_flip_read (Doppler token name inngest-ci-flip-read,
# read-only on soleur-inngest/prd) is published today as the repo secret
# DOPPLER_TOKEN_INNGEST_FLIP_READ, which any workflow on any pushed branch can resolve. This script
# copies its key from the sensitive Terraform output `inngest_flip_read_token` into the key of the
# same name in soleur-infra-privileged/prd (Tier B), read only by main-only `infra-privileged` jobs
# through .github/actions/infra-credentials. That loader withholds every key whose name carries the
# stem INNGEST_FLIP_READ and delivers the exact name only to a job that sets
# `inngest-flip-read-token: true` (none in PR 1; PR 2 opts inngest_host_replace in).
#
# THE SEED ORDER (CTO ruling D1). The write stage refuses unless, measured inside the write stage
# itself (plan run AND apply run): after `git fetch origin main`, main's loader carries the stem
# skip in BOTH export loops plus the IFR_NAME literal and the unknown_doppler_keys exclusion; no
# queued, in-progress, pending, waiting or requested run on main (any workflow) sits on a commit
# that predates PR 1; and the newest finished Tier-B run on main logged the PR 1 loader's state
# field. A seed before that would hand the key to an old loader's whole-project export.
#
# HOW THE KEY IS HANDLED. The key travels only as a function-local capture and on stdin to
# `doppler secrets set`. It is never echoed, never on an argv, never traced (xtrace is refused
# below), never in the ledger. Comparisons are SHA-256 digests computed in-process and never
# printed: verify prints `equal` or `unequal`, nothing else. Tier-B values are read once per check
# by `doppler secrets download --no-file` piped straight into one comparison subshell. Every
# non-empty DOPPLER_* environment variable is refused, and the Doppler CLI's api-host and
# verify-tls are checked before the first Doppler call that carries a secret.
#
# AFTER ANY KEY CHANGE (rotation waits for #14331; a state-loss `-replace`): re-run the write stage
# and then verify. Between the seed and PR 2 a stale copy breaks nothing (the consumer still reads
# the repo secret); PR 2's entry gate re-checks equality (D16).
#
# Usage (an AGENT runs one stage at a time with no terminal; ADR-264):
#   bash relay-inngest-flip-read-token.sh --list
#   bash relay-inngest-flip-read-token.sh --stage preflight
#   bash relay-inngest-flip-read-token.sh --stage relay-tierb-secret
#   bash relay-inngest-flip-read-token.sh --stage relay-tierb-secret --apply --plan-digest <digest>
#   bash relay-inngest-flip-read-token.sh --stage verify
# There is no run-all mode and no flag that approves a write by itself.
#
# Exit codes and stdout markers: the library header (plugins/soleur/scripts/lib/operator-script.sh,
# "EXIT CODES" and "STDOUT MARKERS") is the single source. This script adds two marker families:
#   SOLEUR_RELAY_VERDICT stage=<s> verdict=<code>   a named refusal, followed by its one-line fix
#   SOLEUR_RELAY_VERIFY <field>=<value>             verify results (equal/unequal; confirmed/...)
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
# SOLEUR-STAGE preflight|read|Nothing changes: this checks the tools, the seed order on main, the Terraform output and the soleur-infra-privileged/prd name list.|None needed.
# SOLEUR-STAGE relay-tierb-secret|write|Copies the inngest-ci-flip-read Doppler token key from the Terraform output inngest_flip_read_token into DOPPLER_TOKEN_INNGEST_FLIP_READ in soleur-infra-privileged/prd. The loader withholds that key from every job until PR 2 opts the host-replace job in, so no job changes now.|Delete the key with doppler secrets delete DOPPLER_TOKEN_INNGEST_FLIP_READ -p soleur-infra-privileged -c prd --yes >/dev/null and confirm it is gone with a names-only read; the consumer keeps reading the repo secret until PR 2.
# SOLEUR-STAGE verify|read|Nothing changes: this compares SHA-256 digests in-process and prints only equal or unequal, then reads the loader log of the first Tier-B run on main after the seed.|None needed.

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
# From the repository root, never a spec-relative path: this script is durable (it serves every
# re-seed), so it lives beside the root it serves and resolves the library the way
# g1b-ssh-trio-bootstrap.sh does.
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
# Fixed on purpose: no environment variable redirects the repository, the projects or the key
# name, so an operator cannot point the seed-order check at a different repository and skip it.
readonly GH_REPO="jikig-ai/soleur"
readonly TIERA_PROJECT="soleur"
readonly TIERA_CONFIG="prd_terraform"
readonly TIERB_PROJECT="soleur-infra-privileged"
readonly TIERB_CONFIG="prd"
readonly TIERB_SECRET="DOPPLER_TOKEN_INNGEST_FLIP_READ"
readonly IFR_STEM="INNGEST_FLIP_READ"
readonly TF_OUTPUT="inngest_flip_read_token"
readonly INFRA_DIR="${REPO_ROOT}/apps/web-platform/infra"
readonly LOADER_PATH=".github/actions/infra-credentials/action.yml"
readonly LOADER_USES="uses: ./.github/actions/infra-credentials"
# The skip line, byte-for-byte after leading/trailing whitespace is trimmed. It must appear on
# exactly two CODE lines of main's loader: one per export loop (broad and narrow deploy-channel).
# shellcheck disable=SC2016 # a literal source line, never expanded
readonly IFR_SKIP_LINE='[[ "${k^^}" == *"$IFR_STEM"* ]] && continue'
readonly RUN_LIST_LIMIT=100
readonly EVIDENCE_RUNS=5
readonly TF_MIN_MAJOR=1
readonly TF_MIN_MINOR=7
readonly DOPPLER_API_HOST_WANT="https://api.doppler.com"
readonly IN_FLIGHT_STATUSES=(queued in_progress pending waiting requested)

: "${SOLEUR_BOOTSTRAP_LEDGER:=${SCRIPT_DIR}/bootstrap-runs.jsonl}"
export SOLEUR_BOOTSTRAP_LEDGER

usage() {
  cat <<USAGE
Usage: relay-inngest-flip-read-token.sh --list
       relay-inngest-flip-read-token.sh --stage <name>
       relay-inngest-flip-read-token.sh --stage <name> --apply --plan-digest <digest>
       relay-inngest-flip-read-token.sh --help

  --list          The stages and their class (read or write). Static; needs nothing.
  --stage <name>  A READ stage runs. A WRITE stage prints its PLAN (what it would
                  change, and the exact apply command) and changes nothing.
  --apply         With --stage <name> --plan-digest <digest>: perform the write. The
                  person approves the exact command at the harness prompt first.
  --plan-digest   The digest the plan printed. A mismatch (the state moved) exits 75.

The usual order: preflight, relay-tierb-secret (plan), the printed apply command, verify.
Re-run the write stage and verify after any change of the token's key.
There is no run-all mode and no flag that approves a write by itself.
USAGE
}

# --- argument validation -----------------------------------------------------
ORIG_ARGV=("$@")
STAGE=""
APPLY=0
PLAN_DIGEST=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --stage) STAGE="${2:-}"; [[ -n "$STAGE" ]] || { echo "Error: --stage needs a stage name (--list shows them)" >&2; usage >&2; exit 1; }; shift 2 ;;
    --apply) APPLY=1; shift ;;
    --plan-digest) PLAN_DIGEST="${2:-}"; [[ -n "$PLAN_DIGEST" ]] || { echo "Error: --plan-digest needs the digest the plan printed" >&2; usage >&2; exit 1; }; shift 2 ;;
    --list) soleur_op_list "${BASH_SOURCE[0]}"; exit 0 ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 1 ;;
  esac
done

# --- the ledger must be ignored by git ----------------------------------------
# The ledger beside this script records the plan-to-apply value digest (a hash, never a value).
# A tracked directory whose .gitignore does not cover it would put that record into the next
# commit. Outside a git work tree there is nothing to commit, so the check passes.
path_not_ignored() {
  local dir; dir="$(dirname "$1")"
  git -C "$dir" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 1
  ! git -C "$dir" check-ignore -q "$1"
}
LEDGER_RESOLVED="$(readlink -f -- "$SOLEUR_BOOTSTRAP_LEDGER" 2>/dev/null || printf '%s' "$SOLEUR_BOOTSTRAP_LEDGER")"
if path_not_ignored "$LEDGER_RESOLVED"; then
  printf 'SOLEUR_BOOTSTRAP_ENV_NOT_IGNORED path=%s\n' "$LEDGER_RESOLVED"
  printf 'The run ledger would be committed. Add bootstrap-runs.jsonl to .gitignore first.\n'
  exit 64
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
TMP_FILES=()
mark_changed() { STAGE_CHANGED="${STAGE_CHANGED:+${STAGE_CHANGED}; }$1"; }
on_exit() {
  local rc=$? f
  for f in ${TMP_FILES[@]+"${TMP_FILES[@]}"}; do rm -f -- "$f"; done
  [[ "$rc" -ne 0 && "$CURRENT_STAGE_INDEX" -gt 0 ]] || return 0
  if [[ -n "${SOLEUR_OP_REFUSED:-}" ]]; then
    soleur_op_stage_end "$CURRENT_STAGE_INDEX" "$CURRENT_STAGE_NAME" refused "$rc"
    return 0
  fi
  printf 'SOLEUR_BOOTSTRAP_STAGE_FAILED stage=%s rc=%s\n' "$CURRENT_STAGE_NAME" "$rc"
  if [[ -n "$STAGE_CHANGED" ]]; then
    printf 'Stopped during stage %s AFTER it may have changed production: %s. Read the lines above before re-running. Run the stage again to see where it stands: bash %s --stage %s\n' \
      "$CURRENT_STAGE_NAME" "$STAGE_CHANGED" "$SCRIPT_PATH" "$CURRENT_STAGE_NAME"
  else
    printf 'Stopped during stage %s. Nothing else was changed. Run the stage again: bash %s --stage %s\n' \
      "$CURRENT_STAGE_NAME" "$SCRIPT_PATH" "$CURRENT_STAGE_NAME"
  fi
  soleur_op_stage_end "$CURRENT_STAGE_INDEX" "$CURRENT_STAGE_NAME" failed "$rc"
}
trap on_exit EXIT

# new_tmp -> a fresh mode-0600 temp file, removed by the EXIT trap above.
new_tmp() {
  local f
  f="$(umask 077 && mktemp "${TMPDIR:-/tmp}/relay-ifr.XXXXXXXX")" || return 1
  TMP_FILES[${#TMP_FILES[@]}]="$f"
  printf '%s' "$f"
}

# =============================================================================
# CHECKS. Each sets WHY_CODE and WHY_TEXT and returns 1 on a refusal. A stage decides how a
# refusal ends: a read stage prints it and fails, the write stage refuses through the library's
# precondition marker. Every sentence names the next action.
# =============================================================================
WHY_CODE=""
WHY_TEXT=""
why() { WHY_CODE="$1"; WHY_TEXT="$2"; return 1; }
say_verdict() { printf 'SOLEUR_RELAY_VERDICT stage=%s verdict=%s\n' "${CURRENT_STAGE_NAME:-none}" "$WHY_CODE"; }
refuse_read() { say_verdict; soleur_op_red "  ${WHY_TEXT}"; return 1; }
write_refusal() { say_verdict; soleur_op_precondition_failed relay-tierb-secret preflight "$WHY_TEXT"; }
# refuse_write <code> <text>: `why` returns 1 by design, so a bare `why` under set -e would exit
# before the refusal is printed; this sets the verdict and refuses in one call.
refuse_write() { why "$1" "$2" || true; write_refusal; }

sanitize_name() { printf '%s' "$1" | tr -c 'A-Za-z0-9_' '?'; }

# env_check: refuse every non-empty DOPPLER_* variable, deny-by-default like the loader. They steer
# the Doppler CLI (token, api host, TLS verification, project, config). Names only, never values.
env_check() {
  local n names="" len
  while IFS= read -r n; do
    [[ "$n" == DOPPLER_* ]] || continue
    len="$(printenv -- "$n" | wc -c)" || len=0
    (( len > 1 )) || continue
    names="${names:+${names},}${n}"
  done < <(compgen -e)
  [[ -z "$names" ]] && return 0
  why doppler_env "Refused before any Doppler call: the environment sets ${names}. A DOPPLER_ variable steers the Doppler CLI (its token, host, TLS check, project or config). Unset it, then run the stage again."
}

tools_check() {
  local t missing=""
  for t in git gh doppler terraform jq; do
    command -v "$t" >/dev/null 2>&1 || missing="${missing:+${missing},}${t}"
  done
  [[ -z "$missing" ]] && return 0
  why tool_missing "Missing on PATH: ${missing}. Install it, then run the stage again."
}

tf_version_check() {
  local out ver maj min
  out="$(terraform version 2>/dev/null)" || out=""
  ver="$(sed -n '1s/^Terraform v\([0-9][0-9]*\)\.\([0-9][0-9]*\)\..*$/\1 \2/p' <<<"$out")"
  read -r maj min <<<"$ver" || true
  if [[ -z "${maj:-}" || -z "${min:-}" ]] || (( maj < TF_MIN_MAJOR || (maj == TF_MIN_MAJOR && min < TF_MIN_MINOR) )); then
    why terraform_version "terraform is missing or older than ${TF_MIN_MAJOR}.${TF_MIN_MINOR} (the root's required_version). Install the version apply-web-platform-infra.yml pins (TERRAFORM_VERSION), then run the stage again."
    return 1
  fi
}

init_check() {
  local f="${INFRA_DIR}/.terraform/terraform.tfstate"
  if [[ -f "$f" ]] && jq -e '.backend.type == "s3"' "$f" >/dev/null 2>&1; then return 0; fi
  why root_uninitialised "The web-platform root is not initialised with its state backend. Fix: cd apps/web-platform/infra && doppler run -p soleur -c prd_terraform -- terraform init -input=false -lockfile=readonly, then run the stage again."
}

# doppler_hygiene: the CLI must talk to the real API with TLS verification on. Scoped reads of
# two settings; never bare `doppler configure` and never --json (both print the token).
doppler_hygiene() {
  local host tls
  host="$(doppler configure get api-host --plain --scope "$INFRA_DIR" 2>/dev/null)" || host=""
  [[ "$host" == "$DOPPLER_API_HOST_WANT" ]] \
    || { why doppler_api_host "The Doppler CLI's api-host for this checkout is not ${DOPPLER_API_HOST_WANT}. Reset it (doppler configure unset api-host --scope apps/web-platform/infra), then run the stage again."; return 1; }
  tls="$(doppler configure get verify-tls --plain --scope "$INFRA_DIR" 2>/dev/null)" || tls=""
  [[ "${tls,,}" != "false" ]] \
    || { why doppler_verify_tls "The Doppler CLI has verify-tls switched off for this checkout. Switch it back on (doppler configure unset verify-tls --scope apps/web-platform/infra), then run the stage again."; return 1; }
}

tiera_read_check() {
  doppler secrets --only-names --json -p "$TIERA_PROJECT" -c "$TIERA_CONFIG" >/dev/null 2>&1 && return 0
  why prd_terraform_unreadable "This Doppler login cannot read ${TIERA_PROJECT}/${TIERA_CONFIG}, which holds the state credentials the output read needs. Run doppler login with an identity that can read it, then run the stage again."
}

# tf_output_value -> the sensitive output on stdout, for capture into the CALLER's local. stderr
# is discarded (an error can quote state), TF_LOG*/TF_CLI_ARGS* are removed AFTER doppler run
# injects its environment, and `-json` is never used. --no-fallback: no encrypted copy of
# prd_terraform is written to disk and none is read back.
tf_output_value() {
  doppler run --no-fallback -p "$TIERA_PROJECT" -c "$TIERA_CONFIG" -- \
    env -u TF_LOG -u TF_LOG_CORE -u TF_LOG_PROVIDER -u TF_LOG_PATH -u TF_CLI_ARGS -u TF_CLI_ARGS_output \
    terraform output -no-color -raw "$TF_OUTPUT" 2>/dev/null
}

# tf_value_sha -> sets TF_VALUE_SHA (the SHA-256 of the output) or refuses. The value lives only
# in this function's local and is unset before it returns.
TF_VALUE_SHA=""
tf_value_sha() {
  local v=""
  TF_VALUE_SHA=""
  v="$(tf_output_value)" || v=""
  if [[ -z "$v" ]]; then
    unset v
    why output_empty "The Terraform output ${TF_OUTPUT} is empty or unreadable: the merge apply has not recorded the output. Check the latest push apply of apply-web-platform-infra.yml on main, then run the stage again."
    return 1
  fi
  if [[ ! "$v" =~ ^dp\.st\.[A-Za-z0-9._-]+$ ]]; then
    unset v
    why output_shape "The Terraform output ${TF_OUTPUT} is not shaped like a Doppler service token (dp.st.). Check that the output still reads doppler_service_token.inngest_flip_read.key, then run the stage again."
    return 1
  fi
  TF_VALUE_SHA="$(printf '%s' "$v" | soleur_approval_sha256)"
  unset v
}

# tierb_names -> the NAME list of soleur-infra-privileged/prd; rc 1 when unreadable (INCONCLUSIVE,
# never "absent").
tierb_names() {
  local raw
  raw="$(doppler secrets --only-names --json -p "$TIERB_PROJECT" -c "$TIERB_CONFIG" 2>/dev/null)" || return 1
  [[ -n "$raw" ]] || return 1
  jq -r 'if type == "object" then keys[] else error("shape") end' <<<"$raw" 2>/dev/null
}

# tierb_scan <want-sha256>: stdin is `doppler secrets download --no-file --format json`. One
# subshell holds every value; nothing outlives the pipe. Normalised like the loader's alias block
# (trailing newlines stripped, empty values dropped). Prints only:
#   target=absent|equal|unequal     the exact target key against the wanted digest
#   alias=<sanitized-name>          any OTHER key holding the wanted value
#   nonconforming=<sanitized-name>  a key name outside [A-Za-z0-9_] (a notice for #14335)
tierb_scan() {
  (
    ulimit -c 0 2>/dev/null || true
    want="$1"; seen=0; count=0
    jq -r 'if type == "object" and all(.[]; type == "string")
           then to_entries[] | [(.key | @base64), (.value | sub("\n+$"; "") | @base64)] | @tsv
           else error("shape") end' 2>/dev/null \
    | {
        while IFS=$'\t' read -r nb vb; do
          count=$((count + 1))
          n="$(printf '%s' "$nb" | base64 -d)"
          h=""
          [[ -z "$vb" ]] || h="$(printf '%s' "$vb" | base64 -d | soleur_approval_sha256)"
          vb=""
          if [[ "$n" == "$TIERB_SECRET" ]]; then
            seen=1
            if [[ -n "$h" && "$h" == "$want" ]]; then printf 'target=equal\n'; else printf 'target=unequal\n'; fi
          elif [[ -n "$h" && "$h" == "$want" ]]; then
            printf 'alias=%s\n' "$(sanitize_name "$n")"
          fi
          [[ "$n" =~ ^[A-Za-z0-9_]+$ ]] || printf 'nonconforming=%s\n' "$(sanitize_name "$n")"
        done
        (( count > 0 )) || exit 3
        [[ "$seen" -eq 1 ]] || printf 'target=absent\n'
      }
  )
}

# tierb_state <want-sha256> -> sets TIERB_TARGET, TIERB_ALIASES, TIERB_NONCONFORMING; rc 1 when
# the project cannot be read or its shape is wrong (INCONCLUSIVE).
TIERB_TARGET=""; TIERB_ALIASES=""; TIERB_NONCONFORMING=""
tierb_state() {
  local out
  TIERB_TARGET=""; TIERB_ALIASES=""; TIERB_NONCONFORMING=""
  out="$(doppler secrets download --no-file --format json -p "$TIERB_PROJECT" -c "$TIERB_CONFIG" 2>/dev/null | tierb_scan "$1")" || out=""
  TIERB_TARGET="$(sed -n '/^target=/{s/^target=//p;q;}' <<<"$out")"
  TIERB_ALIASES="$(sed -n 's/^alias=//p' <<<"$out" | paste -sd, -)"
  TIERB_NONCONFORMING="$(sed -n 's/^nonconforming=//p' <<<"$out" | paste -sd, -)"
  case "$TIERB_TARGET" in
    absent|equal|unequal) return 0 ;;
  esac
  why tierb_unreadable "INCONCLUSIVE: ${TIERB_PROJECT}/${TIERB_CONFIG} could not be read (or its export has an unexpected shape) with this Doppler login. Run doppler login with the owner identity, then run the stage again."
}

# =============================================================================
# THE SEED-ORDER CHECK (D1), measured from origin/main after a fetch, never from this worktree.
# =============================================================================
PR1_SHA=""
LOADER_WF_NAMES=""
LOADER_STEP_NAMES_JSON="[]"

d1_fetch_and_pr1() {
  local log
  PR1_SHA=""
  assert_fixture_dir "$REPO_ROOT"
  git -C "$REPO_ROOT" fetch --quiet --no-tags origin "+refs/heads/main:refs/remotes/origin/main" >/dev/null 2>&1 \
    || { why d1_fetch_failed "INCONCLUSIVE: git fetch origin main failed, so this checkout cannot see what main's loader holds. Fix the network or the origin remote, then run the stage again."; return 1; }
  log="$(git -C "$REPO_ROOT" log --first-parent --reverse -S 'readonly IFR_STEM=' --format=%H origin/main -- "$LOADER_PATH" 2>/dev/null)" \
    || { why d1_loader_unreadable "INCONCLUSIVE: the history of ${LOADER_PATH} on origin/main could not be read. Run git fetch origin main by hand to see the error, then run the stage again."; return 1; }
  PR1_SHA="${log%%$'\n'*}"
  [[ "$PR1_SHA" =~ ^[0-9a-f]{40}$ ]] \
    || { why d1_no_pr1 "PR 1 is not on main yet (no commit on origin/main adds the loader's IFR_STEM withhold): merge it, wait for the next Tier-B run on main, then re-run preflight."; return 1; }
}

d1_loader_text() {
  local src code n
  src="$(git -C "$REPO_ROOT" show "origin/main:${LOADER_PATH}" 2>/dev/null)" \
    || { why d1_loader_unreadable "INCONCLUSIVE: ${LOADER_PATH} could not be read from origin/main. Run git fetch origin main by hand to see the error, then run the stage again."; return 1; }
  # Code lines only: trim, then drop every comment line. A comment that quotes the skip is not a skip.
  code="$(sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' <<<"$src" | grep -v '^#')" || code=""
  n="$(grep -cxF -- "$IFR_SKIP_LINE" <<<"$code")" || n=0
  [[ "$n" == "2" ]] \
    || { why d1_skip_count "main's loader carries the INNGEST_FLIP_READ export skip on ${n} code line(s), not 2 (one per export loop), so the withhold is not whole on main. Do not seed: fix the loader on main, wait for the next Tier-B run, then re-run preflight."; return 1; }
  grep -qxF -- "readonly IFR_NAME=\"${TIERB_SECRET}\"" <<<"$code" \
    || { why d1_ifr_name "main's loader does not declare readonly IFR_NAME=\"${TIERB_SECRET}\". Do not seed: fix the loader on main, then re-run preflight."; return 1; }
  awk '/^unknown_doppler_keys\(\)[[:space:]]*\{/ { f = 1; next } f && /^\}$/ { f = 0 } f && /IFR_STEM/ { hit = 1 } END { exit !hit }' <<<"$code" \
    || { why d1_unknown_exclusion "main's loader does not exclude the INNGEST_FLIP_READ stem from unknown_doppler_keys, so its DOPPLER_-key notice would name the seeded key. Do not seed: fix the loader on main, then re-run preflight."; return 1; }
}

# d1_head_descends <sha> -> 0 descends from PR 1, 1 predates it, 2 INCONCLUSIVE (unknown commit).
d1_head_descends() {
  local rc=0
  [[ "$1" =~ ^[0-9a-f]{40}$ ]] || return 2
  git -C "$REPO_ROOT" cat-file -e "${1}^{commit}" 2>/dev/null || return 2
  git -C "$REPO_ROOT" merge-base --is-ancestor "$PR1_SHA" "$1" 2>/dev/null || rc=$?
  case "$rc" in 0) return 0 ;; 1) return 1 ;; *) return 2 ;; esac
}

d1_in_flight() {
  local s out n sha rc
  for s in "${IN_FLIGHT_STATUSES[@]}"; do
    out="$(gh run list --repo "$GH_REPO" --branch main --status "$s" -L "$RUN_LIST_LIMIT" --json headSha,databaseId,workflowName 2>/dev/null)" \
      || { why d1_gh_failed "INCONCLUSIVE: gh run list (status ${s}) failed, so the runs in flight on main are unknown. Check gh auth status, then run the stage again."; return 1; }
    n="$(jq -er 'if type == "array" then length else error("shape") end' <<<"$out" 2>/dev/null)" \
      || { why d1_gh_failed "INCONCLUSIVE: gh run list (status ${s}) returned an unexpected shape. Run it by hand to see why, then run the stage again."; return 1; }
    (( n < RUN_LIST_LIMIT )) \
      || { why d1_list_at_limit "INCONCLUSIVE: ${n} runs are ${s} on main, the list limit, so a run that predates PR 1 could be hidden. Wait for the queue to drain, then run the stage again."; return 1; }
    while IFS= read -r sha; do
      [[ -n "$sha" ]] || continue
      rc=0; d1_head_descends "$sha" || rc=$?
      case "$rc" in
        0) : ;;
        1) why d1_pre_pr1_run "A ${s} run on main sits on a commit that predates PR 1: it would run the old loader after the seed. Wait for it to finish (or cancel it), never re-run a run that predates PR 1, then run the stage again."; return 1 ;;
        *) why d1_unknown_head "INCONCLUSIVE: a ${s} run on main sits on a commit this checkout does not hold. Run git fetch origin, then run the stage again."; return 1 ;;
      esac
    done < <(jq -r '.[].headSha' <<<"$out" 2>/dev/null)
  done
}

# loader_population: the workflow names and loader step names on origin/main, derived from the
# tree (every workflow file whose text carries the loader's `uses:` line).
loader_population() {
  local files f body names="" steps=""
  files="$(git -C "$REPO_ROOT" grep -l -F "$LOADER_USES" origin/main -- .github/workflows 2>/dev/null)" || files=""
  [[ -n "$files" ]] || { why d1_no_loader_workflow "INCONCLUSIVE: no workflow on origin/main calls the loader. Run git fetch origin main by hand, then run the stage again."; return 1; }
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    body="$(git -C "$REPO_ROOT" show "$f" 2>/dev/null)" || continue
    names+="$(awk '/^name:/ { sub(/^name:[[:space:]]*/, ""); gsub(/^["\047]|["\047][[:space:]]*$/, ""); print; exit }' <<<"$body")"$'\n'
    steps+="$(awk -v u="$LOADER_USES" '
      /^[[:space:]]*-[[:space:]]/ { sn = "" }
      /^[[:space:]]*(-[[:space:]]+)?name:[[:space:]]*/ { s = $0; sub(/^[[:space:]]*(-[[:space:]]+)?name:[[:space:]]*/, "", s); gsub(/^["\047]|["\047][[:space:]]*$/, "", s); sn = s }
      index($0, u) && sn != "" { print sn }' <<<"$body")"$'\n'
  done <<<"$files"
  LOADER_WF_NAMES="$(grep -v '^$' <<<"$names" | sort -u)" || LOADER_WF_NAMES=""
  LOADER_STEP_NAMES_JSON="$(grep -v '^$' <<<"$steps" | sort -u | jq -R . | jq -cs .)" || LOADER_STEP_NAMES_JSON="[]"
  [[ -n "$LOADER_WF_NAMES" && "$LOADER_STEP_NAMES_JSON" != "[]" ]] \
    || { why d1_no_loader_workflow "INCONCLUSIVE: the loader-calling workflows on origin/main could not be named. Run git fetch origin main by hand, then run the stage again."; return 1; }
}

# completed_loader_runs -> "id<TAB>headSha<TAB>startedAt<TAB>attempt" per finished run of a
# loader-calling workflow on main, newest first; rc 1 on a gh failure.
completed_loader_runs() {
  local out
  out="$(gh run list --repo "$GH_REPO" --branch main --status completed -L "$RUN_LIST_LIMIT" --json databaseId,headSha,startedAt,attempt,workflowName 2>/dev/null)" || return 1
  jq -r --argjson names "$(jq -R . <<<"$LOADER_WF_NAMES" | jq -cs .)" \
    'if type == "array" then .[] | select(.workflowName as $w | any($names[]; . == $w)) | [(.databaseId | tostring), .headSha, (.startedAt // ""), ((.attempt // 1) | tostring)] | @tsv else error("shape") end' \
    <<<"$out" 2>/dev/null
}

# loader_log <run-id> <file> -> appends the log of every job of the run that holds a loader step.
# rc 1 on a gh failure, 2 when the run holds no loader job.
loader_log() {
  local jobs jids jid
  [[ "$1" =~ ^[0-9]+$ ]] || return 1
  jobs="$(gh run view "$1" --repo "$GH_REPO" --json jobs 2>/dev/null)" || return 1
  jids="$(jq -r --argjson names "$LOADER_STEP_NAMES_JSON" \
    '.jobs[]? | select(any(.steps[]?; .name as $n | any($names[]; . == $n))) | .databaseId | tostring' <<<"$jobs" 2>/dev/null)" || return 1
  [[ -n "$jids" ]] || return 2
  for jid in $jids; do
    [[ "$jid" =~ ^[0-9]+$ ]] || return 1
    gh run view --repo "$GH_REPO" --job "$jid" --log >>"$2" 2>/dev/null || return 1
  done
}

# The loader's tier_b notice in its RENDERED form (`gh run view --log` prints `##[notice]` and
# drops the title). The echoed step source shows `::notice title=...` with `${...}` unexpanded,
# so it can never match a rendered line carrying an expanded state.
readonly TIERB_LINE_RE='(^|[[:space:]])##\[notice\]source=tier_b exported=[0-9]+ '
readonly EXPORTING_LINE_RE='(^|[[:space:]])##\[notice\]exporting DOPPLER_-prefixed keys as SECRETS '

d1_newest_finished() {
  local runs id _sha _started _attempt f rc tried=0 line
  runs="$(completed_loader_runs)" \
    || { why d1_gh_failed "INCONCLUSIVE: gh run list (status completed) failed, so the newest Tier-B run on main is unknown. Check gh auth status, then run the stage again."; return 1; }
  while IFS=$'\t' read -r id _sha _started _attempt; do
    [[ -n "$id" ]] || continue
    (( tried < EVIDENCE_RUNS )) || break
    tried=$((tried + 1))
    f="$(new_tmp)" || { why d1_gh_failed "INCONCLUSIVE: no temp file for the run log. Free space under TMPDIR, then run the stage again."; return 1; }
    rc=0; loader_log "$id" "$f" || rc=$?
    case "$rc" in
      0) : ;;
      2) continue ;;
      *) why d1_gh_failed "INCONCLUSIVE: a Tier-B run log on main could not be read. Check gh auth status, then run the stage again."; return 1 ;;
    esac
    line="$(grep -m 1 -E -- "$TIERB_LINE_RE" "$f")" || line=""
    [[ -n "$line" ]] || continue
    if grep -qE -- ' inngest_flip_read_token=(absent|withheld|delivered)( |$)' <<<"$line"; then return 0; fi
    why d1_old_loader "The newest finished Tier-B run on main ran a loader without the INNGEST_FLIP_READ state field (it predates PR 1). Wait for the next Tier-B run on main (the drift run runs twice daily), then re-run preflight."
    return 1
  done <<<"$runs"
  why d1_no_finished_run "INCONCLUSIVE: none of the newest finished Tier-B runs on main logged the loader's tier_b notice. Wait for the next Tier-B run on main (the drift run runs twice daily), then re-run preflight."
}

# d1_seed_order_check: the whole D1 precondition. Dominates the one Doppler write.
d1_seed_order_check() {
  d1_fetch_and_pr1 || return 1
  d1_loader_text || return 1
  d1_in_flight || return 1
  loader_population || return 1
  d1_newest_finished || return 1
}

# =============================================================================
# preflight (read)
# =============================================================================
read_preflight() {
  env_check || { refuse_read; return 1; }
  tools_check || { refuse_read; return 1; }
  d1_seed_order_check || { refuse_read; return 1; }
  soleur_op_green "  PASS: main carries the withhold and no Tier-B run in flight predates PR 1"
  doppler_hygiene || { refuse_read; return 1; }
  tf_version_check || { refuse_read; return 1; }
  init_check || { refuse_read; return 1; }
  tiera_read_check || { refuse_read; return 1; }
  tf_value_sha || { refuse_read; return 1; }
  TF_VALUE_SHA=""
  soleur_op_green "  PASS: the Terraform output ${TF_OUTPUT} is present and shaped like a Doppler service token"
  local names
  names="$(tierb_names)" || { why tierb_unreadable "INCONCLUSIVE: the ${TIERB_PROJECT}/${TIERB_CONFIG} name list could not be read with this Doppler login. Run doppler login with the owner identity, then run the stage again."; refuse_read; return 1; }
  if grep -qxF -- "$TIERB_SECRET" <<<"$names"; then
    printf 'SOLEUR_RELAY_PREFLIGHT tierb_key=present\n'
  else
    printf 'SOLEUR_RELAY_PREFLIGHT tierb_key=absent\n'
  fi
}

# =============================================================================
# relay-tierb-secret (write)
# =============================================================================
RELAY_VALUE_SHA=""
plan_relay_tierb_secret() {
  env_check || write_refusal
  tools_check || write_refusal
  d1_seed_order_check || write_refusal
  doppler_hygiene || write_refusal
  tf_version_check || write_refusal
  init_check || write_refusal
  tiera_read_check || write_refusal
  tf_value_sha || write_refusal
  RELAY_VALUE_SHA="$TF_VALUE_SHA"; TF_VALUE_SHA=""
  tierb_state "$RELAY_VALUE_SHA" || write_refusal
  [[ -z "$TIERB_NONCONFORMING" ]] || printf 'SOLEUR_RELAY_NOTICE nonconforming_key_names=%s (refuses nothing; input for #14335)\n' "$TIERB_NONCONFORMING"
  if [[ -n "$TIERB_ALIASES" ]]; then
    refuse_write alias "Another key in ${TIERB_PROJECT}/${TIERB_CONFIG} already holds this token value (${TIERB_ALIASES}); the loader would refuse every Tier-B job. Remove that key, then run the stage again."
  fi
  case "$TIERB_TARGET" in
    equal) printf 'SOLEUR_RELAY_PLAN tierb_key=present-equal\n' ;;
    unequal) soleur_op_plan_op overwrite-tierb-key "${TIERB_SECRET}@${TIERB_PROJECT}/${TIERB_CONFIG}" ;;
    absent) soleur_op_plan_op seed-tierb-key "${TIERB_SECRET}@${TIERB_PROJECT}/${TIERB_CONFIG}" ;;
  esac
}

# The value digest the plan run saw, keyed by its plan digest (D12 as amended by E2): the plan
# digest covers names only, so a value changed between plan and apply is caught here.
record_plan_value() { # <plan-digest> <value-sha>
  local line got
  line="$(printf '"event":"plan_value_hash","plan_digest":"%s","sha256":"%s"' "$1" "$2")"
  soleur_op_ledger_write "$(printf '{"ts":"%s","run_id":"%s",%s}' "$(soleur_op_now)" "$SOLEUR_OP_RUN_ID" "$line")"
  got="$(grep -cF -- "$line" "$(soleur_op_ledger_path)" 2>/dev/null)" || got=0
  [[ "$got" -ge 1 ]]
}
recorded_plan_value() { # <plan-digest> -> the newest recorded value digest for it, or empty
  local lines
  lines="$(grep -F -- "\"event\":\"plan_value_hash\",\"plan_digest\":\"$1\"," "$(soleur_op_ledger_path)" 2>/dev/null)" || return 0
  sed -n 's/.*"sha256":"\([0-9a-f]\{64\}\)".*/\1/p' <<<"$lines" | tail -n 1
}

apply_relay_tierb_secret() {
  local v="" want="" errf names
  # The seed-order check again, inside the approved run and immediately before the write.
  d1_seed_order_check || write_refusal
  doppler_hygiene || write_refusal
  v="$(tf_output_value)" || v=""
  if [[ -z "$v" || ! "$v" =~ ^dp\.st\.[A-Za-z0-9._-]+$ ]]; then
    unset v
    refuse_write output_empty "The Terraform output ${TF_OUTPUT} is empty, unreadable or not token-shaped at apply time; nothing was written. Run the stage again without --apply."
  fi
  want="$(recorded_plan_value "$PLAN_DIGEST")"
  if [[ -z "$want" ]]; then
    unset v
    refuse_write plan_record_missing "The plan run's value record is missing from the run ledger, so this apply cannot prove it writes the value that was planned; nothing was written. Run the stage again without --apply."
  fi
  if [[ "$(printf '%s' "$v" | soleur_approval_sha256)" != "$want" ]]; then
    unset v
    refuse_write value_changed "The Terraform output changed between the plan and this apply; nothing was written. Run the stage again without --apply and approve the new plan."
  fi
  tierb_state "$want" || { unset v; write_refusal; }
  if [[ -n "$TIERB_ALIASES" ]]; then
    unset v
    refuse_write alias "Another key in ${TIERB_PROJECT}/${TIERB_CONFIG} already holds this token value (${TIERB_ALIASES}); the loader would refuse every Tier-B job. Remove that key, then run the stage again."
  fi
  if [[ "$TIERB_TARGET" == "equal" ]]; then
    unset v
    printf 'SOLEUR_RELAY_APPLY tierb_key=present-equal (nothing written)\n'
    return 0
  fi
  errf="$(new_tmp)" || { unset v; refuse_write set_failed "No temp file for the Doppler error stream; nothing was written. Free space under TMPDIR, then run the stage again."; }
  mark_changed "the Tier-B key ${TIERB_SECRET} in ${TIERB_PROJECT}/${TIERB_CONFIG} may have been set"
  # stdin only: the key is never on an argv and never echoed. The set's stderr goes to a 0600
  # temp file that is never printed (an API error can quote what it was sent).
  if ! printf '%s' "$v" | doppler secrets set "$TIERB_SECRET" -p "$TIERB_PROJECT" -c "$TIERB_CONFIG" --silent >/dev/null 2>"$errf"; then
    unset v
    refuse_write set_failed "Storing ${TIERB_SECRET} in ${TIERB_PROJECT}/${TIERB_CONFIG} failed (doppler secrets set exited non-zero): this Doppler login may lack write access to that config. Check the identity with doppler me, then run the stage again; nothing is retried."
  fi
  unset v
  # Done-marker only after the listing shows the key.
  names="$(tierb_names)" || names=""
  if ! grep -qxF -- "$TIERB_SECRET" <<<"$names"; then
    refuse_write listing_inconclusive "INCONCLUSIVE: the write returned success but the ${TIERB_PROJECT}/${TIERB_CONFIG} name list does not show ${TIERB_SECRET}. Re-run exactly: bash ${SCRIPT_PATH} --stage relay-tierb-secret"
  fi
  soleur_op_ledger_write "$(printf '{"ts":"%s","run_id":"%s","event":"tierb_seeded","stage":"relay-tierb-secret"}' "$(soleur_op_now)" "$SOLEUR_OP_RUN_ID")"
  printf 'SOLEUR_RELAY_APPLY tierb_key=written\n'
}

# =============================================================================
# verify (read): equality (equal/unequal, never a digest) and the post-seed evidence (D2).
# =============================================================================
seeded_at() { # -> the newest done-marker time in the ledger, or empty
  local lines
  lines="$(grep -F -- '"event":"tierb_seeded"' "$(soleur_op_ledger_path)" 2>/dev/null)" || return 0
  sed -n 's/^{"ts":"\([0-9TZ:-]*\)".*/\1/p' <<<"$lines" | tail -n 1
}

# verify_evidence -> sets EVIDENCE to confirmed|pending|inconclusive|key_removal; rc 1 only when
# gh itself failed (stop before any Doppler call).
EVIDENCE=""
verify_evidence() {
  local seed runs id sha _started _attempt rc f line exp_lines tried=0 post=""
  EVIDENCE="inconclusive"
  seed="$(seeded_at)"
  if [[ -z "$seed" ]]; then
    soleur_op_yellow "  No seed record in this checkout's run ledger (seeded from another checkout?): the post-seed evidence cannot be dated."
    return 0
  fi
  runs="$(completed_loader_runs)" || return 1
  # Post-seed loader runs, oldest first.
  post="$(awk -F'\t' -v s="$seed" '$3 > s { a[++n] = $0 } END { for (i = n; i > 0; i--) print a[i] }' <<<"$runs")" || post=""
  if [[ -z "$post" ]]; then EVIDENCE="pending"; return 0; fi
  # Any post-seed run on a head that predates PR 1 (a re-run of an old run, or a queued old run).
  while IFS=$'\t' read -r id sha _started _attempt; do
    [[ -n "$id" ]] || continue
    rc=0; d1_head_descends "$sha" || rc=$?
    case "$rc" in
      0) : ;;
      1) EVIDENCE="key_removal"; return 0 ;;
      *) EVIDENCE="inconclusive"; return 0 ;;
    esac
  done <<<"$post"
  while IFS=$'\t' read -r id sha _started _attempt; do
    [[ -n "$id" ]] || continue
    (( tried < EVIDENCE_RUNS )) || break
    tried=$((tried + 1))
    f="$(new_tmp)" || return 1
    rc=0; loader_log "$id" "$f" || rc=$?
    case "$rc" in 0) : ;; 2) continue ;; *) return 1 ;; esac
    exp_lines="$(grep -E -- "$EXPORTING_LINE_RE" "$f")" || exp_lines=""
    if grep -qi -- "$IFR_STEM" <<<"$exp_lines"; then EVIDENCE="key_removal"; return 0; fi
    line="$(grep -m 1 -E -- "$TIERB_LINE_RE" "$f")" || line=""
    [[ -n "$line" ]] || continue
    if grep -qE -- ' inngest_flip_read_token=withheld( |$)' <<<"$line"; then EVIDENCE="confirmed"; return 0; fi
    if ! grep -qE -- ' inngest_flip_read_token=' <<<"$line"; then EVIDENCE="key_removal"; return 0; fi
  done <<<"$post"
  EVIDENCE="inconclusive"
}

read_verify() {
  local ok=0
  env_check || { refuse_read; return 1; }
  tools_check || { refuse_read; return 1; }
  d1_fetch_and_pr1 || { refuse_read; return 1; }
  loader_population || { refuse_read; return 1; }
  verify_evidence || { why d1_gh_failed "INCONCLUSIVE: the Tier-B runs on main could not be read with gh. Check gh auth status, then run the stage again."; refuse_read; return 1; }
  doppler_hygiene || { refuse_read; return 1; }
  tiera_read_check || { refuse_read; return 1; }
  tf_value_sha || { refuse_read; return 1; }
  tierb_state "$TF_VALUE_SHA" || { TF_VALUE_SHA=""; refuse_read; return 1; }
  TF_VALUE_SHA=""
  case "$TIERB_TARGET" in
    equal) printf 'SOLEUR_RELAY_VERIFY tierb_copy=equal\n' ;;
    unequal) printf 'SOLEUR_RELAY_VERIFY tierb_copy=unequal\n'; soleur_op_red "  The Tier-B copy differs from the Terraform output: re-run the write stage, then verify."; ok=1 ;;
    *) printf 'SOLEUR_RELAY_VERIFY tierb_copy=absent\n'; soleur_op_red "  ${TIERB_SECRET} is not in ${TIERB_PROJECT}/${TIERB_CONFIG}: run the write stage first."; ok=1 ;;
  esac
  printf 'SOLEUR_RELAY_VERIFY evidence=%s\n' "$EVIDENCE"
  case "$EVIDENCE" in
    confirmed) : ;;
    pending) soleur_op_yellow "  No finished Tier-B run on main since the seed yet: re-run verify after the next one (the drift run runs twice daily)." ;;
    key_removal)
      soleur_op_red "  A Tier-B run on main after the seed ran a loader without the withhold, or ran on a commit that predates PR 1, so the key may have reached that job. Remove the key now: doppler secrets delete ${TIERB_SECRET} -p ${TIERB_PROJECT} -c ${TIERB_CONFIG} --yes >/dev/null, confirm with a names-only read, then follow the removal order in infra-credential-tiers-8209.md (Inngest flip-read token section)."
      ok=1 ;;
    *) soleur_op_red "  INCONCLUSIVE: the first Tier-B runs on main after the seed do not prove the withhold (a log line is missing, or a run head is unknown here). Re-run verify after the next Tier-B run."; ok=1 ;;
  esac
  return "$ok"
}

# --- the dispatcher: one stage per invocation --------------------------------
dispatch_stage() {
  local stage="$1" class fn impact rollback flags="" n digest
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
      soleur_op_plan_begin
      "plan_${fn}"
      n="$(soleur_op_plan_count)"
      if [[ "$APPLY" -ne 1 ]]; then
        if [[ "$n" -gt 0 ]]; then
          digest="$(soleur_op_plan_digest "$SCRIPT_REAL" "$stage" "$flags" "$impact" "$rollback")"
          if ! record_plan_value "$digest" "$RELAY_VALUE_SHA"; then
            RELAY_VALUE_SHA=""
            refuse_write plan_record_missing "The run ledger could not record this plan's value digest, so an apply could not prove it writes the planned value; no plan is printed. Check that $(soleur_op_ledger_path) is writable, then run the stage again."
          fi
        fi
        RELAY_VALUE_SHA=""
        soleur_op_plan_emit "$SCRIPT_REAL" "$stage" 0
        if [[ "$n" -eq 0 ]]; then soleur_op_stage_ok "$stage" 0; fi
      elif [[ "$n" -eq 0 ]]; then
        RELAY_VALUE_SHA=""
        soleur_op_stage_ok "$stage" 0
      else
        RELAY_VALUE_SHA=""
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
  soleur_op_require_bins grep mktemp printenv sed date od id stat cut tr awk find git jq base64 wc paste sort head tail
  soleur_op_ledger_init 1 "relay-inngest-flip-read-token.sh"
  # Every Doppler call runs from the root it serves, so one CLI config scope applies to all of them
  # (the api-host / verify-tls check reads that same scope).
  cd "$INFRA_DIR"
  dispatch_stage "$STAGE"
}

main "$@"
