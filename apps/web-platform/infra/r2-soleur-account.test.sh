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
# exactly three cloudflare_r2_bucket resources and nothing else; the one provider "cloudflare" block with
# alias = "r2_soleur" (across every top-level *.tf: Terraform merges the directory) binds
# api_token = var.cf_api_token_r2_soleur; and across that whole directory (G4) nothing else binds to the alias,
# no other R2 bucket leaves the legacy account, no moved/import/removed block elsewhere names a _soleur
# address, and no override or .tf.json file can rewrite any of it.
# Residuals (stated, not checked): sibling roots (separate state); module DIRECTORIES, which share this root's
# state but are not read here — a module call that maps the alias is caught by G4 at the call site, and a
# bucket inside a module on the default provider fails at apply (the default token has no R2 scope).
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

# strip_comments is a small HCL lexer: it drops `#` and `//` line comments and `/* ... */` block comments
# (single- AND multi-line: a multi-line block removes the code it wraps from the Terraform config, so it must
# remove it from what the predicates read too), but ONLY outside double-quoted strings and heredoc bodies, so a
# `/*` inside a string ("/api/shared/*") or a comment ("# /etc/default/*") opens nothing. Strings cannot span
# lines in HCL, so a mis-tracked quote is bounded to its line. An unterminated block comment fails CLOSED:
# the lexer emits the sentinel line @@UNTERMINATED@@ and every predicate refuses on it.
strip_comments() {
  [ -f "$1" ] || return 0
  awk '
    {
      line = $0
      if (hd != "") {
        t = line; sub(/^[[:space:]]+/, "", t); sub(/[[:space:]]+$/, "", t)
        if (t == hd) hd = ""
        print line; next
      }
      out = ""; n = length(line); i = 1; instr = 0; pend = ""
      while (i <= n) {
        c = substr(line, i, 1); c2 = substr(line, i, 2)
        if (blk) { if (c2 == "*/") { blk = 0; i += 2 } else { i++ }; continue }
        if (instr) {
          out = out c
          if (c == "\\") { out = out substr(line, i + 1, 1); i += 2; continue }
          if (c == "\"") instr = 0
          i++; continue
        }
        if (c == "\"") { instr = 1; out = out c; i++; continue }
        if (c == "#" || c2 == "//") break
        if (c2 == "/*") { blk = 1; i += 2; continue }
        if (c2 == "<<") {
          rest = substr(line, i + 2)
          if (match(rest, /^-?[A-Za-z_][A-Za-z0-9_]*/)) { pend = substr(rest, RSTART, RLENGTH); sub(/^-/, "", pend) }
        }
        out = out c; i++
      }
      print out
      if (pend != "") hd = pend
    }
    END { if (blk) print "@@UNTERMINATED@@" }' "$1"
}

# Refuse a lexed text carrying the unterminated-comment sentinel (helper for every predicate).
unterminated() { grep -q '^@@UNTERMINATED@@$' <<<"$1"; }

# Brace-depth extraction (an `awk /^}/` range truncates at the first column-0 `}` of a nested block).
# Headers may be indented or tab-separated: `terraform fmt` normalises them, the guard must not depend on it.
block_of() {
  local file="$1" type="$2" name="$3"
  strip_comments "$file" | awk -v t="$type" -v n="$name" '
    $0 ~ "^[[:space:]]*resource[[:space:]]+\"" t "\"[[:space:]]+\"" n "\"" { inb = 1 }
    inb {
      print
      d += gsub(/\{/, "{")
      d -= gsub(/\}/, "}")
      if (d <= 0 && /\}/) { inb = 0 }
    }
  '
}

# The same brace-depth extraction for `provider "cloudflare"` blocks; each block is emitted followed by a
# lone `@@END@@` line so a caller can split them.
provider_blocks() {
  local f
  for f in "$@"; do
    strip_comments "$f" | awk '
      /^[[:space:]]*provider[[:space:]]+"cloudflare"/ { inb = 1; d = 0 }
      inb {
        print
        d += gsub(/\{/, "{")
        d -= gsub(/\}/, "}")
        if (d <= 0 && /\}/) { inb = 0; print "@@END@@" }
      }
    '
  done
}

# The value of the ONE line assigning attribute $2 in block $1; empty when there are zero or several such
# lines (first-match-wins would let a decoy line above the live one decide).
attr() {
  local m
  m="$(printf '%s\n' "$1" | sed -nE "s/^[[:space:]]*$2[[:space:]]*=[[:space:]]*(.*[^[:space:]])[[:space:]]*\$/\\1/p")"
  [ "$(printf '%s' "$m" | grep -c '')" = "1" ] && printf '%s\n' "$m"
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

# G1 — each ruled bucket is EXACTLY the ruled block: the r2_soleur alias, the Soleur account variable, its
# ruled name, WEUR, prevent_destroy, each assigned once, and no other line (so no count, for_each,
# depends_on or second lifecycle setting can change whether or how it is created).
p_bucket_shape() {
  local f="$1" row rname bname b extra
  unterminated "$(strip_comments "$f")" && { echo 0; return; }
  for row in "${BUCKETS[@]}"; do
    IFS='|' read -r rname bname <<<"$row"
    b="$(block_of "$f" cloudflare_r2_bucket "$rname")"
    [ -n "$b" ] || { echo 0; return; }
    extra="$(printf '%s\n' "$b" | grep -Ev \
      -e '^[[:space:]]*$' \
      -e '^[[:space:]]*resource[[:space:]]+"cloudflare_r2_bucket"[[:space:]]+"[a-z_]+"[[:space:]]*\{[[:space:]]*$' \
      -e '^[[:space:]]*(provider|account_id|name|location|prevent_destroy)[[:space:]]*=' \
      -e '^[[:space:]]*lifecycle[[:space:]]*\{[[:space:]]*$' \
      -e '^[[:space:]]*\}[[:space:]]*$')"
    [ -z "$extra" ] || { echo 0; return; }
    [ "$(printf '%s\n' "$b" | grep -Ec '^[[:space:]]*resource[[:space:]]')" = "1" ] || { echo 0; return; }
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
  unterminated "$code" && { echo 0; return; }
  [ "$(printf '%s\n' "$code" | grep -Ec '^[[:space:]]*resource[[:space:]]')" = "3" ] || { echo 0; return; }
  [ "$(printf '%s\n' "$code" | grep -Ec '^[[:space:]]*resource[[:space:]]+"cloudflare_r2_bucket"')" = "3" ] || { echo 0; return; }
  if grep -Eq '^[[:space:]]*(variable|output|module|data|locals|provider|terraform|import|moved|removed|check)[[:space:]]*[{"]' <<<"$code"; then echo 0; return; fi
  echo 1
}

# G3 — exactly one cloudflare provider block with alias = "r2_soleur" across the given files, and its
# api_token is var.cf_api_token_r2_soleur (never the legacy var.cf_api_token_r2 or the default token).
p_alias_binding() {
  local all blk n=0 ok=1 line f files=()
  # Only a file whose raw text names r2_soleur can declare the alias (a raw grep is a superset of the lexed
  # text), so the lexer runs on those files alone.
  for f in "$@"; do grep -q 'r2_soleur' "$f" 2>/dev/null && files+=("$f"); done
  for f in "${files[@]}"; do unterminated "$(strip_comments "$f")" && { echo 0; return; }; done
  all="$(provider_blocks "${files[@]}")"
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

# G4 — root isolation, over the whole directory Terraform merges (the property is root-wide; G1-G2 read one
# file): (a) no *_override.tf / override.tf / *.tf.json file exists (each rewrites a block invisibly to a text
# guard; the root has none); (b) outside r2-soleur-account.tf no top-level *.tf binds anything to
# cloudflare.r2_soleur (a resource `provider =`, quoted or not, or a module `providers` map entry written with
# `=` or `:`); (c) every cloudflare_r2_bucket outside it stays on the legacy var.cf_r2_account_id, so a
# Soleur-account bucket cannot appear in another file through the default provider either; and (d) no
# moved/import/removed block outside it names a *_soleur bucket address.
p_root_isolation() {
  local d="$1" f base code
  for f in "$d"/*override.tf "$d"/*override.tf.json "$d"/*.tf.json; do
    [ -e "$f" ] && { echo 0; return; }
  done
  for f in "$d"/*.tf; do
    base="$(basename "$f")"
    [ "$base" = "r2-soleur-account.tf" ] && continue
    # A file whose RAW text names neither the alias nor an R2 bucket can violate neither check (the raw text is
    # a superset of the lexed text, and an unterminated comment there hides only that file), so skip lexing it.
    grep -Eq 'r2_soleur|cloudflare_r2_bucket|_soleur' "$f" || continue
    code="$(strip_comments "$f")"
    unterminated "$code" && { echo 0; return; }
    if grep -Eq '[=:][[:space:]]*"?cloudflare\.r2_soleur([^A-Za-z0-9_]|$)' <<<"$code"; then echo 0; return; fi
    # (d) no moved/import/removed block outside the bucket file re-points or forgets a *_soleur address.
    if grep -Eq '^[[:space:]]*(to|from)[[:space:]]*=[[:space:]]*cloudflare_r2_bucket\.[A-Za-z0-9_]+_soleur([^A-Za-z0-9_]|$)' <<<"$code"; then echo 0; return; fi
    if ! awk '
      /^[[:space:]]*resource[[:space:]]+"cloudflare_r2_bucket"/ { inb = 1; d = 0 }
      inb {
        if ($0 ~ /^[[:space:]]*account_id[[:space:]]*=/ && $0 !~ /=[[:space:]]*var\.cf_r2_account_id[[:space:]]*$/) bad = 1
        d += gsub(/\{/, "{"); d -= gsub(/\}/, "}")
        if (d <= 0 && /\}/) inb = 0
      }
      END { exit bad ? 1 : 0 }' <<<"$code"; then
      echo 0; return
    fi
  done
  echo 1
}

# --- Harness ------------------------------------------------------------------------------------

assert_holds() {
  local name="$1" fn="$2" file="$3" got
  got="$($fn "$file")"
  if [ "$got" = "1" ]; then pass; else fail "$name: property does not hold on the real file"; fi
}

assert_mutation() {
  local name="$1" fn="$2" file="$3" sed_expr="$4" tmp got rc
  [ "$($fn "$file")" = "1" ] || { fail "$name: positive control — the predicate is not green on the real file, so this row proves nothing"; return; }
  tmp="$(mktemp "$R2S_SCR/mut.XXXXXX")"
  assert_fixture_dir "$tmp"
  sed -E "$sed_expr" "$file" > "$tmp"
  rc=$?
  # A sed that errors leaves an empty file, which every predicate refuses: never grade that as "caught".
  if [ "$rc" -ne 0 ] || [ ! -s "$tmp" ]; then
    fail "$name: the mutation did not apply (sed rc=$rc or empty output)"
    rm -f "$tmp"; return
  fi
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

# G4 rows: a scratch root of symlinks to every real top-level *.tf plus ONE added file, so the predicate reads
# the real directory with exactly one difference.
assert_root_mutation() {
  local name="$1" added="$2" text="$3" root got
  [ "$(p_root_isolation "$DIR")" = "1" ] || { fail "$name: positive control — G4 is not green on the real root, so this row proves nothing"; return; }
  root="$(mktemp -d "$R2S_SCR/root.XXXXXX")"
  assert_fixture_dir "$root"
  ln -s "${ALL_TF[@]}" "$root/" || { fail "$name: could not link the real root"; rm -rf "$root"; return; }
  if [ -L "$root/$added" ]; then
    # Appending to a REAL root file: replace its symlink with a copy so the edit lands in scratch only.
    rm -f "$root/$added"; cp "$DIR/$added" "$root/$added"
    printf '%s\n' "$text" >> "$root/$added"
  else
    printf '%s\n' "$text" > "$root/$added"
  fi
  got="$(p_root_isolation "$root")"
  if [ "$got" = "0" ]; then pass; else fail "$name: MUTATION (added $added) did not flip G4 to failing"; fi
  rm -rf "$root"
}

# A variant that differs only in permitted ways MUST stay green (H2): attribute order shuffled (provider moved
# below name), extra whitespace around `=`, a full-line `#` comment naming the legacy alias in each block, and
# a multi-line `/* */` block holding a commented-out bucket. The comments make the row discriminate
# strip_comments itself: without it the `#` line is an unruled line in G1 and the commented bucket is a 4th
# resource in G2.
assert_permitted_variant() {
  local name="$1" fn="$2" file="$3" tmp got
  tmp="$(mktemp "$R2S_SCR/h2.XXXXXX")"
  assert_fixture_dir "$tmp"
  {
    awk '
      /^resource "cloudflare_r2_bucket"/ { print; print "  # provider = cloudflare.r2   (the legacy alias; NOT this file; glob soleur.ai/* opens no comment)"; next }
      /^[[:space:]]*provider[[:space:]]*=/ { held = $0; next }
      /^[[:space:]]*name[[:space:]]*=/ { print; if (held != "") { print held; held = "" }; next }
      { print }
    ' "$file" | sed -E 's/^([[:space:]]*[a-z_]+)[[:space:]]*=[[:space:]]*/\1    =   /'
    printf '%s\n' '/*' 'resource "cloudflare_r2_bucket" "decoy" {' '  account_id = var.cf_r2_account_id' '}' '*/'
  } > "$tmp"
  if cmp -s "$file" "$tmp"; then fail "$name: the permitted variant is identical to the real file (proves nothing)"; rm -f "$tmp"; return; fi
  got="$($fn "$tmp")"
  if [ "$got" = "1" ]; then pass; else fail "$name: a PERMITTED variant (order/whitespace/comments) was refused"; fi
  rm -f "$tmp"
}

# --- Harness self-test (ADR-193): each helper must be able to record a FAIL. Counters are saved and restored,
# and a broken helper aborts through printf + exit, never through the helpers under test. ------------------
selftest_abort() { printf 'FATAL: harness self-test: %s\n' "$1" >&2; exit 1; }
p_never() { echo 0; }
st_p=$passes; st_f=$fails
pass; fail "self-test probe (expected)" 2>/dev/null
{ [ "$passes" = $((st_p + 1)) ] && [ "$fails" = $((st_f + 1)) ]; } || selftest_abort "pass()/fail() did not each move their counter"
passes=$st_p; fails=$st_f
assert_mutation "self-test" p_exact_set "$TF" '$ a # an inert trailing comment' 2>/dev/null
{ [ "$passes" = "$st_p" ] && [ "$fails" = $((st_f + 1)) ]; } || selftest_abort "assert_mutation graded a property-preserving edit as caught"
passes=$st_p; fails=$st_f
assert_mutation "self-test" p_exact_set "$TF" 's/(/' 2>/dev/null
{ [ "$passes" = "$st_p" ] && [ "$fails" = $((st_f + 1)) ]; } || selftest_abort "assert_mutation graded a failing sed as caught"
passes=$st_p; fails=$st_f
assert_mutation_append "self-test" p_exact_set "$TF" '# an inert appended comment' 2>/dev/null
{ [ "$passes" = "$st_p" ] && [ "$fails" = $((st_f + 1)) ]; } || selftest_abort "assert_mutation_append graded a property-preserving append as caught"
passes=$st_p; fails=$st_f
assert_root_mutation "self-test" zz-inert.tf '# an inert file' 2>/dev/null
{ [ "$passes" = "$st_p" ] && [ "$fails" = $((st_f + 1)) ]; } || selftest_abort "assert_root_mutation graded an inert added file as caught"
passes=$st_p; fails=$st_f
assert_permitted_variant "self-test" p_never "$TF" 2>/dev/null
{ [ "$passes" = "$st_p" ] && [ "$fails" = $((st_f + 1)) ]; } || selftest_abort "assert_permitted_variant accepted a predicate that refuses everything"
passes=$st_p; fails=$st_f
assert_holds "self-test" p_never "$TF" 2>/dev/null
{ [ "$passes" = "$st_p" ] && [ "$fails" = $((st_f + 1)) ]; } || selftest_abort "assert_holds accepted a predicate that refuses everything"
passes=$st_p; fails=$st_f

# --- Rows ---------------------------------------------------------------------------------------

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
assert_mutation "G1 row10 (count = 0 added: the bucket is silently never created)" p_bucket_shape "$TF" \
  '/^resource "cloudflare_r2_bucket" "workspaces_luks_header_soleur"/ a\  count = 0'
assert_mutation "G1 row11 (a multi-line /* */ decoy holds the correct account_id above a legacy live line)" p_bucket_shape "$TF" \
  '0,/^  account_id = var\.cf_account_id$/ s//  \/*\n  account_id = var.cf_account_id\n  *\/\n  account_id = var.cf_r2_account_id/'
assert_mutation "G1 row12 (one ruled bucket wrapped in a multi-line /* */: removed from the config)" p_bucket_shape "$TF" \
  '/^resource "cloudflare_r2_bucket" "workspaces_luks_header_web_soleur"/ i\/*
$ a\*/'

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
assert_mutation_append "G2 row5b (a 4th bucket with an INDENTED, tab-separated header)" p_exact_set "$TF" \
  $'  resource\t"cloudflare_r2_bucket" "extra_soleur" {\n    provider   = cloudflare.r2_soleur\n    account_id = var.cf_account_id\n    name       = "soleur-extra"\n  }'
assert_mutation_append "G2 row6 (a doppler_secret consumer appended: it belongs in its group's file at cutover)" p_exact_set "$TF" \
  'resource "doppler_secret" "bucket_name" {
  project = "soleur"
  config  = "prd"
  name    = "X"
  value   = cloudflare_r2_bucket.workspaces_luks_header_soleur.name
}'
assert_mutation_append "G2 row6b (an indented moved {} block appended)" p_exact_set "$TF" \
  '  moved {
    from = cloudflare_r2_bucket.a
    to   = cloudflare_r2_bucket.b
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
assert_mutation_append "G3 (a second r2_soleur alias block, indented)" p_alias_with_main "$MAIN_TF" \
  '  provider "cloudflare" {
    alias     = "r2_soleur"
    api_token = var.cf_api_token_r2
  }'
assert_mutation "G3 (a multi-line /* */ decoy holds the correct api_token above a legacy live line)" p_alias_with_main "$MAIN_TF" \
  's/^  api_token = var\.cf_api_token_r2_soleur$/  \/*\n  api_token = var.cf_api_token_r2_soleur\n  *\/\n  api_token = var.cf_api_token_r2/'

assert_holds "G4 root isolation: no override/.tf.json file, no cloudflare.r2_soleur binding and no non-legacy R2 bucket outside r2-soleur-account.tf" p_root_isolation "$DIR"
assert_root_mutation "G4 (a bucket in another file bound to cloudflare.r2_soleur)" zz-extra.tf \
  'resource "cloudflare_r2_bucket" "extra" {
  provider   = cloudflare.r2_soleur
  account_id = var.cf_r2_account_id
  name       = "soleur-extra"
}'
assert_root_mutation "G4 (a bucket in another file on var.cf_account_id through the default provider)" zz-extra.tf \
  'resource "cloudflare_r2_bucket" "extra" {
  account_id = var.cf_account_id
  name       = "soleur-extra"
}'
assert_root_mutation "G4 (a bucket bound to the alias in the legacy QUOTED provider form)" zz-extra.tf \
  'resource "cloudflare_r2_bucket" "extra" {
  provider   = "cloudflare.r2_soleur"
  account_id = var.cf_r2_account_id
  name       = "soleur-extra"
}'
assert_root_mutation "G4 (a module providers map written with ':')" zz-extra.tf \
  'module "extra" {
  source    = "./modules/git-data-userdata"
  providers = {
    cloudflare: cloudflare.r2_soleur
  }
}'
assert_root_mutation "G4 (a moved block in another file re-points a _soleur address)" zz-extra.tf \
  'moved {
  from = cloudflare_r2_bucket.workspaces_luks_header_soleur
  to   = cloudflare_r2_bucket.elsewhere
}'
assert_root_mutation "G4 (a module call mapping its cloudflare provider to cloudflare.r2_soleur)" zz-extra.tf \
  'module "extra" {
  source    = "./modules/git-data-userdata"
  providers = {
    cloudflare = cloudflare.r2_soleur
  }
}'
assert_root_mutation "G4 (an override file next to the bucket file)" r2-soleur-account_override.tf \
  '# an override file, empty or not, is refused'
assert_root_mutation "G4 (a .tf.json config file)" zz-extra.tf.json '{}'
assert_root_mutation "G4 (a bound bucket appended to server.tf, BELOW its '# .../etc/default/*' comment)" server.tf \
  'resource "cloudflare_r2_bucket" "extra" {
  provider   = cloudflare.r2_soleur
  account_id = var.cf_account_id
  name       = "soleur-extra"
}'
assert_root_mutation "G4 (a bound bucket appended to cache.tf, BELOW its \"/api/shared/*\" string)" cache.tf \
  'resource "cloudflare_r2_bucket" "extra" {
  provider   = cloudflare.r2_soleur
  account_id = var.cf_account_id
  name       = "soleur-extra"
}'
assert_root_mutation "G4 (an unterminated /* block comment in a root file fails closed)" zz-extra.tf \
  '/* opened and never closed
resource "cloudflare_r2_bucket" "hidden" {
  provider = cloudflare.r2_soleur
}'

# L1 — the lexer hides no real code: for EVERY top-level *.tf, each column-0 block header a plain grep finds
# survives strip_comments. A lexer that swallows a file (a `/*` inside a string or a comment read as an
# opener) blinds G3/G4 to everything below it; this row is the positive control that would have caught it.
lexer_keeps_headers() {
  local f raw kept
  for f in "${ALL_TF[@]}"; do
    raw="$(grep -Ec '^(resource|module|provider|data|variable|output|locals|moved|removed|import|terraform|check)[[:space:]]' "$f")"
    kept="$(strip_comments "$f" | grep -Ec '^(resource|module|provider|data|variable|output|locals|moved|removed|import|terraform|check)[[:space:]]')"
    [ "$raw" = "$kept" ] || { printf 'lexer dropped %s of %s headers in %s\n' "$((raw - kept))" "$raw" "$(basename "$f")" >&2; return 1; }
  done
}
if lexer_keeps_headers; then pass; else fail "L1 strip_comments hides real block headers in a top-level *.tf"; fi

assert_permitted_variant "H2 G1 permitted variant (order, whitespace, comments) stays green" p_bucket_shape "$TF"
assert_permitted_variant "H2 G2 permitted variant stays green" p_exact_set "$TF"

# --- Minimum-cardinality guard (a silent-empty harness must fail loud) ---------------------------
# G1 1+10, G2 1+5, G3 1+4, G4 1+11, L1 1, H2 2 = 11 + 6 + 5 + 12 + 1 + 2 = 37.
total=$((passes + fails))
if [ "$total" -lt 37 ]; then
  printf 'FAIL: ran only %s assertions (<37) — suite did not execute fully\n' "${total}" >&2
  exit 1
fi

echo "r2-soleur-account: ${passes} passed, ${fails} failed (${total} assertions)"
[ "$fails" -eq 0 ]
