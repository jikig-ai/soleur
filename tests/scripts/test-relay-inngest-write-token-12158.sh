#!/usr/bin/env bash
# Suite for apps/web-platform/infra/scripts/relay-inngest-write-token.sh (#9927 / #12158, CTO ruling
# D1c; #14331): the relay is the only path from the Terraform-declared write token to the
# `inngest-cutover` environment secret, because the Terraform GitHub App cannot write environment
# secrets. Two parts: text pins of the contract, and behaviour under strict stubs.
#
# It stays in tests/scripts/ although ADR-228 puts a standing relay's test beside it: the suite
# registry and the shard tables name it here (CTO ruling P2, 2026-12-28).
#
# FIXTURE. Each case is a small git work tree with the relay and its library copied in at their
# repository paths, so the relay resolves both from ITS repository root. STUBS (the shape of
# relay-inngest-flip-read-token.test.sh): `gh`, `doppler` and `terraform` are PATH stubs that answer
# only the exact argv the relay is meant to send; anything else is logged to refused.log and exits 64,
# and the suite ends with a "zero unmodelled stub calls" row. PATH is a symlink farm of named system
# tools, so a real doppler, gh or terraform can never run.
#
# SECRETS. Token-shaped values are synthesized at run time (cq-test-fixtures-synthesized-only).
# shellcheck disable=SC2016 # fixture shell source is single-quoted on purpose
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"
export LC_ALL=C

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

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
RELAY_REL="apps/web-platform/infra/scripts/relay-inngest-write-token.sh"
LIB_REL="plugins/soleur/scripts/lib/operator-script.sh"
RELAY="$ROOT/$RELAY_REL"
LIB_SRC="$ROOT/$LIB_REL"
ENV_SECRET="DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE"
[[ -f "$RELAY" ]] || { printf '[FATAL] relay script missing: %s\n' "$RELAY" >&2; exit 1; }
[[ -r "$LIB_SRC" ]] || { printf '[FATAL] library missing: %s\n' "$LIB_SRC" >&2; exit 1; }

# shellcheck source=/dev/null
source "$ROOT/plugins/soleur/test/lib/git-fixture-env.sh"

SBX="$(mktemp -d -t relay-iwt-test.XXXXXXXX)" || { printf '[FATAL] mktemp failed\n' >&2; exit 2; }
assert_fixture_dir "$SBX"
trap 'rm -rf -- "$SBX"' EXIT
SBX="$(cd "$SBX" && pwd -P)"
assert_fixture_dir "$SBX"   # re-checked: an empty $(cd ...) would root every fixture path at /
git_fixture_env "$SBX" || { printf '[FATAL] git_fixture_env refused %s\n' "$SBX" >&2; exit 2; }
mkdir -p "$SBX/bin" "$SBX/sys" "$SBX/runs" "$SBX/ctl" || exit 2

PASS=0; FAIL=0; D=""
ok() { PASS=$((PASS + 1)); printf '[ok] %s\n' "$1"; }
no() { FAIL=$((FAIL + 1)); printf '[FAIL] %s\n' "$1"; if [[ -n "$D" && -f "$D/out" ]]; then tail -n 12 "$D/out" | sed 's/^/    /'; fi; }
check() { if [[ "$1" -eq 0 ]]; then ok "$2"; else no "$2"; fi; }

# Instrument self-test (ADR-193): check 0 must move PASS only, check 1 must move FAIL only. Reported
# with printf + exit, never through the functions it tests.
check 0 "instrument probe" >/dev/null; check 1 "instrument probe" >/dev/null
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 ]]; then
  printf '[FATAL] instrument self-test failed: check() does not move PASS and FAIL by one each\n' >&2
  exit 1
fi
PASS=0; FAIL=0

rand_hex() { od -An -N24 -tx1 /dev/urandom | tr -d ' \n'; }
S_V1="dp.st.prd.SYNTHa$(rand_hex)"
S_V2="dp.st.prd.SYNTHb$(rand_hex)"
sha() { printf '%s' "$1" | sha256sum | cut -d' ' -f1; }

# --- PATH: a farm of named system tools ------------------------------------------------------
for t in bash sh env git jq sed awk gawk mawk grep cut tr date od id stat mktemp printenv find \
  sha256sum shasum sort uniq head tail cat rm mkdir chmod readlink realpath dirname basename wc paste \
  base64 ln cp mv sleep timeout touch ls uname tac comm true false; do
  p="$(command -v "$t" 2>/dev/null)" || continue
  [[ "$p" == /* ]] || continue
  ln -sf "$p" "$SBX/sys/$t"
done

# --- strict stubs ----------------------------------------------------------------------------
assert_fixture_dir "$SBX"
cat > "$SBX/bin/doppler" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
D="${STUB_DIR:?}"
no() { printf 'dp-refused %s\n' "$*" >> "$D/refused.log"; exit 64; }
line="$*"; printf 'dp %s\n' "${line//$'\n'/ }" >> "$D/argv.log"
if [[ $# -eq 6 && "$1 $2 $4 $5" == "configure get --plain --scope" ]]; then
  [[ "$6" == "${STUB_INFRA:?}" ]] || no "$@"
  case "$3" in
    api-host) if [[ -f "$D/api-host" ]]; then cat "$D/api-host"; else printf 'https://api.doppler.com\n'; fi ;;
    verify-tls) if [[ -f "$D/verify-tls" ]]; then cat "$D/verify-tls"; else printf '\n'; fi ;;
    *) no "$@" ;;
  esac
  exit 0
fi
# The names-only read of the state pair's config, which the relay makes only after a failed state read.
if [[ "$*" == "secrets --only-names --json -p soleur-infra-privileged -c prd" ]]; then
  [[ "$PWD" == "${STUB_INFRA:?}" ]] || no "names read outside the infra root: $PWD"
  [[ ! -f "$D/tiera-only" && ! -f "$D/nolist" ]] || exit 1
  printf '{"TF_STATE_AWS_ACCESS_KEY_ID":{},"SYNTH_LISTED_NAME":{}}\n'
  exit 0
fi
if [[ "${1:-}" == "run" ]]; then
  # A world whose login reads Tier A only: soleur/prd_terraform answers (any child), Tier B does not.
  if [[ -f "$D/tiera-only" && " $* " == *" -p soleur -c prd_terraform "* ]]; then
    while [[ "$1" != "--" ]]; do shift; done; shift
    export AWS_ACCESS_KEY_ID=synth-tiera-state-id AWS_SECRET_ACCESS_KEY=synth-tiera-state-key
    exec "$@"
  fi
  # The state read, pinned element by element (the -c body with newlines read as `;`): the
  # Tier-B pair only, no fallback file, and a clean shell before Terraform starts.
  [[ "$PWD" == "${STUB_INFRA:?}" ]] || no "run outside the infra root: $PWD"
  want=(run --no-fallback -p soleur-infra-privileged -c prd
    --only-secrets TF_STATE_AWS_ACCESS_KEY_ID,TF_STATE_AWS_SECRET_ACCESS_KEY --
    /usr/bin/env -u BASH_ENV -u ENV -u SHELLOPTS -u BASHOPTS -u BASH_XTRACEFD -u PS4
    -u TF_LOG -u TF_LOG_CORE -u TF_LOG_PROVIDER -u TF_LOG_PATH -u TF_CLI_ARGS -u TF_CLI_ARGS_output -u TF_CLI_ARGS_init
    -u TF_DATA_DIR -u TF_WORKSPACE -u AWS_SESSION_TOKEN -u AWS_PROFILE -u AWS_DEFAULT_PROFILE
    /usr/bin/bash --noprofile --norc -p -c)
  body='export AWS_ACCESS_KEY_ID="${TF_STATE_AWS_ACCESS_KEY_ID:?}" AWS_SECRET_ACCESS_KEY="${TF_STATE_AWS_SECRET_ACCESS_KEY:?}"; unset TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY; exec terraform'
  n=${#want[@]} i=0
  for (( i = 0; i < n; i++ )); do [[ "${@:i+1:1}" == "${want[i]}" ]] || no "$@"; done
  got="${@:n+1:1}"; got="${got//$'\n'/; }"; while [[ "$got" == *"  "* ]]; do got="${got//  / }"; done; got="${got#; }"
  if [[ "$got" == "$body output -no-color -raw \"\$1\"" ]]; then
    [[ $# -eq $((n + 3)) && "${@:n+2:1}" == "_" && "${@:n+3:1}" == "inngest_cutover_write_token" ]] || no "$@"
  else
    [[ "$got" == "$body init -input=false -lockfile=readonly -reconfigure" && $# -eq $((n + 1)) ]] || no "$@"
  fi
  [[ ! -f "$D/tiera-only" ]] || exit 1
  shift 9
  # A Doppler config can carry these; doppler run would inject them into the child.
  export TF_LOG=TRACE TF_CLI_ARGS_output=-json TF_CLI_ARGS_init=-upgrade
  export TF_STATE_AWS_ACCESS_KEY_ID=synth-tierb-state-id TF_STATE_AWS_SECRET_ACCESS_KEY=synth-tierb-state-key
  exec "$@"
fi
no "$@"
STUB

assert_fixture_dir "$SBX"
cat > "$SBX/bin/terraform" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
D="${STUB_DIR:?}"
no() { printf 'tf-refused %s\n' "$*" >> "$D/refused.log"; exit 64; }
printf 'tf %s\n' "$*" >> "$D/argv.log"
# Terraform holds the state pair under the AWS_* names and nothing else that steers it. In the
# Tier-A-only world the Tier-A pair is served too, so a relay that fell back to it would read the
# output and turn its row red.
clean_state_env() {
  local e
  for e in BASH_ENV ENV PS4 TF_LOG TF_LOG_CORE TF_LOG_PROVIDER TF_LOG_PATH TF_CLI_ARGS TF_CLI_ARGS_output TF_CLI_ARGS_init TF_DATA_DIR TF_WORKSPACE \
    AWS_SESSION_TOKEN AWS_PROFILE AWS_DEFAULT_PROFILE TF_STATE_AWS_ACCESS_KEY_ID TF_STATE_AWS_SECRET_ACCESS_KEY; do
    [[ -z "$(printenv "$e")" ]] || no "$1 with $e set"
  done
  case "$(printenv AWS_ACCESS_KEY_ID)/$(printenv AWS_SECRET_ACCESS_KEY)" in
    synth-tierb-state-id/synth-tierb-state-key) : ;;
    *) no "$1 without the Tier-B state pair" ;;
  esac
}
if [[ "$*" == "init -input=false -lockfile=readonly -reconfigure" ]]; then clean_state_env init; printf 'init\n' >> "$D/tf-init.log"; exit 0; fi
if [[ "$*" == "output -no-color -raw inngest_cutover_write_token" ]]; then
  [[ -f "$D/tiera-only" ]] || clean_state_env output
  printf 'read\n' >> "$D/tf-reads"
  # tf-output.<n> answers the n-th read of the run, tf-output every other one; tf-fail.<n> fails it.
  k="$(grep -c . "$D/tf-reads")"; [[ ! -f "$D/tf-fail.$k" ]] || exit 1
  f="$D/tf-output.$k"; [[ -f "$f" ]] || f="$D/tf-output"
  [[ -f "$f" ]] || exit 1
  cat "$f"
  exit 0
fi
no "$@"
STUB

assert_fixture_dir "$SBX"
cat > "$SBX/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
D="${STUB_DIR:?}" v=""
if [[ "${1:-} ${2:-}" == "secret set" ]]; then v="$(cat; printf x)"; v="${v%x}"; fi
no() { printf 'gh-refused %s\n' "$*" >> "$D/refused.log"; exit 64; }
printf 'gh %s\n' "$*" >> "$D/argv.log"
E=repos/jikig-ai/soleur/environments/inngest-cutover
case "$*" in
  "api $E/secrets --paginate --jq .secrets[].name")
    [[ ! -f "$D/env-list-deny" ]] || exit 1
    [[ ! -f "$D/env-secret" ]] || printf 'DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE\n'; exit 0 ;;
  "api repos/jikig-ai/soleur/actions/secrets --paginate --jq .secrets[].name") printf 'SOME_REPO_SECRET\n'; exit 0 ;;
  "api orgs/jikig-ai/actions/secrets --paginate --jq .secrets[].name") printf 'SOME_ORG_SECRET\n'; exit 0 ;;
  "api $E --jq .deployment_branch_policy.custom_branch_policies") printf 'true\n'; exit 0 ;;
  "api $E/deployment-branch-policies --jq "*) printf 'main\n'; exit 0 ;;
  "api $E --jq [.protection_rules[]"*) printf '1\n'; exit 0 ;;
  "secret set DOPPLER_TOKEN_INNGEST_CUTOVER_WRITE --env inngest-cutover -R jikig-ai/soleur")
    printf 'set\n' >> "$D/writes.log"
    [[ ! -f "$D/setfail" ]] || exit 1
    printf '%s' "$v" > "$D/env-secret"; exit 0 ;;
esac
no "$@"
STUB
chmod +x "$SBX/bin/"*

# --- one case = one small checkout -------------------------------------------------------------
CASE_N=0
new_case() {
  CASE_N=$((CASE_N + 1))
  D="$SBX/runs/${CASE_N}-${1//[^A-Za-z0-9_-]/_}"
  assert_fixture_dir "$D"
  INFRA="$D/clone/apps/web-platform/infra"; assert_fixture_dir "$INFRA"
  mkdir -p "$D/home" "$D/tmp" "$D/xdg" "$INFRA/scripts" "$INFRA/.terraform" "$D/clone/${LIB_REL%/*}" || exit 2
  : > "$D/argv.log"; : > "$D/refused.log"; : > "$D/writes.log"; : > "$D/out"
  git init -q -b main "$D/clone" || exit 2
  printf '.env\n.env.tmp.*\nbootstrap-runs.jsonl\n.terraform/\n' > "$D/clone/.gitignore"
  cp "$RELAY" "$D/clone/$RELAY_REL" && cp "$LIB_SRC" "$D/clone/$LIB_REL" || exit 2
  printf 'resource "doppler_service_token" "inngest_cutover_write" {\n}\n' > "$INFRA/inngest-arm-write-token.tf"
  printf '{"version":3,"backend":{"type":"s3","config":{}}}\n' > "$INFRA/.terraform/terraform.tfstate"
  printf '%s' "$S_V1" > "$D/tf-output"
  SUT="$D/clone/$RELAY_REL"; ENVF="$INFRA/scripts/.env"; EXTRA_ENV=(); SYS="$SBX/sys"
}
run_relay() {
  assert_fixture_dir "$D"
  local rc=0 nonce="${RELAY_NONCE:-}"
  : > "$D/tf-reads"
  env -i HOME="$D/home" PATH="$SBX/bin:$SYS" TMPDIR="$D/tmp" LC_ALL=C \
    STUB_DIR="$D" STUB_INFRA="$INFRA" XDG_STATE_HOME="$D/xdg" \
    GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_CEILING_DIRECTORIES="$SBX" \
    ${nonce:+SOLEUR_APPROVAL_NONCE="$nonce"} \
    ${EXTRA_ENV[@]+"${EXTRA_ENV[@]}"} \
    bash "$SUT" "$@" > "$D/out" 2>&1 || rc=$?
  RC="$rc"
  cat "$D/out" >> "$D/out.all"
}
mint_receipt() { # <stage> <argv...> -> a nonce bound to this case's relay
  (
    set -euo pipefail
    export XDG_STATE_HOME="$D/xdg"
    stage="$1"; shift
    # shellcheck source=/dev/null
    source "$LIB_SRC"
    real="$(soleur_approval_realpath "$SUT")"
    digest="$(soleur_approval_binding_digest "$real" "$stage" "$@")"
    soleur_approval_mint "$digest" "test-session"
  )
}
plan_only() {
  RELAY_NONCE="" run_relay --stage relay-env-secret
  DIG="$(sed -n 's/^SOLEUR_BOOTSTRAP_PLAN stage=[^ ]* operations=[0-9]* digest=\([0-9a-f]*\)$/\1/p' "$D/out")"
}
apply_now() {
  local nonce
  [[ -n "$DIG" ]] || { RC=99; return 1; }
  nonce="$(mint_receipt relay-env-secret --stage relay-env-secret --apply --plan-digest "$DIG")" || { RC=98; return 1; }
  RELAY_NONCE="$nonce" run_relay --stage relay-env-secret --apply --plan-digest "$DIG"
}
has() { grep -qF -- "$1" "$D/out"; }
verdict() { grep -qxF -- "SOLEUR_RELAY_VERDICT stage=$1 verdict=$2" "$D/out"; }
no_writes() { [[ ! -s "$D/writes.log" && ! -e "$ENVF" ]] && ! grep -q '^gh secret set' "$D/argv.log"; }
# Zero writes means no `gh secret set` was attempted and no .env record exists. The place of
# mark_changed cannot be seen from outside on a refusal (the EXIT trap prints nothing then): ct.9 pins it.
refused_write() { [[ "$RC" -eq 1 ]] && has 'SOLEUR_BOOTSTRAP_PRECONDITION_FAILED stage=relay-env-secret' && verdict relay-env-secret "$1" && no_writes; }
refused_read() { [[ "$RC" -eq 1 ]] && has "SOLEUR_BOOTSTRAP_STAGE_FAILED stage=$1" && verdict "$1" "$2" && no_writes; }
# No Doppler call that carries a secret was made.
no_state_read() { ! grep -qE '^dp (run|secrets)' "$D/argv.log"; }
# dp_calls -> every Doppler call of the case in order, one word each. A call of any other shape prints whole.
dp_calls() { sed -nE 's/^dp configure get ([a-z-]+) --plain --scope .*/\1/;t p;s/^dp run --no-fallback -p soleur-infra-privileged -c prd --only-secrets .*/state/;t p;s/^dp secrets --only-names .*/names/;t p;s/^(dp .*)/\1/;t p;b;:p;p' "$D/argv.log" | paste -sd, -; }
relay_env() { sed -n "s/^$1=//p" "$ENVF" 2>/dev/null | tail -n 1; }

# =============================================================================
printf '[contract]\n'
r=1; [[ -x "$RELAY" && "$(sed -n 2p "$RELAY")" == "# SOLEUR-GENERATED-OPERATOR-SCRIPT v2" ]] && bash -n "$RELAY" && r=0
check "$r" "ct.1 the relay is executable, syntax-clean and carries the generated-operator-script v2 header"
rc=0; env -i PATH="$PATH" bash -x "$RELAY" --list >/dev/null 2>&1 || rc=$?
r=1; [[ "$rc" -eq 78 ]] && r=0
check "$r" "ct.2 an xtrace run exits 78"
decl="$(cd / && env -i PATH="$PATH" bash "$RELAY" --list 2>&1)"
r=1; [[ "$(sed -n 's/^SOLEUR_BOOTSTRAP_STAGE_DECL stage=\([^ ]*\) class=\([^ ]*\)$/\1:\2/p' <<<"$decl" | paste -sd, -)" == "preflight:read,relay-env-secret:write,verify:read" ]] && r=0
check "$r" "ct.3 --list works from the committed path in a clean environment and declares the three stages"
code="$(grep -vE '^[[:space:]]*#' "$RELAY")"
r=1; grep -qF 'TF_OUTPUT="inngest_cutover_write_token"' <<<"$code" && grep -qF 'GH_ENVIRONMENT="inngest-cutover"' <<<"$code" && grep -qF "ENV_SECRET=\"$ENV_SECRET\"" <<<"$code" && r=0
check "$r" "ct.4 the output, the environment and the secret name are pinned"
# Every line that prints the key's variable: one pipes it into gh secret set, the other into the hash.
prints="$(grep -E '(echo|printf)[^|]*tokval' <<<"$code")"
r=1; [[ "$(grep -c . <<<"$prints")" -eq 2 && "$(grep -cF '"$tokval" | gh secret set "$ENV_SECRET" --env "$GH_ENVIRONMENT"' <<<"$prints")" -eq 1 \
  && "$(grep -cF '"$tokval" | soleur_approval_sha256' <<<"$prints")" -eq 1 ]] \
  && ! grep -qE 'env_upsert .*(tokval|TF_OUTPUT\b)' <<<"$code" && r=0
check "$r" "ct.5 the key goes to gh secret set over a pipe, is otherwise only hashed, and is never recorded"
r=1; ! grep -nE 'prd_terraform|-p soleur( |$)|/data/git-repositories' "$RELAY" && [[ "$(grep -c 'terraform output' <<<"$code")" -eq 1 ]] && r=0
check "$r" "ct.6 (#14331) no Tier-A state source, no machine-specific path, and terraform output runs at exactly one place"
# R3: in the apply function every refusal precedes mark_changed, which precedes the one write.
body="$(sed -n '/^apply_relay_env_secret() {$/,/^}$/p' "$RELAY" | grep -vE '^[[:space:]]*#')"
at() { grep -nE "$1" <<<"$body" | cut -d: -f1; }
r=1; [[ "$(at 'mark_changed' | grep -c .)" -eq 1 && "$(at 'gh secret set "' | grep -c .)" -eq 1 && "$(at 'write_refusal|refuse_write' | grep -c .)" -ge 3 ]] \
  && (( $(at 'write_refusal|refuse_write' | tail -n 1) < $(at 'mark_changed') && $(at 'mark_changed') < $(at 'gh secret set "') )) && r=0
check "$r" "ct.9 (R3) in the apply function every refusal comes before mark_changed, and mark_changed before gh secret set"
r=0; for f in .env .env.tmp.XXXXXX bootstrap-runs.jsonl; do git -C "$ROOT" check-ignore -q "${RELAY_REL%/*}/$f" || r=1; done
check "$r" "ct.7 the .env, its temp sibling and the run ledger beside the relay are git-ignored"

new_case lib-missing; assert_fixture_dir "$D"
run_relay --help; rc=$RC
rm -f "$D/clone/$LIB_REL"; run_relay --help
r=1; [[ "$rc" -eq 0 && "$RC" -eq 64 ]] && has "SOLEUR_BOOTSTRAP_LIB_MISSING path=$D/clone/$LIB_REL" && r=0
check "$r" "ct.8 the library resolves from the relay's own repository root, and its absence exits 64 naming that path"

# The relay's own checks use wc and tail, so a machine without one stops before any call.
for b in wc tail; do
  new_case "no-$b"; assert_fixture_dir "$D"
  cp -a "$SBX/sys" "$D/sys" && rm -f "$D/sys/$b" || exit 2
  SYS="$D/sys"; run_relay --stage preflight
  r=1; [[ "$RC" -eq 64 && ! -s "$D/argv.log" ]] && has "SOLEUR_BOOTSTRAP_MISSING_BINARY bin=$b" && r=0
  check "$r" "ct.10 ${b} missing from PATH is named and exits 64 before any call"
done

# =============================================================================
printf '[preflight and refusals before any state read]\n'
new_case pf-ok; run_relay --stage preflight
r=1; [[ "$RC" -eq 0 ]] && has 'SOLEUR_BOOTSTRAP_STAGE_OK stage=preflight changed=0' && ! has 'FAIL:' && no_writes && r=0
check "$r" "pf.1 preflight passes on a ready world and writes nothing"

for var in DOPPLER_TOKEN DOPPLER_API_HOST DOPPLER_CONFIG_DIR; do
  new_case "env-$var"; EXTRA_ENV=("$var=synth-steering-value"); plan_only
  r=1; refused_write doppler_env && has "$var" && ! has synth-steering-value && ! grep -q '^dp ' "$D/argv.log" && r=0
  check "$r" "pf.2 ${var} in the environment: the write plan refuses before any Doppler call, naming the variable only"
done
new_case api-host; printf 'https://api.doppler.example.invalid\n' > "$D/api-host"; plan_only
r=1; refused_write doppler_api_host && no_state_read && r=0
check "$r" "pf.3 a non-default Doppler api-host is refused before the state read"
new_case verify-tls; printf 'false\n' > "$D/verify-tls"; plan_only
r=1; refused_write doppler_verify_tls && no_state_read && r=0
check "$r" "pf.4 verify-tls=false is refused before the state read"
for st in preflight verify; do
  new_case "$st-env"; EXTRA_ENV=("DOPPLER_TOKEN=synth-steering-value"); run_relay --stage "$st"
  r=1; refused_read "$st" doppler_env && no_state_read && r=0
  check "$r" "pf.5 the read stage ${st} runs the same checks before its state read"
done

new_case uninit; rm -f "$INFRA/.terraform/terraform.tfstate"; plan_only
r=1; refused_write root_uninitialised && no_state_read && r=0
check "$r" "pf.6 an uninitialised root is refused before the state read"
# The remedy is a command an agent copies: run the printed text itself, under a hostile environment.
fix="$(sed -n 's/^.*Fix, from the repository root: \((cd .*)\), then run the stage again\..*$/\1/p' "$D/out")"
rc=0; ( cd "$D/clone" && env -i PATH="$SBX/bin:$SBX/sys" STUB_DIR="$D" STUB_INFRA="$INFRA" \
  TF_DATA_DIR=/nonexistent TF_WORKSPACE=other AWS_PROFILE=other bash -c "${fix:-exit 9}" ) >> "$D/out" 2>&1 || rc=$?
r=1; [[ "$rc" -eq 0 && "$(cat "$D/tf-init.log" 2>/dev/null)" == "init" ]] && r=0
check "$r" "pf.7 the printed terraform init remedy runs as printed, with the Tier-B pair and the same clean shell"
new_case uninit-verify; rm -f "$INFRA/.terraform/terraform.tfstate"; run_relay --stage verify
r=1; refused_read verify root_uninitialised && has 'terraform init -input=false -lockfile=readonly -reconfigure' && no_state_read && r=0
check "$r" "pf.8 verify on an uninitialised root refuses before the state read, and the printed init holds -reconfigure"

# =============================================================================
printf '[the state read]\n'
# The state read fails, and so does the names-only read: the login or the network, never the output.
login_refusal() {
  has INCONCLUSIVE && has 'this Doppler login cannot read soleur-infra-privileged/prd' && has 'run doppler login with the owner identity' && has 'a network fault' && ! has output_unreadable \
    && [[ "$(grep -c '^dp secrets --only-names' "$D/argv.log")" -eq 1 ]]
}
# The state read fails although the login works: every other cause is named, with the init that repairs a stale checkout.
output_refusal() {
  has 'the output is not recorded yet' && has 'check the latest push run of apply-' && has 'state key pair was refused' && has 'initialised before the state bucket moved' \
    && has 'network fault' && has 'First run this init' && has 'If the init succeeds and this verdict comes back' && has 'terraform init -input=false -lockfile=readonly -reconfigure' && ! has tierb_unreadable && ! has 'doppler login' && ! has SYNTH_LISTED_NAME \
    && [[ "$(grep -c '^dp secrets --only-names' "$D/argv.log")" -eq 1 ]]
}
for st in preflight relay-env-secret verify; do
  new_case "tiera-$st"; assert_fixture_dir "$D"; : > "$D/tiera-only"; run_relay --stage "$st"
  r=1
  if [[ "$RC" -eq 1 ]] && verdict "$st" tierb_unreadable && login_refusal && ! grep -qE '^dp .*-p soleur ' "$D/argv.log" && no_writes; then r=0; fi
  check "$r" "st.1 only the Tier-A read works: ${st} refuses tierb_unreadable, names the login and the network, never asks Tier A and writes nothing"
  new_case "unrecorded-$st"; rm -f "$D/tf-output"; run_relay --stage "$st"
  r=1; [[ "$RC" -eq 1 ]] && verdict "$st" output_unreadable && output_refusal && no_writes && r=0
  check "$r" "st.7 the login works and the output read fails: ${st} refuses output_unreadable, names the other causes and discards the name list"
  new_case "calls-$st"; run_relay --stage "$st"; got="$(dp_calls)"
  r=1; [[ "$got" == "api-host,verify-tls,state" ]] && r=0
  check "$r" "st.8 a state read that works makes no names read: ${st} calls Doppler exactly for api-host, verify-tls and the state (got ${got})"
done

# The BASH_ENV file records, each time any bash sources it, whether a state key is in that shell's environment.
new_case hostile; assert_fixture_dir "$D"
printf 'if [[ -n "${TF_STATE_AWS_SECRET_ACCESS_KEY:-}${AWS_SECRET_ACCESS_KEY:-}" ]]; then printf "with-key\\n"; else printf "no-key\\n"; fi >> %q\n' "$D/bashenv.log" > "$D/bashenv.sh"
EXTRA_ENV=("BASH_ENV=$D/bashenv.sh" "TF_DATA_DIR=$D/other-data" "TF_WORKSPACE=other" "AWS_PROFILE=other")
plan_only
r=1; [[ "$RC" -eq 0 && -n "$DIG" && ! -s "$D/refused.log" ]] && grep -qxF 'tf output -no-color -raw inngest_cutover_write_token' "$D/argv.log" \
  && grep -qxF no-key "$D/bashenv.log" && ! grep -qxF with-key "$D/bashenv.log" && r=0
check "$r" "st.2 BASH_ENV, TF_DATA_DIR, TF_WORKSPACE and AWS_PROFILE set by the caller: none reaches Terraform, and BASH_ENV never runs while a state key is in the environment"

new_case unreadable; rm -f "$D/tf-output"; plan_only
r=1; refused_write output_unreadable && has 'exited 1' && r=0
check "$r" "st.3 a failed output read refuses with its exit status"
new_case empty; : > "$D/tf-output"; plan_only
r=1; refused_write output_shape && r=0
check "$r" "st.4 an empty output is refused"
new_case shape; printf 'not-a-service-token-synth' > "$D/tf-output"; plan_only
r=1; refused_write output_shape && ! has 'not-a-service-token-synth' && r=0
check "$r" "st.5 an output that is not dp.st.-shaped is refused without echoing it"
new_case env-list; : > "$D/env-list-deny"; plan_only
r=1; refused_write env_secrets_unreadable && has INCONCLUSIVE && r=0
check "$r" "st.6 an unreadable environment secret list is INCONCLUSIVE and refuses"

# =============================================================================
printf '[the write]\n'
new_case happy; plan_only
r=1; [[ "$RC" -eq 0 && "$DIG" =~ ^[0-9a-f]{64}$ ]] && has "SOLEUR_BOOTSTRAP_PLAN_OP stage=relay-env-secret op=relay-token-to-environment-secret target=${ENV_SECRET}@inngest-cutover" && no_writes && r=0
check "$r" "w.1 the plan names the operation, prints a digest and writes nothing"
RELAY_NONCE="" run_relay --stage relay-env-secret --apply --plan-digest "$DIG"
r=1; [[ "$RC" -eq 75 ]] && has 'SOLEUR_BOOTSTRAP_APPROVAL_REQUIRED stage=relay-env-secret' && no_writes && r=0
check "$r" "w.2 --apply without a receipt exits 75 with zero writes"
apply_now
r=1; [[ "$RC" -eq 0 && "$(grep -c . "$D/writes.log")" -eq 1 && "$(cat "$D/env-secret")" == "$S_V1" && "$(relay_env RELAY_TOKEN_SHA256)" == "$(sha "$S_V1")" ]] \
  && [[ "$(grep -c . "$D/tf-reads")" -eq 3 ]] && ! grep -qF "$S_V1" "$ENVF" && ! grep -q '^dp secrets' "$D/argv.log" && r=0
check "$r" "w.3 the approved apply stores the key over stdin exactly once and records only its SHA-256 (3 state reads: plan, decision, write; no names read)"
run_relay --stage verify
r=1; [[ "$RC" -eq 0 ]] && has 'PASS: the recorded relay hash matches' && r=0
check "$r" "w.4 verify passes in the checkout that relayed"
printf '%s' "$S_V2" > "$D/tf-output"; run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'FAIL: the recorded relay hash matches the current Terraform output (stale:' && ! has 'no record' && r=0
check "$r" "w.11 a token replaced after the relay: verify fails the hash check as stale, not as a missing record"
printf '%s' "$S_V1" > "$D/tf-output"
plan_only
r=1; [[ "$RC" -eq 0 ]] && has 'operations=0' && has 'SOLEUR_BOOTSTRAP_STAGE_OK stage=relay-env-secret changed=0' && r=0
check "$r" "w.5 secret present and hash equal: nothing to do, no approval"
rm -f "$ENVF"; run_relay --stage verify
r=1; [[ "$RC" -eq 1 ]] && has 'FAIL: the recorded relay hash matches the current Terraform output (no record:' && ! has '(stale:' && r=0
check "$r" "w.6 (R4) without the git-ignored record, verify fails the recorded-hash check and says that there is no record"

# The third read of an apply run is the value that would be stored. It must equal the one that gets recorded.
for kind in differs empty shape; do
  new_case "second-$kind"; plan_only
  case "$kind" in
    differs) printf '%s' "$S_V2" > "$D/tf-output.3"; want=value_changed ;;
    empty)   : > "$D/tf-output.3"; want=output_shape ;;
    shape)   printf 'not-a-service-token-synth' > "$D/tf-output.3"; want=output_shape ;;
  esac
  apply_now
  r=1; refused_write "$want" && [[ "$(grep -c . "$D/tf-reads")" -eq 3 ]] && ! has not-a-service-token-synth && r=0
  check "$r" "w.7 (R3) the value about to be written ${kind/differs/differs from the recorded read}: refused with ${want}, zero writes"
done
new_case late-unreadable; plan_only; : > "$D/tf-output.2"; apply_now
r=1; refused_write output_shape && r=0
check "$r" "w.8 the decision read coming back empty inside the approved apply refuses, zero writes"
for want in output_unreadable tierb_unreadable; do
  new_case "late-$want"; plan_only; : > "$D/tf-fail.3"
  [[ "$want" == "output_unreadable" ]] || : > "$D/nolist"
  apply_now
  r=1; refused_write "$want" && has 'Nothing was written' && [[ "$(grep -c . "$D/tf-reads")" -eq 3 && "$(grep -c '^dp secrets --only-names' "$D/argv.log")" -eq 1 ]] && r=0
  check "$r" "w.12 the read of the value to write fails inside the approved apply: refused with ${want}, zero writes"
done
new_case setfail; plan_only; : > "$D/setfail"; apply_now
r=1; [[ "$RC" -eq 1 && ! -e "$ENVF" ]] && has 'may have changed production' && r=0
check "$r" "w.9 a failed gh secret set reports a possible change and records no hash"
new_case relative; assert_fixture_dir "$D"; _cwd="$PWD"; cd "$D/clone" || exit 2
SUT="$RELAY_REL" plan_only; cd "$_cwd" || exit 2
r=1; [[ "$RC" -eq 0 && -n "$DIG" ]] && no_writes && r=0
check "$r" "w.10 the write plan runs by a relative path from the repository root"

# =============================================================================
printf '[no value leaked; no unmodelled call]\n'
windows() { local s="$1" i; for (( i = 0; i + 12 <= ${#s}; i++ )); do printf '%s\n' "${s:i:12}"; done; }
PAT="$SBX/leak-patterns.txt"
assert_fixture_dir "$PAT"
: > "$PAT"
for v in "$S_V1" "$S_V2"; do { windows "$v"; windows "$(sha "$v")"; } >> "$PAT"; done
printf 'synth-tierb-state-key\nsynth-tiera-state-key\n' >> "$PAT"
scan_leaks() { local d out=""; for d in "$1"/*/; do if grep -qF -f "$PAT" "$d"out* "$d"argv.log 2>/dev/null; then out+=" ${d%/}"; fi; done; printf '%s' "$out"; }
scan_refused() { local d out=""; for d in "$1"/*/; do if [[ -s "${d}refused.log" ]]; then out+=" ${d%/}"; fi; done; printf '%s' "$out"; }
mkdir -p "$SBX/ctl/leak" "$SBX/ctl/refused" || exit 2
assert_fixture_dir "$SBX"
sha "$S_V1" | cut -c5-20 > "$SBX/ctl/leak/out"
: > "$SBX/ctl/refused/argv.log"
rc1=0; env STUB_DIR="$SBX/ctl/refused" "$SBX/bin/terraform" output -json >/dev/null 2>&1 || rc1=$?
rc2=0; env STUB_DIR="$SBX/ctl/refused" STUB_INFRA="$PWD" "$SBX/bin/doppler" run -p soleur -c prd_terraform -- terraform output -raw inngest_cutover_write_token >/dev/null 2>&1 || rc2=$?
rc3=0; env STUB_DIR="$SBX/ctl/refused" "$SBX/bin/gh" secret list >/dev/null 2>&1 || rc3=$?
D=""
r=1; [[ "$rc1/$rc2/$rc3" == "64/64/64" && "$(grep -c . "$SBX/ctl/refused/refused.log")" -eq 3 && -n "$(scan_leaks "$SBX/ctl")" && -n "$(scan_refused "$SBX/ctl")" ]] && r=0
check "$r" "lk.0 positive controls: each stub exits 64 on an unmodelled argv, and a planted digest window is caught"
leaks="$(scan_leaks "$SBX/runs")"; r=1; [[ -z "$leaks" ]] && r=0
check "$r" "lk.1 no 12-character window of a value or its sha256, and no state key, in any output or argv log${leaks:+ (leaked:$leaks)}"
refused="$(scan_refused "$SBX/runs")"; r=1; [[ -z "$refused" ]] && r=0
check "$r" "lk.2 zero unmodelled stub calls across all runs${refused:+ (refused:$refused)}"

printf '\n=== Results: %d passed, %d failed ===\n' "$PASS" "$FAIL"
# Exact, no slack: a vanished row reds the floor. Raise it in the same edit that adds a row.
MIN_CASES=54
if [[ "$((PASS + FAIL))" -lt "$MIN_CASES" ]]; then
  printf '[VACUITY] only %d cases ran, floor %d\n' "$((PASS + FAIL))" "$MIN_CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]] || exit 1
