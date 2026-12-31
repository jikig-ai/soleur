#!/usr/bin/env bash
# Behavioral suite for scripts/lib/doppler-read.sh (#9294 PR-B review).
#
# Pins three security-critical environment contracts with a fake doppler/terraform pair:
# xtrace refuses before any read; tfapply drops inherited TF_VAR_* before the nested
# loaders while keeping its explicit AWS/domain pins; generic run does not pass blanket
# --preserve-env, so a same-named canonical Doppler value beats a stale caller value.
# The tf mode intentionally remains caller-preserving for key-rotate's TF_VAR shadow.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SUT="$REPO_ROOT/scripts/lib/doppler-read.sh"
cd "$REPO_ROOT" || { echo "FATAL: cannot cd to repo root" >&2; exit 2; }

PASS=0; FAIL=0
pass() { PASS=$((PASS + 1)); printf '  PASS: %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf '  FAIL: %s\n' "$1" >&2; }
pass "instrument self-test (pass)"
fail "instrument self-test (fail) — EXPECTED, subtracted below"
if [[ "$PASS" -ne 1 || "$FAIL" -ne 1 ]]; then
  printf '[FATAL] INSTRUMENT BROKEN: self-test left PASS=%d FAIL=%d, expected 1/1.\n' "$PASS" "$FAIL" >&2
  exit 2
fi
FAIL=$((FAIL - 1))

TMPD="$(mktemp -d -t doppler-read-test.XXXXXXXX)" || { echo "FATAL: mktemp failed" >&2; exit 2; }
cleanup() { rm -rf "$TMPD"; }
trap cleanup EXIT

# Canonical assert_fixture_dir — byte-identical copy (fixture-scan.py requires the verbatim body).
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
assert_fixture_dir "$TMPD"
BIN="$TMPD/bin"
mkdir -p "$BIN" || { echo "FATAL: mkdir shim bin" >&2; exit 2; }

cat > "$BIN/doppler" <<'SHIM'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$DOPPLER_LOG"
if [[ "$*" == "secrets --only-names --json -p soleur-r2-account-tokens -c prd" ]]; then
  if [[ -n "${R2_NAMES_FAIL-}" ]]; then
    printf 'Doppler Error: synthetic listing failure\n' >&2
    exit 1
  fi
  printf '%s\n' "${R2_NAMES_JSON-}"
  exit 0
fi
if [[ "${1-}" == "secrets" && "${2-}" == "get" ]]; then
  case "${3-}" in
    TF_STATE_AWS_ACCESS_KEY_ID) printf 'synthetic-aws-id\n' ;;
    TF_STATE_AWS_SECRET_ACCESS_KEY) printf 'synthetic-aws-secret\n' ;;
    *) printf 'synthetic-value\n' ;;
  esac
  exit 0
fi
if [[ "${1-}" == "run" ]]; then
  preserve=0
  transformer=""
  proj=""
  cfg=""
  shift
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --) shift; break ;;
      --preserve-env) preserve=1; shift ;;
      --name-transformer) transformer="${2-}"; shift 2 ;;
      -p) proj="${2-}"; shift 2 ;;
      -c) cfg="${2-}"; shift 2 ;;
      *) shift ;;
    esac
  done
  if [[ "$preserve" == 0 ]]; then
    if [[ "$proj" == "soleur" && "$cfg" == "prd_terraform" && "$transformer" != "tf-var" ]]; then
      AWS_ACCESS_KEY_ID="stale-doppler-aws-id" DATABASE_URL="postgres://canonical.example/db" exec "$@"
    fi
    DATABASE_URL="postgres://canonical.example/db" exec "$@"
  fi
  if [[ "$proj" == "soleur" && "$cfg" == "prd_terraform" && "$transformer" != "tf-var" ]]; then
    AWS_ACCESS_KEY_ID="${AWS_ACCESS_KEY_ID:-stale-doppler-aws-id}" exec "$@"
  fi
  exec "$@"
fi
exit 64
SHIM
cat > "$BIN/terraform" <<'SHIM'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TERRAFORM_LOG"
{
  if [[ -z "${TF_VAR_hcloud_token+x}" && -z "${TF_VAR_cloudflare_api_token+x}" ]]; then echo stale_tfvars=absent; else echo stale_tfvars=present; fi
  if [[ "${TF_VAR_app_domain_base-}" == "soleur.ai" ]]; then echo domain_pin=ok; else echo domain_pin=bad; fi
  if [[ "${AWS_ACCESS_KEY_ID-}" == "synthetic-aws-id" && "${AWS_SECRET_ACCESS_KEY-}" == "synthetic-aws-secret" ]]; then echo aws_pair=ok; else echo aws_pair=bad; fi
  if [[ "${TF_VAR_egress_audit_ingest_token_previous-}" == "caller-shadow" ]]; then echo tf_shadow=preserved; else echo tf_shadow=absent; fi
} > "$TERRAFORM_ENV"
exit 0
SHIM
cat > "$BIN/capture-env" <<'SHIM'
#!/usr/bin/env bash
env > "$RUN_CAPTURE"
SHIM
chmod +x "$BIN/doppler" "$BIN/terraform" "$BIN/capture-env"

# The R2 project's names list as `doppler secrets --only-names --json` returns it (an object keyed
# by name, values empty, DOPPLER_* metadata included). Default: exactly the two tokens.
R2_EXACT='{"CF_API_TOKEN_R2":"","CF_API_TOKEN_R2_SOLEUR":"","DOPPLER_CONFIG":"","DOPPLER_ENVIRONMENT":"","DOPPLER_PROJECT":""}'
export R2_NAMES_JSON="$R2_EXACT"
export DOPPLER_LOG="$TMPD/doppler.log" TERRAFORM_LOG="$TMPD/terraform.log" TERRAFORM_ENV="$TMPD/terraform.env" RUN_CAPTURE="$TMPD/run.env"
export PATH="$BIN:$PATH"

# XTRACE: refusal happens before the first doppler read, so no synthetic value can be traced.
: > "$DOPPLER_LOG"
out="$TMPD/x.out"; err="$TMPD/x.err"
rc=0; bash -x "$SUT" get soleur prd SYNTHETIC_NAME >"$out" 2>"$err" || rc=$?
if [[ "$rc" == 78 && ! -s "$DOPPLER_LOG" && "$(cat "$err" 2>/dev/null)" == *"refusing to run under xtrace"* ]]; then
  pass "xtrace refusal exits 78 before any doppler read"
else
  fail "xtrace refusal exits 78 before any doppler read" "rc=$rc log=$(cat "$DOPPLER_LOG" 2>/dev/null) err=$(head -c 160 "$err")"
fi

# TFAPPLY: inherited TF_VAR_* are dropped before the nested loaders; explicit pins survive.
: > "$DOPPLER_LOG"; : > "$TERRAFORM_LOG"
rc=0
TF_VAR_hcloud_token=stale TF_VAR_cloudflare_api_token=stale \
  bash "$SUT" tfapply apply -input=false >"$TMPD/tfapply.out" 2>"$TMPD/tfapply.err" || rc=$?
envrows="$(cat "$TERRAFORM_ENV" 2>/dev/null)"
if [[ "$rc" == 0 && "$envrows" == *$'stale_tfvars=absent\n'* && "$envrows" == *domain_pin=ok* && "$envrows" == *aws_pair=ok* ]]; then
  pass "tfapply drops inherited TF_VAR_* and preserves explicit AWS/domain pins"
else
  fail "tfapply drops inherited TF_VAR_* and preserves explicit AWS/domain pins" "rc=$rc rows=$(tr '\n' ' ' <<<"$envrows") err=$(head -c 160 "$TMPD/tfapply.err")"
fi
if [[ "$(grep -c '^run --preserve-env -p soleur-r2-account-tokens -c prd --name-transformer tf-var -- doppler run --preserve-env -p soleur-infra-privileged -c prd --name-transformer tf-var -- doppler run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform apply -input=false$' "$DOPPLER_LOG" 2>/dev/null)" == 1 ]]; then
  pass "tfapply keeps preserve-env on exactly the nested loader chain, in layer order"
else
  # The exact line also fixes the LAYER ORDER (#13623-B): under --preserve-env the first layer to set a name wins, so the
  # isolated R2 project must be OUTERMOST, then soleur-infra-privileged, then soleur/prd_terraform.
  fail "tfapply keeps preserve-env on exactly the nested loader chain, in layer order (soleur-r2-account-tokens outermost, then soleur-infra-privileged, then soleur/prd_terraform)" "$(cat "$DOPPLER_LOG" 2>/dev/null)"
fi
# The exact R2 pair (plus DOPPLER_* metadata) proceeds, and the names check precedes the exec.
if [[ "$(head -1 "$DOPPLER_LOG" 2>/dev/null)" == "secrets --only-names --json -p soleur-r2-account-tokens -c prd" ]]; then
  pass "tfapply lists the R2 project's names (names only) before any read, and the exact pair proceeds"
else
  fail "tfapply lists the R2 project's names (names only) before any read, and the exact pair proceeds" "$(cat "$DOPPLER_LOG" 2>/dev/null)"
fi

# TFAPPLY R2 names gate (#13623-B review): a missing name would fall through to soleur-infra-privileged (a re-added copy wins) and
# an extra name would shadow the inner layers, both silently. Each refuses by name, before any value read or terraform run.
r2_refusal_row() {  # <label> <names-json> <expected listed names>
  : > "$DOPPLER_LOG"; : > "$TERRAFORM_LOG"
  local rc=0
  R2_NAMES_JSON="$2" bash "$SUT" tfapply apply -input=false >"$TMPD/r2.out" 2>"$TMPD/r2.err" || rc=$?
  local err; err="$(cat "$TMPD/r2.err" 2>/dev/null)"
  if [[ "$rc" == 1 && "$err" == *"tfapply refused (r2_names_mismatch)"* && "$err" == *"it holds: $3."* \
        && ! -s "$TERRAFORM_LOG" && "$(grep -c '^secrets get\|^run ' "$DOPPLER_LOG" 2>/dev/null)" == 0 ]]; then
    pass "tfapply refuses $1 before any value read or terraform run"
  else
    fail "tfapply refuses $1 before any value read or terraform run" "rc=$rc err=$(head -c 300 "$TMPD/r2.err") log=$(tr '\n' '|' < "$DOPPLER_LOG")"
  fi
}
r2_refusal_row "a third name in soleur-r2-account-tokens/prd" \
  '{"CF_API_TOKEN_R2":"","CF_API_TOKEN_R2_SOLEUR":"","HCLOUD_TOKEN":"","DOPPLER_PROJECT":""}' \
  "CF_API_TOKEN_R2,CF_API_TOKEN_R2_SOLEUR,HCLOUD_TOKEN"
r2_refusal_row "a name missing from soleur-r2-account-tokens/prd" \
  '{"CF_API_TOKEN_R2_SOLEUR":"","DOPPLER_CONFIG":""}' \
  "CF_API_TOKEN_R2_SOLEUR"
# Only the three exact metadata names are dropped, never the DOPPLER_ prefix: an extra Terraform provider token there would sit
# in the outermost --preserve-env layer and shadow the real one, and a stored DOPPLER_API_HOST would repoint the inner CLIs.
# The name is concatenated so this suite does not carry it as one literal.
_r2_dtf="DOPPLER_TOKEN""_TF"
r2_refusal_row "an extra $_r2_dtf in soleur-r2-account-tokens/prd" \
  '{"CF_API_TOKEN_R2":"","CF_API_TOKEN_R2_SOLEUR":"","'"$_r2_dtf"'":"","DOPPLER_CONFIG":"","DOPPLER_ENVIRONMENT":"","DOPPLER_PROJECT":""}' \
  "CF_API_TOKEN_R2,CF_API_TOKEN_R2_SOLEUR,$_r2_dtf"
r2_refusal_row "an extra DOPPLER_API_HOST in soleur-r2-account-tokens/prd" \
  '{"CF_API_TOKEN_R2":"","CF_API_TOKEN_R2_SOLEUR":"","DOPPLER_API_HOST":"","DOPPLER_PROJECT":""}' \
  "CF_API_TOKEN_R2,CF_API_TOKEN_R2_SOLEUR,DOPPLER_API_HOST"

# An unreadable listing (a failed `doppler secrets --only-names`, or a payload that is not an object) is r2_names_unreadable,
# names the command that shows Doppler's own reason, and stops before any value read or terraform run. Doppler's stderr is
# not echoed.
r2_unreadable_row() {  # <label> <env assignment for the stub>
  : > "$DOPPLER_LOG"; : > "$TERRAFORM_LOG"
  local rc=0
  env "$2" bash "$SUT" tfapply apply -input=false >"$TMPD/r2u.out" 2>"$TMPD/r2u.err" || rc=$?
  local err; err="$(cat "$TMPD/r2u.err" 2>/dev/null)"
  if [[ "$rc" == 1 && "$err" == *"tfapply refused (r2_names_unreadable)"* \
        && "$err" == *'Run `doppler secrets --only-names -p soleur-r2-account-tokens -c prd` to see Doppler'"'"'s reason'* \
        && "$err" != *"synthetic listing failure"* \
        && ! -s "$TERRAFORM_LOG" && "$(grep -c '^secrets get\|^run ' "$DOPPLER_LOG" 2>/dev/null)" == 0 ]]; then
    pass "tfapply refuses $1 as r2_names_unreadable with the remedy, before any value read or terraform run"
  else
    fail "tfapply refuses $1 as r2_names_unreadable with the remedy, before any value read or terraform run" "rc=$rc err=$(head -c 300 "$TMPD/r2u.err") log=$(tr '\n' '|' < "$DOPPLER_LOG")"
  fi
}
r2_unreadable_row "a failed names listing" R2_NAMES_FAIL=1
r2_unreadable_row "a names listing that is not a JSON object" 'R2_NAMES_JSON=["CF_API_TOKEN_R2","CF_API_TOKEN_R2_SOLEUR"]'

# TF: the read-only Terraform mode deliberately remains caller-preserving because key-rotate
# uses a TF_VAR shadow as part of its rotation contract, and CI callers supply Tier-B AWS_*
# state credentials in env before invoking mode tf (#14331 P2).
: > "$TERRAFORM_ENV"
rc=0
TF_VAR_egress_audit_ingest_token_previous=caller-shadow \
  bash "$SUT" tf plan -input=false >"$TMPD/tf.out" 2>"$TMPD/tf.err" || rc=$?
if [[ "$rc" == 0 && "$(cat "$TERRAFORM_ENV" 2>/dev/null)" == *tf_shadow=preserved* ]]; then
  pass "tf mode preserves the intentional caller TF_VAR shadow"
else
  fail "tf mode preserves the intentional caller TF_VAR shadow" "rc=$rc rows=$(cat "$TERRAFORM_ENV" 2>/dev/null) err=$(head -c 160 "$TMPD/tf.err")"
fi

: > "$TERRAFORM_ENV"; : > "$DOPPLER_LOG"
rc=0
AWS_ACCESS_KEY_ID="synthetic-aws-id" AWS_SECRET_ACCESS_KEY="synthetic-aws-secret" \
  bash "$SUT" tf plan -input=false >"$TMPD/tfaws.out" 2>"$TMPD/tfaws.err" || rc=$?
if [[ "$rc" == 0 && "$(cat "$TERRAFORM_ENV" 2>/dev/null)" == *aws_pair=ok* \
      && "$(grep -c '^secrets get' "$DOPPLER_LOG" 2>/dev/null)" == 0 \
      && "$(grep -c '^run --preserve-env -p soleur -c prd_terraform --name-transformer tf-var -- terraform plan -input=false$' "$DOPPLER_LOG" 2>/dev/null)" == 1 ]]; then
  pass "tf mode preserves caller-supplied ambient AWS_* state pair under --preserve-env + tf-var without fetching from Doppler"
else
  fail "tf mode preserves caller-supplied ambient AWS_* state pair under --preserve-env + tf-var without fetching from Doppler" "rc=$rc rows=$(cat "$TERRAFORM_ENV" 2>/dev/null) log=$(cat "$DOPPLER_LOG" 2>/dev/null) err=$(head -c 160 "$TMPD/tfaws.err")"
fi

# RUN: generic production injection must not preserve a conflicting caller value.
: > "$RUN_CAPTURE"; : > "$DOPPLER_LOG"
rc=0
DATABASE_URL="postgres://stale.example/db" \
  bash "$SUT" run soleur prd capture-env >"$TMPD/run.out" 2>"$TMPD/run.err" || rc=$?
if [[ "$rc" == 0 && "$(grep -c '^DATABASE_URL=postgres://canonical.example/db$' "$RUN_CAPTURE" 2>/dev/null)" == 1 ]]; then
  pass "generic run lets canonical Doppler production values override stale caller values"
else
  fail "generic run lets canonical Doppler production values override stale caller values" "rc=$rc database=$(grep '^DATABASE_URL=' "$RUN_CAPTURE" 2>/dev/null) err=$(head -c 160 "$TMPD/run.err")"
fi
if ! grep -q -- '--preserve-env' <<<"$(grep '^run ' "$DOPPLER_LOG" 2>/dev/null)"; then
  pass "generic run argv carries no blanket preserve-env"
else
  fail "generic run argv carries no blanket preserve-env" "$(cat "$DOPPLER_LOG" 2>/dev/null)"
fi

# RUN serves an ALLOWLIST (soleur, soleur-deploy-channel): with no --preserve-env, pointed at a Tier-B project it would
# REPLACE the infra-credentials loader's withheld stand-in (or deliver the R2 tokens) in a job that never opted in (#13626
# review). Exact strings, so a case variant and a trailing slash are refused like the Tier-B slugs themselves.
for _proj in soleur-infra-privileged soleur-r2-account-tokens Soleur-Infra-Privileged soleur-infra-privileged/; do
  : > "$RUN_CAPTURE"; : > "$DOPPLER_LOG"
  rc=0
  bash "$SUT" run "$_proj" prd capture-env >"$TMPD/runp.out" 2>"$TMPD/runp.err" || rc=$?
  if [[ "$rc" == 2 && ! -s "$DOPPLER_LOG" && ! -s "$RUN_CAPTURE" \
        && "$(cat "$TMPD/runp.err" 2>/dev/null)" == *"run refused (privileged_project): $_proj is not a project run serves"* ]]; then
    pass "generic run refuses '$_proj' by name before any doppler call"
  else
    fail "generic run refuses '$_proj' by name before any doppler call" "rc=$rc err=$(head -c 200 "$TMPD/runp.err") log=$(cat "$DOPPLER_LOG" 2>/dev/null)"
  fi
done
# The second allowlisted project (apps/web-platform/scripts/github-app-key-status.sh's documented caller) still runs.
: > "$RUN_CAPTURE"; : > "$DOPPLER_LOG"
rc=0
bash "$SUT" run soleur-deploy-channel prd capture-env >"$TMPD/rund.out" 2>"$TMPD/rund.err" || rc=$?
if [[ "$rc" == 0 && -s "$RUN_CAPTURE" && "$(grep -c '^run -p soleur-deploy-channel -c prd -- capture-env$' "$DOPPLER_LOG" 2>/dev/null)" == 1 ]]; then
  pass "generic run serves soleur-deploy-channel"
else
  fail "generic run serves soleur-deploy-channel" "rc=$rc err=$(head -c 200 "$TMPD/rund.err") log=$(cat "$DOPPLER_LOG" 2>/dev/null)"
fi

# Row floor = the measured count (20: self-test + xtrace + 3 tfapply + 4 r2-gate + 2 r2-unreadable + 2 tf + 2 run
# + 4 run-refusal + 1 run-allowlist), so a row that silently stops executing reds instead of shrinking the denominator.
# TOTAL and MIN_ROWS are bound on the lines directly above the `if` (no printf between) so the vacuity-floor guard's
# mutant slice binds both (scripts/guard-vacuity-floor.test.sh, build_mutant).
TOTAL=$((PASS + FAIL))
MIN_ROWS=20
if [[ "$TOTAL" -lt "$MIN_ROWS" ]]; then
  printf '[FATAL] only %d rows executed, floor is %d\n' "$TOTAL" "$MIN_ROWS" >&2
  exit 1
fi
printf '== %d/%d rows passed ==\n' "$PASS" "$TOTAL"
[[ "$FAIL" -eq 0 ]]
