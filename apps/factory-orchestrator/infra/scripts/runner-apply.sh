#!/usr/bin/env bash
# runner-apply.sh - the ONLY apply path of apps/factory-orchestrator/infra from Apply 0 on (ADR-352 D14,
# CTO rulings F11, F24). It wraps runbook section 3.0's factory_tf, plans into tmpfs, checks the plan with
# runner-plan-shape.sh against the committed runner-expected-sets.json (Guard 1), quiesces the host before
# any plan that deletes or replaces it, and applies only a saved plan the owner names.
#
#   runner-apply.sh --preflight <stage>              credential and capacity probes; no Terraform, no write
#                                                    except the disposable preflight tunnel and project
#   runner-apply.sh <set> [--dispatch-mode <m>]      plan only: prints the change list, runs Guard 1 and leaves
#                                                    the saved plan in the 0700 tmpfs directory it prints
#   runner-apply.sh <set> [--dispatch-mode <m>] --apply <planfile>
#                                                    apply. For a set that creates the server (host,
#                                                    host-replace, generation-rotation, callback-rotation)
#                                                    it mints the read token, checks it, re-plans with it and
#                                                    applies that plan only if its change set equals the
#                                                    reviewed one; every other set applies <planfile> itself.
#   <set>: none access host tunnel_up steady host-replace generation-rotation callback-rotation
#          rollback-tunnel_up-to-host rollback-host-to-access rollback-access-to-none
#
# Stage values come ONLY from the committed runner.auto.tfvars (F11): the script fetches origin/main and
# refuses unless that file equals origin/main's. No -var runner_*, no -target, ever.
#
# Invocation (the outer run supplies the Tier-B credentials; the inner soleur/dev run is made here):
#   doppler run -p soleur -c prd_terraform --only-secrets CF_API_TOKEN_DNS_EDIT,BETTERSTACK_API_TOKEN,BETTERSTACK_QUERY_HOST,BETTERSTACK_QUERY_USERNAME,BETTERSTACK_QUERY_PASSWORD -- \
#     doppler run -p soleur-infra-privileged -c prd -- apps/factory-orchestrator/infra/scripts/runner-apply.sh <args>
#
# CLOSED ENVIRONMENT as plugins/soleur/scripts/cloudflare-readonly.sh: xtrace refused unconditionally, one re-exec under `env -u` keeping only the allowlist, LC_ALL=C, fixed PATH, absolute tools, every
# credential handed to curl through a process-substitution config (`-K <(...)`), never argv. TF_LOG* is refused
# because provider logs carry the token-bearing user_data in cleartext.
#
# Exit: 0 ok | 1 refused or failed | 10 missing credential | 64 usage | 78 xtrace with a credential.
set -uo pipefail

# Unconditional: the script ACQUIRES a credential at runtime (the minted host read token), which is empty when
# this line runs, so a `${VAR:+x}` hatch would be open at exactly the moment the mint is traced.
case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac
for v in TF_LOG TF_LOG_CORE TF_LOG_PROVIDER TF_LOG_PATH; do
  if [ -n "${!v+x}" ]; then printf 'runner-apply: refused: %s is set (provider logs carry user_data in cleartext)\n' "$v" >&2; exit 1; fi
done

# Tools resolved once from the caller's PATH, before the environment closes (mise/asdf/~/.local installs).
# The suite rewrites exactly these four lines in a sandbox copy.
TERRAFORM="${RUNNER_APPLY_TERRAFORM:-$(type -P terraform || true)}"
DOPPLER="${RUNNER_APPLY_DOPPLER:-$(type -P doppler || true)}"
CURL=/usr/bin/curl
JQ=/usr/bin/jq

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
QUIESCE_POLLS="${RUNNER_APPLY_QUIESCE_POLLS:-36}" # x 5 s
BOOT_POLLS="${RUNNER_APPLY_BOOT_POLLS:-40}"       # x 30 s

die() { printf 'runner-apply: %s\n' "$2" >&2; exit "$1"; }
say() { printf 'runner-apply: %s\n' "$*" >&2; }
usage() { die 64 'usage: runner-apply.sh --preflight <stage> | <set> [--dispatch-mode staging_sink|hetzner_tunnel] [--apply <planfile>]'; }

SETS=" none access host tunnel_up steady host-replace generation-rotation callback-rotation rollback-tunnel_up-to-host rollback-host-to-access rollback-access-to-none "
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
        --apply) [ "$#" -ge 2 ] && [ -n "$2" ] || usage; APPLY_PLAN="$2"; shift 2 ;;
        *) usage ;;
      esac
    done ;;
esac
case "$SETS" in *" $SET "*) : ;; *) usage ;; esac
case "$DISPATCH_MODE" in "" | staging_sink | hetzner_tunnel) : ;; *) usage ;; esac

# The infra-credentials loader's withheld DOPPLER_TOKEN_TF stand-in (#13626) has the dp.pt. shape on purpose:
# refused by name, before any use, instead of dying on an opaque Doppler 401.
need() {
  for n in "$@"; do
    [ -n "${!n:-}" ] || die 10 "no-credential ($n)"
    [ "${!n}" != 'dp.pt.tierAplaceholderNotARealToken0000000000' ] \
      || die 10 "refused: $n is the infra-credentials loader's withheld DOPPLER_TOKEN_TF stand-in (export the real token)"
  done
}

# http / st / bd: the one pinned request helper (credential -> its own vendor base, curl flag pins, xtrace
# refusal). The suite copies lib/ beside the sandbox scripts.
# shellcheck source=SCRIPTDIR/lib/runner-http.sh
. "$SCRIPT_DIR/lib/runner-http.sh" || { printf 'runner-apply: refused: the credential HTTP helper lib/runner-http.sh could not be loaded\n' >&2; exit 2; }

# --- tmpfs work directory -----------------------------------------------------
[ -n "${XDG_RUNTIME_DIR:-}" ] && [ -d "$XDG_RUNTIME_DIR" ] && [ -O "$XDG_RUNTIME_DIR" ] || die 1 'refused: XDG_RUNTIME_DIR must be an owned tmpfs directory (plans hold user_data in cleartext)'
WORK_ROOT="$XDG_RUNTIME_DIR/factory-runner-apply"
assert_fixture_dir "$WORK_ROOT"
umask 077
mkdir -p "$WORK_ROOT" && chmod 700 "$WORK_ROOT" || die 1 'cannot create the 0700 plan directory'

# --- factory_tf (runbook section 3.0), env-only credentials -------------------
factory_tf() { # extra env for terraform via TF_EXTRA_ENV (array of NAME=VALUE), then terraform args
  [ -x "$TERRAFORM" ] && [ -x "$DOPPLER" ] || die 1 'terraform and doppler must be installed'
  (
    export AWS_ACCESS_KEY_ID="$TF_STATE_AWS_ACCESS_KEY_ID" AWS_SECRET_ACCESS_KEY="$TF_STATE_AWS_SECRET_ACCESS_KEY"
    export TF_VAR_cf_factory_api_token="$CF_FACTORY_API_TOKEN" TF_VAR_doppler_token_tf="$DOPPLER_TOKEN_TF"
    export TF_VAR_hcloud_token_factory="${HCLOUD_TOKEN_FACTORY:-}" TF_VAR_cf_api_token_dns_edit="${CF_API_TOKEN_DNS_EDIT:-}"
    export TF_IN_AUTOMATION=1 TERRAFORM_BIN="$TERRAFORM" INFRA_DIR
    if [ "${#TF_EXTRA_ENV[@]}" -gt 0 ]; then export "${TF_EXTRA_ENV[@]}"; fi
    exec /usr/bin/env -u DOPPLER_TOKEN "$DOPPLER" run -p soleur -c dev \
      --preserve-env=AWS_ACCESS_KEY_ID,AWS_SECRET_ACCESS_KEY,TF_VAR_cf_factory_api_token,TF_VAR_doppler_token_tf,TF_VAR_hcloud_token_factory,TF_VAR_cf_api_token_dns_edit,TF_VAR_runner_doppler_read_token,TF_IN_AUTOMATION,TERRAFORM_BIN,INFRA_DIR,TF_PLUGIN_CACHE_DIR \
      -- /bin/bash -c 'export TF_VAR_factory_supabase_url="$NEXT_PUBLIC_SUPABASE_URL" TF_VAR_factory_supabase_service_role_key="$SUPABASE_SERVICE_ROLE_KEY"; exec "$TERRAFORM_BIN" -chdir="$INFRA_DIR" "$@"' _ "$@"
  )
}
TF_EXTRA_ENV=()

# --- F11: the committed stage values must equal origin/main's -----------------
stage_check() {
  assert_fixture_dir "$REPO_ROOT"
  git -C "$REPO_ROOT" fetch --quiet --no-tags origin main || die 1 'git fetch origin main failed'
  local committed
  committed="$(git -C "$REPO_ROOT" show origin/main:apps/factory-orchestrator/infra/runner.auto.tfvars 2>/dev/null)" || die 1 'runner.auto.tfvars is not on origin/main yet'
  strip() { grep -v '^[[:space:]]*#' | grep -v '^[[:space:]]*$' | sed 's/[[:space:]]\{1,\}/ /g'; }
  [ "$(printf '%s\n' "$committed" | strip)" = "$(strip <"$INFRA_DIR/runner.auto.tfvars")" ] \
    || die 1 'refused: runner.auto.tfvars differs from origin/main (F11: stage changes land through a reviewed PR first)'
  STAGE="$(sed -n 's/^runner_stage[[:space:]]*=[[:space:]]*"\([a-z_]*\)"$/\1/p' "$INFRA_DIR/runner.auto.tfvars")"
  COMMIT="$(sed -n 's/^runner_commit_sha[[:space:]]*=[[:space:]]*"\([0-9a-f]\{40\}\)"$/\1/p' "$INFRA_DIR/runner.auto.tfvars")"
  local want=""
  case "$SET" in
    none | rollback-access-to-none) want=none ;;
    access | rollback-host-to-access) want=access ;;
    host | rollback-tunnel_up-to-host) want=host ;;
    tunnel_up) want=tunnel_up ;;
  esac
  if [ -n "$want" ] && [ "$STAGE" != "$want" ]; then die 1 "refused: set $SET needs runner_stage = \"$want\" committed (found \"$STAGE\")"; fi
  case "$SET" in host-replace | generation-rotation | callback-rotation)
    case "$STAGE" in host | tunnel_up) : ;; *) die 1 "refused: set $SET needs a host stage committed" ;; esac ;;
  esac
  if [ -n "$COMMIT" ]; then
    git -C "$REPO_ROOT" merge-base --is-ancestor "$COMMIT" origin/main 2>/dev/null || die 1 'refused: runner_commit_sha is not an ancestor of origin/main (F20)'
  fi
}

# --- preflight ----------------------------------------------------------------
preflight() {
  need CF_FACTORY_API_TOKEN DOPPLER_TOKEN_TF CF_API_TOKEN_DNS_EDIT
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
    avail="$(bd "$r" | "$JQ" -r --arg l "$loc" '[.server_types[0].locations[]? | select(.name == $l) | .available] | first // "absent"' 2>/dev/null)"
    if [ "$avail" = true ]; then say "preflight ok: $type available at $loc"; else say "preflight FAIL: $type at $loc available=$avail"; fail=1; fi
  else
    say "preflight FAIL: HCLOUD_TOKEN_FACTORY absent (operator hold 1)"; fail=1
  fi
  # The committed stage (F11) decides the DNS and heartbeat preconditions below.
  stage_check
  # DNS record: it must be ABSENT before the set that creates it (A2 = host) and before every earlier set
  # (a collision); it must be the proxied tunnel CNAME whenever the deployed stage already has the host.
  local dns_want=absent
  case "$SET" in
    none | access | host | rollback-access-to-none) dns_want=absent ;;
    tunnel_up | host-replace | generation-rotation | callback-rotation | rollback-tunnel_up-to-host | rollback-host-to-access) dns_want=tunnel ;;
    steady) case "$STAGE" in host | tunnel_up) dns_want=tunnel ;; *) dns_want=absent ;; esac ;;
  esac
  r="$(http CF_API_TOKEN_DNS_EDIT GET "$cf/zones/$SOLEUR_ZONE_ID/dns_records?name=$RUNNER_HOSTNAME")"
  local n
  n="$(bd "$r" | "$JQ" -r '.result | length' 2>/dev/null || printf 'x')"
  if [ "$dns_want" = absent ]; then
    if [ "$n" = 0 ]; then say "preflight ok: no $RUNNER_HOSTNAME record yet (set $SET precedes or is A2)"; else say "preflight FAIL: $n record(s) named $RUNNER_HOSTNAME already exist before A2 creates it"; fail=1; fi
  else
    local tid
    tid="$(factory_tf output -raw runner_tunnel_id 2>/dev/null || true)"
    if [ "$n" = 1 ] && [ -n "$tid" ] && [ "$(bd "$r" | "$JQ" -r '.result[0] | "\(.content) \(.proxied)"')" = "$tid.cfargotunnel.com true" ]; then
      say "preflight ok: $RUNNER_HOSTNAME is the proxied tunnel CNAME"
    else
      say "preflight FAIL: $RUNNER_HOSTNAME is not exactly one proxied CNAME to the tunnel"; fail=1
    fi
  fi
  # Heartbeat exists (F23, Terraform-owned in apps/web-platform/infra): its PR lands before A1, not before
  # Apply 0, so it is required from A1 on only.
  if [ "$SET" = none ] || { [ "$SET" = steady ] && [ "$STAGE" = none ]; }; then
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
    if git -C "$REPO_ROOT" diff --quiet "$COMMIT" origin/main -- apps/factory-orchestrator/contract; then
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
plan_into() { # $1 dir; writes $1/plan.tfplan and $1/plan.json
  local -a args=(plan -input=false -no-color -lock-timeout=60s -out="$1/plan.tfplan")
  [ -n "$DISPATCH_MODE" ] && args+=(-var "factory_dispatch_mode=$DISPATCH_MODE")
  [ "$SET" = callback-rotation ] && args+=(-replace=random_password.callback_hmac_secret)
  factory_tf "${args[@]}" >"$1/plan.log" 2>&1 || { sed -n '/Error/,+6p' "$1/plan.log" | head -n 30 >&2; die 1 'terraform plan failed'; }
  factory_tf show -json "$1/plan.tfplan" >"$1/plan.json" 2>/dev/null || die 1 'terraform show -json failed'
}
changes() { "$JQ" -r '.resource_changes[]? | select(.change.actions != ["no-op"]) | "\(.change.actions | join(",")) \(.address)"' "$1" | LC_ALL=C sort; }
# A set that removes or replaces the host, or updates it in place in a way that powers it off, pauses the heartbeat
# first, so an armed heartbeat never pages while the attended apply takes the host down (create-betterstack-source.sh
# --pause, F17).
# The whole runnable command (AN-3): --arm-one resolves the id itself when exactly one monitor carries the name.
REARM_FORM="this command; success is its last line ::notice::arm-one-result name=soleur-factory-runner-stg id=<n> outcome=armed (or already-up) rc=0: doppler run --no-fallback --only-secrets BETTERSTACK_API_TOKEN -p soleur -c prd_terraform -- env -u SHELLOPTS -u BASH_ENV -u BASHOPTS bash --noprofile --norc -c 'ARMED_UNCONFIRMED=\"\$HOME/.arm-one-books\" BS_TOKEN=\"\$BETTERSTACK_API_TOKEN\" exec bash apps/web-platform/infra/arm-heartbeats.sh --arm-one soleur-factory-runner-stg'"
HOST_REMOVED=0 # set by pause_heartbeat: a delete, replace or rebooting in-place update of the host paused it
pause_heartbeat() {
  need BETTERSTACK_API_TOKEN
  /bin/bash "$BSS" --pause >&2 || die 1 'refused: the heartbeat could not be paused before removing the host; nothing applied'
  HOST_REMOVED=1
  say 'heartbeat soleur-factory-runner-stg paused before the host change'
}
creates_server() { "$JQ" -e --arg s "$SERVER_ADDR" '[.resource_changes[]? | select(.address == $s and (.change.actions | index("create")))] | length > 0' "$1" >/dev/null; }
rearm_note() { # $1 plan.json
  [ "$HOST_REMOVED" -eq 1 ] || return 0
  if updates_server "$1"; then
    say "re-arm: once the host's heartbeat is ok again after the in-place update (runner-observability-probe.sh --event factory-runner-heartbeat=event=runner_heartbeat --since $START), re-arm soleur-factory-runner-stg with $REARM_FORM"
  elif creates_server "$1"; then
    say "re-arm: once the new host's heartbeat is ok (runner-observability-probe.sh --event factory-runner-heartbeat=event=runner_heartbeat --since $START), re-arm soleur-factory-runner-stg with $REARM_FORM"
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
creates_server_with_sentinel() { creates_server "$1" && "$JQ" -e '(.variables.runner_doppler_read_token.value // "UNMINTED") == "UNMINTED"' "$1" >/dev/null; }

quiesce() { # $1 plan.json
  need HCLOUD_TOKEN_FACTORY
  local id r i status
  id="$("$JQ" -r --arg s "$SERVER_ADDR" '.prior_state.values.root_module.resources[]? | select(.address == $s) | .values.id' "$1")"
  [[ "$id" =~ ^[0-9]+$ ]] || { say 'quiesce: no prior server in state; nothing to stop'; return 0; }
  r="$(http HCLOUD_TOKEN_FACTORY POST "https://api.hetzner.cloud/v1/servers/$id/actions/shutdown")"
  case "$(st "$r")" in 200 | 201) say "quiesce: shutdown requested for server $id" ;; *) die 1 "quiesce: shutdown answered $(st "$r")" ;; esac
  for ((i = 0; i < QUIESCE_POLLS; i++)); do
    r="$(http HCLOUD_TOKEN_FACTORY GET "https://api.hetzner.cloud/v1/servers/$id")"
    status="$(bd "$r" | "$JQ" -r '.server.status // empty' 2>/dev/null)"
    [ "$status" = off ] && { say "quiesce: server $id is off"; return 0; }
    sleep 5
  done
  die 1 "quiesce: server $id did not reach status off within the bound; nothing applied"
}

# The probe's verdict is kept, never swallowed (AN-2): OBS_RC is its exit code (0 rows | 2 no rows yet | 3 table not
# landed | 10 credentials | 1 query error | 64 usage or host pin | 78 xtrace) and OBS_ERR its last stderr line. Its stderr
# names reasons and the pinned host only, never a credential.
obs_probe() {
  OBS_RC=0
  OBS_ERR="$(/bin/bash "$OBS" "$@" 2>&1 >/dev/null)" || OBS_RC=$?
  OBS_ERR="${OBS_ERR##*$'\n'}"
}
obs_cannot_answer() { # $1 boot|revoke  $2 since: one named line for a probe rc other than 0/2, and what to check instead
  local why
  case "$OBS_RC" in
    3) why='table_unset_or_missing: RUNNER_BS_TABLE lands with the alerts PR (runbook section 3.2, "Open the alerts PR", F16), which merges before the host apply; merge it, then re-run the probe below' ;;
    64) why='refused: BETTERSTACK_QUERY_HOST must equal the probe RUNNER_BS_QUERY_HOST pin (or a usage error); fix the prd_terraform value, then re-run the probe below' ;;
    10) why='no_credentials: run runner-apply.sh under doppler run -p soleur -c prd_terraform so BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD} are set, or re-run the probe below that way' ;;
    *) why='query_failed: Better Stack did not answer; re-run the probe below' ;;
  esac
  say "$1: probe_cannot_answer rc=$OBS_RC (${OBS_ERR:-no stderr}); stopped, the host is NOT verified. Check: $why: runner-observability-probe.sh --event 'factory-runner-secrets=event=secrets_latched phase=base' --event factory-runner-heartbeat=event=runner_heartbeat --since $2"
}

token_count_and_revoke() { # $1 new slug (may be empty), $2 apply start (ISO-8601 UTC)
  local count
  count="$(/bin/bash "$MINT" --count 2>/dev/null)" || { say 'token count unavailable (mint-runner-read-token.sh --count failed)'; return 0; }
  say "read tokens on soleur-factory-runner/stg: $count"
  if [ "$count" -gt 1 ] && [ -n "$1" ]; then
    obs_probe --event factory-runner-heartbeat=event=runner_heartbeat --since "$2"
    if [ "$OBS_RC" -eq 0 ]; then
      /bin/bash "$MINT" --revoke-others "$1" || say "revoke-others failed; pending: mint-runner-read-token.sh --revoke-others $1"
    else
      [ "$OBS_RC" -eq 2 ] || obs_cannot_answer revoke "$2"
      say "pending revoke: no runner_heartbeat after $2 yet (AP-027); run mint-runner-read-token.sh --revoke-others $1 once one arrives"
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
if [ "$PREFLIGHT" -eq 1 ]; then preflight; exit 0; fi
need CF_FACTORY_API_TOKEN DOPPLER_TOKEN_TF TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY
stage_check

if [ -z "$APPLY_PLAN" ]; then
  RUN_DIR="$(mktemp -d "$WORK_ROOT/plan.XXXXXX")" || die 1 'cannot create the plan directory'
  assert_fixture_dir "$RUN_DIR"
  plan_into "$RUN_DIR"
  say "change list for set $SET:"
  changes "$RUN_DIR/plan.json" >&2
  say "deletes: $("$JQ" '[.resource_changes[]? | select(.change.actions | index("delete"))] | length' "$RUN_DIR/plan.json")"
  /bin/bash "$SHAPE" "$RUN_DIR/plan.json" "$SET" || { rm -rf "$RUN_DIR"; die 1 "Guard 1 refused the plan for set $SET"; }
  rm -f "$RUN_DIR/plan.json"
  say "reviewed plan saved: $RUN_DIR/plan.tfplan (apply with: runner-apply.sh $SET${DISPATCH_MODE:+ --dispatch-mode $DISPATCH_MODE} --apply $RUN_DIR/plan.tfplan)"
  exit 0
fi

# --apply <planfile>: only a plan this script saved in its tmpfs directory.
case "$APPLY_PLAN" in "$WORK_ROOT"/plan.*/plan.tfplan) : ;; *) die 1 'refused: --apply takes a plan saved by runner-apply.sh in its tmpfs directory' ;; esac
[ -f "$APPLY_PLAN" ] || die 1 'refused: the named plan does not exist'
REVIEW_DIR="$(dirname "$APPLY_PLAN")"
assert_fixture_dir "$REVIEW_DIR"
factory_tf show -json "$APPLY_PLAN" >"$REVIEW_DIR/plan.json" 2>/dev/null || die 1 'terraform show -json of the reviewed plan failed'
/bin/bash "$SHAPE" "$REVIEW_DIR/plan.json" "$SET" || die 1 "Guard 1 refused the reviewed plan for set $SET"
REVIEWED="$(changes "$REVIEW_DIR/plan.json")"
START="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
NEW_SLUG=""
cleanup() {
  local rc=$?
  assert_fixture_dir "$REVIEW_DIR"
  rm -rf "$REVIEW_DIR"
  if [ -n "${APPLY_DIR:-}" ]; then
    assert_fixture_dir "$APPLY_DIR"
    rm -rf "$APPLY_DIR"
  fi
  # A failed apply or quiesce after the pause leaves the heartbeat paused: say so, with the re-arm step (CQ-05b).
  if [ "$HOST_REMOVED" -eq 1 ] && [ "${APPLIED:-0}" -ne 1 ]; then
    say "heartbeat soleur-factory-runner-stg is PAUSED and set $SET did not apply: once the host's heartbeat is ok (runner-observability-probe.sh --event factory-runner-heartbeat=event=runner_heartbeat --since $START), re-arm it with $REARM_FORM"
  fi
  if [ -n "$NEW_SLUG" ] && [ "${APPLIED:-0}" -ne 1 ]; then
    /bin/bash "$MINT" --revoke-slug "$NEW_SLUG" || say "could not revoke the just-minted slug $NEW_SLUG; revoke it by hand"
  fi
  exit "$rc"
}
trap cleanup EXIT

if [ "$SERVER_CREATING" != "${SERVER_CREATING/ $SET /}" ] && creates_server "$REVIEW_DIR/plan.json"; then
  # 1. mint (old token kept), value on fd 3 into memory only
  # fd 3 of the mint is this command substitution's pipe: the value never touches a file.
  READ_TOKEN="$(/bin/bash "$MINT" mint --fd 3 3>&1 1>/dev/null 2>"$REVIEW_DIR/mint.err")" || { cat "$REVIEW_DIR/mint.err" >&2; die 1 'mint failed'; }
  NEW_SLUG="$(sed -n 's/.*minted slug=\([A-Za-z0-9-]*\) .*/\1/p' "$REVIEW_DIR/mint.err")"
  [[ "$READ_TOKEN" =~ ^dp\.st\.[A-Za-z0-9._-]{16,256}$ ]] && [ -n "$NEW_SLUG" ] || die 1 'minted token or slug has the wrong shape'
  # 2. the token can read the A1 secrets (names and presence only)
  r="$(http READ_TOKEN GET 'https://api.doppler.com/v3/configs/config/secrets/download?format=json&secrets=RUNNER_LUKS_KEY,BETTERSTACK_INGEST_TOKEN,BETTERSTACK_HEARTBEAT_URL')"
  [ "$(st "$r")" = 200 ] || die 1 "the minted token was rejected by the Doppler download API ($(st "$r"))"
  for s in RUNNER_LUKS_KEY BETTERSTACK_INGEST_TOKEN BETTERSTACK_HEARTBEAT_URL; do
    if bd "$r" | "$JQ" -e --arg k "$s" 'has($k) and (.[$k] | length > 0)' >/dev/null 2>&1; then say "token check: $s present"; else unset r; die 1 "token check: $s missing on soleur-factory-runner/stg"; fi
  done
  unset r
  # 3. re-plan with the token; the change set must equal the reviewed one
  APPLY_DIR="$(mktemp -d "$WORK_ROOT/plan.XXXXXX")" || die 1 'cannot create the plan directory'
  assert_fixture_dir "$APPLY_DIR"
  TF_EXTRA_ENV=("TF_VAR_runner_doppler_read_token=$READ_TOKEN")
  plan_into "$APPLY_DIR"
  [ "$(changes "$APPLY_DIR/plan.json")" = "$REVIEWED" ] || die 1 'refused: the minted re-plan differs from the reviewed plan'
  /bin/bash "$SHAPE" "$APPLY_DIR/plan.json" "$SET" || die 1 'Guard 1 refused the minted re-plan'
  creates_server_with_sentinel "$APPLY_DIR/plan.json" && die 1 'refused: the re-plan still creates the server with the UNMINTED sentinel'
  before_host_change "$APPLY_DIR/plan.json"
  # 4. apply the saved re-plan at once
  factory_tf apply -input=false -no-color "$APPLY_DIR/plan.tfplan" >"$APPLY_DIR/apply.log" 2>&1 || { grep -E '^(Error|Apply)' "$APPLY_DIR/apply.log" >&2; die 1 'terraform apply failed'; }
  APPLIED=1
  unset READ_TOKEN TF_EXTRA_ENV
  say "applied set $SET (server created with the minted token slug $NEW_SLUG)"
  rearm_note "$APPLY_DIR/plan.json"
  # 5. boot markers, then the token count and the guarded revoke
  boot_poll "$START" || true
  token_count_and_revoke "$NEW_SLUG" "$START"
  exit 0
fi

creates_server_with_sentinel "$REVIEW_DIR/plan.json" && die 1 'refused: this plan creates the server with the UNMINTED sentinel'
before_host_change "$REVIEW_DIR/plan.json"
factory_tf apply -input=false -no-color "$APPLY_PLAN" >"$REVIEW_DIR/apply.log" 2>&1 || { grep -E '^(Error|Apply)' "$REVIEW_DIR/apply.log" >&2; die 1 'terraform apply failed'; }
APPLIED=1
say "applied set $SET"
rearm_note "$REVIEW_DIR/plan.json"
case "$SET" in tunnel_up) token_count_and_revoke "" "$START" ;; esac
exit 0
