#!/usr/bin/env bash
# runner-apply.sh - the ONLY apply path of apps/factory-orchestrator/infra from Apply 0 on (ADR-352 D14,
# CTO rulings F11, F24). It wraps runbook section 3.0's factory_tf, plans into tmpfs, checks the plan with
# runner-plan-shape.sh against the committed runner-expected-sets.json (Guard 1), quiesces the host before
# any plan that deletes or replaces it, and applies only a saved plan the owner names.
#
#   runner-apply.sh --preflight <stage>              credential and capacity probes; no write except the
#                                                    disposable preflight tunnel and project, no Terraform
#                                                    except one `output` when the DNS record must exist
#   runner-apply.sh <set> [--dispatch-mode <m>]      plan only: prints the change list, runs Guard 1 and leaves
#                                                    the saved plan in the 0700 tmpfs directory it prints
#   runner-apply.sh <set> [--dispatch-mode <m>] --apply <planfile>
#                                                    apply. For a set that creates the server (host,
#                                                    host-replace, generation-rotation, callback-rotation)
#                                                    it mints the read token, checks it, re-plans with it and
#                                                    applies that plan only if its change set equals the
#                                                    reviewed one; every other set applies <planfile> itself.
#   <set>: none access host tunnel_up steady host-replace generation-rotation callback-rotation token-rotation
#          rollback-tunnel_up-to-host rollback-host-to-access rollback-access-to-none revert-worker
#
# Every invocation fetches origin/main and refuses unless apps/factory-orchestrator is byte-for-byte what it holds,
# with no stray file (tree_check), so stage values come ONLY from the committed runner.auto.tfvars (F11). A plan or
# apply then runs the static window (static_window) before Terraform. No -var runner_*, no -target, ever.
# Which credential a set hands to Terraform is decided in one place, set_creds.
#
# RESULT FILE. An --apply run also writes each of its own lines, and never a value or a log, to the 0600 file
# result.<UTC>.<set>.<random> in the tmpfs directory. Its last line is `exit=<code>`; a file without one means that the
# run was killed. The file goes away with the login session.
#
# Invocation (the outer run supplies the Tier-B credentials; the inner soleur/dev run is made here):
#   doppler run --no-fallback -p soleur -c prd_terraform --only-secrets CF_API_TOKEN_DNS_EDIT,BETTERSTACK_API_TOKEN,BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -- \
#     doppler run --no-fallback -p soleur-infra-privileged -c prd -- apps/factory-orchestrator/infra/scripts/runner-apply.sh <args>
#
# CLOSED ENVIRONMENT as plugins/soleur/scripts/cloudflare-readonly.sh: xtrace refused unconditionally, one re-exec under `env -u` keeping only the allowlist, LC_ALL=C, fixed PATH, absolute tools, every
# credential handed to curl through a process-substitution config (`-K <(...)`), never argv. TF_LOG* is refused
# because provider logs carry the token-bearing user_data in cleartext.
#
# Exit: 0 ok | 1 refused by a check, or failed | 2 the HTTP helper is missing or a directory path is unsafe |
#       10 missing credential | 64 usage or a refused environment or input | 78 xtrace with a credential |
#       129, 130 or 143 stopped by HUP, INT or TERM, once the running command has ended | 141 the output pipe closed
#       before the apply. During an apply HUP and a closed pipe are ignored, and after INT or TERM the output says
#       whether the apply COMPLETED or did not complete.
set -uo pipefail

# Unconditional: the script ACQUIRES a credential at runtime (the minted host read token), which is empty when
# this line runs, so a `${VAR:+x}` hatch would be open at exactly the moment the mint is traced.
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac
for v in TF_LOG TF_LOG_CORE TF_LOG_PROVIDER TF_LOG_PATH; do
  if [ -n "${!v+x}" ]; then printf 'runner-apply: refused: %s is set (provider logs carry user_data in cleartext)\n' "$v" >&2; exit 64; fi
done

# Tools resolved once from the caller's PATH, before the environment closes (mise/asdf/~/.local installs).
# The suite rewrites exactly these five lines in a sandbox copy.
TERRAFORM="${RUNNER_APPLY_TERRAFORM:-$(type -P terraform || true)}"
DOPPLER="${RUNNER_APPLY_DOPPLER:-$(type -P doppler || true)}"
CURL=/usr/bin/curl
JQ=/usr/bin/jq
STAT=/usr/bin/stat

[ "$(type -t compgen)" = builtin ] || { printf 'runner-apply: refused: the environment cannot be listed\n' >&2; exit 64; }
mapfile -t ENV_NAMES < <(compgen -e)
mapfile -t ENV_FUNCS < <(compgen -A function)
ENV_DROP=()
for ENV_N in ${ENV_NAMES[@]+"${ENV_NAMES[@]}"}; do
  case "$ENV_N" in
    CF_FACTORY_API_TOKEN | DOPPLER_TOKEN_TF | HCLOUD_TOKEN_FACTORY | CF_API_TOKEN_DNS_EDIT | TF_STATE_AWS_ACCESS_KEY_ID | \
      TF_STATE_AWS_SECRET_ACCESS_KEY | BETTERSTACK_API_TOKEN | BETTERSTACK_QUERY_HOST | BETTERSTACK_QUERY_USERNAME | \
      BETTERSTACK_QUERY_PASSWORD | TF_PLUGIN_CACHE_DIR | XDG_RUNTIME_DIR | HOME | PATH | LC_ALL | DOPPLER_PROJECT | \
      DOPPLER_CONFIG | DOPPLER_ENVIRONMENT | RUNNER_APPLY_ENV_CLOSED | RUNNER_APPLY_TERRAFORM | RUNNER_APPLY_DOPPLER | \
      PWD | SHLVL | _) : ;;
    *) ENV_DROP=(${ENV_DROP[@]+"${ENV_DROP[@]}"} -u "$ENV_N") ;;
  esac
done
for ENV_N in ${ENV_FUNCS[@]+"${ENV_FUNCS[@]}"}; do ENV_DROP=(${ENV_DROP[@]+"${ENV_DROP[@]}"} -u "BASH_FUNC_${ENV_N}%%"); done
if [ "${#ENV_DROP[@]}" -gt 0 ]; then
  if [ -n "${RUNNER_APPLY_ENV_CLOSED:-}" ]; then printf 'runner-apply: refused: the environment is still open after the re-exec\n' >&2; exit 64; fi
  exec /usr/bin/env "${ENV_DROP[@]}" RUNNER_APPLY_ENV_CLOSED=1 RUNNER_APPLY_TERRAFORM="$TERRAFORM" RUNNER_APPLY_DOPPLER="$DOPPLER" "$BASH" "$0" "$@"
fi
unset ENV_NAMES ENV_FUNCS ENV_DROP ENV_N
export LC_ALL=C
PATH=/usr/bin:/bin
# From here on the credentials are shell variables only: a child gets the ones it needs on its own command line below.
export -n CF_FACTORY_API_TOKEN DOPPLER_TOKEN_TF HCLOUD_TOKEN_FACTORY CF_API_TOKEN_DNS_EDIT TF_STATE_AWS_ACCESS_KEY_ID \
  TF_STATE_AWS_SECRET_ACCESS_KEY BETTERSTACK_API_TOKEN BETTERSTACK_QUERY_HOST BETTERSTACK_QUERY_USERNAME BETTERSTACK_QUERY_PASSWORD
unset SSLKEYLOGFILE CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME HOSTALIASES LOCALDOMAIN RES_OPTIONS

# Canonical path guard (byte-identical to every tracked copy; fixture-relative-assert P1a): every directory this
# script writes into or hands to `git -C` must be absolute, non-root and free of `..`.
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
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
INFRA_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_ROOT="$(cd "$INFRA_DIR/../../.." && pwd)"
assert_fixture_dir "$REPO_ROOT"
SHAPE="$SCRIPT_DIR/runner-plan-shape.sh"
MINT="$SCRIPT_DIR/mint-runner-read-token.sh"
OBS="$SCRIPT_DIR/runner-observability-probe.sh"
BSS="$SCRIPT_DIR/create-betterstack-source.sh"
CF_ACCOUNT_ID=66d4f93f7397f196544e9fe84c3557c2 # = local.cf_account_id (variables.tf)
SOLEUR_ZONE_ID=951ce525552201ec6c696b24251abed7 # = local.soleur_zone_id
RUNNER_HOSTNAME=factory-runner-staging.soleur.ai
SERVER_ADDR='hcloud_server.factory_runner[0]'
ATTACH_ADDR='hcloud_volume_attachment.factory_runner_state[0]'
TOKEN_ADDR='cloudflare_zero_trust_access_service_token.factory_runner[0]'
QUIESCE_POLLS="${RUNNER_APPLY_QUIESCE_POLLS:-36}" # x 5 s
BOOT_POLLS="${RUNNER_APPLY_BOOT_POLLS:-40}"       # x 30 s

RESULT_FILE="" # set for an --apply run; the file is written before stderr, which can be a closed pipe
say() {
  [ -z "$RESULT_FILE" ] || printf 'runner-apply: %s\n' "$*" >>"$RESULT_FILE"
  printf 'runner-apply: %s\n' "$*" >&2
}
die() { say "$2"; exit "$1"; }
usage() { die 64 'usage: runner-apply.sh --preflight <stage> | <set> [--dispatch-mode staging_sink|hetzner_tunnel] [--apply <planfile>]'; }

SETS=" none access host tunnel_up steady host-replace generation-rotation callback-rotation token-rotation rollback-tunnel_up-to-host rollback-host-to-access rollback-access-to-none revert-worker "
SERVER_CREATING=" host host-replace generation-rotation callback-rotation "

PREFLIGHT=0 SET="" DISPATCH_MODE="" APPLY_PLAN=""
case "${1:-}" in
  --preflight)
    [ "$#" -eq 2 ] || usage
    PREFLIGHT=1 SET="$2" ;;
  *)
    [ "$#" -ge 1 ] || usage
    SET="$1"; shift
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --dispatch-mode) [ "$#" -ge 2 ] || usage; DISPATCH_MODE="$2"; shift 2 ;;
        --apply) { [ "$#" -ge 2 ] && [ -n "$2" ]; } || usage; APPLY_PLAN="$2"; shift 2 ;;
        *) usage ;;
      esac
    done ;;
esac
case "$SETS" in *" $SET "*) : ;; *) usage ;; esac
case "$DISPATCH_MODE" in "" | staging_sink | hetzner_tunnel) : ;; *) usage ;; esac

# http / st / bd: the one pinned request helper (credential -> its own vendor base, curl flag pins, xtrace
# refusal). The suite copies lib/ beside the sandbox scripts.
# shellcheck source=SCRIPTDIR/lib/runner-http.sh
. "$SCRIPT_DIR/lib/runner-http.sh" || { printf 'runner-apply: refused: the credential HTTP helper lib/runner-http.sh could not be loaded\n' >&2; exit 2; }

need() {
  local n
  for n in "$@"; do
    [ -n "${!n:-}" ] || die 10 "no-credential ($n)"
    [ "${!n}" != "$DTF_STANDIN" ] \
      || die 10 "refused: $n is the infra-credentials loader's withheld DOPPLER_TOKEN_TF stand-in (export the real token)"
  done
}

# The whole runnable form of every command this script prints (one constant each, used on every line that prints one).
PROBE_FORM='doppler run --no-fallback -p soleur -c prd_terraform --only-secrets BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -- apps/factory-orchestrator/infra/scripts/runner-observability-probe.sh'
MINT_FORM='doppler run --no-fallback -p soleur-infra-privileged -c prd --only-secrets DOPPLER_TOKEN_TF -- apps/factory-orchestrator/infra/scripts/mint-runner-read-token.sh'
APPLY_FORM='doppler run --no-fallback -p soleur -c prd_terraform --only-secrets CF_API_TOKEN_DNS_EDIT,BETTERSTACK_API_TOKEN,BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -- doppler run --no-fallback -p soleur-infra-privileged -c prd -- apps/factory-orchestrator/infra/scripts/runner-apply.sh'

# --- tmpfs work directory -----------------------------------------------------
{ [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -d "$XDG_RUNTIME_DIR" ] && [ -O "$XDG_RUNTIME_DIR" ]; } || die 1 'refused: XDG_RUNTIME_DIR must be an owned tmpfs directory (plans hold user_data in cleartext)'
[ "$("$STAT" -f -c %T "$XDG_RUNTIME_DIR" 2>/dev/null)" = tmpfs ] || die 1 'refused: XDG_RUNTIME_DIR is not on a tmpfs (plans hold user_data in cleartext)'
WORK_ROOT="$XDG_RUNTIME_DIR/factory-runner-apply"
assert_fixture_dir "$WORK_ROOT"
umask 077
{ mkdir -p "$WORK_ROOT" && chmod 700 "$WORK_ROOT"; } || die 1 'cannot create the 0700 plan directory'

# --- Terraform, with only the credentials its set and verb need --------------------------------
# set_creds: the ONE place that decides which credentials `terraform plan` gets, from SET and the committed STAGE and
# ENABLED. Entries are <TF_VAR name>=<source variable>. A credential that is not needed is not exported, so the
# provider sees null. The two Supabase values are always needed and come from the inner soleur/dev run in factory_tf.
set_creds() {
  CREDS=(TF_VAR_cf_factory_api_token=CF_FACTORY_API_TOKEN TF_VAR_doppler_token_tf=DOPPLER_TOKEN_TF)
  if [ "$ENABLED" = true ]; then CREDS+=(TF_VAR_hcloud_token_factory=HCLOUD_TOKEN_FACTORY); fi
  # rollback-host-to-access runs at stage access but still refreshes and deletes the DNS record that is in state.
  case "$STAGE:$SET" in
    host:* | tunnel_up:* | *:rollback-host-to-access) CREDS+=(TF_VAR_cf_api_token_dns_edit=CF_API_TOKEN_DNS_EDIT) ;;
  esac
  if [ -n "${READ_TOKEN:-}" ]; then CREDS+=(TF_VAR_runner_doppler_read_token=READ_TOKEN); fi
}
need_creds() { # refuse by name, before Terraform, mint or pause, everything this run reads later
  need TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY
  set_creds
  need "${CREDS[@]#*=}"
  [ -n "$APPLY_PLAN" ] || return 0
  case "$SET" in host-replace | generation-rotation | callback-rotation | rollback-host-to-access) need BETTERSTACK_API_TOKEN ;; esac
  case "$SERVER_CREATING" in *" $SET "*) need BETTERSTACK_QUERY_HOST BETTERSTACK_QUERY_USERNAME BETTERSTACK_QUERY_PASSWORD ;; esac
}

# Only `plan` gets TF_VAR_* values: a saved plan carries them, and output, show and apply read it or the state
# (check_plan_creds judges the values before an apply). The subshell scrubs every other exported name.
factory_tf() { # <plan|show|output|apply> [terraform args]
  { [ -x "$TERRAFORM" ] && [ -x "$DOPPLER" ]; } || die 1 'terraform and doppler must be installed'
  case "${1:-}" in plan | show | output | apply) : ;; *) die 1 "refused: factory_tf has no credential rule for terraform ${1:-}" ;; esac
  (
    keep=" HOME PATH LC_ALL TF_PLUGIN_CACHE_DIR TF_CLI_CONFIG_FILE AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY TF_IN_AUTOMATION TF_WORKSPACE "
    export AWS_ACCESS_KEY_ID="$TF_STATE_AWS_ACCESS_KEY_ID" AWS_SECRET_ACCESS_KEY="$TF_STATE_AWS_SECRET_ACCESS_KEY"
    export TF_IN_AUTOMATION=1 TF_WORKSPACE=default # infra/.terraform/ can hold another workspace selection
    export TF_CLI_CONFIG_FILE=/dev/null # ~/.terraformrc can replace a locked provider (dev_overrides)
    if [ "$1" = plan ]; then
      set_creds
      for c in "${CREDS[@]}"; do src="${c#*=}"; export "${c%%=*}=${!src}"; keep="$keep${c%%=*} "; done
    fi
    for n in $(compgen -e); do case "$keep" in *" $n "*) : ;; *) unset "$n" ;; esac; done
    [ "$1" = plan ] || exec "$TERRAFORM" -chdir="$INFRA_DIR" "$@"
    preserve="${keep# }" preserve="${preserve% }"
    # shellcheck disable=SC2016 # expanded by the inner shell
    exec "$DOPPLER" run --no-fallback -p soleur -c dev --only-secrets NEXT_PUBLIC_SUPABASE_URL,SUPABASE_SERVICE_ROLE_KEY \
      --preserve-env="${preserve// /,}" -- /bin/bash -c 'tf="$1" dir="$2"; shift 2
        export TF_VAR_factory_supabase_url="${NEXT_PUBLIC_SUPABASE_URL:?}" TF_VAR_factory_supabase_service_role_key="${SUPABASE_SERVICE_ROLE_KEY:?}"
        unset NEXT_PUBLIC_SUPABASE_URL SUPABASE_SERVICE_ROLE_KEY
        exec "$tf" -chdir="$dir" "$@"' _ "$TERRAFORM" "$INFRA_DIR" "$@"
  )
}

# A saved plan is applied with no TF_VAR_*, so the values inside it are what the providers use: refuse a plan made with
# another credential before the host is touched. The two Supabase values are not read on this path, so they are only
# checked to be there: after a rotation of the soleur/dev key, re-plan. Values stay in shell memory; jq sees only the variable name.
check_plan_creds() { # $1 plan.json
  local name c src want have
  set_creds
  for name in cf_factory_api_token doppler_token_tf hcloud_token_factory cf_api_token_dns_edit runner_doppler_read_token; do
    want=null
    [ "$name" != runner_doppler_read_token ] || want=value:UNMINTED # the variable's default
    for c in "${CREDS[@]}"; do
      if [ "${c%%=*}" = "TF_VAR_$name" ]; then src="${c#*=}"; want="value:${!src}"; fi
    done
    have="$("$JQ" -r --arg n "$name" '.variables[$n].value | if . == null then "null" else "value:\(.)" end' "$1" 2>/dev/null)" || have=unreadable
    [ "$have" = "$want" ] || die 1 "refused: the saved plan does not hold the current value of TF_VAR_$name; nothing applied, re-plan"
  done
  for name in factory_supabase_url factory_supabase_service_role_key; do
    "$JQ" -e --arg n "$name" '.variables[$n].value | type == "string" and length > 0' "$1" >/dev/null 2>&1 \
      || die 1 "refused: the saved plan holds no value for TF_VAR_$name; nothing applied, re-plan"
  done
}

# --- the checkout must be origin/main's -------------------------------------------------------
APP=apps/factory-orchestrator
ERRORED_NOTE='infra/errored.tfstate holds state Terraform could not upload; do not delete it; push it with terraform state push, then remove it (runbook section 3.0)'
git_ro() { GIT_CONFIG_GLOBAL=/dev/null GIT_OPTIONAL_LOCKS=0 git -c core.fsmonitor=false -C "$REPO_ROOT" "$@"; }
tree_refuse() { # $1 what is wrong, $2 the paths
  printf '%s\n' "$2" | head -n 20 >&2
  die 1 "refused: $APP $1"
}
# Terraform reads the whole app directory (the Cloudflare provider reads the Worker bundles again at apply), so the
# check covers it as git lists it: index flags, content against MAIN_SHA, and untracked paths with NO exclude rules,
# because Terraform loads ignored files too (x.auto.tfvars, override.tf). A git command that fails refuses.
tree_check() {
  local out
  assert_fixture_dir "$REPO_ROOT"
  [ ! -e "$INFRA_DIR/errored.tfstate" ] || die 1 "refused: $ERRORED_NOTE"
  out="$(git_ro ls-files -v -- "$APP")" || die 1 'refused: git ls-files failed; the checkout could not be compared with origin/main'
  out="$(printf '%s\n' "$out" | sed '/^H /d')"
  [ -z "$out" ] || tree_refuse 'has index entries git is told not to compare (assume-unchanged, skip-worktree or unmerged); clear the flags' "$out"
  out="$(git_ro diff --no-ext-diff --no-textconv --name-only "$MAIN_SHA" -- "$APP")" || die 1 'refused: git diff failed; the checkout could not be compared with origin/main'
  [ -z "$out" ] || tree_refuse 'differs from origin/main (F11: changes land through a reviewed PR first; then update this checkout)' "$out"
  out="$(git_ro ls-files --others -- "$APP")" || die 1 'refused: git ls-files --others failed; the checkout could not be compared with origin/main'
  out="$(printf '%s\n' "$out" | sed "\|^$APP/infra/\.terraform/|d")"
  [ -z "$out" ] || tree_refuse 'holds untracked or ignored files; move them out of the checkout (do not delete what you do not recognise)' "$out"
  backend_check
}
# infra/.terraform/ is the one directory tree_check lets through, and `init -backend-config=...` saves another state
# location there, which Terraform then uses in place of the committed one without a word.
backend_check() {
  local saved="$INFRA_DIR/.terraform/terraform.tfstate" block bucket key s3 have
  [ -e "$saved" ] || return 0 # not initialised: Terraform refuses by itself
  block="$(sed -n '/^  backend "s3" {$/,/^  }$/p' "$INFRA_DIR/main.tf")"
  bucket="$(printf '%s\n' "$block" | sed -n 's/^ *bucket *= "\([^"]*\)".*/\1/p')"
  key="$(printf '%s\n' "$block" | sed -n 's/^ *key *= "\([^"]*\)".*/\1/p')"
  s3="$(printf '%s\n' "$block" | sed -n 's/^ *endpoints *= { s3 = "\([^"]*\)" }.*/\1/p')"
  { [ -n "$bucket" ] && [ -n "$key" ] && [ -n "$s3" ]; } || die 1 'refused: the committed backend block in main.tf could not be read'
  have="$("$JQ" -r '.backend | "\(.type) \(.config.bucket) \(.config.key) \(.config.endpoints.s3)"' "$saved" 2>/dev/null)" || have=""
  [ "$have" = "s3 $bucket $key $s3" ] \
    || die 1 'refused: infra/.terraform/ is initialised for another state backend than main.tf names; run factory_tf init -reconfigure -input=false -lockfile=readonly (runbook section 3.0)'
}

# Resolves origin/main ONCE per run (other worktrees share the ref), checks the tree, then reads the committed stage.
stage_check() {
  assert_fixture_dir "$REPO_ROOT"
  git -C "$REPO_ROOT" fetch --quiet --no-tags origin main || die 1 'git fetch origin main failed'
  MAIN_SHA="$(git_ro rev-parse --verify --quiet 'refs/remotes/origin/main^{commit}')" || die 1 'refused: origin/main does not resolve to a commit'
  { APP_TREE="$(git_ro rev-parse --verify --quiet "$MAIN_SHA:$APP")" && [[ "$APP_TREE" =~ ^[0-9a-f]{40}$ ]]; } || die 1 "refused: no tree id for $APP on origin/main"
  tree_check
  local tfvars="$INFRA_DIR/runner.auto.tfvars" want=""
  STAGE="$(sed -n 's/^runner_stage[[:space:]]*=[[:space:]]*"\([a-z_]*\)"$/\1/p' "$tfvars")"
  ENABLED="$(sed -n 's/^runner_enabled[[:space:]]*=[[:space:]]*\([a-z]*\)$/\1/p' "$tfvars")"
  COMMIT="$(sed -n 's/^runner_commit_sha[[:space:]]*=[[:space:]]*"\([0-9a-f]\{40\}\)"$/\1/p' "$tfvars")"
  case "$STAGE" in none | access | host | tunnel_up) : ;; *) die 1 'refused: runner_stage is not one of none, access, host, tunnel_up' ;; esac
  case "$ENABLED" in true | false) : ;; *) die 1 'refused: runner_enabled is not true or false' ;; esac
  case "$SET" in
    none | rollback-access-to-none) want=none ;;
    access | rollback-host-to-access) want=access ;;
    host | rollback-tunnel_up-to-host) want=host ;;
    tunnel_up) want=tunnel_up ;;
  esac
  if [ -n "$want" ] && [ "$STAGE" != "$want" ]; then die 1 "refused: set $SET needs runner_stage = \"$want\" committed (found \"$STAGE\")"; fi
  case "$SET:$STAGE" in
    host-replace:host | host-replace:tunnel_up | generation-rotation:tunnel_up | callback-rotation:tunnel_up) : ;;
    host-replace:*) die 1 "refused: set $SET needs a host stage committed" ;;
    # Both rotate secrets that runner-tunnel-up.tf creates at tunnel_up only.
    generation-rotation:* | callback-rotation:*) die 1 "refused: set $SET needs runner_stage = \"tunnel_up\" committed (found \"$STAGE\")" ;;
    token-rotation:none) die 1 "refused: set $SET needs an Access stage committed (found \"$STAGE\")" ;;
  esac
  if [ -n "$COMMIT" ]; then
    git_ro merge-base --is-ancestor "$COMMIT" "$MAIN_SHA" 2>/dev/null || die 1 'refused: runner_commit_sha is not an ancestor of origin/main (F20)'
  fi
}

# The static window judges what a plan cannot show (tests/runner-closed-sets.sh). Its verdict is the exit code; it runs
# with no credential in its environment.
static_window() {
  local out
  local -a clean=(/usr/bin/env -i "PATH=$PATH" "HOME=$HOME" LC_ALL=C)
  if [ -n "${TF_PLUGIN_CACHE_DIR:-}" ]; then clean+=("TF_PLUGIN_CACHE_DIR=$TF_PLUGIN_CACHE_DIR"); fi
  { [ -x "$TERRAFORM" ] && [ -x "$DOPPLER" ]; } || die 1 'terraform and doppler must be installed'
  out="$("${clean[@]}" "$TERRAFORM" -chdir="$INFRA_DIR" fmt -check -recursive 2>&1)" \
    || { printf '%s\n' "$out" | head -n 20 >&2; die 1 'refused: terraform fmt -check failed on this root'; }
  out="$("${clean[@]}" /bin/bash "$INFRA_DIR/main.test.sh" --guard-only 2>&1)" \
    || { { printf '%s\n' "$out" | grep -E 'FAIL|FATAL' || printf '%s\n' "$out" | tail -n 20; } | head -n 20 >&2; die 1 'refused: the static window (main.test.sh --guard-only) failed on this tree'; }
  say 'static window passed'
}

# --- preflight ----------------------------------------------------------------
preflight() {
  # The checkout and the committed stage come first: nothing below may write on a refused tree.
  stage_check
  # DNS record: it must be ABSENT before the set that creates it (A2 = host) and before every earlier set
  # (a collision); it must be the proxied tunnel CNAME whenever the deployed stage already has the host.
  local dns_want
  case "$SET" in
    none | access | host | rollback-access-to-none) dns_want=absent ;;
    tunnel_up | host-replace | generation-rotation | callback-rotation | rollback-tunnel_up-to-host | rollback-host-to-access) dns_want=tunnel ;;
    steady | revert-worker | token-rotation) case "$STAGE" in host | tunnel_up) dns_want=tunnel ;; *) dns_want=absent ;; esac ;;
    *) die 1 "refused: preflight has no DNS rule for set $SET" ;;
  esac
  need CF_FACTORY_API_TOKEN DOPPLER_TOKEN_TF CF_API_TOKEN_DNS_EDIT
  if [ "$dns_want" = tunnel ]; then need TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY; fi # terraform output
  local fail=0 r code name id cf="https://api.cloudflare.com/client/v4"
  assert_fixture_dir "$WORK_ROOT"
  assert_fixture_dir "$REPO_ROOT"
  probe() { # label cred url want
    r="$(http "$2" GET "$3")"; code="$(st "$r")"
    if [ "$code" = "$4" ]; then say "preflight ok: $1 ($code)"; else say "preflight FAIL: $1 answered $code (want $4)"; fail=1; fi
  }
  probe 'control: Workers scripts list' CF_FACTORY_API_TOKEN "$cf/accounts/$CF_ACCOUNT_ID/workers/scripts" 200
  probe 'Access applications' CF_FACTORY_API_TOKEN "$cf/accounts/$CF_ACCOUNT_ID/access/apps" 200
  probe 'Cloudflare Tunnels (read)' CF_FACTORY_API_TOKEN "$cf/accounts/$CF_ACCOUNT_ID/cfd_tunnel?per_page=1" 200
  probe 'Workflows' CF_FACTORY_API_TOKEN "$cf/accounts/$CF_ACCOUNT_ID/workflows" 200
  probe 'DNS records via CF_API_TOKEN_DNS_EDIT (F7)' CF_API_TOKEN_DNS_EDIT "$cf/zones/$SOLEUR_ZONE_ID/dns_records?per_page=1" 200
  # Tunnel Edit: a disposable tunnel, created then deleted.
  assert_fixture_dir "$WORK_ROOT"
  name="factory-runner-preflight-$(date -u +%Y%m%dT%H%M%SZ)"
  printf '{"name":"%s","config_src":"cloudflare"}' "$name" >"$WORK_ROOT/pf-tunnel.json"
  r="$(http CF_FACTORY_API_TOKEN POST "$cf/accounts/$CF_ACCOUNT_ID/cfd_tunnel" "$WORK_ROOT/pf-tunnel.json")"
  id="$(bd "$r" | "$JQ" -r '.result.id // empty' 2>/dev/null)"
  if [ "$(st "$r")" = 200 ] && [ -n "$id" ]; then
    r="$(http CF_FACTORY_API_TOKEN DELETE "$cf/accounts/$CF_ACCOUNT_ID/cfd_tunnel/$id")"
    if [ "$(st "$r")" = 200 ]; then say "preflight ok: Tunnel Edit (disposable $name created and deleted)"; else say "preflight FAIL: disposable tunnel $id not deleted ($(st "$r"))"; fail=1; fi
  else
    say "preflight FAIL: Tunnel Edit answered $(st "$r")"; fail=1
  fi
  # Doppler: workplace Soleur, project-create scope through a disposable project.
  r="$(http DOPPLER_TOKEN_TF GET https://api.doppler.com/v3/me)"
  if [ "$(st "$r")" = 200 ] && [ "$(bd "$r" | "$JQ" -r '.workplace.name // empty' 2>/dev/null)" = Soleur ]; then
    say "preflight ok: DOPPLER_TOKEN_TF in workplace Soleur (type $(bd "$r" | "$JQ" -r '.type // "unknown"'))"
  else
    say "preflight FAIL: DOPPLER_TOKEN_TF me answered $(st "$r") or not workplace Soleur"; fail=1
  fi
  name="factory-runner-preflight-$(date -u +%Y%m%dt%H%M%Sz)"
  printf '{"name":"%s"}' "$name" >"$WORK_ROOT/pf-project.json"
  r="$(http DOPPLER_TOKEN_TF POST https://api.doppler.com/v3/projects "$WORK_ROOT/pf-project.json")"
  if [ "$(st "$r")" = 200 ]; then
    printf '{"project":"%s"}' "$name" >"$WORK_ROOT/pf-project-del.json"
    r="$(http DOPPLER_TOKEN_TF DELETE https://api.doppler.com/v3/projects/project "$WORK_ROOT/pf-project-del.json")"
    case "$(st "$r")" in 200 | 204) say "preflight ok: Doppler project create (disposable $name created and deleted)" ;; *) say "preflight FAIL: disposable project $name not deleted"; fail=1 ;; esac
  else
    say "preflight FAIL: Doppler project create answered $(st "$r")"; fail=1
  fi
  # Hetzner: token, project server count, capacity of the committed type at the committed location.
  if [ -n "${HCLOUD_TOKEN_FACTORY:-}" ]; then
    local type loc avail
    type="$(sed -n 's/^runner_server_type[[:space:]]*=[[:space:]]*"\([a-z0-9]*\)"$/\1/p' "$INFRA_DIR/runner.auto.tfvars")"
    loc="$(sed -n 's/^runner_location[[:space:]]*=[[:space:]]*"\([a-z0-9]*\)"$/\1/p' "$INFRA_DIR/runner.auto.tfvars")"
    r="$(http HCLOUD_TOKEN_FACTORY GET 'https://api.hetzner.cloud/v1/servers?per_page=1')"
    if [ "$(st "$r")" = 200 ]; then say "preflight ok: HCLOUD_TOKEN_FACTORY (project servers: $(bd "$r" | "$JQ" -r '.meta.pagination.total_entries // "?"'))"; else say "preflight FAIL: HCLOUD_TOKEN_FACTORY answered $(st "$r")"; fail=1; fi
    r="$(http HCLOUD_TOKEN_FACTORY GET "https://api.hetzner.cloud/v1/server_types?name=$type")"
    avail="$(bd "$r" | "$JQ" -r --arg l "$loc" '[.server_types[0].locations[]? | select(.name == $l) | .available] | first | if . == null then "absent" else . end' 2>/dev/null)"
    if [ "$avail" = true ]; then say "preflight ok: $type available at $loc"; else say "preflight FAIL: $type at $loc available=$avail"; fail=1; fi
  else
    say "preflight FAIL: HCLOUD_TOKEN_FACTORY absent (operator hold 1)"; fail=1
  fi
  r="$(http CF_API_TOKEN_DNS_EDIT GET "$cf/zones/$SOLEUR_ZONE_ID/dns_records?name=$RUNNER_HOSTNAME")"
  local n=""
  if [ "$(st "$r")" = 200 ]; then n="$(bd "$r" | "$JQ" -r '.result | select(type == "array") | length' 2>/dev/null)"; fi
  if [ -z "$n" ]; then
    say "preflight FAIL: the lookup of $RUNNER_HOSTNAME answered $(st "$r") with no record list"; fail=1
  elif [ "$dns_want" = absent ]; then
    if [ "$n" = 0 ]; then say "preflight ok: no $RUNNER_HOSTNAME record yet (set $SET precedes or is A2)"; else say "preflight FAIL: $n record(s) named $RUNNER_HOSTNAME already exist before A2 creates it"; fail=1; fi
  else
    local tid
    tid="$(factory_tf output -raw runner_tunnel_id 2>"$WORK_ROOT/pf-output.err")" \
      || { say 'preflight FAIL: terraform output runner_tunnel_id failed:'; head -n 10 "$WORK_ROOT/pf-output.err" >&2; fail=1; tid=""; }
    rm -f "$WORK_ROOT/pf-output.err"
    if [ "$n" = 1 ] && [ -n "$tid" ] && [ "$(bd "$r" | "$JQ" -r '.result[0] | "\(.content) \(.proxied)"')" = "$tid.cfargotunnel.com true" ]; then
      say "preflight ok: $RUNNER_HOSTNAME is the proxied tunnel CNAME"
    else
      say "preflight FAIL: $RUNNER_HOSTNAME is not exactly one proxied CNAME to the tunnel"; fail=1
    fi
  fi
  # Heartbeat exists (F23, Terraform-owned in apps/web-platform/infra): its PR lands before A1, not before
  # Apply 0, so it is required from A1 on only.
  if [ "$SET" = none ] || { [ "$STAGE" = none ] && { [ "$SET" = steady ] || [ "$SET" = revert-worker ]; }; }; then
    say 'preflight skip: heartbeat soleur-factory-runner-stg is required from A1 on (F23)'
  elif [ -n "${BETTERSTACK_API_TOKEN:-}" ]; then
    r="$(http BETTERSTACK_API_TOKEN GET 'https://uptime.betterstack.com/api/v2/heartbeats?per_page=250')"
    if [ "$(bd "$r" | "$JQ" -r '[.data[]? | select(.attributes.name == "soleur-factory-runner-stg")] | length' 2>/dev/null)" = 1 ]; then
      say 'preflight ok: heartbeat soleur-factory-runner-stg exists'
    else
      say 'preflight FAIL: heartbeat soleur-factory-runner-stg not found (F23: created by apps/web-platform/infra)'; fail=1
    fi
  else
    say 'preflight FAIL: BETTERSTACK_API_TOKEN absent'; fail=1
  fi
  # Contract skew between the pinned host commit and origin/main (Apply 0 exempt).
  if [ "$SET" != none ] && [ -n "$COMMIT" ]; then
    if git_ro diff --quiet "$COMMIT" "$MAIN_SHA" -- "$APP/contract"; then
      say 'preflight ok: contract/ equal at runner_commit_sha and origin/main'
    elif [ "$SET" = host ]; then
      say 'preflight note: contract/ differs; allowed only because this host stage carries a commit bump'
    else
      say 'preflight FAIL: contract/ differs between runner_commit_sha and origin/main'; fail=1
    fi
  fi
  [ "$fail" -eq 0 ] || die 1 'preflight failed: stop before any write; name the scope change as an Operator-authorizes step in hold 2'
  say 'preflight passed'
}

# --- plan helpers ---------------------------------------------------------------
# The directory name carries the app tree id, which binds a saved plan to the tree it was made on (D6).
new_plan_dir() { # sets PLAN_DIR
  PLAN_DIR="$(mktemp -d "$WORK_ROOT/plan.$APP_TREE.XXXXXX")" || die 1 'cannot create the plan directory'
  assert_fixture_dir "$PLAN_DIR"
}
tf_errors() { # $1 log: every error with its detail, or the end of the log when it holds none
  local out
  out="$(awk '/^(Error|Apply)/ { n = 11 } n > 0 { print; n-- }' "$1")"
  # Without an error the end of a log can be progress or a diff: only lines that hold no value are printed.
  [ -n "$out" ] || out="$(tail -n 10 "$1" | grep -vE ' = | -> ')"
  # The id of random_id.runner_tunnel_secret is the tunnel secret, and Terraform's progress lines print ids.
  printf '%s\n' "$out" | head -n 60 | sed 's/\[id=[^]]*\(\]\|$\)/[id=withheld]/g' >&2
}
show_plan() { # $1 plan directory, $2 what failed
  factory_tf show -json "$1/plan.tfplan" >"$1/plan.json" 2>"$1/show.err" || { head -n 10 "$1/show.err" >&2; die 1 "$2"; }
}
plan_into() { # $1 dir; writes $1/plan.tfplan and $1/plan.json
  local -a args=(plan -input=false -no-color -lock-timeout=60s -out="$1/plan.tfplan")
  [ -n "$DISPATCH_MODE" ] && args+=(-var "factory_dispatch_mode=$DISPATCH_MODE")
  [ "$SET" = callback-rotation ] && args+=(-replace=random_password.callback_hmac_secret)
  tree_check
  factory_tf "${args[@]}" >"$1/plan.log" 2>&1 || { tf_errors "$1/plan.log"; die 1 'terraform plan failed'; }
  tree_check # what terraform just read is still origin/main's
  show_plan "$1" 'terraform show -json failed'
}
changes() { "$JQ" -r '.resource_changes[]? | select(.change.actions != ["no-op"]) | "\(.change.actions | join(",")) \(.address)"' "$1" | LC_ALL=C sort; }
# A set that removes or replaces the host, or updates it in place in a way that powers it off, pauses the heartbeat
# first, so an armed heartbeat never pages while the attended apply takes the host down (create-betterstack-source.sh
# --pause, F17).
# The whole runnable command (AN-3): --arm-one resolves the id itself when exactly one monitor carries the name.
REARM_FORM="this command; success is its last line ::notice::arm-one-result name=soleur-factory-runner-stg id=<n> outcome=armed (or already-up) rc=0: doppler run --no-fallback --only-secrets BETTERSTACK_API_TOKEN -p soleur -c prd_terraform -- env -u SHELLOPTS -u BASH_ENV -u BASHOPTS bash --noprofile --norc -c 'ARMED_UNCONFIRMED=\"\$HOME/.arm-one-books\" BS_TOKEN=\"\$BETTERSTACK_API_TOKEN\" exec bash apps/web-platform/infra/arm-heartbeats.sh --arm-one soleur-factory-runner-stg'"
HOST_STOPPED=0 # set by quiesce: the server is off or was asked to shut down, and nothing here starts it again
SIGNALLED=0 # the exit code of a signal that arrived during terraform apply
APPLIED=0
APPLY_STARTED=0 # set right before terraform apply: from then on a new server may hold the minted token
HOST_REMOVED=0 # set by pause_heartbeat: a delete, replace or rebooting in-place update of the host pauses it
START="" # set right before terraform apply, when a host that this set replaces is off and sends no more heartbeats
utc_now() { date -u +%Y-%m-%dT%H:%M:%SZ; }
pause_heartbeat() {
  need BETTERSTACK_API_TOKEN
  HOST_REMOVED=1 # before the call: a signal, or a lost answer, can leave the heartbeat paused
  BETTERSTACK_API_TOKEN="$BETTERSTACK_API_TOKEN" /bin/bash "$BSS" --pause >&2 || die 1 'refused: the heartbeat could not be paused before removing the host; nothing applied'
  say 'heartbeat soleur-factory-runner-stg paused before the host change'
}
creates_server() { "$JQ" -e --arg s "$SERVER_ADDR" '[.resource_changes[]? | select(.address == $s and (.change.actions | index("create")))] | length > 0' "$1" >/dev/null; }
rearm_note() { # $1 plan.json. Only a heartbeat from now on counts: a host updated in place also sent some before it rebooted.
  local since
  [ "$HOST_REMOVED" -eq 1 ] || return 0
  since="$(utc_now)"
  if updates_server "$1"; then
    say "re-arm: once the host's heartbeat is ok again after the in-place update ($PROBE_FORM --event factory-runner-heartbeat=event=runner_heartbeat --since $since), re-arm soleur-factory-runner-stg with $REARM_FORM"
  elif creates_server "$1"; then
    say "re-arm: once the new host's heartbeat is ok ($PROBE_FORM --event factory-runner-heartbeat=event=runner_heartbeat --since $since), re-arm soleur-factory-runner-stg with $REARM_FORM"
  else
    say 'heartbeat stays paused: this set removed the host and created none'
  fi
}
touches_host() { "$JQ" -e --arg s "$SERVER_ADDR" --arg a "$ATTACH_ADDR" '[.resource_changes[]? | select((.address == $s or .address == $a) and (.change.actions | index("delete")))] | length > 0' "$1" >/dev/null; }
# An in-place update of the server that powers it off (review CQ-05, CQ-05b) also pauses the heartbeat, but is not
# quiesced: the provider powers the host back on itself. Only the attributes that power-cycle or rebuild the host
# count (server_type resize, image = rebuild, user_data, iso, placement_group_id); a labels, firewall_ids or
# protection update never took the host down, and a pause is NOT cheap: the re-arm is a manual step. An attribute
# whose new value is unknown at plan time counts as changed.
REBOOT_ATTRS='["server_type","image","user_data","iso","placement_group_id"]'
updates_server() {
  "$JQ" -e --arg s "$SERVER_ADDR" --argjson ks "$REBOOT_ATTRS" '[.resource_changes[]?
    | select(.address == $s and .change.actions == ["update"])
    | .change as $c | $ks[] | select(($c.before // {})[.] != ($c.after // {})[.] or ($c.after_unknown // {})[.] == true)]
    | length > 0' "$1" >/dev/null
}
before_host_change() { # $1 plan.json
  if touches_host "$1"; then
    pause_heartbeat; quiesce "$1"
  elif updates_server "$1"; then
    pause_heartbeat
  fi
}
# The one place that applies. Everything that can refuse without touching the host comes before the pause; the tree is
# checked again after it, because the quiesce takes minutes and the Cloudflare provider reads the bundles at apply.
apply_saved() { # $1 plan directory
  check_plan_creds "$1/plan.json"
  tree_check
  before_host_change "$1/plan.json"
  tree_check
  # A closed terminal or pipe must not kill Terraform between two resources (the child inherits this). PIPE stays ignored
  # to the end of the run, so the checks after the apply still reach the result file.
  trap '' HUP PIPE
  # INT and TERM are recorded, not obeyed, until the result is known: an exit here would lose it. Terraform itself
  # still gets a Ctrl-C and then stops early.
  trap 'SIGNALLED=130' INT
  trap 'SIGNALLED=143' TERM
  START="$(utc_now)"
  APPLY_STARTED=1
  say "apply of set $SET started $START"
  # -lock-timeout does nothing today: main.tf sets use_lockfile = false, so the backend takes no lock (#14501, SHIP-3).
  if factory_tf apply -input=false -no-color -lock-timeout=5m "$1/plan.tfplan" >"$1/apply.log" 2>&1; then
    # After a signal, exit code 0 alone does not prove that nothing was skipped.
    if [ "$SIGNALLED" -eq 0 ] || grep -q '^Apply complete!' "$1/apply.log"; then APPLIED=1; return 0; fi
  fi
  tf_errors "$1/apply.log"
  [ ! -e "$INFRA_DIR/errored.tfstate" ] || say "$ERRORED_NOTE"
  say 'terraform apply failed: do not retry or roll back; see runbook section 3.0'
  [ "$SIGNALLED" -eq 0 ] || exit "$SIGNALLED"
  exit 1
}
# Terraform reports success also when the API keeps the old client secret, so only the state after the apply proves a
# rotation (#14450). Values go from pipe and file into jq and only fixed words come out; a jq error can quote a value, so
# both stderr streams are dropped.
check_rotated_token() { # $1 reviewed plan.json; runs before exit_on_signals, so a signal cannot skip it
  local answer secret repair='see "Factory runner token" in the runbook cloudflare-service-token-rotation.md'
  # shellcheck disable=SC2016 # jq variables
  answer="$(factory_tf show -json 2>/dev/null | "$JQ" -r --arg a "$TOKEN_ADDR" --arg now "$(utc_now)" --slurpfile plan "$1" '
    def filled: type == "string" and length > 0;
    first(.values.root_module.resources[]? | select(.address == $a) | .values) // {}
    | .client_secret as $new
    | first($plan[0].resource_changes[]? | select(.address == $a) | .change.before.client_secret) as $old
    | (if ($new | filled | not) then "absent" elif ($old | filled | not) then "unreadable" elif $new == $old then "unchanged" else "changed" end)
      + (if .enabled == true and (.expires_at | type == "string" and test("^[0-9]{4}(-[0-9]{2}){2}T[0-9]{2}(:[0-9]{2}){2}([.][0-9]+)?Z$") and .[0:19] > $now[0:19])
         then " live" else " dead" end)' 2>/dev/null)" || answer=""
  secret="${answer% *}"
  case "$secret" in changed | unchanged | absent) : ;; *) secret=unreadable ;; esac
  say "secret=$secret"
  case "$secret" in
    changed) : ;;
    unchanged) die 1 "the apply COMPLETED, but the client secret did not change; $repair" ;;
    absent) die 1 "the apply COMPLETED, but the state holds no client secret; $repair" ;;
    *) die 1 "the apply COMPLETED, but the client secret could not be checked; $repair" ;;
  esac
  [ "${answer#* }" = live ] || die 1 "the apply COMPLETED, but the token is not live (disabled, expired, or not readable in the state); $repair"
  say 'the token is enabled and not expired'
}
creates_server_with_sentinel() { creates_server "$1" && "$JQ" -e '(.variables.runner_doppler_read_token.value // "UNMINTED") == "UNMINTED"' "$1" >/dev/null; }

quiesce() { # $1 plan.json
  need HCLOUD_TOKEN_FACTORY
  local id r i status
  id="$("$JQ" -r --arg s "$SERVER_ADDR" '.prior_state.values.root_module.resources[]? | select(.address == $s) | .values.id' "$1")"
  [[ "$id" =~ ^[0-9]+$ ]] || { say 'quiesce: no prior server in state; nothing to stop'; return 0; }
  r="$(http HCLOUD_TOKEN_FACTORY GET "https://api.hetzner.cloud/v1/servers/$id")"
  status="$(bd "$r" | "$JQ" -r '.server.status // empty' 2>/dev/null)"
  HOST_STOPPED=1
  [ "$status" = off ] && { say "quiesce: server $id is already off"; return 0; } # a run after a stopped one
  r="$(http HCLOUD_TOKEN_FACTORY POST "https://api.hetzner.cloud/v1/servers/$id/actions/shutdown")"
  case "$(st "$r")" in 200 | 201) say "quiesce: shutdown requested for server $id" ;; *) die 1 "quiesce: shutdown answered $(st "$r")" ;; esac
  for ((i = 0; i < QUIESCE_POLLS; i++)); do
    r="$(http HCLOUD_TOKEN_FACTORY GET "https://api.hetzner.cloud/v1/servers/$id")"
    status="$(bd "$r" | "$JQ" -r '.server.status // empty' 2>/dev/null)"
    [ "$status" = off ] && { say "quiesce: server $id is off"; return 0; }
    sleep 5
  done
  die 1 "quiesce: server $id did not reach status off within the bound; no apply was started"
}

# The probe's verdict is kept, never swallowed (AN-2): OBS_RC is its exit code (0 rows | 2 no rows yet | 3 table not
# landed | 10 credentials | 1 query error | 64 usage, or a refused environment or input | 78 xtrace) and OBS_ERR its last stderr line. Its stderr
# names reasons and the pinned host only, never a credential.
obs_probe() {
  OBS_RC=0
  OBS_ERR="$(BETTERSTACK_QUERY_HOST="${BETTERSTACK_QUERY_HOST:-}" BETTERSTACK_QUERY_USERNAME="${BETTERSTACK_QUERY_USERNAME:-}" \
    BETTERSTACK_QUERY_PASSWORD="${BETTERSTACK_QUERY_PASSWORD:-}" /bin/bash "$OBS" "$@" 2>&1 >/dev/null)" || OBS_RC=$?
  OBS_ERR="${OBS_ERR##*$'\n'}"
}
obs_cannot_answer() { # $1 boot|revoke  $2 since: one named line for a probe rc other than 0/2, and what to check instead
  local why
  case "$OBS_RC" in
    3) why='table_unset_or_missing: RUNNER_BS_TABLE lands with the alerts PR (runbook section 3.2, "Open the alerts PR", F16), which merges before the host apply; merge it, then re-run the probe below' ;;
    64) why='usage or a refused environment or input: BETTERSTACK_QUERY_HOST must equal the probe RUNNER_BS_QUERY_HOST pin; fix the prd_terraform value, then re-run the probe below' ;;
    10) why='no_credentials: BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} were not set; re-run the probe below, which reads them' ;;
    78) why='xtrace: the probe refuses to run traced; re-run the probe below without bash -x' ;;
    *) why='query_failed: Better Stack did not answer; re-run the probe below' ;;
  esac
  say "$1: probe_cannot_answer rc=$OBS_RC (${OBS_ERR:-no stderr}); stopped, the host is NOT verified. Check: $why: $PROBE_FORM --event 'factory-runner-secrets=event=secrets_latched phase=base' --event factory-runner-heartbeat=event=runner_heartbeat --since $2"
}

token_count_and_revoke() { # $1 new slug (may be empty), $2 apply start (ISO-8601 UTC)
  local count
  local pending=""
  [ -z "$1" ] || pending="; pending revoke: once the host's heartbeat is ok ($PROBE_FORM --event factory-runner-heartbeat=event=runner_heartbeat --since $2; AP-027), run $MINT_FORM --revoke-others $1"
  count="$(DOPPLER_TOKEN_TF="${DOPPLER_TOKEN_TF:-}" /bin/bash "$MINT" --count)" || { say "token count unavailable (mint-runner-read-token.sh --count failed); count again with $MINT_FORM --count$pending"; return 0; }
  say "read tokens on soleur-factory-runner/stg: $count"
  [[ "$count" =~ ^[0-9]+$ ]] || { say "token count unavailable (mint-runner-read-token.sh --count printed no number); count again with $MINT_FORM --count$pending"; return 0; }
  if [ "$count" -gt 1 ] && [ -z "$1" ]; then
    say "pending revoke: $count read tokens are live and this set minted none; once the host's heartbeat is ok (AP-027), run $MINT_FORM --revoke-others <the slug printed by the run that created the server now in the state>"
  elif [ "$count" -gt 1 ]; then
    obs_probe --event factory-runner-heartbeat=event=runner_heartbeat --since "$2"
    if [ "$OBS_RC" -eq 0 ]; then
      DOPPLER_TOKEN_TF="${DOPPLER_TOKEN_TF:-}" /bin/bash "$MINT" --revoke-others "$1" || say "revoke-others failed; pending revoke: $MINT_FORM --revoke-others $1"
    elif [ "$OBS_RC" -eq 2 ]; then
      say "pending revoke: no runner_heartbeat after $2 yet (AP-027); once one arrives, run $MINT_FORM --revoke-others $1"
    else
      obs_cannot_answer revoke "$2"
      say "pending revoke: heartbeat not checked (probe rc=$OBS_RC); once the probe shows a runner_heartbeat after $2 (AP-027), run $MINT_FORM --revoke-others $1"
    fi
  fi
}

boot_poll() { # $1 apply start
  local i last=""
  for ((i = 0; i < BOOT_POLLS; i++)); do
    obs_probe --event "factory-runner-secrets=event=secrets_latched phase=base" --since "$1"
    case "$OBS_RC" in 0) say 'boot: phase-1 secrets latched'; return 0 ;; 2) ;; *) obs_cannot_answer boot "$1"; return 1 ;; esac
    if [ -z "$last" ]; then
      obs_probe --event factory-runner-boot=event=boot --since "$1"
      case "$OBS_RC" in 0) last=factory-runner-boot; say 'boot: factory-runner-boot marker seen' ;; 2) ;; *) obs_cannot_answer boot "$1"; return 1 ;; esac
    fi
    sleep 30
  done
  say "boot: bound expired; last marker seen: ${last:-none}. Remaining causes: the first secrets phase never latched, Vector never started, or the host has no egress"
  return 1
}

# --- main -------------------------------------------------------------------------
# With a trap set, bash waits for the running command before it exits, so a signal never starts the cleanup while
# Terraform or a mint still runs.
exit_on_signals() { trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM; }
exit_on_signals
if [ "$PREFLIGHT" -eq 1 ]; then preflight; exit 0; fi
stage_check
need_creds
static_window

if [ -z "$APPLY_PLAN" ]; then
  new_plan_dir
  RUN_DIR="$PLAN_DIR"
  drop_run_dir() { trap '' HUP INT TERM PIPE; assert_fixture_dir "$RUN_DIR"; rm -rf "$RUN_DIR"; }
  trap drop_run_dir EXIT # any refusal below leaves no plan behind
  plan_into "$RUN_DIR"
  say "change list for set $SET:"
  changes "$RUN_DIR/plan.json" >&2
  say "deletes: $("$JQ" '[.resource_changes[]? | select(.change.actions | index("delete"))] | length' "$RUN_DIR/plan.json")"
  /bin/bash "$SHAPE" "$RUN_DIR/plan.json" "$SET" || die 1 "Guard 1 refused the plan for set $SET"
  rm -f "$RUN_DIR/plan.json"
  trap - EXIT
  say "reviewed plan saved: $RUN_DIR/plan.tfplan (apply with: $APPLY_FORM $SET${DISPATCH_MODE:+ --dispatch-mode $DISPATCH_MODE} --apply $RUN_DIR/plan.tfplan; it holds credentials, so discard it if you will not apply it: rm -rf $RUN_DIR)"
  exit 0
fi

# --apply <planfile>: only a plan this script saved in its tmpfs directory.
REVIEW_DIR="${APPLY_PLAN%/plan.tfplan}"
{ [ "$REVIEW_DIR" != "$APPLY_PLAN" ] && [ "${REVIEW_DIR%/*}" = "$WORK_ROOT" ]; } || die 1 'refused: --apply takes a plan saved by runner-apply.sh in its tmpfs directory'
{ [ ! -L "$REVIEW_DIR" ] && [ ! -L "$APPLY_PLAN" ]; } || die 1 'refused: the named plan is a symlink'
slug_of() { sed -n 's/.*minted slug=\([A-Za-z0-9-]*\) .*/\1/p' "$1"; }
# Only a run that has not cleaned up leaves these: it still runs, or it was killed. Its apply may have created a server
# that holds the token it minted, so this comes before any text that says "re-plan" and before the cleanup is armed.
if [ -e "$REVIEW_DIR/mint.err" ] || [ -e "$REVIEW_DIR/apply.log" ]; then
  if [ -e "$REVIEW_DIR/mint.err" ]; then
    s="$(slug_of "$REVIEW_DIR/mint.err")"
    if [ -n "$s" ]; then say "that run minted the read token slug $s"; else say "that run may have minted a read token; count them with $MINT_FORM --count"; fi
  fi
  die 1 'refused: another run already used this plan and has not cleaned up: it still runs, or it was killed. Change nothing while it or its Terraform runs. If its directory is still there after that, follow "A killed run" in runbook section 3.0'
fi
[[ "${REVIEW_DIR##*/}" =~ ^plan\.$APP_TREE\.[A-Za-z0-9]{6}$ ]] || die 1 "refused: this plan was not made on the $APP tree that origin/main holds now; re-plan, then remove $REVIEW_DIR (it holds credentials)"
[ -f "$APPLY_PLAN" ] || die 1 'refused: the named plan does not exist'
assert_fixture_dir "$REVIEW_DIR"
NEW_SLUG=""
exec 9>&2
cleanup() {
  local rc=$? d server=""
  trap '' HUP INT TERM PIPE # a second signal or a closed stderr must not skip the revoke (which inherits this)
  exec 2>&9 # a signal lands here with stderr still redirected into a log
  # A signal can end the run between the mint and the line that reads its slug.
  if [ -z "$NEW_SLUG" ] && [ -f "$REVIEW_DIR/mint.err" ]; then
    NEW_SLUG="$(slug_of "$REVIEW_DIR/mint.err")"
    [ -n "$NEW_SLUG" ] || say "no slug was read from the mint; check for a stray read token with $MINT_FORM --count"
  fi
  for d in "$REVIEW_DIR" ${APPLY_DIR:+"$APPLY_DIR"}; do
    if [ -f "$d/apply.log" ]; then server="$(grep -F "$SERVER_ADDR:" "$d/apply.log" | tail -n 10)"; fi
    assert_fixture_dir "$d"
    rm -rf "$d"
  done
  if [ "$APPLIED" -eq 1 ]; then
    if [ "$rc" -gt 128 ]; then
      say "the apply of set $SET COMPLETED; the signal stopped only the checks after it"
      [ -z "$NEW_SLUG" ] || say "pending revoke: once the host's heartbeat is ok ($PROBE_FORM --event factory-runner-heartbeat=event=runner_heartbeat --since $START; AP-027), run $MINT_FORM --revoke-others $NEW_SLUG"
    fi
  else
    if [ "$APPLY_STARTED" -eq 1 ]; then
      say "the apply of set $SET did not complete: stop, and follow \"After a failed apply\" in runbook section 3.0"
      if [ -n "$server" ]; then say 'what this apply reported about the server:'; printf '%s\n' "$server" >&2; fi
    fi
    # A failed pause, quiesce or apply can leave the heartbeat paused: say so, with the re-arm step (CQ-05b).
    if [ "$HOST_REMOVED" -eq 1 ]; then
      say "heartbeat soleur-factory-runner-stg is PAUSED, or was asked to pause, and set $SET did not complete"
      if [ "$HOST_STOPPED" -eq 1 ] && [ "$APPLY_STARTED" -eq 0 ]; then
        say 'the server is off or was asked to shut down, and will not start by itself; nothing was applied: fix the cause, then re-plan and apply the set again, or have the owner authorize powering it on'
      elif [ "$HOST_STOPPED" -eq 1 ]; then
        say 'the server was shut down before the apply: it may be off or removed, and will not start by itself'
      fi
      say "only once a host's heartbeat is ok ($PROBE_FORM --event factory-runner-heartbeat=event=runner_heartbeat --since $(utc_now)), re-arm it with $REARM_FORM"
    fi
    if [ -n "$NEW_SLUG" ] && [ "$APPLY_STARTED" -eq 1 ]; then
      say "the minted read token (slug $NEW_SLUG) was NOT revoked: a server this apply created reads its secrets with it. Do not run --revoke-others. Push infra/errored.tfstate first if it exists; then, only if the state and the lines above show no server from this run, run $MINT_FORM --revoke-slug $NEW_SLUG"
    elif [ -n "$NEW_SLUG" ]; then
      DOPPLER_TOKEN_TF="${DOPPLER_TOKEN_TF:-}" /bin/bash "$MINT" --revoke-slug "$NEW_SLUG" || say "could not revoke the just-minted slug $NEW_SLUG; run $MINT_FORM --revoke-slug $NEW_SLUG"
    fi
  fi
  printf 'exit=%s\n' "$rc" >>"$RESULT_FILE"
  exit "$rc"
}
assert_fixture_dir "$WORK_ROOT"
RESULT_FILE="$(mktemp "$WORK_ROOT/result.$(date -u +%Y%m%dT%H%M%SZ).$SET.XXXXXX")" \
  || die 1 'refused: the result file of this run could not be created; nothing applied'
trap cleanup EXIT
trap 'exit 141' PIPE # without it a closed pipe ends the run while cleanup reads status 0
say "set $SET on app tree $APP_TREE; result file: $RESULT_FILE"
show_plan "$REVIEW_DIR" 'terraform show -json of the reviewed plan failed'
/bin/bash "$SHAPE" "$REVIEW_DIR/plan.json" "$SET" || die 1 "Guard 1 refused the reviewed plan for set $SET"
REVIEWED="$(changes "$REVIEW_DIR/plan.json")"
mode_of() { "$JQ" -c '.variables.factory_dispatch_mode.value' "$1"; } # null when the plan does not hold it
REVIEWED_MODE="$(mode_of "$REVIEW_DIR/plan.json")"

if [ "$SERVER_CREATING" != "${SERVER_CREATING/ $SET /}" ] && creates_server "$REVIEW_DIR/plan.json"; then
  # 1. mint (old token kept), value on fd 3 into memory only
  # fd 3 of the mint is this command substitution's pipe: the value never touches a file.
  READ_TOKEN="$(DOPPLER_TOKEN_TF="${DOPPLER_TOKEN_TF:-}" /bin/bash "$MINT" mint --fd 3 3>&1 1>/dev/null 2>"$REVIEW_DIR/mint.err")" || { cat "$REVIEW_DIR/mint.err" >&2; die 1 'mint failed'; }
  NEW_SLUG="$(slug_of "$REVIEW_DIR/mint.err")"
  { [[ "$READ_TOKEN" =~ ^dp\.st\.[A-Za-z0-9._-]{16,256}$ ]] && [ -n "$NEW_SLUG" ]; } || die 1 'minted token or slug has the wrong shape'
  say "minted the read token slug $NEW_SLUG"
  # 2. the token can read the A1 secrets (names and presence only)
  r="$(http READ_TOKEN GET 'https://api.doppler.com/v3/configs/config/secrets/download?format=json&secrets=RUNNER_LUKS_KEY,BETTERSTACK_INGEST_TOKEN,BETTERSTACK_HEARTBEAT_URL')"
  s="$(st "$r")"
  [[ "$s" =~ ^[0-9]{3}$ ]] || s=no-status # a request that ends early leaves the body, with its secrets, in the last line
  [ "$s" = 200 ] || die 1 "the minted token was rejected by the Doppler download API ($s)"
  for s in RUNNER_LUKS_KEY BETTERSTACK_INGEST_TOKEN BETTERSTACK_HEARTBEAT_URL; do
    if bd "$r" | "$JQ" -e --arg k "$s" 'has($k) and (.[$k] | length > 0)' >/dev/null 2>&1; then say "token check: $s present"; else unset r; die 1 "token check: $s missing on soleur-factory-runner/stg"; fi
  done
  unset r
  # 3. re-plan with the token; the change set must equal the reviewed one
  new_plan_dir
  APPLY_DIR="$PLAN_DIR"
  plan_into "$APPLY_DIR"
  [ "$(changes "$APPLY_DIR/plan.json")" = "$REVIEWED" ] || die 1 'refused: the minted re-plan differs from the reviewed plan'
  [ "$(mode_of "$APPLY_DIR/plan.json")" = "$REVIEWED_MODE" ] || die 1 'refused: the minted re-plan has another factory_dispatch_mode than the reviewed plan; pass the same --dispatch-mode to both runs'
  /bin/bash "$SHAPE" "$APPLY_DIR/plan.json" "$SET" || die 1 'Guard 1 refused the minted re-plan'
  creates_server_with_sentinel "$APPLY_DIR/plan.json" && die 1 'refused: the re-plan still creates the server with the UNMINTED sentinel'
  # 4. apply the saved re-plan at once
  apply_saved "$APPLY_DIR"
  unset READ_TOKEN
  say "applied set $SET (server created with the minted token slug $NEW_SLUG)"
  rearm_note "$APPLY_DIR/plan.json"
  exit_on_signals
  [ "$SIGNALLED" -eq 0 ] || exit "$SIGNALLED"
  # 5. boot markers, then the token count and the guarded revoke
  boot_poll "$START" || true
  token_count_and_revoke "$NEW_SLUG" "$START"
  exit 0
fi

creates_server_with_sentinel "$REVIEW_DIR/plan.json" && die 1 'refused: this plan creates the server with the UNMINTED sentinel'
apply_saved "$REVIEW_DIR"
say "applied set $SET"
[ "$SET" != token-rotation ] || check_rotated_token "$REVIEW_DIR/plan.json"
rearm_note "$REVIEW_DIR/plan.json"
exit_on_signals
[ "$SIGNALLED" -eq 0 ] || exit "$SIGNALLED"
case "$SET" in tunnel_up) token_count_and_revoke "" "$START" ;; esac
exit 0
