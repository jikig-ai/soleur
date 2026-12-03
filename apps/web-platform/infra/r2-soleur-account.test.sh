#!/usr/bin/env bash
#
# Shape guard for r2-soleur-account.tf (#13199 P2, CTO ruling 2026-12-02 fork 2): the three TARGET R2
# buckets on the Soleur account.
#
# WHY A SEPARATE SUITE. The account id is the invariant P2 exists for, and no guard covers it outside the
# two LUKS header files (workspaces-luks-header.test.sh / workspaces-luks-header-web.test.sh pin the LEGACY
# buckets to var.cf_r2_account_id). This suite pins the opposite for the new file: every bucket here is on
# var.cf_account_id through the cloudflare.r2_soleur alias, whose token is var.cf_api_token_r2_soleur.
#
# PROPERTY. Every R2 bucket declared in r2-soleur-account.tf is created on the Soleur account through the
# cloudflare.r2_soleur alias, with a ruled name, the WEUR hint and prevent_destroy = true; the file declares
# exactly three cloudflare_r2_bucket resources and nothing else; and the one provider "cloudflare" block with
# alias = "r2_soleur" (across every top-level *.tf: Terraform merges the directory) binds
# api_token = var.cf_api_token_r2_soleur.
#
# Every assertion is MUTATION-TESTED with the helpers of workspaces-luks-header-web.test.sh: the predicate is
# re-run against a deliberately broken copy and MUST flip to failing, and a row is only graded when the
# predicate is GREEN on the real file first (positive control). Anchoring is on the syntactic construct inside
# a brace-depth-extracted block of comment-stripped code, never a bare token (cq-assert-anchor-not-bare-token).
#
# Run: bash apps/web-platform/infra/r2-soleur-account.test.sh
# Presence under apps/web-platform/infra/ IS registration (run-registered-suites.sh, ADR-252).
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# R2_SOLEUR_TF is a test seam so the RED state (file absent) can be demonstrated without editing the tree.
TF="${R2_SOLEUR_TF:-$DIR/r2-soleur-account.tf}"
MAIN_TF="$DIR/main.tf"

[ -f "$TF" ] || { echo "FAIL: r2-soleur-account.tf not found at $TF" >&2; exit 1; }
[ -f "$MAIN_TF" ] || { echo "FAIL: main.tf not found at $MAIN_TF" >&2; exit 1; }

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
R2S_SCR="$(mktemp -d "${TMPDIR:-/var/tmp}/r2s.XXXXXXXX")"
assert_fixture_dir "$R2S_SCR"
trap 'rm -rf "${R2S_SCR:?}"' EXIT

passes=0
fails=0
pass() { passes=$((passes + 1)); }
fail() { fails=$((fails + 1)); echo "FAIL: $1" >&2; }

# The helpers below are copied from workspaces-luks-header-web.test.sh (no new parser). strip_comments drops
# full-line `#`/`//` comments, so a comment naming cloudflare.r2 cannot satisfy or break a predicate (H2).
strip_comments() {
  [ -f "$1" ] || return 0
  sed -E -e 's~/\*.*\*/~~g' -e 's~^[[:space:]]*(#|//).*$~~' "$1"
}

# Brace-depth extraction (an `awk /^}/` range truncates at the first column-0 `}` of a nested block).
block_of() {
  local file="$1" type="$2" name="$3"
  strip_comments "$file" | awk -v t="$type" -v n="$name" '
    $0 ~ "^resource[[:space:]]+\"" t "\"[[:space:]]+\"" n "\"" { inb = 1 }
    inb {
      print
      d += gsub(/\{/, "{")
      d -= gsub(/\}/, "}")
      if (d <= 0 && NR > 1 && /\}/) { inb = 0 }
    }
  '
}

# The same brace-depth extraction for `provider "cloudflare"` blocks; each block is emitted followed by a
# lone `@@END@@` line so a caller can split them.
provider_blocks() {
  local f
  for f in "$@"; do
    strip_comments "$f" | awk '
      /^provider[[:space:]]+"cloudflare"/ { inb = 1; d = 0 }
      inb {
        print
        d += gsub(/\{/, "{")
        d -= gsub(/\}/, "}")
        if (d <= 0 && /\}/) { inb = 0; print "@@END@@" }
      }
    '
  done
}

attr() {
  printf '%s\n' "$1" | sed -nE "s/^[[:space:]]*$2[[:space:]]*=[[:space:]]*(.*[^[:space:]])[[:space:]]*\$/\\1/p" | head -1
}

# The ruled set: <resource name>|<bucket name>. Literals on purpose (the anchor): changing both the .tf and
# this list in one diff is visible in review, and cf_account_id's `!= legacy` validation in variables.tf is an
# independent second check on the account.
BUCKETS=(
  'terraform_state_privileged_soleur|soleur-terraform-state-privileged'
  'workspaces_luks_header_soleur|soleur-workspaces-luks-header'
  'workspaces_luks_header_web_soleur|soleur-workspaces-luks-header-web'
)

# --- Predicates: each echoes 1 (holds) / 0 (does not hold) ---------------------------------------

# G1 — each ruled bucket: the r2_soleur alias, the Soleur account variable, its ruled name, WEUR, prevent_destroy.
p_bucket_shape() {
  local f="$1" row rname bname b
  for row in "${BUCKETS[@]}"; do
    IFS='|' read -r rname bname <<<"$row"
    b="$(block_of "$f" cloudflare_r2_bucket "$rname")"
    [ -n "$b" ] || { echo 0; return; }
    [ "$(attr "$b" provider)" = 'cloudflare.r2_soleur' ] || { echo 0; return; }
    [ "$(attr "$b" account_id)" = 'var.cf_account_id' ] || { echo 0; return; }
    [ "$(attr "$b" name)" = "\"$bname\"" ] || { echo 0; return; }
    [ "$(attr "$b" location)" = '"WEUR"' ] || { echo 0; return; }
    [ "$(attr "$b" prevent_destroy)" = 'true' ] || { echo 0; return; }
  done
  echo 1
}

# G2 — exactly three resources, all cloudflare_r2_bucket, and no other top-level construct. Consumers
# (doppler_secret, outputs, locals) belong in their group's own file at cutover, never in this one.
p_exact_set() {
  local code
  code="$(strip_comments "$1")"
  [ "$(printf '%s\n' "$code" | grep -Ec '^resource ')" = "3" ] || { echo 0; return; }
  [ "$(printf '%s\n' "$code" | grep -Ec '^resource "cloudflare_r2_bucket"')" = "3" ] || { echo 0; return; }
  if grep -Eq '^(variable|output|module|data|locals|provider|terraform|import|moved|removed)[[:space:]{"]' <<<"$code"; then echo 0; return; fi
  echo 1
}

# G3 — exactly one cloudflare provider block with alias = "r2_soleur" across the given files, and its
# api_token is var.cf_api_token_r2_soleur (never the legacy var.cf_api_token_r2 or the default token).
p_alias_binding() {
  local all blk n=0 ok=1 line
  all="$(provider_blocks "$@")"
  blk=""
  while IFS= read -r line; do
    if [ "$line" = "@@END@@" ]; then
      if [ "$(attr "$blk" alias)" = '"r2_soleur"' ]; then
        n=$((n + 1))
        [ "$(attr "$blk" api_token)" = 'var.cf_api_token_r2_soleur' ] || ok=0
      fi
      blk=""
    else
      blk+="$line"$'\n'
    fi
  done <<<"$all"
  [ "$n" = 1 ] && [ "$ok" = 1 ] && { echo 1; return; }
  echo 0
}

# Every top-level *.tf of the root (Terraform merges the directory), main.tf first.
ALL_TF=()
while IFS= read -r f; do ALL_TF+=("$f"); done < <(ls "$DIR"/*.tf)
OTHER_TF=()
for f in "${ALL_TF[@]}"; do [ "$f" = "$MAIN_TF" ] || OTHER_TF+=("$f"); done
p_alias_with_main() { p_alias_binding "$1" "${OTHER_TF[@]}"; }

# --- Harness ------------------------------------------------------------------------------------

assert_holds() {
  local name="$1" fn="$2" file="$3" got
  got="$($fn "$file")"
  if [ "$got" = "1" ]; then pass; else fail "$name: property does not hold on the real file"; fi
}

assert_mutation() {
  local name="$1" fn="$2" file="$3" sed_expr="$4" tmp got
  [ "$($fn "$file")" = "1" ] || { fail "$name: positive control — the predicate is not green on the real file, so this row proves nothing"; return; }
  tmp="$(mktemp "$R2S_SCR/mut.XXXXXX")"
  assert_fixture_dir "$tmp"
  sed -E "$sed_expr" "$file" > "$tmp"
  if cmp -s "$file" "$tmp"; then
    fail "$name: the mutation did not change the file (a mutation that lands nothing proves nothing)"
    rm -f "$tmp"; return
  fi
  got="$($fn "$tmp")"
  if [ "$got" = "0" ]; then pass; else fail "$name: MUTATION did not flip the check to failing"; fi
  rm -f "$tmp"
}

assert_mutation_append() {
  local name="$1" fn="$2" file="$3" text="$4" tmp got
  [ "$($fn "$file")" = "1" ] || { fail "$name: positive control — the predicate is not green on the real file, so this row proves nothing"; return; }
  tmp="$(mktemp "$R2S_SCR/mut.XXXXXX")"
  assert_fixture_dir "$tmp"
  cp "$file" "$tmp"
  printf '%s\n' "$text" >> "$tmp"
  got="$($fn "$tmp")"
  if [ "$got" = "0" ]; then pass; else fail "$name: MUTATION (appended block) did not flip the check to failing"; fi
  rm -f "$tmp"
}

# A variant that differs only in permitted ways MUST stay green (H2): attribute order shuffled (provider moved
# below name), extra whitespace around `=`, and a full-line `#` comment naming the legacy alias in each block.
assert_permitted_variant() {
  local name="$1" fn="$2" file="$3" tmp got
  tmp="$(mktemp "$R2S_SCR/h2.XXXXXX")"
  assert_fixture_dir "$tmp"
  awk '
    /^resource "cloudflare_r2_bucket"/ { print; print "  # provider = cloudflare.r2   (the legacy alias; NOT this file)"; next }
    /^[[:space:]]*provider[[:space:]]*=/ { held = $0; next }
    /^[[:space:]]*name[[:space:]]*=/ { print; if (held != "") { print held; held = "" }; next }
    { print }
  ' "$file" | sed -E 's/^([[:space:]]*[a-z_]+)[[:space:]]*=[[:space:]]*/\1    =   /' > "$tmp"
  if cmp -s "$file" "$tmp"; then fail "$name: the permitted variant is identical to the real file (proves nothing)"; rm -f "$tmp"; return; fi
  got="$($fn "$tmp")"
  if [ "$got" = "1" ]; then pass; else fail "$name: a PERMITTED variant (order/whitespace/comment) was refused"; fi
  rm -f "$tmp"
}

assert_holds "G1 each ruled bucket is on var.cf_account_id via cloudflare.r2_soleur, ruled name, WEUR, prevent_destroy" p_bucket_shape "$TF"
assert_mutation "G1 row1 (account_id swapped to the legacy cf_r2_account_id in one block)" p_bucket_shape "$TF" \
  '0,/^([[:space:]]*)account_id([[:space:]]*)=([[:space:]]*)var\.cf_account_id/ s//\1account_id\2=\3var.cf_r2_account_id/'
assert_mutation "G1 row2 (provider line deleted in one block: falls back to the default provider)" p_bucket_shape "$TF" \
  '/^resource "cloudflare_r2_bucket" "workspaces_luks_header_soleur"/,/^}/ {/^[[:space:]]*provider[[:space:]]*=/d}'
assert_mutation "G1 row3 (provider is the legacy cloudflare.r2 alias)" p_bucket_shape "$TF" \
  '/^resource "cloudflare_r2_bucket" "workspaces_luks_header_web_soleur"/,/^}/ s/cloudflare\.r2_soleur/cloudflare.r2/'
assert_mutation "G1 row4a (prevent_destroy set to false)" p_bucket_shape "$TF" \
  '0,/^([[:space:]]*)prevent_destroy([[:space:]]*)=([[:space:]]*)true/ s//\1prevent_destroy\2=\3false/'
assert_mutation "G1 row4b (prevent_destroy line removed)" p_bucket_shape "$TF" \
  '/^resource "cloudflare_r2_bucket" "terraform_state_privileged_soleur"/,/^}/ {/prevent_destroy/d}'
assert_mutation "G1 row9 (name is the unmanaged shared soleur-terraform-state bucket)" p_bucket_shape "$TF" \
  's/"soleur-terraform-state-privileged"/"soleur-terraform-state"/'
assert_mutation "G1 (location hint changed)" p_bucket_shape "$TF" \
  '0,/^([[:space:]]*)location([[:space:]]*)=([[:space:]]*)"WEUR"/ s//\1location\2=\3"ENAM"/'

assert_holds "G2 exactly three cloudflare_r2_bucket resources and nothing else (consumers belong in their group's file at cutover)" p_exact_set "$TF"
assert_mutation_append "G2 row5 (a 4th compliant-looking bucket appended)" p_exact_set "$TF" \
  'resource "cloudflare_r2_bucket" "extra_soleur" {
  provider   = cloudflare.r2_soleur
  account_id = var.cf_account_id
  name       = "soleur-extra"
  location   = "WEUR"
  lifecycle {
    prevent_destroy = true
  }
}'
assert_mutation_append "G2 row6 (a doppler_secret consumer appended: it belongs in its group's file at cutover)" p_exact_set "$TF" \
  'resource "doppler_secret" "bucket_name" {
  project = "soleur"
  config  = "prd"
  name    = "X"
  value   = cloudflare_r2_bucket.workspaces_luks_header_soleur.name
}'
# Row 8 — the suite's own dispatch: the file path points at a missing file, so 0 blocks are found. The exact
# count (3) refuses it; the top-level `[ -f ]` check and the floor below refuse the whole-suite form.
if [ "$(p_exact_set "$R2S_SCR/does-not-exist.tf")" = "0" ] && [ "$(p_bucket_shape "$R2S_SCR/does-not-exist.tf")" = "0" ]; then
  pass
else
  fail "G2 row8 (missing file / 0 blocks found) was not refused by the exact count"
fi

assert_holds "G3 exactly one cloudflare alias r2_soleur across *.tf, api_token = var.cf_api_token_r2_soleur" p_alias_with_main "$MAIN_TF"
assert_mutation "G3 row7 (alias token swapped to the legacy var.cf_api_token_r2)" p_alias_with_main "$MAIN_TF" \
  's/api_token([[:space:]]*)=([[:space:]]*)var\.cf_api_token_r2_soleur/api_token\1=\2var.cf_api_token_r2/'
assert_mutation_append "G3 (a second r2_soleur alias block declared)" p_alias_with_main "$MAIN_TF" \
  'provider "cloudflare" {
  alias     = "r2_soleur"
  api_token = var.cf_api_token_r2_soleur
}'

assert_permitted_variant "H2 G1 permitted variant (order, whitespace, comment naming cloudflare.r2) stays green" p_bucket_shape "$TF"
assert_permitted_variant "H2 G2 permitted variant stays green" p_exact_set "$TF"

# --- Minimum-cardinality guard (a silent-empty harness must fail loud) ---------------------------
# G1 1+7, G2 1+3, G3 1+2, H2 2 = 8 + 4 + 3 + 2 = 17.
total=$((passes + fails))
if [ "$total" -lt 17 ]; then
  echo "FAIL: ran only ${total} assertions (<17) — suite did not execute fully" >&2
  exit 1
fi

echo "r2-soleur-account: ${passes} passed, ${fails} failed (${total} assertions)"
[ "$fails" -eq 0 ]
