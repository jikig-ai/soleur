#!/usr/bin/env bash
# SOLEUR-GENERATED-OPERATOR-SCRIPT v2
#
# relay-inngest-flip-read-token.sh: the owner-gated relay that copies the inngest flip-read token
# into Tier B (#12158, #9927 step D2-3 PR 1; ADR-241 D2; durable home beside the root it serves,
# ADR-228 amendment log, precedent g1b-ssh-trio-bootstrap.sh).
#
# WHAT IT DOES. doppler_service_token.inngest_flip_read (Doppler token name inngest-ci-flip-read,
# read-only on soleur-inngest/prd) is what the Inngest host replace reads before it destroys the
# host. This script copies its key from the sensitive Terraform output `inngest_flip_read_token`
# into DOPPLER_TOKEN_INNGEST_FLIP_READ in soleur-infra-privileged/prd (Tier B). Who can
# read that config: runbook infra-credential-tiers-8209.md, finding A6. Jobs get it through
# .github/actions/infra-credentials. That loader
# withholds every key whose name carries the stem INNGEST_FLIP_READ and delivers the exact name
# only to a job that sets `inngest-flip-read-token: true`: inngest_host_replace, since #12158 PR 2.
# This copy is the one that job reads. The repo secret of the same name is gone once PR 2's merge
# apply has logged its destroy.
#
# THE SEED ORDER (CTO ruling D1). The write stage refuses unless, measured inside the write stage
# itself (plan run AND apply run): after `git fetch origin main`, main's loader carries the stem
# skip once, before the first $GITHUB_ENV write, in EVERY export loop of its `run:` bodies (at
# least two: broad and narrow), plus `readonly IFR_STEM="INNGEST_FLIP_READ"`, the IFR_NAME literal
# and the unknown_doppler_keys `contains($ifr)` exclusion; no queued, in-progress, pending, waiting
# or requested run on main (any workflow) sits on a commit that predates PR 1; no finished Tier-B
# run on a pre-PR-1 head was re-run after PR 1 landed; and the newest finished Tier-B run on main
# logged the PR 1 loader's state field. A seed before that would hand the key to an old loader's
# whole-project export. The loader check is structural, not a line count: whitespace, `${IFR_STEM}`
# and a trailing comment are tolerated; a skip in a comment, a heredoc body or the wrong loop is
# not. A deliberate loader refactor (the withheld-family fold, #14335) must update
# d1_loader_verdict in the same PR: the relay suite runs it against the real action.yml.
# Residual: a skip line inside a multi-line quoted string is still read as code.
#
# HOW THE KEY IS HANDLED. The key travels only as a function-local capture and on stdin to
# `doppler secrets set`. It is never echoed, never on an argv, never traced (xtrace is refused
# below), never in the ledger. Comparisons are SHA-256 digests computed in-process and never
# printed: verify prints `equal` or `unequal`, nothing else. Tier-B values are read once per check
# by `doppler secrets download --no-file` piped straight into one comparison subshell. Every
# non-empty DOPPLER_* environment variable is refused, and the Doppler CLI's api-host and
# verify-tls are checked before the first Doppler call that carries a secret.
#
# WHICH KEYS READ THE STATE (#14331). The main-only Tier-B pair TF_STATE_AWS_* of
# soleur-infra-privileged/prd, and only those two names. The pair can write state; `terraform output`
# does not. When the read fails, one names-only read of that config decides the verdict: tierb_unreadable
# (this login, or the network) or output_unreadable (the login works). Both refuse before any write.
#
# AFTER ANY KEY CHANGE (rotation waits for #14331; a state-loss `-replace`): re-run the write stage
# and then verify, before you revoke an orphaned old key. The Inngest host replace is blocked as soon
# as this copy is missing or Doppler no longer accepts it: its preflight fails closed.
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
# SOLEUR-STAGE relay-tierb-secret|write|Copies the inngest-ci-flip-read Doppler token key from the Terraform output inngest_flip_read_token into DOPPLER_TOKEN_INNGEST_FLIP_READ in soleur-infra-privileged/prd. The loader delivers that key to one job, inngest_host_replace, which reads it before every Inngest host replace, and withholds it from every other job.|Revert the pull request that opted inngest_host_replace in (#12158 PR 2), restore the secret's -target line in the same revert (Revert rule in infra-credential-tiers-8209.md), and confirm that its apply published the repo secret again. Only then delete the key with doppler secrets delete DOPPLER_TOKEN_INNGEST_FLIP_READ -p soleur-infra-privileged -c prd --yes >/dev/null and confirm it is gone with a names-only read. Deleting it without the revert blocks every Inngest host replace.
# SOLEUR-STAGE verify|read|Nothing changes: this compares SHA-256 digests in-process and prints only equal or unequal, then reads the loader logs of the Tier-B runs on main since the seed. Exit 0 only with evidence=confirmed.|None needed.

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
readonly TIERB_PROJECT="soleur-infra-privileged"
readonly TIERB_CONFIG="prd"
readonly TIERB_SECRET="DOPPLER_TOKEN_INNGEST_FLIP_READ"
readonly IFR_STEM="INNGEST_FLIP_READ"
readonly TF_OUTPUT="inngest_flip_read_token"
readonly INFRA_DIR="${REPO_ROOT}/apps/web-platform/infra"
readonly LOADER_PATH=".github/actions/infra-credentials/action.yml"
readonly LOADER_USES="uses: ./.github/actions/infra-credentials"
# A loader step that reads this project runs the narrow arm: it never reads Tier B and logs
# `source=tier_b_deploy_channel`, so its workflow is not Tier-B evidence (PERF-1).
readonly NARROW_PROJECT="soleur-deploy-channel"
# The skip line, compared after whitespace is collapsed, `${IFR_STEM}` is read as `$IFR_STEM` and a
# trailing comment is dropped. d1_loader_verdict requires it once in every export loop.
# shellcheck disable=SC2016 # a literal source line, never expanded
readonly IFR_SKIP_LINE='[[ "${k^^}" == *"$IFR_STEM"* ]] && continue'
# shellcheck disable=SC2016 # literal loader text, never expanded
readonly IFR_UNKNOWN_SELECT='select(ascii_upcase | contains(\$ifr) | not)'
# shellcheck disable=SC2016 # literal loader text, never expanded
readonly IFR_UNKNOWN_ARG='--arg ifr "$IFR_STEM"'
readonly RUN_LIST_LIMIT=100
# Finished runs are listed per Tier-B workflow over a window; a list at this limit is INCONCLUSIVE.
readonly COMPLETED_LIST_LIMIT=1000
# At most this many RUNS are read per evidence loop. Each run costs one `gh run view --json jobs`
# plus one `gh run view --log` per job holding a loader step (a drift run has several), so the call
# count is up to EVIDENCE_FETCH_CAP x (1 + loader jobs). Preflight stops at the first job log that
# carries the tier_b notice; verify reads every loader job (its exposure scan must see them all).
readonly EVIDENCE_FETCH_CAP=10
# GitHub re-runs a run for up to 30 days after it was created; 31 days of margin.
readonly RERUN_WINDOW_SECS=2678400
readonly DRIFT_DISPATCH="gh workflow run scheduled-terraform-drift.yml --repo jikig-ai/soleur --ref main"
readonly TF_MIN_MAJOR=1
readonly TF_MIN_MINOR=7
readonly DOPPLER_API_HOST_WANT="https://api.doppler.com"
# The init remedy as one copyable line: the same pair, unset list and clean shell as tf_output_value.
# `-reconfigure` lets the same line repair a fresh checkout and one initialised for an older backend.
# The relay suite runs this text and pins its argv, so the two cannot drift apart.
# shellcheck disable=SC2016 # printed text; the inner shell expands it
readonly TF_INIT_FIX='(cd apps/web-platform/infra && doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY -- /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 -u TF_LOG -u TF_LOG_CORE -u TF_LOG_PROVIDER -u TF_LOG_PATH -u TF_CLI_ARGS -u TF_CLI_ARGS_output -u TF_CLI_ARGS_init -u TF_DATA_DIR -u TF_WORKSPACE -u AWS_SESSION_TOKEN -u AWS_PROFILE -u AWS_DEFAULT_PROFILE /usr/bin/bash --noprofile --norc -p -c '"'"'export AWS_ACCESS_KEY_ID="${TF_STATE_AWS_ACCESS_KEY_ID:?}" AWS_SECRET_ACCESS_KEY="${TF_STATE_AWS_SECRET_ACCESS_KEY:?}"; unset TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY; exec terraform init -input=false -lockfile=readonly -reconfigure'"'"')'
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
# refuse_read_with <code> <text>: the read-stage twin. A read stage body runs under errexit (the
# dispatcher calls it bare), so `|| { why ...; refuse_read; }` would exit inside `why` and never
# print the verdict (CQ-1). Every inline read-stage refusal goes through this.
refuse_read_with() { why "$1" "$2" || true; refuse_read; }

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
  # A TF_CLI_ARGS in the caller's shell can change the output, and the check would call a current terraform too old.
  out="$(env -u TF_CLI_ARGS -u TF_CLI_ARGS_version terraform version 2>/dev/null)" || out=""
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
  why root_uninitialised "The web-platform root is not initialised with its state backend. Fix, from the repository root: ${TF_INIT_FIX}, then run the stage again."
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

# tf_output_value -> the sensitive output on stdout, for capture into the CALLER's local. stderr is
# discarded (an error can quote state) and `-json` is never used. The shape follows the ADR-344
# runbook (r2-soleur-account-move-13199.md): two secrets instead of a whole config, no encrypted
# fallback copy on disk, and a shell that starts clean AFTER doppler run injects its environment. The
# pair can write state, so neither the caller's BASH_ENV nor a setting that points Terraform at other
# state (TF_DATA_DIR, TF_WORKSPACE, an AWS profile) may act while it is in the environment.
tf_output_value() {
  # shellcheck disable=SC2016 # the inner, clean shell expands these
  doppler run --no-fallback -p "$TIERB_PROJECT" -c "$TIERB_CONFIG" \
    --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY -- \
    /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4 \
      -u TF_LOG -u TF_LOG_CORE -u TF_LOG_PROVIDER -u TF_LOG_PATH -u TF_CLI_ARGS -u TF_CLI_ARGS_output -u TF_CLI_ARGS_init \
      -u TF_DATA_DIR -u TF_WORKSPACE -u AWS_SESSION_TOKEN -u AWS_PROFILE -u AWS_DEFAULT_PROFILE \
    /usr/bin/bash --noprofile --norc -p -c '
      export AWS_ACCESS_KEY_ID="${TF_STATE_AWS_ACCESS_KEY_ID:?}" AWS_SECRET_ACCESS_KEY="${TF_STATE_AWS_SECRET_ACCESS_KEY:?}"
      unset TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY
      exec terraform output -no-color -raw "$1"' _ "$TF_OUTPUT" 2>/dev/null
}

# tf_read_failed <rc>: names why tf_output_value failed; always returns 1. ONE names-only read of the
# config that holds the state pair splits the causes. It runs on this path only, so a read that
# succeeds makes no extra Doppler call.
tf_read_failed() {
  if ! tierb_names >/dev/null; then
    why tierb_unreadable "INCONCLUSIVE: the Terraform output ${TF_OUTPUT} could not be read (the read exited ${1}), and neither could the name list of ${TIERB_PROJECT}/${TIERB_CONFIG}, which holds the state credentials. Either this Doppler login cannot read ${TIERB_PROJECT}/${TIERB_CONFIG} (run doppler login with the owner identity), or a network fault stopped both reads. Fix whichever it is, then run the stage again."
    return 1
  fi
  why output_unreadable "The Terraform output ${TF_OUTPUT} could not be read (the read exited ${1}), although this Doppler login can list the names in ${TIERB_PROJECT}/${TIERB_CONFIG}. Either the output is not recorded yet (check the latest push run of apply-web-platform-infra.yml on main), or the state key pair was refused (revoked or rotated), or this checkout was initialised before the state bucket moved, or it was a network fault. First run this init from the repository root; it repairs a stale checkout and prints Terraform's own error otherwise: ${TF_INIT_FIX}, then run the stage again. If the init succeeds and this verdict comes back, the output is not recorded: read that push run."
}

# tf_value_sha -> sets TF_VALUE_SHA (the SHA-256 of the output) or refuses. The value lives only
# in this function's local and is unset before it returns.
TF_VALUE_SHA=""
tf_value_sha() {
  local v="" rc=0
  TF_VALUE_SHA=""
  v="$(tf_output_value)" || rc=$?
  if (( rc != 0 )); then
    unset v
    tf_read_failed "$rc"
    return 1
  fi
  if [[ -z "$v" ]]; then
    unset v
    why output_empty "The Terraform output ${TF_OUTPUT} read back empty: the merge apply has not recorded the output. Check the latest push apply of apply-web-platform-infra.yml on main, then run the stage again."
    return 1
  fi
  if [[ ! "$v" =~ ^dp\.st\.[A-Za-z0-9._-]+$ ]]; then
    unset v
    why output_shape "The Terraform output ${TF_OUTPUT} is not shaped like a Doppler service token (dp.st.). Check that the output still reads doppler_service_token.inngest_flip_read.key, then run the stage again."
    return 1
  fi
  TF_VALUE_SHA="$(printf '%s' "$v" | soleur_approval_sha256)" || TF_VALUE_SHA=""
  unset v
  [[ "$TF_VALUE_SHA" =~ ^[0-9a-f]{64}$ ]] && return 0
  TF_VALUE_SHA=""
  why digest_failed "The SHA-256 of the Terraform output could not be computed (no sha256sum or shasum on PATH?). Install coreutils, then run the stage again."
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
  out="$(doppler secrets download --no-file --no-fallback --format json -p "$TIERB_PROJECT" -c "$TIERB_CONFIG" 2>/dev/null | tierb_scan "$1")" || out=""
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
PR1_EPOCH=""   # PR 1's committer time on main: the earliest the key can have been seeded
PR1_AT=""      # the same, as YYYY-MM-DDTHH:MM:SSZ (the form gh prints)
LOADER_WF_FILES=""
LOADER_STEP_NAMES_JSON="[]"
TIERB_RUNS=""

d1_fetch_and_pr1() {
  local log
  PR1_SHA=""; PR1_EPOCH=""; PR1_AT=""
  assert_fixture_dir "$REPO_ROOT"
  git -C "$REPO_ROOT" fetch --quiet --no-tags origin "+refs/heads/main:refs/remotes/origin/main" >/dev/null 2>&1 \
    || { why d1_fetch_failed "INCONCLUSIVE: git fetch origin main failed, so this checkout cannot see what main's loader holds. Fix the network or the origin remote, then run the stage again."; return 1; }
  log="$(git -C "$REPO_ROOT" log --first-parent --reverse -S 'readonly IFR_STEM=' --format=%H origin/main -- "$LOADER_PATH" 2>/dev/null)" \
    || { why d1_loader_unreadable "INCONCLUSIVE: the history of ${LOADER_PATH} on origin/main could not be read. Run git fetch origin main by hand to see the error, then run the stage again."; return 1; }
  PR1_SHA="${log%%$'\n'*}"
  [[ "$PR1_SHA" =~ ^[0-9a-f]{40}$ ]] \
    || { why d1_no_pr1 "PR 1 is not on main yet (no commit on origin/main adds the loader's IFR_STEM withhold): merge it, wait for the next Tier-B run on main, then re-run preflight."; return 1; }
  PR1_EPOCH="$(git -C "$REPO_ROOT" log -1 --format=%ct "$PR1_SHA" 2>/dev/null)" || PR1_EPOCH=""
  PR1_AT="$(jq -rn --argjson t "${PR1_EPOCH:-x}" '$t | todate' 2>/dev/null)" || PR1_AT=""
  [[ "$PR1_EPOCH" =~ ^[0-9]+$ && "$PR1_AT" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] \
    || { why d1_loader_unreadable "INCONCLUSIVE: the commit time of PR 1 (${PR1_SHA:0:10}) on origin/main could not be read. Run git fetch origin main by hand to see the error, then run the stage again."; return 1; }
}

# d1_loader_verdict: stdin is the loader text; prints `ok` or the failing check
# (`skip <detail>`, `ifr_name`, `ifr_stem`, `unknown_exclusion`). Structural, not a line count:
#   - only `run:` block-scalar bodies are read; comment lines and heredoc bodies are skipped;
#   - whitespace is collapsed, `${IFR_STEM}` reads as `$IFR_STEM`, a trailing ` # comment` is dropped;
#   - an EXPORT LOOP is a do/done loop whose own body writes `>> "$GITHUB_ENV"`. Every export loop
#     must be a `k` loop (`while IFS= read -r k; do` or `for k in ...; do`) carrying the skip exactly
#     once, before its first $GITHUB_ENV write, and there must be at least two (broad and narrow);
#   - `readonly IFR_STEM="INNGEST_FLIP_READ"` and the IFR_NAME literal are declared, no other
#     IFR_STEM value is;
#   - unknown_doppler_keys binds `--arg ifr "$IFR_STEM"` AND filters `select(ascii_upcase |
#     contains(\$ifr) | not)` (the binding alone excludes nothing; TD-2).
# Needles travel in the environment, never `awk -v` (which would rewrite the backslash in `\$ifr`).
d1_loader_verdict() {
  D1_SKIP="$IFR_SKIP_LINE" D1_NAME="readonly IFR_NAME=\"${TIERB_SECRET}\"" D1_STEM="readonly IFR_STEM=\"${IFR_STEM}\"" \
  D1_SEL="$IFR_UNKNOWN_SELECT" D1_ARG="$IFR_UNKNOWN_ARG" awk '
    function norm(s) {
      if (match(s, / #[^"\047]*$/)) s = substr(s, 1, RSTART - 1)
      gsub(/[ \t]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s)
      gsub(/\$\{IFR_STEM\}/, "$IFR_STEM", s)
      return s
    }
    function close_block() { if (depth != 0) bad = "unbalanced do/done in a run: body"; depth = 0; infn = 0; hd = "" }
    BEGIN { skip = norm(ENVIRON["D1_SKIP"]); inrun = 0; depth = 0; nexp = 0; miss = 0; foreign = 0 }
    {
      line = $0
      if (inrun) {
        match(line, /^ */); ind = RLENGTH
        if (line !~ /^[ \t]*$/ && substr(line, ind + 1, 1) != "\t" && ind <= runind) { inrun = 0; close_block() }
      }
      if (!inrun) {
        if (line ~ /^ *(- +)?run: *[|>][-+]? *$/) { match(line, /run:/); runind = RSTART - 1; inrun = 1 }
        next
      }
      t = line; sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t)
      if (hd != "") { if (t == hd) hd = ""; next }
      if (t == "" || t ~ /^#/) next
      t = norm(t)
      if (t ~ /^done([ ;<>|&)]|$)/) {
        if (depth == 0) { bad = "a done with no loop"; next }
        if (wrote[depth]) {
          if (!isk[depth]) foreign++
          else { nexp++; if (nskip[depth] != 1 || late[depth]) miss++ }
        }
        depth--
        next
      }
      if (t ~ /(^|; ?)do$/) {
        depth++
        isk[depth] = (t ~ /^while IFS= read -r k; do$/ || t ~ /^for k in .+; do$/)
        nskip[depth] = 0; wrote[depth] = 0; late[depth] = 0
        next
      }
      if (t == skip) { if (depth > 0) { nskip[depth]++; if (wrote[depth]) late[depth] = 1 } }
      if (depth > 0 && t ~ />> ?"?\$\{?GITHUB_ENV\}?"?/) wrote[depth] = 1
      if (t == ENVIRON["D1_NAME"]) nname++
      if (t == ENVIRON["D1_STEM"]) nstem++
      else if (t ~ /^readonly IFR_STEM=/) stem_other++
      if (t ~ /^unknown_doppler_keys\(\) ?\{$/) { infn = 1; nfn++; next }
      if (infn) {
        if (t == "}") infn = 0
        else {
          if (index(t, ENVIRON["D1_ARG"])) fn_arg = 1
          if (index(t, ENVIRON["D1_SEL"])) fn_sel = 1
        }
      }
      if (match(t, /<<-? ?["\047]?[A-Za-z_][A-Za-z0-9_]*["\047]?$/) && substr(t, RSTART - 1, 1) != "<") {
        hd = substr(t, RSTART, RLENGTH); sub(/^<<-? ?/, "", hd); gsub(/["\047]/, "", hd)
      }
    }
    END {
      if (inrun) close_block()
      if (bad != "") { print "skip " bad; exit }
      if (foreign > 0) { printf "skip %d export loop(s) not over k\n", foreign; exit }
      if (miss > 0 || nexp < 2) { printf "skip %d of %d export loop(s) lack it\n", miss, nexp; exit }
      if (nname < 1) { print "ifr_name"; exit }
      if (nstem < 1 || stem_other > 0) { print "ifr_stem"; exit }
      if (nfn != 1 || !fn_arg || !fn_sel) { print "unknown_exclusion"; exit }
      print "ok"
    }'
}

d1_loader_text() {
  local src v
  [[ "$TIERB_SECRET" == *"$IFR_STEM"* ]] \
    || { why d1_ifr_stem "This relay's own TIERB_SECRET does not contain its IFR_STEM, so the loader's stem skip would not cover the key it writes. Fix the relay's constants, then re-run preflight."; return 1; }
  src="$(git -C "$REPO_ROOT" show "origin/main:${LOADER_PATH}" 2>/dev/null)" \
    || { why d1_loader_unreadable "INCONCLUSIVE: ${LOADER_PATH} could not be read from origin/main. Run git fetch origin main by hand to see the error, then run the stage again."; return 1; }
  v="$(d1_loader_verdict <<<"$src")" || v="awk failed"
  case "$v" in
    ok) return 0 ;;
    "skip "*) why d1_skip_count "main's loader does not carry the INNGEST_FLIP_READ export skip once, before the export, in every export loop (${v#skip }), so the withhold is not whole on main. Do not seed. If the loader was refactored on purpose (the withheld-family fold, #14335), update this relay's d1_loader_verdict in the same PR; otherwise fix the loader on main. Wait for the next Tier-B run, then re-run preflight." ;;
    ifr_name) why d1_ifr_name "main's loader does not declare readonly IFR_NAME=\"${TIERB_SECRET}\". Do not seed: fix the loader on main, then re-run preflight." ;;
    ifr_stem) why d1_ifr_stem "main's loader does not declare readonly IFR_STEM=\"${IFR_STEM}\" (or declares another value), so its skips may not cover ${TIERB_SECRET}. Do not seed: fix the loader on main (or update this relay with it), then re-run preflight." ;;
    unknown_exclusion) why d1_unknown_exclusion "main's loader does not filter the INNGEST_FLIP_READ stem out of unknown_doppler_keys (it needs both --arg ifr \"\$IFR_STEM\" and select(ascii_upcase | contains(\\\$ifr) | not)), so its DOPPLER_-key notice would name the seeded key. Do not seed: fix the loader on main, then re-run preflight." ;;
    *) why d1_loader_unreadable "INCONCLUSIVE: main's loader could not be checked (${v}). Run the relay suite to see why, then run the stage again." ;;
  esac
}

# d1_head_descends <sha> -> 0 descends from PR 1, 1 predates it, 2 INCONCLUSIVE (unknown commit).
# Every git/gh call below that runs inside a `while read` loop reads /dev/null, never the loop's
# input: a client that drains stdin would silently drop the rest of the list (a fail-open).
d1_head_descends() {
  local rc=0
  [[ "$1" =~ ^[0-9a-f]{40}$ ]] || return 2
  git -C "$REPO_ROOT" cat-file -e "${1}^{commit}" </dev/null 2>/dev/null || return 2
  git -C "$REPO_ROOT" merge-base --is-ancestor "$PR1_SHA" "$1" </dev/null 2>/dev/null || rc=$?
  case "$rc" in 0) return 0 ;; 1) return 1 ;; *) return 2 ;; esac
}

# parse_failed <helper> <what>: a parser (awk, jq, grep, sort) failed on input that already passed
# its shape check. Never read as "nothing found" (CQF-3): that is a fail-open.
parse_failed() {
  why d1_parse_failed "INCONCLUSIVE: ${1} could not parse ${2} (a parser failed on input that passed its shape check), so it cannot tell whether a run that predates PR 1 is hidden there. Run the relay suite (apps/web-platform/infra/scripts/relay-inngest-flip-read-token.test.sh) and the command by hand to see why, then run the stage again."
}

# match_lines <grep-args...>: grep that prints the matches; rc 0 on a match OR no match, rc 1 only
# when grep itself failed (an unreadable file), so a read error is never "no match".
match_lines() { grep "$@" || [[ $? -eq 1 ]]; }

d1_in_flight() {
  local s out n sha id wf rc rows
  for s in "${IN_FLIGHT_STATUSES[@]}"; do
    out="$(gh run list --repo "$GH_REPO" --branch main --status "$s" -L "$RUN_LIST_LIMIT" --json headSha,databaseId,workflowName </dev/null 2>/dev/null)" \
      || { why d1_gh_failed "INCONCLUSIVE: gh run list (status ${s}) failed, so the runs in flight on main are unknown. Check gh auth status, then run the stage again."; return 1; }
    n="$(jq -er 'if type == "array" then length else error("shape") end' <<<"$out" 2>/dev/null)" \
      || { why d1_gh_failed "INCONCLUSIVE: gh run list (status ${s}) returned an unexpected shape. Run it by hand to see why, then run the stage again."; return 1; }
    (( n < RUN_LIST_LIMIT )) \
      || { why d1_list_at_limit "INCONCLUSIVE: ${n} runs are ${s} on main, the list limit, so a run that predates PR 1 could be hidden. Wait for the queue to drain (gh run list --repo ${GH_REPO} --branch main --status ${s} shows it), or cancel the runs you do not need (gh run cancel <run-id> --repo ${GH_REPO}), then run the stage again."; return 1; }
    rows="$(jq -r '.[] | [(.headSha // ""), (.databaseId | tostring), (.workflowName // "")] | @tsv' <<<"$out" 2>/dev/null)" \
      || { parse_failed d1_in_flight "the ${s} run list"; return 1; }
    while IFS=$'\t' read -r sha id wf; do
      [[ -n "$sha" ]] || continue
      rc=0; d1_head_descends "$sha" || rc=$?
      case "$rc" in
        0) : ;;
        1) why d1_pre_pr1_run "A ${s} run on main sits on a commit that predates PR 1 (run=${id} workflow=\"${wf}\" head=${sha:0:10}): it would run the old loader after the seed. Wait for it to finish (gh run watch ${id} --repo ${GH_REPO}) or cancel it (gh run cancel ${id} --repo ${GH_REPO}); never re-run a run that predates PR 1, then run the stage again."; return 1 ;;
        *) why d1_unknown_head "INCONCLUSIVE: a ${s} run on main sits on a commit this checkout does not hold (run=${id} workflow=\"${wf}\" head=${sha:0:10}). Run git fetch origin, then run the stage again."; return 1 ;;
      esac
    done <<<"$rows"
  done
}

# loader_population: the Tier-B loader workflows on origin/main (file names) and their loader step
# names. A workflow counts when at least one of its loader steps does NOT set
# `doppler-project: soleur-deploy-channel`; the narrow arm never reads Tier B and never logs the
# tier_b notice, so its runs would only crowd the evidence (PERF-1). A loader step with no `name:`
# carries the name GitHub gives it.
loader_population() {
  local files f body files_out="" steps="" rows step
  files="$(git -C "$REPO_ROOT" grep -l -F "$LOADER_USES" origin/main -- .github/workflows 2>/dev/null)" || files=""
  [[ -n "$files" ]] || { why d1_no_loader_workflow "INCONCLUSIVE: no workflow on origin/main calls the loader. Run git fetch origin main by hand, then run the stage again."; return 1; }
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    body="$(git -C "$REPO_ROOT" show "$f" </dev/null 2>/dev/null)" \
      || { why d1_no_loader_workflow "INCONCLUSIVE: ${f} could not be read. Run git fetch origin main by hand, then run the stage again."; return 1; }
    rows="$(awk -v u="$LOADER_USES" -v np="$NARROW_PROJECT" '
      function flush() { if (has) printf "%s\t%s\n", (narrow ? "N" : "B"), (sn != "" ? sn : "Run ./.github/actions/infra-credentials"); has = 0; narrow = 0; sn = "" }
      /^[[:space:]]*-[[:space:]]/ { flush() }
      /^[[:space:]]*(-[[:space:]]+)?name:[[:space:]]*/ { s = $0; sub(/^[[:space:]]*(-[[:space:]]+)?name:[[:space:]]*/, "", s); gsub(/^["\047]|["\047][[:space:]]*$/, "", s); sn = s }
      index($0, u) { has = 1 }
      $0 ~ ("^[[:space:]]*doppler-project:[[:space:]]*[\"\047]?" np "[\"\047]?[[:space:]]*(#.*)?$") { narrow = 1 }
      END { flush() }' <<<"$body")" || { parse_failed loader_population "the loader steps of ${f}"; return 1; }
    grep -q '^B' <<<"$rows" || continue
    files_out+="${f##*/}"$'\n'
    step="$(sed -n 's/^B\t//p' <<<"$rows")" || { parse_failed loader_population "the loader step names of ${f}"; return 1; }
    steps+="${step}"$'\n'
  done <<<"$files"
  LOADER_WF_FILES="$(grep -v '^$' <<<"$files_out" | LC_ALL=C sort -u)" || LOADER_WF_FILES=""
  LOADER_STEP_NAMES_JSON="$(grep -v '^$' <<<"$steps" | LC_ALL=C sort -u | jq -R . | jq -cs .)" || LOADER_STEP_NAMES_JSON="[]"
  [[ -n "$LOADER_WF_FILES" && "$LOADER_STEP_NAMES_JSON" != "[]" ]] \
    || { why d1_no_loader_workflow "INCONCLUSIVE: no Tier-B loader workflow on origin/main could be named. Run git fetch origin main by hand, then run the stage again."; return 1; }
}

# tierb_completed_runs <bound-epoch> -> sets TIERB_RUNS to
# "id<TAB>headSha<TAB>startedAt<TAB>attempt<TAB>updatedAt<TAB>workflow-file" per finished run of a
# Tier-B loader workflow on main, newest start first. Listed PER WORKFLOW (a global list is
# starved by the cron traffic on main; PERF-1) over runs created since 31 days before the later of
# the bound and 31 days ago, the furthest back a run re-run after the bound can have been created.
# rc 1 (WHY set) on a gh failure, an unexpected shape or a list at its limit.
tierb_completed_runs() {
  local since wf out n rows all=""
  TIERB_RUNS=""
  since="$(jq -rn --argjson b "${1:-x}" --argjson w "$RERUN_WINDOW_SECS" '([$b, (now - $w)] | max) - $w | strftime("%Y-%m-%d")' 2>/dev/null)" || since=""
  [[ "$since" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] \
    || { why d1_gh_failed "INCONCLUSIVE: the run-list window could not be computed (jq). Check jq --version, then run the stage again."; return 1; }
  while IFS= read -r wf; do
    [[ -n "$wf" ]] || continue
    out="$(gh run list --repo "$GH_REPO" --workflow "$wf" --branch main --status completed --created ">=${since}" -L "$COMPLETED_LIST_LIMIT" --json databaseId,headSha,startedAt,updatedAt,attempt,workflowName </dev/null 2>/dev/null)" \
      || { why d1_gh_failed "INCONCLUSIVE: gh run list --workflow ${wf} (status completed) failed, so the finished Tier-B runs on main are unknown. Check gh auth status, then run the stage again."; return 1; }
    n="$(jq -er 'if type == "array" then length else error("shape") end' <<<"$out" 2>/dev/null)" \
      || { why d1_gh_failed "INCONCLUSIVE: gh run list --workflow ${wf} (status completed) returned an unexpected shape. Run it by hand to see why, then run the stage again."; return 1; }
    (( n < COMPLETED_LIST_LIMIT )) \
      || { why d1_list_at_limit "INCONCLUSIVE: ${wf} has ${n} finished runs on main created since ${since}, GitHub's cap for a filtered list, so a re-run of a run that predates PR 1 could be hidden. The window starts at ${since} and moves forward one day per day, so run the stage again tomorrow. Until then, look for a re-run by hand, one half of the window at a time: gh run list --repo ${GH_REPO} --workflow ${wf} --branch main --status completed --created '${since}..<mid-date>' -L 1000 --json databaseId,headSha,attempt --jq '.[] | select(.attempt > 1)' (then '>=<mid-date>'); never re-run one whose head predates PR 1. Report the cadence on #12158 so the relay gains paging."; return 1; }
    rows="$(jq -r --arg wf "$wf" '.[] | [(.databaseId | tostring), (.headSha // ""), (.startedAt // ""), ((.attempt // 1) | tostring), (.updatedAt // ""), $wf] | @tsv' <<<"$out" 2>/dev/null)" \
      || { parse_failed tierb_completed_runs "the finished-run list of ${wf}"; return 1; }
    all+="${rows}"$'\n'
  done <<<"$LOADER_WF_FILES"
  TIERB_RUNS="$(awk 'NF' <<<"$all" | LC_ALL=C sort -t "$(printf '\t')" -k3,3r)" \
    || { parse_failed tierb_completed_runs "the finished-run lists"; return 1; }
}

# loader_log <run-id> <file> [first] -> appends the log of every job of the run that holds a loader
# step; with `first`, stops after the first job log that carries the tier_b notice (preflight needs
# one notice; verify reads every job). rc 1 on a gh failure, 2 when the run holds no loader job.
loader_log() {
  local jobs jids jid
  [[ "$1" =~ ^[0-9]+$ ]] || return 1
  jobs="$(gh run view "$1" --repo "$GH_REPO" --json jobs </dev/null 2>/dev/null)" || return 1
  jids="$(jq -r --argjson names "$LOADER_STEP_NAMES_JSON" \
    '.jobs[]? | select(any(.steps[]?; .name as $n | any($names[]; . == $n))) | .databaseId | tostring' <<<"$jobs" 2>/dev/null)" || return 1
  [[ -n "$jids" ]] || return 2
  for jid in $jids; do
    [[ "$jid" =~ ^[0-9]+$ ]] || return 1
    gh run view --repo "$GH_REPO" --job "$jid" --log </dev/null >>"$2" 2>/dev/null || return 1
    if [[ "${3:-}" == "first" ]] && grep -qE -- "$TIERB_LINE_RE" "$2"; then return 0; fi
  done
}

# The loader's tier_b notice in its RENDERED form (`gh run view --log` prints `##[notice]` and
# drops the title). The echoed step source shows `::notice title=...` with `${...}` unexpanded,
# so it can never match a rendered line carrying an expanded state.
readonly TIERB_LINE_RE='(^|[[:space:]])##\[notice\]source=tier_b exported=[0-9]+ '
readonly EXPORTING_LINE_RE='(^|[[:space:]])##\[notice\]exporting DOPPLER_-prefixed keys as SECRETS '

# d1_reruns: a finished Tier-B run on a head that predates PR 1, re-run (attempt > 1) after PR 1
# landed, ran the old loader after the withhold shipped: once the key is in Tier B that is an
# exposure (SEC-1). Refuse naming it.
d1_reruns() {
  local id sha _started attempt _updated wf rc cand
  # Candidates: attempt > 1, started or updated after PR 1 landed (ISO times compare as strings).
  cand="$(awk -F'\t' -v b="$PR1_AT" '$4 > 1 && ($3 > b || $5 > b)' <<<"$TIERB_RUNS")" \
    || { parse_failed d1_reruns "the finished Tier-B runs"; return 1; }
  while IFS=$'\t' read -r id sha _started attempt _updated wf; do
    [[ -n "$id" ]] || continue
    rc=0; d1_head_descends "$sha" || rc=$?
    case "$rc" in
      0) : ;;
      1) why d1_pre_pr1_rerun "A finished Tier-B run on a commit that predates PR 1 was re-run after PR 1 landed (run=${id} workflow=${wf} attempt=${attempt} head=${sha:0:10}): it ran the old loader, which exports every key of ${TIERB_PROJECT}/${TIERB_CONFIG}. Never re-run a pre-PR-1 run; dispatch a fresh one instead (${DRIFT_DISPATCH}). If Tier B already holds ${TIERB_SECRET}, run verify and follow its removal order. Otherwise delete the run record so it cannot be re-run again (gh run delete ${id} --repo ${GH_REPO}), then run the stage again."; return 1 ;;
      *) why d1_unknown_head "INCONCLUSIVE: a re-run Tier-B run on main sits on a commit this checkout does not hold (run=${id} workflow=${wf} head=${sha:0:10}). Run git fetch origin, then run the stage again."; return 1 ;;
    esac
  done <<<"$cand"
}

d1_newest_finished() {
  local id sha _started _attempt _updated wf f rc fetched=0 line
  while IFS=$'\t' read -r id sha _started _attempt _updated wf; do
    [[ -n "$id" ]] || continue
    (( fetched < EVIDENCE_FETCH_CAP )) || break
    fetched=$((fetched + 1))
    f="$(new_tmp)" || { why d1_gh_failed "INCONCLUSIVE: no temp file for the run log. Free space under TMPDIR, then run the stage again."; return 1; }
    rc=0; loader_log "$id" "$f" first || rc=$?
    case "$rc" in
      0) : ;;
      2) continue ;;
      *) why d1_gh_failed "INCONCLUSIVE: the log of Tier-B run ${id} (${wf}) on main could not be read. Check gh auth status, then run the stage again."; return 1 ;;
    esac
    line="$(match_lines -m 1 -E -- "$TIERB_LINE_RE" "$f")" || { parse_failed d1_newest_finished "the log of run ${id}"; return 1; }
    [[ -n "$line" ]] || continue
    if grep -qE -- ' inngest_flip_read_token=(absent|withheld|withheld_copy|delivered)( |$)' <<<"$line"; then return 0; fi
    why d1_old_loader "The newest finished Tier-B run on main (run=${id} workflow=${wf} head=${sha:0:10}) ran a loader without the INNGEST_FLIP_READ state field (it predates PR 1). Dispatch a fresh one (${DRIFT_DISPATCH}), wait for it (gh run watch <run-id> --repo ${GH_REPO}), then re-run preflight."
    return 1
  done <<<"$TIERB_RUNS"
  why d1_no_finished_run "INCONCLUSIVE: none of the newest finished Tier-B runs on main logged the loader's tier_b notice. Dispatch one (${DRIFT_DISPATCH}), wait for it (gh run watch <run-id> --repo ${GH_REPO}), then re-run preflight."
}

# d1_seed_order_check: the whole D1 precondition. Dominates the one Doppler write.
d1_seed_order_check() {
  d1_fetch_and_pr1 || return 1
  d1_loader_text || return 1
  d1_in_flight || return 1
  loader_population || return 1
  tierb_completed_runs "$PR1_EPOCH" || return 1
  d1_reruns || return 1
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
  tf_value_sha || { refuse_read; return 1; }
  TF_VALUE_SHA=""
  soleur_op_green "  PASS: the Terraform output ${TF_OUTPUT} is present and shaped like a Doppler service token"
  local names
  names="$(tierb_names)" || { refuse_read_with tierb_unreadable "INCONCLUSIVE: the ${TIERB_PROJECT}/${TIERB_CONFIG} name list could not be read with this Doppler login. Run doppler login with the owner identity, then run the stage again."; return 1; }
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
  local v="" want="" errf names rc=0
  # The seed-order check again, inside the approved run and immediately before the write.
  d1_seed_order_check || write_refusal
  doppler_hygiene || write_refusal
  v="$(tf_output_value)" || rc=$?
  if (( rc != 0 )); then
    unset v
    tf_read_failed "$rc" || { WHY_TEXT="${WHY_TEXT} Nothing was written. When you run the stage again, start without --apply."; write_refusal; }
  fi
  if [[ -z "$v" || ! "$v" =~ ^dp\.st\.[A-Za-z0-9._-]+$ ]]; then
    unset v
    refuse_write output_empty "The Terraform output ${TF_OUTPUT} is empty or not token-shaped at apply time; nothing was written. Run the stage again without --apply."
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

# pre_pr1_export <run-id> <head> <workflow-file> -> did a pre-PR-1 run export the key? Decided
# from evidence the run itself carries (DI-8), used only when the seed is undated:
#   rc 0  no: its head's loader prints the DOPPLER_-prefixed probe notice BEFORE its export (every
#         loader on main since 2026-09-23 does, and that probe excludes only the CLI names and
#         DOPPLER_TOKEN_TF, so ${TIERB_SECRET} is always named when present), its log carries the
#         tier_b notice, and no exporting notice in any loader job names the stem
#   rc 1  yes: an exporting notice names the stem
#   rc 2  undecidable: the head's loader has no such probe, the run holds no job with a loader
#         step this checkout can name, or no tier_b notice was logged
#   rc 3  gh or a temp file failed (WHY set)
pre_pr1_export() {
  local src f rc exp_lines
  src="$(git -C "$REPO_ROOT" show "${2}:${LOADER_PATH}" </dev/null 2>/dev/null)" || return 2
  # shellcheck disable=SC2016 # literal loader text, never expanded
  grep -qF -- 'select(startswith(\"DOPPLER_\"))' <<<"$src" || return 2
  # shellcheck disable=SC2016 # literal loader text, never expanded
  grep -qF -- '::notice title=infra-privileged::exporting DOPPLER_-prefixed keys as SECRETS (not CLI config): ${unknown}' <<<"$src" || return 2
  f="$(new_tmp)" || { why d1_gh_failed "INCONCLUSIVE: no temp file for the run log. Free space under TMPDIR, then run the stage again."; return 3; }
  rc=0; loader_log "$1" "$f" || rc=$?
  case "$rc" in
    0) : ;;
    2) return 2 ;;
    *) why d1_gh_failed "INCONCLUSIVE: the log of Tier-B run ${1} (${3}) on main could not be read. Check gh auth status, then run the stage again."; return 3 ;;
  esac
  exp_lines="$(match_lines -E -- "$EXPORTING_LINE_RE" "$f")" || { parse_failed pre_pr1_export "the log of run ${1}"; return 3; }
  if grep -qi -- "$IFR_STEM" <<<"$exp_lines"; then return 1; fi
  rc=0; grep -qE -- "$TIERB_LINE_RE" "$f" || rc=$?
  case "$rc" in
    0) return 0 ;;
    1) return 2 ;;
    *) parse_failed pre_pr1_export "the log of run ${1}"; return 3 ;;
  esac
}

# verify_evidence -> sets EVIDENCE to one of
#   confirmed       the newest post-seed run that logged the tier_b notice reported `withheld`: the
#                   CANONICAL name ${TIERB_SECRET} holds a value where the loader reads
#   pending         no finished Tier-B run on main since the seed (or since PR 1, undated)
#   key_removal     a post-seed run ran a pre-PR-1 loader (a re-run, or a late start), logged the
#                   key in the exporting notice, or logged a tier_b notice without the state field
#   copy_only       a post-seed run reported `withheld_copy`: only a NON-canonical stem-named key
#                   (a _NEXT or other-case copy) holds a value, so the host replace does not find
#                   ${TIERB_SECRET}
#   loader_absent   a post-seed run reported `absent`: the loader read no key from Tier B
#   absent_undated  the same, with no seed record here, so that run may predate the seed
#   possible_exposure_undated  no seed record here, and a run on a pre-PR-1 head finished after
#                   PR 1 landed whose own log cannot show whether it exported the key
#   inconclusive    no post-seed run logged the tier_b notice, or a run head is unknown here
# and EVIDENCE_RUN to the deciding run's identity. The seed is dated by this checkout's ledger
# when it holds a done-marker; otherwise every run since PR 1 landed counts as post-seed (the key
# cannot have been seeded earlier), so the exposure scan always runs (DI-1). Undated, a pre-PR-1
# run is judged by its own log (pre_pr1_export), never by its head alone (DI-8): a late start that
# finished before the seed exported nothing. The loader prints `withheld` only when the canonical
# ${TIERB_SECRET} holds a value (a stem-named copy alone prints `withheld_copy`), so a `withheld`
# run is itself post-seed evidence that the key sits where the consumer reads it.
# rc 1 (WHY set) when gh, a parser or a temp file failed: stop before any Doppler call.
EVIDENCE=""
EVIDENCE_RUN=""
SEED_DATED=0
verify_evidence() {
  local seed seed_epoch bound bound_at id sha _started attempt _updated wf rc f line exp_lines fetched=0 post="" cleared=""
  EVIDENCE="inconclusive"; EVIDENCE_RUN=""; SEED_DATED=0
  seed="$(seeded_at)"
  seed_epoch=""
  [[ -z "$seed" ]] || seed_epoch="$(jq -rn --arg s "$seed" '$s | fromdate' 2>/dev/null)" || seed_epoch=""
  if [[ "$seed_epoch" =~ ^[0-9]+$ ]]; then
    SEED_DATED=1; bound="$seed_epoch"; bound_at="$seed"
  else
    bound="$PR1_EPOCH"; bound_at="$PR1_AT"
    soleur_op_yellow "  No seed record in this checkout's run ledger (seeded from another checkout?): every Tier-B run since PR 1 landed (${PR1_AT}) counts as post-seed."
  fi
  tierb_completed_runs "$bound" || return 1
  # Post-seed: started after the bound, or re-run (attempt > 1) and updated after it. Newest first.
  post="$(awk -F'\t' -v b="$bound_at" '$3 > b || ($4 > 1 && $5 > b)' <<<"$TIERB_RUNS")" \
    || { parse_failed verify_evidence "the finished Tier-B runs"; return 1; }
  if [[ -z "$post" ]]; then EVIDENCE="pending"; return 0; fi
  # Exposure: a post-seed run on a head that predates PR 1 ran the old loader's whole export. Dated,
  # that is an exposure. Undated, the run's own log decides (pre_pr1_export); undecidable is its
  # own verdict, never `confirmed`.
  while IFS=$'\t' read -r id sha _started attempt _updated wf; do
    [[ -n "$id" ]] || continue
    rc=0; d1_head_descends "$sha" || rc=$?
    case "$rc" in
      0) : ;;
      1)
        EVIDENCE_RUN="run=${id} workflow=${wf} attempt=${attempt} head=${sha:0:10} head_predates_pr1=yes"
        if [[ "$SEED_DATED" -eq 1 ]]; then EVIDENCE="key_removal"; return 0; fi
        if (( fetched >= EVIDENCE_FETCH_CAP )); then EVIDENCE="possible_exposure_undated"; return 0; fi
        fetched=$((fetched + 1))
        rc=0; pre_pr1_export "$id" "$sha" "$wf" || rc=$?
        case "$rc" in
          0) cleared+="${id}"$'\n' ;;
          1) EVIDENCE="key_removal"; return 0 ;;
          3) return 1 ;;
          *) EVIDENCE="possible_exposure_undated"; return 0 ;;
        esac
        EVIDENCE_RUN="" ;;
      *) EVIDENCE="inconclusive"; EVIDENCE_RUN="run=${id} workflow=${wf} head=${sha:0:10} head_held=no"; return 0 ;;
    esac
  done <<<"$post"
  # The newest post-seed run whose loader logged the tier_b notice decides. A pre-PR-1 run cleared
  # above by its own log predates the seed and proves nothing either way.
  while IFS=$'\t' read -r id sha _started attempt _updated wf; do
    [[ -n "$id" ]] || continue
    if [[ -n "$cleared" ]] && grep -qxF -- "$id" <<<"$cleared"; then continue; fi
    (( fetched < EVIDENCE_FETCH_CAP )) || break
    fetched=$((fetched + 1))
    f="$(new_tmp)" || { why d1_gh_failed "INCONCLUSIVE: no temp file for the run log. Free space under TMPDIR, then run the stage again."; return 1; }
    rc=0; loader_log "$id" "$f" || rc=$?
    case "$rc" in
      0) : ;;
      2) continue ;;
      *) why d1_gh_failed "INCONCLUSIVE: the log of Tier-B run ${id} (${wf}) on main could not be read. Check gh auth status, then run the stage again."; return 1 ;;
    esac
    EVIDENCE_RUN="run=${id} workflow=${wf} attempt=${attempt} head=${sha:0:10}"
    exp_lines="$(match_lines -E -- "$EXPORTING_LINE_RE" "$f")" || { parse_failed verify_evidence "the log of run ${id}"; return 1; }
    if grep -qi -- "$IFR_STEM" <<<"$exp_lines"; then EVIDENCE="key_removal"; return 0; fi
    line="$(match_lines -m 1 -E -- "$TIERB_LINE_RE" "$f")" || { parse_failed verify_evidence "the log of run ${id}"; return 1; }
    [[ -n "$line" ]] || continue
    if grep -qE -- ' inngest_flip_read_token=withheld( |$)' <<<"$line"; then EVIDENCE="confirmed"; return 0; fi
    if grep -qE -- ' inngest_flip_read_token=withheld_copy( |$)' <<<"$line"; then EVIDENCE="copy_only"; return 0; fi
    if grep -qE -- ' inngest_flip_read_token=absent( |$)' <<<"$line"; then
      if [[ "$SEED_DATED" -eq 1 ]]; then EVIDENCE="loader_absent"; else EVIDENCE="absent_undated"; fi
      return 0
    fi
    # `delivered`: the opted-in job (inngest_host_replace) got the key; it proves nothing about the
    # withhold on the other jobs, so an older run decides.
    if grep -qE -- ' inngest_flip_read_token=delivered( |$)' <<<"$line"; then continue; fi
    EVIDENCE="key_removal"; return 0
  done <<<"$post"
  EVIDENCE="inconclusive"
}

read_verify() {
  local ok=0 run_note="" undated_note="" seed_cmd
  seed_cmd="bash ${SCRIPT_PATH} --stage relay-tierb-secret"
  env_check || { refuse_read; return 1; }
  tools_check || { refuse_read; return 1; }
  d1_fetch_and_pr1 || { refuse_read; return 1; }
  # SEC-7: a queued or running run (or re-run) on a pre-PR-1 head is invisible to the finished-run
  # list, and after the seed its old loader is exporting the key right now. The same global check
  # the write stage runs; never `confirmed` while one is in flight.
  if ! d1_in_flight; then
    [[ "$WHY_CODE" != "d1_pre_pr1_run" ]] \
      || WHY_TEXT="${WHY_TEXT} After the seed such a run, if it is a Tier-B run, may be exporting ${TIERB_SECRET} now: cancel it rather than wait, then run verify again, which reads its log once it has finished and reports key_removal if it ran the old loader with the key."
    refuse_read; return 1
  fi
  loader_population || { refuse_read; return 1; }
  verify_evidence || { refuse_read; return 1; }
  doppler_hygiene || { refuse_read; return 1; }
  init_check || { refuse_read; return 1; }
  tf_value_sha || { refuse_read; return 1; }
  tierb_state "$TF_VALUE_SHA" || { TF_VALUE_SHA=""; refuse_read; return 1; }
  TF_VALUE_SHA=""
  case "$TIERB_TARGET" in
    equal) printf 'SOLEUR_RELAY_VERIFY tierb_copy=equal\n' ;;
    unequal) printf 'SOLEUR_RELAY_VERIFY tierb_copy=unequal\n'; soleur_op_red "  The Tier-B copy differs from the Terraform output. The Inngest host replace is blocked as soon as Doppler no longer accepts the copy, so do not revoke an old key before they match. Plan the write with ${seed_cmd}, run the apply command it prints on the owner's go, then run verify again."; ok=1 ;;
    *) printf 'SOLEUR_RELAY_VERIFY tierb_copy=absent\n'; soleur_op_red "  ${TIERB_SECRET} is not in ${TIERB_PROJECT}/${TIERB_CONFIG}, so the Inngest host replace is blocked: its loader step stops with verdict=inngest_flip_read_token_absent. Plan the write with ${seed_cmd}, run the apply command it prints on the owner's go, then run verify again."; ok=1 ;;
  esac
  printf 'SOLEUR_RELAY_VERIFY evidence=%s\n' "$EVIDENCE"
  [[ -z "$EVIDENCE_RUN" ]] || { printf 'SOLEUR_RELAY_VERIFY %s\n' "$EVIDENCE_RUN"; run_note=" (${EVIDENCE_RUN})"; }
  [[ "$SEED_DATED" -eq 1 ]] || undated_note=", or (this checkout holds no seed record) that run predates the seed"
  # Only `confirmed` with `equal` exits 0. Every other evidence state prints its own verdict and
  # exits non-zero, `pending` included (AN-1): gate on rc 0 AND `SOLEUR_RELAY_VERIFY evidence=confirmed`.
  [[ "$EVIDENCE" == "confirmed" ]] || { WHY_CODE="evidence_${EVIDENCE}"; say_verdict; ok=1; }
  case "$EVIDENCE" in
    confirmed) : ;;
    pending) soleur_op_yellow "  PENDING: no finished Tier-B run on main since the seed yet. Dispatch one (${DRIFT_DISPATCH}), wait for it (gh run watch <run-id> --repo ${GH_REPO}), then re-run verify." ;;
    key_removal)
      soleur_op_red "  A Tier-B run on main after the seed${run_note} ran a loader without the withhold, ran on a commit that predates PR 1 (a re-run or a late start), or named the key in its exporting notice, so the key may have reached that job. Remove the key now: doppler secrets delete ${TIERB_SECRET} -p ${TIERB_PROJECT} -c ${TIERB_CONFIG} --yes >/dev/null, confirm with a names-only read, then follow the removal order in infra-credential-tiers-8209.md (Inngest flip-read token section). From that deletion on, the Inngest host replace is blocked until the key is seeded again with ${seed_cmd}." ;;
    loader_absent)
      soleur_op_red "  A Tier-B run on main after the seed${run_note} reported inngest_flip_read_token=absent: the loader read no ${TIERB_SECRET} from ${TIERB_PROJECT}/${TIERB_CONFIG}, so the Inngest host replace is blocked: its loader step stops when the key is missing. Either the key was deleted after the seed, or DOPPLER_TOKEN_INFRA_PRIVILEGED reads another config than the one this relay wrote (tierb_copy above is read with your login). Check which config that token is scoped to, re-seed with ${seed_cmd} if the key is gone, then re-run verify." ;;
    copy_only)
      soleur_op_red "  A Tier-B run on main${run_note} reported inngest_flip_read_token=withheld_copy: Tier B holds only a non-canonical copy (a key whose name contains ${IFR_STEM} but is not exactly ${TIERB_SECRET}, such as a _NEXT or other-case copy) where the loader reads, so the Inngest host replace is blocked: its loader step looks for ${TIERB_SECRET} only. Either DOPPLER_TOKEN_INFRA_PRIVILEGED reads another config than the one this relay wrote (tierb_copy above is read with your login), or the canonical key was deleted or renamed after the seed${undated_note}. Check which config that token is scoped to, re-seed the canonical name with ${seed_cmd}, dispatch a fresh run (${DRIFT_DISPATCH}), then re-run verify." ;;
    possible_exposure_undated)
      soleur_op_red "  A Tier-B run on main${run_note} ran on a commit that predates PR 1 and finished after PR 1 landed, and its own log cannot show whether it exported ${TIERB_SECRET} (its loader prints no DOPPLER_-prefixed key notice, its loader jobs cannot be named here, or it logged no tier_b notice). This checkout holds no seed record, so it cannot tell whether that run predates the seed. Decide by time: compare that run's completion (gh run view <run-id> --repo ${GH_REPO} --json updatedAt) with the seed time (the tierb_seeded line in the run ledger of the checkout that seeded, or the key's creation in the Doppler activity log of ${TIERB_PROJECT}/${TIERB_CONFIG}). If it finished before the seed, nothing was exposed: run verify from the seeding checkout, whose seed record dates it. If it finished after the seed, or you cannot tell, treat it as an exposure: remove the key (doppler secrets delete ${TIERB_SECRET} -p ${TIERB_PROJECT} -c ${TIERB_CONFIG} --yes >/dev/null) and follow the removal order in infra-credential-tiers-8209.md (Inngest flip-read token section); the Inngest host replace is blocked until the key is seeded again." ;;
    absent_undated)
      soleur_op_red "  The newest Tier-B run on main that logged the loader's notice${run_note} reported inngest_flip_read_token=absent, and this checkout holds no seed record, so it cannot tell whether that run predates the seed. Dispatch a fresh run (${DRIFT_DISPATCH}), wait for it (gh run watch <run-id> --repo ${GH_REPO}), then re-run verify. If that run reports absent too, Tier B does not hold the key where the loader reads it, and the Inngest host replace is blocked: check which config DOPPLER_TOKEN_INFRA_PRIVILEGED is scoped to." ;;
    *) soleur_op_red "  INCONCLUSIVE: no Tier-B run on main after the seed logged the loader's tier_b notice, or a run head is not held here (run git fetch origin)${run_note}. Dispatch a fresh run (${DRIFT_DISPATCH}), wait for it (gh run watch <run-id> --repo ${GH_REPO}), then re-run verify." ;;
  esac
  return "$ok"
}

# --- the dispatcher: one stage per invocation --------------------------------
# This function's stage-table reads use $SCRIPT_REAL, never the invoked path: main() cd's first,
# so a relative one stops resolving here (#14383), and $SCRIPT_REAL is the file the digest hashes.
dispatch_stage() {
  local stage="$1" class fn impact rollback flags="" n digest
  if ! class="$(soleur_op_stage_field "$SCRIPT_REAL" "$stage" 2)"; then
    printf 'SOLEUR_BOOTSTRAP_UNKNOWN_STAGE stage=%s\n' "$stage"
    printf 'That stage is not declared by this script. The stages are:\n'
    soleur_op_list "$SCRIPT_REAL"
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
      impact="$(soleur_op_stage_field "$SCRIPT_REAL" "$stage" 3)"
      rollback="$(soleur_op_stage_field "$SCRIPT_REAL" "$stage" 4)"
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
