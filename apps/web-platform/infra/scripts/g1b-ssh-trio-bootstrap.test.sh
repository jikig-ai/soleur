#!/usr/bin/env bash
# g1b-ssh-trio-bootstrap.test.sh: unit test suite for g1b-ssh-trio-bootstrap.sh (#10582 G1b).
# Tests all 5 stages (seed, mint-ssh-key, promote-ssh-key, delete-tier-a, verify-old-rejected),
# strict stub argv validation, partial gh secret set idempotency (no duplicate token mint),
# --rotate-token revoke-after-seed ordering, transient gh api error fail-closed, /tmp refusal,
# vacuous self-promotion refusal, fingerprint binding before negative probe + shred, and zero
# secret/digest leakage across all runs (with positive controls for leak & refusal scans).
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
REPO="$(cd "$HERE/../../../.." && pwd)"
SUT="${HERE}/g1b-ssh-trio-bootstrap.sh"
LIB="${REPO}/plugins/soleur/scripts/lib/operator-script.sh"
[[ -f "$SUT" && -r "$LIB" ]] || { printf '[FATAL] missing SUT or operator-script.sh\n' >&2; exit 2; }
REAL_JQ="$(command -v jq)" || { printf '[FATAL] jq is required\n' >&2; exit 2; }

SBX="$(mktemp -d -t g1b-boot-test.XXXXXXXX)" || { printf '[FATAL] mktemp failed\n' >&2; exit 2; }
assert_fixture_dir "$SBX"
trap 'chmod -R u+rwx "$SBX" 2>/dev/null || true; rm -rf -- "$SBX"' EXIT
mkdir -p "$SBX/bin" "$SBX/runs" "$SBX/ctl" || exit 2

PASS=0; FAIL=0
ok() { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
no() { FAIL=$((FAIL + 1)); printf '  FAIL %s\n' "$1"; if [[ -n "${D:-}" && -f "$D/out" ]]; then sed 's/^/    /' "$D/out" | tail -n 10; fi; }
check() { if [[ "$1" -eq 0 ]]; then ok "$2"; else no "$2"; fi; }

# Instrument self-test (ADR-193)
_p=$PASS; _f=$FAIL; ok "instrument probe" >/dev/null; no "instrument probe" >/dev/null
if [[ "$PASS" -ne $((_p + 1)) || "$FAIL" -ne $((_f + 1)) ]]; then
  printf '[FATAL] instrument self-test failed\n' >&2
  exit 2
fi
PASS=$_p; FAIL=$_f

# Synthesized credentials (cq-test-fixtures-synthesized-only)
S_OLD_KEY="SYNTH-OPENSSH-PRIVATE-KEY-OLD-0123456789abcdef"
S_ACCESS_ID="synth-ci-ssh-id-0123456789.access"
S_ACCESS_SECRET="synth-ci-ssh-secret-0123456789abcdef"
S_MINTED_TOK="synth-ssh-bridge-read-tok-0123456789"

# --- Strict PATH stubs (doppler, gh, mock-ssh-probe) -------------------------
cat > "$SBX/bin/doppler" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
D="${STUB_DIR:?}" JQ="${STUB_JQ:?}" v=""
if [[ " $* " == *" secrets set "* ]]; then v="$(cat; printf x)"; v="${v%x}"; fi
no() { printf 'dp-refused %s\n' "$*" >> "$D/refused.log"; exit 64; }
printf 'dp %s\n' "$*" >> "$D/argv.log"
store_key() { printf '%s/store/%s__%s__%s' "$D" "$1" "$2" "$3"; }
allowed_pc() { case "$1/$2" in soleur/prd_terraform|soleur-ssh-bridge/prd) return 0 ;; esac; return 1; }
if [[ $# -eq 3 && "$1 $2" == "projects get" ]]; then
  [[ "$3" == "soleur-ssh-bridge" ]] || no "$@"
  [[ -e "$D/project-$3" ]] && { echo '{}'; exit 0; }
  exit 1
fi
if [[ $# -eq 7 && "$1 $2 $3 $4 $6" == "secrets --only-names --json -p -c" ]]; then
  allowed_pc "$5" "$7" || no "$@"
  if [[ -n "${DOPPLER_TOKEN:-}" && -f "$D/cached-tok-dead" ]]; then exit 1; fi
  [[ ! -f "$D/nolist.$5.$7" ]] || exit 1
  [[ -e "$D/project-$5" || -d "$D/store" ]] || exit 1
  ( shopt -s nullglob; for f in "$D/store/${5}__${7}__"*; do printf '%s\n' "${f##*__}"; done ) | "$JQ" -Rn '[inputs | {(.): {}}] | add // {}'
  exit 0
fi
if [[ $# -eq 9 && "$1 $2 $4 $5 $6 $8" == "secrets get --plain --raw -p -c" ]]; then
  allowed_pc "$7" "$9" || no "$@"
  f="$(store_key "$7" "$9" "$3")"
  [[ -f "$f" ]] || exit 1
  cat "$f"
  exit 0
fi
if [[ $# -eq 9 && "$1 $2 $4 $5 $6 $8" == "secrets set --silent --no-interactive -p -c" ]]; then
  [[ "$7/$9" == "soleur-ssh-bridge/prd" ]] || no "$@"
  [[ ! -f "$D/setfail.$7.$9.$3" ]] || exit 1
  mkdir -p "$D/store"
  printf '%s' "$v" > "$(store_key "$7" "$9" "$3")"
  printf '%s %s %s\n' "$7" "$9" "$3" >> "$D/dp-writes.log"
  exit 0
fi
if [[ $# -eq 8 && "$1 $2 $4 $6 $8" == "secrets delete -p -c --yes" ]]; then
  [[ "$5/$7" == "soleur/prd_terraform" ]] || no "$@"
  rm -f -- "$(store_key "$5" "$7" "$3")"
  printf '%s %s %s\n' "$5" "$7" "$3" >> "$D/dp-deletes.log"
  exit 0
fi
if [[ $# -eq 7 && "$1 $2 $3 $5 $7" == "configs tokens -p -c --json" ]]; then
  [[ "$4/$6" == "soleur-ssh-bridge/prd" ]] || no "$@"
  if [[ ! -s "$D/tokens-$4" ]]; then echo '[]'; exit 0; fi
  awk -F'|' 'BEGIN{printf "["} {printf "%s{\"slug\":\"%s\",\"name\":\"%s\"}", (NR>1?",":""), $1, $2} END{print "]"}' "$D/tokens-$4"
  exit 0
fi
if [[ $# -eq 11 && "$1 $2 $3 $5 $7 $9 ${10} ${11}" == "configs tokens create -p -c --access read --plain" ]]; then
  [[ "$6/$8" == "soleur-ssh-bridge/prd" ]] || no "$@"
  n=$(( $(cat "$D/tok-seq" 2>/dev/null || echo 0) + 1 ))
  printf '%s' "$n" > "$D/tok-seq"
  printf 'slug-%s|%s\n' "$n" "$4" >> "$D/tokens-$6"
  printf 'create slug-%s\n' "$n" >> "$D/events.log"
  printf '%s-%s\n' "${S_MINTED_TOK}" "$n"
  exit 0
fi
# Strict: doppler configs tokens revoke does NOT accept --yes (only <slug> -p <p> -c <c>)
if [[ $# -eq 8 && "$1 $2 $3 $5 $7" == "configs tokens revoke -p -c" ]]; then
  [[ "$6/$8" == "soleur-ssh-bridge/prd" ]] || no "$@"
  [[ ! -f "$D/revoke-fail" ]] || exit 1
  if [[ -f "$D/tokens-$6" ]]; then
    grep -v "^${4}|" "$D/tokens-$6" > "$D/tokens-$6.tmp" || true
    mv "$D/tokens-$6.tmp" "$D/tokens-$6"
  fi
  printf 'revoke %s\n' "$4" >> "$D/events.log"
  exit 0
fi
no "$@"
STUB

cat > "$SBX/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
D="${STUB_DIR:?}" JQ="${STUB_JQ:?}" v=""
if [[ " $* " == *" secret set "* ]]; then v="$(cat)"; fi
no() { printf 'gh-refused %s\n' "$*" >> "$D/refused.log"; exit 64; }
printf 'gh %s\n' "$*" >> "$D/argv.log"
if [[ "${1:-}" == "api" ]]; then
  [[ $# -ge 2 ]] || no "$@"
  path="$2"; jqf=""; shift 2
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --jq) [[ $# -ge 2 ]] || no "api $path"; jqf="$2"; shift 2 ;;
      --paginate) shift ;;
      *) no "api $path $1" ;;
    esac
  done
  body=""
  case "$path" in
    repos/*/environments/*/secrets)
      envn="${path#*environments/}"; envn="${envn%%/*}"
      [[ ! -f "$D/gh-api-fail.${envn}" ]] || exit 1
      f="$D/gh-env-${envn}"
      if [[ -f "$f" ]]; then
        body="$(awk 'BEGIN{printf "{\"secrets\":["} {printf "%s{\"name\":\"%s\"}", (NR>1?",":""), $1} END{print "]}"}' "$f")"
      else
        body='{"secrets":[]}'
      fi ;;
    repos/*/environments/*/deployment-branch-policies)
      body="$(cat "$D/gh-policies.json" 2>/dev/null || echo '{"total_count":1,"branch_policies":[{"name":"main","type":"branch"}]}')" ;;
    repos/*/environments/*)
      body="$(cat "$D/gh-env.json" 2>/dev/null || echo '{"deployment_branch_policy":{"custom_branch_policies":true,"protected_branches":false}}')" ;;
    *) no "api $path" ;;
  esac
  if [[ -n "$jqf" ]]; then
    printf '%s' "$body" | "$JQ" -r "$jqf"
  else
    printf '%s\n' "$body"
  fi
  exit 0
fi
if [[ $# -eq 7 && "$1 $2 $4 $6" == "secret set --repo --env" ]]; then
  name="$3"; env="$7"
  case "$env" in ssh-bridge|infra-privileged|web-platform-infra-apply|workspaces-luks-cutover) ;; *) no "$@" ;; esac
  [[ ! -f "$D/gh-fail-env.${env}" ]] || exit 1
  printf '%s\n' "$name" >> "$D/gh-env-${env}"
  printf '%s' "$v" > "$D/gh-val-${env}-${name}"
  printf '%s %s\n' "$env" "$name" >> "$D/gh-writes.log"
  printf 'gh-set %s\n' "$env" >> "$D/events.log"
  exit 0
fi
if [[ "${1:-} ${2:-}" == "run list" ]]; then
  [[ " $* " == *" --event push "* && " $* " == *" --workflow apply-web-platform-infra.yml "* ]] || no "$@"
  if [[ -f "$D/prc-no-run" ]]; then exit 0; fi
  printf '999001\n'
  exit 0
fi
if [[ $# -eq 7 && "$1 $2 $4 $6 $7" == "run view --repo --json conclusion,jobs" ]]; then
  if [[ -f "$D/prc-jobs.json" ]]; then
    cat "$D/prc-jobs.json"
  else
    cat <<'JSON'
{"conclusion":"success","jobs":[{"name":"apply","conclusion":"success","steps":[{"name":"CF Tunnel SSH bridge (gated)","conclusion":"success"},{"name":"Terraform apply (SSH-provisioned resources, over the bridge)","conclusion":"success"},{"name":"Notify ops — SSH stage skipped, nothing delivered (#7539)","conclusion":"skipped"}]}]}
JSON
  fi
  exit 0
fi
no "$@"
STUB

cat > "$SBX/bin/mock-ssh-probe" <<'STUB'
#!/usr/bin/env bash
set -uo pipefail
D="${STUB_DIR:?}"
host="$1"
key_file="$2"
printf 'probe %s %s\n' "$host" "$key_file" >> "$D/probes.log"
mode="$(cat "$D/probe-mode.${host}" 2>/dev/null || echo accept)"
case "$mode" in
  accept) exit 0 ;;
  reject) printf 'root@%s: Permission denied (publickey).\n' "$host" >&2; exit 255 ;;
  network) printf 'ssh: connect to host %s port 22: Connection timed out\n' "$host" >&2; exit 255 ;;
  *) exit 1 ;;
esac
STUB

chmod +x "$SBX/bin/"*

mint_receipt() { # <xdg_state_home> <stage> <argv...> -> prints nonce
  (
    set -euo pipefail
    export XDG_STATE_HOME="$1"
    shift
    local stage="$1"
    shift
    # shellcheck source=/dev/null
    source "$LIB"
    local real digest nonce
    real="$(soleur_approval_realpath "$SUT")"
    digest="$(soleur_approval_binding_digest "$real" "$stage" "$@")"
    nonce="$(soleur_approval_mint "$digest" "test-session")"
    printf '%s' "$nonce"
  )
}

CASE_N=0
new_case() {
  CASE_N=$((CASE_N + 1))
  D="$SBX/runs/${CASE_N}-${1//[^A-Za-z0-9_-]/_}"
  assert_fixture_dir "$D"
  mkdir -p "$D/store" "$D/state" "$D/xdg" || exit 2
  : > "$D/argv.log"; : > "$D/dp-writes.log"; : > "$D/dp-deletes.log"
  : > "$D/gh-writes.log"; : > "$D/probes.log"; : > "$D/events.log"; : > "$D/refused.log"; : > "$D/out"
  : > "$D/project-soleur"
  : > "$D/project-soleur-ssh-bridge"
  printf '%s\n' "$S_OLD_KEY" > "$D/store/soleur__prd_terraform__DEPLOY_SSH_PRIVATE_KEY"
  printf '%s' "$S_ACCESS_ID" > "$D/store/soleur__prd_terraform__CI_SSH_ACCESS_TOKEN_ID"
  printf '%s' "$S_ACCESS_SECRET" > "$D/store/soleur__prd_terraform__CI_SSH_ACCESS_TOKEN_SECRET"
}

run_boot() {
  local nonce="${BOOT_NONCE:-}"
  local rc=0
  if [[ -n "$nonce" ]]; then
    env PATH="$SBX/bin:$PATH" STUB_DIR="$D" STUB_JQ="$REAL_JQ" S_MINTED_TOK="$S_MINTED_TOK" \
      SOLEUR_OP_LIB="$LIB" XDG_STATE_HOME="$D/xdg" G1B_STATE_DIR="${BOOT_STATE_DIR:-$D/state}" \
      G1B_CI_SSH_TF="${BOOT_TF:-$D/ci-ssh-key.tf}" G1B_SSH_PROBE_CMD="$SBX/bin/mock-ssh-probe" \
      SOLEUR_APPROVAL_NONCE="$nonce" \
      bash "$SUT" "$@" > "$D/out" 2>&1 || rc=$?
  else
    env -u SOLEUR_APPROVAL_NONCE PATH="$SBX/bin:$PATH" STUB_DIR="$D" STUB_JQ="$REAL_JQ" S_MINTED_TOK="$S_MINTED_TOK" \
      SOLEUR_OP_LIB="$LIB" XDG_STATE_HOME="$D/xdg" G1B_STATE_DIR="${BOOT_STATE_DIR:-$D/state}" \
      G1B_CI_SSH_TF="${BOOT_TF:-$D/ci-ssh-key.tf}" G1B_SSH_PROBE_CMD="$SBX/bin/mock-ssh-probe" \
      bash "$SUT" "$@" > "$D/out" 2>&1 || rc=$?
  fi
  RC="$rc"
}

plan_digest_from_out() {
  sed -n 's/^SOLEUR_BOOTSTRAP_PLAN stage=[^ ]* operations=[0-9]* digest=\([0-9a-f]*\)$/\1/p' "$D/out"
}

apply_stage_approved() { # <stage> [extra args...]
  local stage="$1"; shift
  BOOT_NONCE="" run_boot --stage "$stage" "$@"
  local dig
  dig="$(plan_digest_from_out)"
  [[ -n "$dig" ]] || return 1
  local nonce
  nonce="$(mint_receipt "$D/xdg" "$stage" --stage "$stage" --apply --plan-digest "$dig" "$@")"
  BOOT_NONCE="$nonce" run_boot --stage "$stage" --apply --plan-digest "$dig" "$@"
}

printf '\n[static & guards]\n'
new_case list
BOOT_NONCE="" run_boot --list
r=1
if [[ "$RC" -eq 0 ]] && [[ "$(grep -c '^SOLEUR_BOOTSTRAP_STAGE_DECL ' "$D/out")" -eq 5 ]] \
   && grep -qF 'stage=seed class=write' "$D/out" \
   && grep -qF 'stage=mint-ssh-key class=write' "$D/out" \
   && grep -qF 'stage=promote-ssh-key class=write' "$D/out" \
   && grep -qF 'stage=delete-tier-a class=write' "$D/out" \
   && grep -qF 'stage=verify-old-rejected class=write' "$D/out" \
   && [[ ! -s "$D/argv.log" ]]; then r=0; fi
check "$r" "--list declares all 5 write stages with zero vendor calls"

new_case tmpfs-refused
BOOT_STATE_DIR="/tmp/g1b-should-refuse" BOOT_NONCE="" run_boot --stage mint-ssh-key
r=1; [[ "$RC" -eq 64 ]] && grep -qF 'reason=tmpfs-refused' "$D/out" && r=0
check "$r" "G1B_STATE_DIR under /tmp is refused (exit 64)"
BOOT_STATE_DIR="/private/tmp/g1b-macos-refuse" BOOT_NONCE="" run_boot --stage mint-ssh-key
r=1; [[ "$RC" -eq 64 ]] && grep -qF 'reason=tmpfs-refused' "$D/out" && r=0
check "$r" "G1B_STATE_DIR under /private/tmp is refused (exit 64)"
unset BOOT_STATE_DIR

new_case xtrace-refused
rc=0; env PATH="$SBX/bin:$PATH" bash -x "$SUT" --list > "$D/out" 2>&1 || rc=$?
r=1; [[ "$rc" -eq 78 ]] && [[ ! -s "$D/argv.log" ]] && r=0
check "$r" "xtrace (-x) refuses with exit 78 before any call"

printf '\n[stage: seed]\n'
new_case seed-bad-policy
printf '{"total_count":1,"branch_policies":[{"name":"dev","type":"branch"}]}\n' > "$D/gh-policies.json"
BOOT_NONCE="" run_boot --stage seed
r=1; [[ "$RC" -ne 0 ]] && grep -qF 'SOLEUR_BOOTSTRAP_PRECONDITION_FAILED stage=seed' "$D/out" && r=0
check "$r" "seed refuses when ssh-bridge branch policy is not main-only"

new_case seed-gh-api-fail-closed
: > "$D/gh-api-fail.infra-privileged"
BOOT_NONCE="" run_boot --stage seed
r=1; [[ "$RC" -ne 0 ]] && grep -qF 'SOLEUR_BOOTSTRAP_PRECONDITION_FAILED stage=seed' "$D/out" && [[ ! -s "$D/events.log" ]] && r=0
check "$r" "seed fails closed on transient gh api error without planning or revoking tokens"

new_case seed-no-receipt
BOOT_NONCE="" run_boot --stage seed
dig="$(plan_digest_from_out)"
r=1; [[ "$RC" -eq 0 && -n "$dig" && ! -s "$D/dp-writes.log" && ! -s "$D/gh-writes.log" ]] && r=0
check "$r" "seed plan emits digest with zero writes"
BOOT_NONCE="" run_boot --stage seed --apply --plan-digest "$dig"
r=1; [[ "$RC" -eq 75 ]] && grep -qF 'SOLEUR_BOOTSTRAP_APPROVAL_REQUIRED stage=seed' "$D/out" && [[ ! -s "$D/dp-writes.log" ]] && r=0
check "$r" "seed --apply without approval receipt exits 75 with zero writes"

new_case seed-happy
apply_stage_approved seed
r=1
if [[ "$RC" -eq 0 ]] \
   && cmp -s "$D/store/soleur__prd_terraform__DEPLOY_SSH_PRIVATE_KEY" "$D/store/soleur-ssh-bridge__prd__DEPLOY_SSH_PRIVATE_KEY" \
   && [[ "$(cat "$D/store/soleur-ssh-bridge__prd__CI_SSH_ACCESS_TOKEN_ID")" == "$S_ACCESS_ID" ]] \
   && [[ "$(cat "$D/store/soleur-ssh-bridge__prd__CI_SSH_ACCESS_TOKEN_SECRET")" == "$S_ACCESS_SECRET" ]] \
   && [[ "$(cat "$D/tok-seq")" == "1" ]] \
   && [[ "$(grep -c . "$D/gh-writes.log")" -eq 4 ]] \
   && [[ ! -e "$D/state/ssh-bridge-read.token" ]]; then r=0; fi
check "$r" "seed copies all 3 secrets byte-exact (incl. trailing newline), mints 1 token, sets all 4 Tier-B envs, shreds cached token"

BOOT_NONCE="" run_boot --stage seed
r=1; [[ "$RC" -eq 0 ]] && grep -qF 'SOLEUR_BOOTSTRAP_PLAN stage=seed operations=0' "$D/out" && grep -qF 'SOLEUR_BOOTSTRAP_STAGE_OK stage=seed changed=0' "$D/out" && r=0
check "$r" "seed is idempotent (0 ops on re-run)"

new_case seed-rotate-token-order
apply_stage_approved seed
: > "$D/events.log"
apply_stage_approved seed --rotate-token
r=1
if [[ "$RC" -eq 0 && "$(cat "$D/tok-seq")" == "2" ]] \
   && [[ "$(head -n 1 "$D/events.log")" == "create slug-2" ]] \
   && [[ "$(tail -n 1 "$D/events.log")" == "revoke slug-1" ]] \
   && [[ "$(grep -c '^gh-set ' "$D/events.log")" -eq 4 ]]; then r=0; fi
check "$r" "seed --rotate-token mints new token, updates all 4 envs FIRST, then revokes prior slug without --yes"

new_case seed-partial-gh-retry
: > "$D/gh-fail-env.web-platform-infra-apply"
apply_stage_approved seed
r=1; [[ "$RC" -ne 0 && "$(cat "$D/tok-seq")" == "1" && -s "$D/state/ssh-bridge-read.token" && "$(stat -c '%a' "$D/state/ssh-bridge-read.token")" == "600" && "$(grep -c . "$D/gh-writes.log")" -eq 2 ]] && r=0
check "$r" "partial gh secret set failure preserves 0600 cached token after 2 envs"
rm -f "$D/gh-fail-env.web-platform-infra-apply"
apply_stage_approved seed
r=1; [[ "$RC" -eq 0 && "$(cat "$D/tok-seq")" == "1" && "$(grep -c . "$D/gh-writes.log")" -eq 4 && ! -e "$D/state/ssh-bridge-read.token" ]] && r=0
check "$r" "retry after partial gh secret set completes remaining 2 envs WITHOUT minting a duplicate token"

printf '\n[stage: mint-ssh-key]\n'
new_case mint-key
apply_stage_approved mint-ssh-key
pub_out="$(sed -n 's/^mint_ssh_key_public=//p' "$D/out")"
r=1
if [[ "$RC" -eq 0 && -f "$D/state/new_priv" && -f "$D/state/new_pub" ]] \
   && [[ "$(stat -c '%a' "$D/state/new_priv")" == "600" ]] \
   && [[ "$(stat -c '%a' "$D/state")" == "700" ]] \
   && [[ "$pub_out" == ssh-ed25519\ * ]] \
   && [[ "$(ssh-keygen -y -f "$D/state/new_priv" | awk '{print $1 " " $2}')" == "$pub_out" ]]; then r=0; fi
check "$r" "mint-ssh-key creates 0700 state dir, 0600 ED25519 key, and prints matching public key"
BOOT_NONCE="" run_boot --stage mint-ssh-key
r=1; [[ "$RC" -eq 0 ]] && grep -qF 'SOLEUR_BOOTSTRAP_STAGE_OK stage=mint-ssh-key changed=0' "$D/out" && r=0
check "$r" "mint-ssh-key is idempotent when matching keypair already exists"
printf 'locals {\n  ci_ssh_public_keys = ["ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOldKey", "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIWrongKey"]\n}\n' > "$D/ci-ssh-key.tf"
BOOT_NONCE="" run_boot --stage mint-ssh-key
r=1; [[ "$RC" -ne 0 ]] && grep -qF 'SOLEUR_BOOTSTRAP_PRECONDITION_FAILED stage=mint-ssh-key' "$D/out" && r=0
check "$r" "mint-ssh-key detects mismatch against local.ci_ssh_public_keys[1]"

printf '\n[stage: promote-ssh-key]\n'
new_case promote-missing-new
printf '%s\n' "$S_OLD_KEY" > "$D/store/soleur-ssh-bridge__prd__DEPLOY_SSH_PRIVATE_KEY"
BOOT_NONCE="" run_boot --stage promote-ssh-key
r=1; [[ "$RC" -ne 0 ]] && grep -qF 'SOLEUR_BOOTSTRAP_PRECONDITION_FAILED stage=promote-ssh-key' "$D/out" && r=0
check "$r" "promote-ssh-key refuses when local new_priv is missing"

new_case promote-vacuous-self
apply_stage_approved mint-ssh-key
cp "$D/state/new_priv" "$D/store/soleur-ssh-bridge__prd__DEPLOY_SSH_PRIVATE_KEY"
BOOT_NONCE="" run_boot --stage promote-ssh-key
r=1; [[ "$RC" -ne 0 ]] && grep -qF 'SOLEUR_BOOTSTRAP_PRECONDITION_FAILED stage=promote-ssh-key' "$D/out" && grep -qF 'vacuous self-promotion' "$D/out" && r=0
check "$r" "promote-ssh-key refuses vacuous self-promotion when new_priv equals current Doppler key"

new_case promote-stage2-skipped
printf '%s\n' "$S_OLD_KEY" > "$D/store/soleur-ssh-bridge__prd__DEPLOY_SSH_PRIVATE_KEY"
apply_stage_approved mint-ssh-key
cat > "$D/prc-jobs.json" <<'JSON'
{"conclusion":"success","jobs":[{"name":"apply","conclusion":"success","steps":[{"name":"CF Tunnel SSH bridge (gated)","conclusion":"skipped"},{"name":"Terraform apply (SSH-provisioned resources, over the bridge)","conclusion":"skipped"},{"name":"Notify ops — SSH stage skipped, nothing delivered (#7539)","conclusion":"success"}]}]}
JSON
BOOT_NONCE="" run_boot --stage promote-ssh-key
r=1; [[ "$RC" -ne 0 ]] && grep -qF 'SOLEUR_BOOTSTRAP_PRECONDITION_FAILED stage=promote-ssh-key' "$D/out" && r=0
check "$r" "promote-ssh-key refuses when PR-C Stage 2 steps were skipped"

new_case promote-probe-fail-web2
printf '%s\n' "$S_OLD_KEY" > "$D/store/soleur-ssh-bridge__prd__DEPLOY_SSH_PRIVATE_KEY"
apply_stage_approved mint-ssh-key
printf 'accept\n' > "$D/probe-mode.web-1"
printf 'reject\n' > "$D/probe-mode.web-2"
apply_stage_approved promote-ssh-key
r=1; [[ "$RC" -ne 0 && "$(cat "$D/store/soleur-ssh-bridge__prd__DEPLOY_SSH_PRIVATE_KEY")" == "$S_OLD_KEY" && -f "$D/state/new_priv" ]] && r=0
check "$r" "promote-ssh-key refuses Doppler write and keeps new_priv if web-2 rejects new_priv"

new_case promote-happy
printf '%s\n' "$S_OLD_KEY" > "$D/store/soleur-ssh-bridge__prd__DEPLOY_SSH_PRIVATE_KEY"
apply_stage_approved mint-ssh-key
cp "$D/state/new_priv" "$D/expected_new_priv"
printf 'accept\n' > "$D/probe-mode.web-1"
printf 'accept\n' > "$D/probe-mode.web-2"
apply_stage_approved promote-ssh-key
r=1
if [[ "$RC" -eq 0 ]] \
   && cmp -s "$D/expected_new_priv" "$D/store/soleur-ssh-bridge__prd__DEPLOY_SSH_PRIVATE_KEY" \
   && [[ ! -e "$D/state/new_priv" ]] \
   && [[ -f "$D/state/old_priv" && -f "$D/state/old_priv.sha256" ]] \
   && [[ "$(stat -c '%a' "$D/state/old_priv")" == "600" ]] \
   && [[ "$(sha256sum "$D/state/old_priv" | cut -d' ' -f1)" == "$(cat "$D/state/old_priv.sha256")" ]]; then r=0; fi
check "$r" "promote-ssh-key retains 0600 old_priv + sha256, probes web-1 & web-2, writes byte-exact key to Doppler, and shreds new_priv"

printf '\n[stage: delete-tier-a]\n'
new_case delete-missing-tier-b
BOOT_NONCE="" run_boot --stage delete-tier-a
r=1; [[ "$RC" -ne 0 ]] && grep -qF 'SOLEUR_BOOTSTRAP_PRECONDITION_FAILED stage=delete-tier-a' "$D/out" && r=0
check "$r" "delete-tier-a refuses when soleur-ssh-bridge/prd is missing SSH trio secrets"

new_case delete-happy
printf '%s\n' "$S_OLD_KEY" > "$D/store/soleur-ssh-bridge__prd__DEPLOY_SSH_PRIVATE_KEY"
printf '%s' "$S_ACCESS_ID" > "$D/store/soleur-ssh-bridge__prd__CI_SSH_ACCESS_TOKEN_ID"
printf '%s' "$S_ACCESS_SECRET" > "$D/store/soleur-ssh-bridge__prd__CI_SSH_ACCESS_TOKEN_SECRET"
apply_stage_approved delete-tier-a
r=1
if [[ "$RC" -eq 0 ]] \
   && [[ ! -e "$D/store/soleur__prd_terraform__DEPLOY_SSH_PRIVATE_KEY" ]] \
   && [[ ! -e "$D/store/soleur__prd_terraform__CI_SSH_ACCESS_TOKEN_ID" ]] \
   && [[ ! -e "$D/store/soleur__prd_terraform__CI_SSH_ACCESS_TOKEN_SECRET" ]] \
   && grep -qF 'delete_tier_a verify=absent remaining=0' "$D/out"; then r=0; fi
check "$r" "delete-tier-a deletes all 3 SSH trio secrets from soleur/prd_terraform and verifies 0 remain"
BOOT_NONCE="" run_boot --stage delete-tier-a
r=1; [[ "$RC" -eq 0 ]] && grep -qF 'SOLEUR_BOOTSTRAP_STAGE_OK stage=delete-tier-a changed=0' "$D/out" && r=0
check "$r" "delete-tier-a is idempotent (0 ops on re-run)"

printf '\n[stage: verify-old-rejected]\n'
new_case verify-bad-fingerprint
printf '%s\n' "$S_OLD_KEY" > "$D/state/old_priv"
printf '0000000000000000000000000000000000000000000000000000000000000000\n' > "$D/state/old_priv.sha256"
BOOT_NONCE="" run_boot --stage verify-old-rejected
r=1; [[ "$RC" -ne 0 ]] && grep -qF 'SOLEUR_BOOTSTRAP_PRECONDITION_FAILED stage=verify-old-rejected' "$D/out" && [[ -f "$D/state/old_priv" ]] && r=0
check "$r" "verify-old-rejected refuses on retained old_priv fingerprint mismatch without shredding"

new_case verify-unexpected-accept
printf '%s\n' "$S_OLD_KEY" > "$D/state/old_priv"
sha256sum "$D/state/old_priv" | cut -d' ' -f1 > "$D/state/old_priv.sha256"
printf 'reject\n' > "$D/probe-mode.web-1"
printf 'accept\n' > "$D/probe-mode.web-2"
apply_stage_approved verify-old-rejected
r=1; [[ "$RC" -ne 0 && -f "$D/state/old_priv" ]] && grep -qF 'result=unexpected-accept' "$D/out" && r=0
check "$r" "verify-old-rejected refuses to shred when web-2 still accepts old_priv"

new_case verify-inconclusive-network
printf '%s\n' "$S_OLD_KEY" > "$D/state/old_priv"
sha256sum "$D/state/old_priv" | cut -d' ' -f1 > "$D/state/old_priv.sha256"
printf 'reject\n' > "$D/probe-mode.web-1"
printf 'network\n' > "$D/probe-mode.web-2"
apply_stage_approved verify-old-rejected
r=1; [[ "$RC" -ne 0 && -f "$D/state/old_priv" ]] && grep -qF 'result=inconclusive' "$D/out" && r=0
check "$r" "verify-old-rejected refuses to shred on network error (requires Permission denied (publickey))"

new_case verify-happy
printf '%s\n' "$S_OLD_KEY" > "$D/state/old_priv"
sha256sum "$D/state/old_priv" | cut -d' ' -f1 > "$D/state/old_priv.sha256"
printf 'reject\n' > "$D/probe-mode.web-1"
printf 'reject\n' > "$D/probe-mode.web-2"
apply_stage_approved verify-old-rejected
r=1; [[ "$RC" -eq 0 && ! -e "$D/state/old_priv" && ! -e "$D/state/old_priv.sha256" ]] && grep -qF 'verify_old_rejected status=ok shredded=true' "$D/out" && r=0
check "$r" "verify-old-rejected verifies Permission denied (publickey) on web-1 & web-2 then shreds old_priv"

printf '\n[no secret or digest leaked]\n'
S_OLD_KEY_SHA="$(printf '%s\n' "$S_OLD_KEY" | sha256sum | cut -d' ' -f1)"
S_ACCESS_ID_SHA="$(printf '%s' "$S_ACCESS_ID" | sha256sum | cut -d' ' -f1)"
S_ACCESS_SECRET_SHA="$(printf '%s' "$S_ACCESS_SECRET" | sha256sum | cut -d' ' -f1)"
scan_leaks() {
  local base="$1" d v out=""
  for d in "$base"/*/; do
    for v in "$S_OLD_KEY" "$S_ACCESS_ID" "$S_ACCESS_SECRET" "$S_MINTED_TOK" "$S_OLD_KEY_SHA" "$S_ACCESS_ID_SHA" "$S_ACCESS_SECRET_SHA" "BEGIN OPENSSH PRIVATE KEY"; do
      if grep -qF -- "$v" "$d/out" "$d/argv.log" 2>/dev/null; then
        out+=" ${d%/}"
        break
      fi
    done
  done
  printf '%s' "$out"
}
scan_refused() {
  local base="$1" d out=""
  for d in "$base"/*/; do
    if [[ -s "$d/refused.log" ]]; then out+=" ${d%/}"; fi
  done
  printf '%s' "$out"
}

# Positive controls: planted secret leak and unmodeled doppler --yes flag are caught.
mkdir -p "$SBX/ctl/leak" "$SBX/ctl/refused"
printf 'leaked %s\n' "$S_OLD_KEY_SHA" > "$SBX/ctl/leak/out"
: > "$SBX/ctl/leak/argv.log"
rc=0
env STUB_DIR="$SBX/ctl/refused" STUB_JQ="$REAL_JQ" "$SBX/bin/doppler" configs tokens revoke slug-1 -p soleur-ssh-bridge -c prd --yes >/dev/null 2>&1 || rc=$?
D=""
r=1; [[ "$rc" -eq 64 && -n "$(scan_leaks "$SBX/ctl")" && -n "$(scan_refused "$SBX/ctl")" ]] && r=0
check "$r" "positive controls: planted digest leak and disallowed --yes on configs tokens revoke are caught"

leaks="$(scan_leaks "$SBX/runs")"
r=1; [[ -z "$leaks" ]] && r=0
check "$r" "zero secret values or secret SHA-256 digests in any run output or argv log${leaks:+ (leaked:$leaks)}"

refused="$(scan_refused "$SBX/runs")"
r=1; [[ -z "$refused" ]] && r=0
check "$r" "zero unmodeled stub calls across all runs${refused:+ (refused:$refused)}"

printf '\ng1b-ssh-trio-bootstrap: %d passed, %d failed\n' "$PASS" "$FAIL"
MIN_CASES=31
if [[ "$((PASS + FAIL))" -lt "$MIN_CASES" ]]; then
  printf '[VACUITY] only %d cases ran, floor %d\n' "$((PASS + FAIL))" "$MIN_CASES" >&2
  exit 1
fi
[[ "$FAIL" -eq 0 ]] || exit 1
