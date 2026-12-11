#!/usr/bin/env bash
# Pins the EU-residency location allow-set across every site that encodes it (#6453).
#
# The set {nbg1, fsn1, hel1} is GDPR residency policy (CLO T-1, GA-blocking) and is
# replicated across FOUR sites in two languages:
#
#   1. apps/web-platform/infra/variables.tf  var.location          validation
#   2. apps/web-platform/infra/variables.tf  var.registry_location validation
#   3. apps/web-platform/infra/variables.tf  var.web_hosts         validation
#   4. tests/scripts/lib/stock-preflight-gate.sh  STOCK_PREFLIGHT_EU_LOCATIONS
#
# Nothing pinned them together. The stock gate's own test OVERRIDES
# STOCK_PREFLIGHT_EU_LOCATIONS with a synthetic topology ("eu-a eu-b eu-c") precisely so it
# stays hermetic — which means the REAL default was asserted by no test at all.
#
# Drift is not cosmetic. The gate's abort prints an "orderable in EU: <list>" suggestion
# built from its copy; terraform's validation rejects a location using its copy. If they
# diverge, the gate either advises a location terraform will refuse (misdirection in the one
# message an operator reads while a prod recreate is blocked) or silently omits a legal one.
#
# Precedent: tests/scripts/test-destroy-guard-regex-parity.sh pins the [ack-destroy] regex
# across six sites for the same reason — CODEOWNERS gates approval, not content coherence.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TF="$REPO_ROOT/apps/web-platform/infra/variables.tf"
GATE="$REPO_ROOT/tests/scripts/lib/stock-preflight-gate.sh"

passes=0
fails=0
pass() { passes=$((passes + 1)); }
fail() { fails=$((fails + 1)); echo "FAIL: $1" >&2; }

# INSTRUMENT SELF-TEST (#12659): drive both verdict helpers once; refuse to continue unless both counters moved.
{ pass; fail "self-test"; } 2>/dev/null
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then
  printf '[FATAL] INSTRUMENT BROKEN: self-test left passes=%d fails=%d, expected 1/1.\n' "$passes" "$fails" >&2
  exit 2
fi
passes=0
fails=0

# Canonical, sorted+normalised. Changing this line is a GDPR-residency decision, not a
# refactor — it must move in lockstep with all four sites.
CANONICAL="fsn1 hel1 nbg1"

# Both extractors read stdin. A LISTED site is a line that is the WHOLE condition: it starts with `condition =` (so a
# commented-out condition is not a site), the second argument is one of the three location variables, and nothing but a
# trailing comment follows, so `... || var.location == "ash"` is not a listed site and reds the multiset row (#12659).
# Anchored on the `condition` + `contains(` CONSTRUCT, never a bare `nbg1` token: the same file names nbg1/fsn1/hel1 in
# `error_message` prose AND in two long `description` strings, so a bare-token grep matches its own documentation.
# `=` takes `[[:space:]]*` because `terraform fmt` re-aligns it; inside the call the spacing is fmt's own.
COND='^[[:space:]]*condition[[:space:]]*=[[:space:]]*'
SET='contains\([[:space:]]*\[[^]]*\],[[:space:]]*'
LISTED="${COND}(${SET}var\.(registry_)?location\)|alltrue\(\[for h in values\(var\.web_hosts\) : ${SET}h\.location\)\]\))[[:space:]]*(#.*)?\$"

# tf_allowsets: one `<second-arg> <sorted set>` line per listed site.
tf_allowsets() {
  local call set arg
  grep -E "$LISTED" | grep -oE 'contains\([[:space:]]*\[[^]]*\],[[:space:]]*[a-z_.]+\)' | while read -r call; do
    set="${call#*[}"; arg="${set#*],}"; set="${set%%]*}"; arg="${arg%)}"
    # Quotes and spaces go first, then commas split: `"nbg1 fsn1"` is one wrong member, never two right ones.
    printf '%s %s\n' "${arg// /}" "$(printf '%s\n' "$set" | tr -d '" ' | tr ',' '\n' | sort | paste -sd' ' -)"
  done
}

# tf_unlisted: every other line with a contains( call that names a location or quotes a Hetzner location or datacenter
# code anywhere on the line. Comment and description lines are prose. A fourth site must be added to LISTED and
# EXPECTED_SITES, never skipped. From any contains( to the end of its line, fewer ) than ( is reported too: the call may
# continue where this scan cannot read it. Limits: a condition
# without contains(), an oddly named variable with an unknown code, and a list held in a local.
tf_unlisted() {
  grep -vE '^[[:space:]]*(#|//|description[[:space:]]*=)' | grep -vE "$LISTED" | grep -E 'contains[[:space:]]*\(' \
    | awk '{ open = 0; r = $0; while (match(r, /contains[[:space:]]*\(/)) { r = substr(r, RSTART); c = r; o = gsub(/\(/, "", c); if (o > gsub(/\)/, "", c)) open = 1; r = substr(r, 2) } if (open || tolower($0) ~ /location|region|datacenter|zone|"(fsn1|hel1|nbg1|ash|hil|sin)(-dc[0-9]+)?"/) print }'
}

mapfile -t TF_SITES < <(tf_allowsets < "$TF")
site_args() { tf_allowsets | cut -d' ' -f1 | sort | paste -sd' ' -; }
EXPECTED_SITES="h.location var.location var.registry_location"

# 1. The exact multiset of sites (no `sort -u`: a duplicated site is a change too). If the extraction silently
#    collapses to zero (a fmt change, a refactor to a local, a renamed attribute), every comparison below would
#    vacuously pass.
sites="$(site_args < "$TF")"
if [[ "$sites" == "$EXPECTED_SITES" ]]; then
  pass
else
  fail "the terraform EU location sites in variables.tf are '${sites}', expected '${EXPECTED_SITES}'. Either a site was added/removed/weakened (update EXPECTED_SITES + this test) or the extractor stopped matching (fmt drift) — do NOT ignore: a zero-extraction makes this whole suite vacuous."
fi

# 2. Every terraform site equals the canonical set.
for site in "${TF_SITES[@]}"; do
  if [[ "${site#* }" == "$CANONICAL" ]]; then
    pass
  else
    fail "terraform allow-set for ${site%% *} is '${site#* }', expected '${CANONICAL}' — EU residency sets have drifted apart within variables.tf"
  fi
done

# 2b. No location-valued contains() escapes the list above.
unlisted="$(tf_unlisted < "$TF")"
if [[ -z "$unlisted" ]]; then
  pass
else
  fail "variables.tf has a location-like contains() outside the listed EU sites (a new EU site is added to LISTED, EXPECTED_SITES and EXPECTED_ASSERTIONS, with the canonical set; a line that is not a location is renamed or excluded from tf_unlisted): ${unlisted}"
fi

# 2b-bis. A block comment could hide a listed site from Terraform and not from a line scan, so the file carries none.
block_comments() { sed -E 's/"[^"]*"//g; s/(#|\/\/).*//' | grep -F '/*'; }
if [[ -z "$(block_comments < "$TF")" ]]; then
  pass
else
  fail "variables.tf has a block comment; use # so this suite reads what Terraform reads"
fi

# 2b-ter. Each listed condition is the first non-comment line of a `validation` block (Terraform refuses the plan; a `check` block's
# assert only warns), and no override file replaces the block this suite reads.
validated_sites() {
  grep -vE '^[[:space:]]*(#|//)' | awk 'prev ~ /^[[:space:]]*validation[[:space:]]*\{[[:space:]]*$/ { print } { prev = $0 }' | tf_allowsets | grep -c .
}
if [[ "$(validated_sites < "$TF")" == "${#TF_SITES[@]}" ]]; then
  pass
else
  fail "a listed EU condition does not directly follow \`validation {\` (it must refuse the plan, not warn)"
fi
tracked="$(git -C "$REPO_ROOT" ls-files -- apps/web-platform/infra)"
overrides() { grep -E '^apps/web-platform/infra/([^/]*_)?override\.tf(\.json)?$'; }
if [[ "$tracked" == *apps/web-platform/infra/variables.tf* && -z "$(overrides <<<"$tracked")" ]]; then
  pass
else
  fail "a Terraform override file in apps/web-platform/infra can replace a validation this suite reads (or the file list is empty)"
fi

# 2c. The extractors against the real file with one synthesized edit.
REAL_TF="$(< "$TF")"
fixture() { # <name> <want sites> <want unlisted: 0|1> <variables.tf text>
  local got_sites got_un=0
  got_sites="$(site_args <<<"$4")"
  [[ -z "$(tf_unlisted <<<"$4")" ]] || got_un=1
  if [[ "$4" == "$REAL_TF" ]]; then fail "fixture '$1' did not land"
  elif [[ "$got_sites" == "$2" && "$got_un" == "$3" ]]; then pass
  else fail "fixture '$1': sites '${got_sites}' unlisted=${got_un}, expected '$2' unlisted=$3"; fi
}
# fixture owns its verdict, so it is driven with inputs that must fail whatever the product file says: an operand no
# extractor returns, twice, and no edit at all.
ST="$passes $fails"
{
  fixture "self-test sites" "wrong" "$([[ -z "$unlisted" ]]; echo $?)" "$REAL_TF"$'\n'
  fixture "self-test unlisted" "$sites" 2 "$REAL_TF"$'\n'
  fixture "self-test no edit" "$sites" "$([[ -z "$unlisted" ]]; echo $?)" "$REAL_TF"
} 2>/dev/null
if [[ "$passes $((fails - 3))" != "$ST" ]]; then
  printf '[FATAL] INSTRUMENT BROKEN: fixture passed an input it must fail (passes fails: %s, then %s).\n' "$ST" "$passes $fails" >&2
  exit 2
fi
passes="${ST% *}"; fails="${ST#* }"
after() { printf '%s\n    %s\n' "$REAL_TF" "$1"; }
fixture "a non-location contains() is not a site" "$EXPECTED_SITES" 0 \
  "$(after 'condition     = alltrue([for h in values(var.web_hosts) : contains(["primary", "standby"], h.luks_monitor_profile)])')"
for w in zz_fixture_location ZZ_FIXTURE_REGION zz_fixture_datacenter zz_fixture_zone; do
  fixture "a fourth site is seen by its name alone ($w)" "$EXPECTED_SITES" 1 "$(after "condition     = contains([\"xyz\"], var.$w)")"
done
for w in fsn1 hel1 nbg1 ash hil sin; do
  fixture "a fourth site is seen by its location code alone ($w)" "$EXPECTED_SITES" 1 "$(after "condition     = contains([\"$w\"], var.spare)")"
done
fixture "a location named before the call is seen" "$EXPECTED_SITES" 1 "$(after 'condition     = alltrue([for l in var.zz_fixture_locations : contains(["us-east"], l)])')"
fixture "prose and balanced non-location calls change nothing" "$EXPECTED_SITES" 0 "$(after $'description = "contains (per host) the location"\n    condition = contains(concat(["a"], var.more), var.spare)')"
fixture "a fourth site is seen by its datacenter code alone" "$EXPECTED_SITES" 1 "$(after 'condition     = contains(["ash-dc1"], var.spare)')"
fixture "an indexed location argument is seen" "$EXPECTED_SITES" 1 "$(after 'condition     = contains(["us-east"], var.p["location"])')"
fixture "a wrapped location argument is seen" "$EXPECTED_SITES" 1 "$(after 'condition     = contains(["us-east"], coalesce(var.location_x, "y"))')"
fixture "an indexed list argument is seen" "$EXPECTED_SITES" 1 "$(after 'condition     = contains(["us-east"], var.backup_regions[0])')"
fixture "a space before the parenthesis is seen" "$EXPECTED_SITES" 1 "$(after 'condition     = contains (["ash"], var.spare)')"
fixture "a call left open at the end of its line is seen" "$EXPECTED_SITES" 1 "$(after $'condition     = contains([\n      "x"], var.spare)')"
fixture "a call with a closed inner call left open is seen" "$EXPECTED_SITES" 1 "$(after $'condition     = contains(concat(["x"], var.more),\n      var.spare)')"
fixture "a second call left open on the line is seen" "$EXPECTED_SITES" 1 "$(after $'condition     = alltrue([for h in var.x : contains(["a"], h.role)]) && contains([\n      "y"], var.spare)')"
fixture "a wrapped set is seen" "$EXPECTED_SITES" 1 "$(after 'condition     = contains(tolist(["ash"]), var.spare)')"
fixture "a contains() on a continuation line is seen" "$EXPECTED_SITES" 1 "$(after $'condition     = var.x == "y" ||\n      contains(["ash"], var.spare)')"
without() { tr ' ' '\n' <<<"$EXPECTED_SITES" | grep -vxF "$1" | paste -sd' ' -; }
fixture "a weakened listed site leaves the multiset" "$(without var.location)" 1 \
  "$(sed -E 's/(condition[[:space:]]*=.*, var\.location\)).*$/\1 || var.location == "ash"/' "$TF")"
fixture "a commented-out listed site leaves the multiset" "$(without var.registry_location)" 0 \
  "$(sed -E 's/^([[:space:]]*)(condition[[:space:]]*=.*var\.registry_location\))/\1# \2/' "$TF")"
fixture "a trailing comment on a listed site changes nothing" "$EXPECTED_SITES" 0 \
  "$(sed -E 's/(condition[[:space:]]*=.*, var\.location\)).*$/\1 # EU only, fixture/' "$TF")"
# The block that validates var.location becomes a `check`; a comment line inside the real one changes nothing.
as_check="$(grep -vE '^[[:space:]]*(#|//)' "$TF" | awk 'NR > 1 { if ($0 ~ /, var\.location\)/) sub(/validation/, "check \"x\"", p); print p } { p = $0 } END { print p }')"
commented="$(awk '/, var\.location\)/ { print "    # note" } { print }' "$TF")"
if [[ "$(validated_sites <<<"$as_check")" == $((${#TF_SITES[@]} - 1)) && "$(validated_sites <<<"$commented")" == "${#TF_SITES[@]}" ]]; then
  pass
else
  fail "validated_sites does not separate a check block from a comment line"
fi
if [[ "$(printf 'apps/web-platform/infra/%s\n' override.tf x_override.tf.json overrides.tf no-override.md sentry/override.tf | overrides | wc -l | tr -d ' ')" == 2 ]]; then
  pass
else
  fail "overrides does not see exactly the two override spellings of its own directory"
fi
if [[ -n "$(block_comments <<<"$(after '/* x */')")" && -z "$(block_comments <<<"$(after 'x = "a/*" # apps/*/infra')")" ]]; then
  pass
else
  fail "block_comments does not separate a block comment from a glob in a line comment"
fi
if [[ "$(tf_allowsets <<<'    condition = contains(["nbg1 fsn1", "hel1"], var.location)')" == "var.location hel1 nbg1fsn1" ]]; then
  pass
else
  fail "tf_allowsets reads a space-joined member as two members"
fi

# 3. The gate's default matches. Read the DEFAULT out of the `${VAR:-...}` expansion rather
#    than sourcing the file: the suite that sources it overrides the value, so sourcing here
#    would assert the override, not the shipped default.
gate_default=$(grep -oE 'STOCK_PREFLIGHT_EU_LOCATIONS="\$\{STOCK_PREFLIGHT_EU_LOCATIONS:-[^}]*\}"' "$GATE" \
  | sed -E 's/.*:-([^}]*)\}"/\1/')
if [[ -n "$gate_default" ]]; then
  pass
else
  fail "could not extract STOCK_PREFLIGHT_EU_LOCATIONS's default from ${GATE#"$REPO_ROOT/"} — the \${VAR:-default} shape changed; this test is now blind"
fi

gate_norm=$(printf '%s\n' $gate_default | sort | tr '\n' ' ' | sed 's/ $//')
if [[ "$gate_norm" == "$CANONICAL" ]]; then
  pass
else
  fail "stock-preflight-gate.sh's EU allow-set is '${gate_norm}', expected '${CANONICAL}' — the gate's 'orderable in EU' suggestion has drifted from the terraform residency validation"
fi

# Exact count, reported outside fail() (ADR-193): a deleted row or a neutered helper changes the total.
EXPECTED_ASSERTIONS=40
if [[ $((passes + fails)) -ne "$EXPECTED_ASSERTIONS" ]]; then
  printf 'eu-location-allowset-parity: FAIL (%d assertions ran, expected exactly %d)\n' "$((passes + fails))" "$EXPECTED_ASSERTIONS" >&2
  exit 1
fi
echo "eu-location-allowset-parity: $passes passed, $fails failed"
[ "$fails" -eq 0 ] || exit 1
