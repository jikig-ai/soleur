#!/usr/bin/env bash
# Static lint + validate gate for apps/cla-evidence/infra.
#
# Runs in CI via .github/workflows/infra-validation.yml (or directly by an
# operator before `terraform apply`). Three checks:
#   1. terraform fmt -check     — formatting consistency
#   2. terraform validate       — HCL + provider schema (init -backend=false)
#   3. policy lint              — content invariants the plan promises:
#       - prevent_destroy = true on the bucket
#       - CF native Lock Rules age-based retention (maxAgeSeconds=315360000)
#       - Lock Rules PUT URL substring (r2/buckets/.../lock)
#       - dead iam.tf API tokens retired (#14141)
#
# Optional --live flag adds:
#   4. live CF Lock Rules assertion — GETs the bucket lock-rule config from
#      the CF native REST API and verifies at least one Age rule with
#      maxAgeSeconds >= 315360000 exists. Requires:
#        CF_ADMIN_TOKEN_BOOTSTRAP, CF_ACCOUNT_ID, R2_CLA_EVIDENCE_BUCKET.
#      The operator MUST run this after `terraform apply` per the plan's
#      Phase 1 Step 3 (post-apply verification). The bucket-creation path
#      relies on a null_resource provisioner whose failure mode is silent —
#      a bucket can complete create but reach the apply step without the
#      Lock Rule applied if the null_resource errored (e.g., wrong
#      credentials). Without the Lock Rule the WORM guarantee underpinning
#      the legal-evidence claim is void; this check is the load-bearing
#      post-apply gate.

set -euo pipefail

INFRA_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$INFRA_DIR"

red()   { printf '\033[31m%s\033[0m\n' "$*" >&2; }
green() { printf '\033[32m%s\033[0m\n' "$*"; }

# Single source for the 10-year retention floor; mirrored in object_lock.tf
# via local.lock_rule.rules[0].condition.maxAgeSeconds.
readonly MIN_LOCK_SECONDS=315360000

LIVE_MODE=0
STRICT_RULE_COUNT=0
for arg in "$@"; do
  case "$arg" in
    --live) LIVE_MODE=1 ;;
    # Opt-in stricter post-restore gate used by gdpr-override.sh: asserts the
    # rule list is back to a single canonical rule (catches leftover narrow-
    # prefix rules from --shape=narrow-prefix). When passed WITHOUT --live,
    # treat as no-op so callers in non-live contexts (CI lint) can pass the
    # flag unconditionally. Default --live semantics (rule_count >= 1) are
    # unchanged so bootstrap.sh:200 continues to pass.
    --strict-rule-count) STRICT_RULE_COUNT=1 ;;
    *)      red "unknown arg: $arg"; exit 64 ;;
  esac
done

if [[ "$STRICT_RULE_COUNT" -eq 1 ]] && [[ "$LIVE_MODE" -eq 0 ]]; then
  green "OK: --strict-rule-count is a no-op without --live."
  exit 0
fi

fail=0

echo "→ terraform fmt -check -recursive"
if ! terraform fmt -check -recursive; then
  red "FAIL: terraform fmt found formatting violations. Run \`terraform fmt -recursive\` to fix."
  fail=1
fi

echo "→ terraform validate"
if ! terraform init -backend=false -input=false -no-color >/dev/null; then
  red "FAIL: terraform init failed."
  fail=1
fi
if ! terraform validate -no-color; then
  red "FAIL: terraform validate found schema errors."
  fail=1
fi

echo "→ policy lint"
if ! grep -q 'prevent_destroy *= *true' bucket.tf; then
  red "FAIL: bucket.tf must declare lifecycle { prevent_destroy = true } on the bucket."
  fail=1
fi
# Anchor on the canonical HCL source (single source of truth in
# local.lock_rule). Format-tolerant: survives heredoc reformats /
# `jq -n` builder migrations as long as the load-bearing values
# remain in the HCL.
if ! grep -qE 'type[[:space:]]*=[[:space:]]*"Age"' object_lock.tf; then
  red "FAIL: object_lock.tf must declare a CF Lock Rule with condition.type = \"Age\"."
  fail=1
fi
if ! grep -qE 'maxAgeSeconds[[:space:]]*=[[:space:]]*315360000' object_lock.tf; then
  red "FAIL: object_lock.tf must declare maxAgeSeconds = 315360000 (10-year retention floor)."
  fail=1
fi
if ! grep -qE 'r2/buckets/.*/lock' object_lock.tf; then
  red "FAIL: object_lock.tf must call the CF native Lock Rules PUT endpoint (.../r2/buckets/<name>/lock)."
  fail=1
fi
# #14141 / #13199 P6: iam.tf is retired; zero cloudflare_api_token resources may exist
# across a closed set of every .tf / .tf.json file (including dotfiles) in this root,
# and any removed {} block present across *.tf MUST set lifecycle { destroy = false }.
if [[ -e iam.tf ]]; then
  red "FAIL: iam.tf must remain deleted (#14141 dead legacy tokens retired in #13199 P6)."
  fail=1
fi
shopt -s nullglob dotglob
for f in ./*.tf ./*.tf.json; do
  [[ -f "$f" ]] || continue
  if [[ "$f" == *.tf ]]; then
    stripped="$(sed -E 's/#.*$//; s,//.*$,,' "$f")"
    if grep -qE '^[[:space:]]*resource[[:space:]]+"cloudflare_api_token"' <<<"$stripped"; then
      red "FAIL: $f declares a cloudflare_api_token resource — forbidden after #14141 retirement."
      fail=1
    fi
    # Check any removed {} blocks present across *.tf without requiring removed-legacy-tokens.tf
    # to exist (so P7 deletion of removed-legacy-tokens.tf is zero-churn).
    bad_removed="$(awk '
      /^[[:space:]]*removed[[:space:]]*\{/ { inblk=1; blk=""; depth=0 }
      inblk {
        line = $0
        sub(/#.*/, "", line)
        sub(/\/\/.*/, "", line)
        blk = blk line "\n"
        n = gsub(/\{/, "{", line)
        m = gsub(/\}/, "}", line)
        depth += n - m
        if (depth <= 0 && (n + m) > 0) {
          inblk = 0
          if (blk !~ /lifecycle[[:space:]]*\{[^}]*destroy[[:space:]]*=[[:space:]]*false/) {
            print FILENAME ":" NR
          }
        }
      }
    ' "$f")"
    if [[ -n "$bad_removed" ]]; then
      red "FAIL: removed {} block without lifecycle { destroy = false } in $bad_removed."
      fail=1
    fi
  else
    if grep -q '"cloudflare_api_token"' "$f"; then
      red "FAIL: $f references cloudflare_api_token — forbidden after #14141 retirement."
      fail=1
    fi
  fi
done
shopt -u nullglob dotglob

# #13199 P6 (ADR-329 addendum): soleur-cla-evidence moved to the Soleur account (CF_ACCOUNT_ID).
# bootstrap.sh must source the account id from CF_ACCOUNT_ID, never CF_R2_ACCOUNT_ID.
bs_src="$(sed 's/#.*$//' bootstrap.sh | grep -E 'doppler secrets get [A-Z0-9_]*ACCOUNT_ID' || true)"
if [[ "$bs_src" != *"doppler secrets get CF_ACCOUNT_ID "* ]] || grep -q 'doppler secrets get CF_R2_ACCOUNT_ID ' <<<"$bs_src"; then
  red "FAIL: bootstrap.sh must read the Soleur R2 account id from CF_ACCOUNT_ID, never CF_R2_ACCOUNT_ID (#13199 P6)."
  fail=1
fi
# Same requirement for the Art. 17 erasure runbook (§7.1): an operator pasting its export must
# land on the Soleur account. Comment lines stripped, so the rationale cannot satisfy it.
rb="$INFRA_DIR/../../../knowledge-base/engineering/operations/runbooks/cla-signature-evidence-retrieval.md"
rb_src="$(grep -vE '^[[:space:]]*#' "$rb" | grep -E 'doppler secrets get [A-Z0-9_]*ACCOUNT_ID' || true)"
if [[ "$rb_src" != *"doppler secrets get CF_ACCOUNT_ID "* ]] || grep -q 'doppler secrets get CF_R2_ACCOUNT_ID ' <<<"$rb_src"; then
  red "FAIL: cla-signature-evidence-retrieval.md must read the Soleur R2 account id from CF_ACCOUNT_ID, never CF_R2_ACCOUNT_ID (#13199 P6)."
  fail=1
fi

# Executed Lock Rule verifier (#14284 review SS-2/UI-3): run object_lock.tf's REAL
# provisioner script against a stub curl. The PUT reply carries no rules (measured
# 2026-12-20), so the verdict must come from the GET read-back; a static grep cannot
# see a revert to a PUT-only check. Each row: PUT reply | GET reply | GET curl rc |
# expected rc (0 or nonzero) | expected stderr substring | expected curl call count.
lv_dir="$(mktemp -d)"
trap 'rm -rf "$lv_dir"' EXIT
awk '/command = <<-EOT/{f=1;next} f&&/^[[:space:]]*EOT$/{f=0} f' object_lock.tf | sed 's/^      //' >"$lv_dir/prov.sh"
# shellcheck disable=SC2016 # literal $CF_BUCKET: matched in the extracted script text, not expanded
if ! grep -q 'r2/buckets/$CF_BUCKET/lock' "$lv_dir/prov.sh" || ! command -v jq >/dev/null; then
  red "FAIL: could not extract the object_lock.tf provisioner script, or jq is missing (the executed verifier rows cannot run)."
  fail=1
else
  mkdir -p "$lv_dir/bin"
  cat >"$lv_dir/bin/curl" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$LV_LOG"
cat >/dev/null
for a in "$@"; do [[ "$a" == PUT ]] && { printf '%s' "$LV_PUT"; exit 0; }; done
printf '%s' "$LV_GET"; exit "$LV_GET_RC"
STUB
  chmod +x "$lv_dir/bin/curl"
  live='{"success":true,"result":{"rules":[{"id":"cla-evidence-10yr-retention","enabled":true,"prefix":"","condition":{"type":"Age","maxAgeSeconds":315360000}}]}}'
  lv_rows=(
    "ok|{\"success\":true}|$live|0|0||2"
    "get-empty|{\"success\":true}|{\"success\":true,\"result\":{\"rules\":[]}}|0|1|read-back failed|2"
    "get-prefixed|{\"success\":true}|${live/\"prefix\":\"\"/\"prefix\":\"evidence/\"}|0|1|read-back failed|2"
    "get-disabled|{\"success\":true}|${live/\"enabled\":true/\"enabled\":false}|0|1|read-back failed|2"
    "get-short|{\"success\":true}|${live/315360000/315359999}|0|1|read-back failed|2"
    "get-http-error|{\"success\":true}||22|1||2"
    "put-refused|{\"success\":false,\"errors\":[{\"code\":10000,\"message\":\"denied\"}]}|$live|0|1|PUT failed: 10000|1"
  )
  lv_ran=0
  for row in "${lv_rows[@]}"; do
    IFS='|' read -r name put get get_rc want_nz want_err want_calls <<<"$row"
    : >"$lv_dir/log"
    rc=0
    env PATH="$lv_dir/bin:$PATH" LV_LOG="$lv_dir/log" LV_PUT="$put" LV_GET="$get" LV_GET_RC="$get_rc" \
      CF_ACCOUNT_ID=0123456789abcdef0123456789abcdef CF_BUCKET=soleur-cla-evidence CF_ADMIN_TOKEN=tok-STUBSECRET \
      CF_LOCK_RULE='{"rules":[]}' CF_MAX_AGE_FLOOR=315360000 \
      bash "$lv_dir/prov.sh" >/dev/null 2>"$lv_dir/err" || rc=$?
    calls=$(wc -l <"$lv_dir/log" | tr -d ' ')
    lv_ran=$((lv_ran + 1))
    if { [[ "$want_nz" == 0 ]] && [[ "$rc" -ne 0 ]]; } || { [[ "$want_nz" == 1 ]] && [[ "$rc" -eq 0 ]]; } \
       || [[ -n "$want_err" && "$(cat "$lv_dir/err")" != *"$want_err"* ]] || [[ "$calls" != "$want_calls" ]]; then
      red "FAIL: Lock Rule verifier row '$name': rc=$rc calls=$calls (want nonzero=$want_nz calls=$want_calls err~'$want_err')."
      fail=1
    fi
    if grep -q 'STUBSECRET' "$lv_dir/log"; then
      red "FAIL: Lock Rule verifier row '$name': the admin token reached curl's argv."
      fail=1
    fi
    if [[ "$want_calls" == 2 ]] && grep -q -- '-X PUT' <(sed -n 2p "$lv_dir/log"); then
      red "FAIL: Lock Rule verifier row '$name': the second call is not a GET read-back."
      fail=1
    fi
  done
  if [[ "$lv_ran" -lt 7 ]]; then
    echo "FAIL: Lock Rule verifier ran $lv_ran of 7 rows." >&2
    exit 1
  fi
fi

# Cloudflare provider 5xx retry budget (#10643): the provider block must carry
# retries/min_backoff/max_backoff set ABOVE the v4 defaults (3/1/30), so a
# multi-minute upstream API blip cannot hard-fail a plan on ~7s of backoff.
# terraform validate refuses unknown attribute names but lets a dropped
# optional attribute pass silently — presence + value are pinned here.
# v5 renames the trio `max_retries`; a v5 migration must update these keys too.
cf_blocks=()
for tf in ./*.tf ./modules/*/*.tf; do
  [[ -e "$tf" ]] || continue
  while IFS= read -r -d '' blk; do
    cf_blocks+=("$(basename "$tf")|$blk")
  done < <(awk '
    /^[[:space:]]*provider[[:space:]]+"cloudflare"/ { inblk=1; blk=""; depth=0 }
    inblk {
      blk = blk $0 "\n"
      line = $0
      sub(/#.*/, "", line)
      sub(/\/\/.*/, "", line)
      n = gsub(/\{/, "{", line)
      m = gsub(/\}/, "}", line)
      depth += n - m
      if (depth <= 0 && (n + m) > 0) { inblk=0; printf "%s\0", blk }
    }
  ' "$tf")
done
if [[ "${#cf_blocks[@]}" -lt 1 ]]; then
  red "FAIL: no provider \"cloudflare\" block in any *.tf of this root (census floor — the guard must never read green on zero blocks)."
  fail=1
fi
json_tf=$(find . -maxdepth 1 -name '*.tf.json' -print0 | xargs -0 grep -l '"cloudflare"' 2>/dev/null || true)
if [[ -n "$json_tf" ]]; then
  red "FAIL: $json_tf declares a cloudflare provider in *.tf.json — outside this guard's HCL window; needs manual review."
  fail=1
fi
for rec in "${cf_blocks[@]}"; do
  src=${rec%%|*}; cf_block=${rec#*|}
  for kv in "retries 3" "min_backoff 1" "max_backoff 30"; do
    key=${kv%% *}; floor=${kv##* }
    val=$(printf '%s\n' "$cf_block" | grep -oE "^[[:space:]]*${key}[[:space:]]*=[[:space:]]*[0-9]+" | head -1 | grep -oE '[0-9]+$' || true)
    if [[ -z "$val" || "$val" -le "$floor" ]]; then
      red "FAIL: $src provider \"cloudflare\" must set $key above the v4 default ($floor) — 5xx retry budget (#10643)."
      fail=1
    fi
  done
done

# Bearer-vs-HMAC separation policy gate (PR #3919 regression guard, codified after
# PR #3939 review). Driver-style scripts in apps/cla-evidence/scripts/ that invoke
# `aws --endpoint-url ...` MUST wrap via `doppler run -p soleur -c prd_cla --`
# within the 3 lines preceding the aws call — passing the 53-char bearer admin
# token where AWS expects a 32-char HMAC access-key reproduces the "Credential
# access key has length 53, should be 32" failure that bit PR #3919's first cron.
# (inspect-evidence.sh is exempt: its `aws_exec` helper takes the HMAC pair from
# env, and the operator wraps with doppler at the call site.)
driver_scripts=(../scripts/gdpr-override.sh)
for f in "${driver_scripts[@]}"; do
  [[ -f "$f" ]] || continue
  violations=$(awk '
    /aws --endpoint-url/ {
      ok = 0
      for (i = NR - 3; i < NR; i++) if (L[i] ~ /doppler run -p soleur -c prd_cla/) ok = 1
      if (!ok) print FILENAME ":" NR ": " $0
    }
    { L[NR] = $0 }
  ' "$f")
  if [[ -n "$violations" ]]; then
    red "FAIL: $f calls 'aws --endpoint-url' without wrapping via 'doppler run -p soleur -c prd_cla --' within 3 lines — bearer-vs-HMAC trap (PR #3919)."
    red "$violations"
    fail=1
  fi
done

if [[ "$LIVE_MODE" -eq 1 ]]; then
  echo "→ live CF Lock Rules assertion (--live)"
  : "${CF_ADMIN_TOKEN_BOOTSTRAP:?missing — required for --live mode}"
  : "${CF_ACCOUNT_ID:?missing — required for --live mode}"
  : "${R2_CLA_EVIDENCE_BUCKET:?missing — required for --live mode (e.g. soleur-cla-evidence)}"
  bucket="$R2_CLA_EVIDENCE_BUCKET"
  # Capture stderr separately so curl warnings (TLS, retry) do not corrupt
  # the JSON body fed to jq.
  curl_err=$(mktemp)
  trap 'rm -f "$curl_err"; rm -rf "$lv_dir"' EXIT
  if ! [[ "$CF_ADMIN_TOKEN_BOOTSTRAP" =~ ^[A-Za-z0-9._~+/=-]+$ ]]; then
    red "FAIL: CF_ADMIN_TOKEN_BOOTSTRAP contains invalid header characters."
    fail=1
    lock_json=""
  elif ! lock_json=$(printf 'header = "Authorization: Bearer %s"\n' "$CF_ADMIN_TOKEN_BOOTSTRAP" | curl --disable --noproxy '*' --max-time 30 -fsS --config - \
        "https://api.cloudflare.com/client/v4/accounts/$CF_ACCOUNT_ID/r2/buckets/$bucket/lock" 2>"$curl_err"); then
    red "FAIL: GET /r2/buckets/$bucket/lock failed — the CF Lock Rules config is NOT readable."
    red "      The WORM guarantee may be void. Investigate the null_resource.cla_evidence_object_lock state."
    # Emit only the curl stderr — never echo body bytes that could contain
    # an Authorization header reflection or other sensitive material.
    red "      curl stderr: $(cat "$curl_err")"
    fail=1
    lock_json=""
  fi
  if [[ -n "$lock_json" ]]; then
    success=$(printf '%s' "$lock_json" | jq -r '.success // false')
    if [[ "$success" != "true" ]]; then
      # Project only .errors[] (not the full body) so the failure log
      # cannot accidentally include a reflected Authorization header.
      err_msg=$(printf '%s' "$lock_json" | jq -r '.errors // [] | map("\(.code // "?"): \(.message // "?")") | join("; ")')
      red "FAIL: CF API returned success=false. Errors: $err_msg"
      fail=1
    else
      rule_count=$(printf '%s' "$lock_json" | jq -r '.result.rules | length')
      max_age=$(printf '%s' "$lock_json" | jq -r '[.result.rules[]? | select(.enabled == true and (.prefix == null or .prefix == "") and .condition.type == "Age") | .condition.maxAgeSeconds] | max // 0')
      # Defensive numeric coercion guards — jq can emit "null" if the
      # response shape is unexpected; without these, [[ -lt ]] would
      # silently coerce to 0 and pass the floor check.
      if ! [[ "$rule_count" =~ ^[0-9]+$ ]]; then
        red "FAIL: rule_count is not numeric (got: $rule_count). Response shape unexpected."
        fail=1
      elif [[ "$rule_count" -lt 1 ]]; then
        red "FAIL: bucket $bucket has zero Lock Rules; expected at least one Age rule."
        fail=1
      elif [[ "$STRICT_RULE_COUNT" -eq 1 ]] && [[ "$rule_count" -ne 1 ]]; then
        red "FAIL: --strict-rule-count: bucket $bucket has $rule_count Lock Rules; expected exactly 1 (post-restore canonical)."
        fail=1
      fi
      if ! [[ "$max_age" =~ ^[0-9]+$ ]]; then
        red "FAIL: max_age is not numeric (got: $max_age). Response shape unexpected."
        fail=1
      elif [[ "$max_age" -lt "$MIN_LOCK_SECONDS" ]]; then
        red "FAIL: bucket $bucket maxAgeSeconds=$max_age, expected >= $MIN_LOCK_SECONDS (10 years)."
        fail=1
      fi
      if [[ "$fail" -eq 0 ]]; then
        green "OK: live CF Lock Rules — rule_count=$rule_count, maxAgeSeconds(max)=$max_age."
      fi
    fi
  fi
fi

if [[ "$fail" -eq 0 ]]; then
  if [[ "$LIVE_MODE" -eq 1 ]]; then
    green "OK: apps/cla-evidence/infra static + live checks passed."
  else
    green "OK: apps/cla-evidence/infra static checks passed."
  fi
fi
exit "$fail"
