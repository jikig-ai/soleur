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

# Canonical, sorted+normalised. Changing this line is a GDPR-residency decision, not a
# refactor — it must move in lockstep with all four sites.
CANONICAL="fsn1 hel1 nbg1"

# Both extractors read stdin and only lines that START with `condition =` (a commented-out condition is not a
# site). Anchored on the `condition` + `contains(` CONSTRUCT, never a bare `nbg1` token: the same file names
# nbg1/fsn1/hel1 in `error_message` prose AND in two long `description` strings, so a bare-token grep matches its
# own documentation and reports sites that do not exist. Spacing is `[[:space:]]*` throughout because
# `terraform fmt` re-aligns `=` when a block gains an attribute. Limit: a condition split over several lines is
# not read (a listed site split that way reds the multiset row).
#
# A LISTED site is the WHOLE condition: the second argument is one of the three location variables and nothing
# follows it, so `... || var.location == "ash"` is not a listed site and reds the multiset row (#12659). A
# non-location `contains()` is not read at all.
COND='^[[:space:]]*condition[[:space:]]*=[[:space:]]*'
SET='contains\([[:space:]]*\[[^]]*\],[[:space:]]*'
LISTED="${COND}(${SET}var\.(registry_)?location\)|alltrue\(\[for h in values\(var\.web_hosts\) : ${SET}h\.location\)\]\))[[:space:]]*\$"

# tf_allowsets: one `<second-arg> <sorted set>` line per listed site.
tf_allowsets() {
  local call set arg
  grep -E "$LISTED" | grep -oE 'contains\([[:space:]]*\[[^]]*\],[[:space:]]*[a-z_.]+\)' | while read -r call; do
    set="${call#*[}"; arg="${set#*],}"; set="${set%%]*}"; arg="${arg%)}"
    # shellcheck disable=SC2086 # word splitting is the normalisation
    printf '%s %s\n' "${arg// /}" "$(printf '%s\n' ${set//[\",]/ } | sort | paste -sd' ' -)"
  done
}

# tf_unlisted: every contains() on an unlisted `condition =` line that still looks like a location allow-set: its
# second argument is named like one, or its list holds a Hetzner location code. A fourth site must be added to the
# multiset below, never skipped.
tf_unlisted() {
  grep -E "$COND" | grep -vE "$LISTED" | grep -oE 'contains\([[:space:]]*(\[[^]]*\]|[^],[]*),[^)]*\)' \
    | grep -iE ',[^],]*(location|region|datacenter)[^],]*\)$|"(fsn1|hel1|nbg1|ash|hil|sin)"'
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
  fail "variables.tf has a location-like contains() outside the listed EU sites: ${unlisted}"
fi

# 2c. The two extractors against synthesized conditions appended to the real file.
REAL_TF="$(< "$TF")"
fixture() { # <name> <want sites> <want unlisted: 0|1> <variables.tf text>
  local got_sites got_un=0
  got_sites="$(site_args <<<"$4")"
  [[ -z "$(tf_unlisted <<<"$4")" ]] || got_un=1
  if [[ "$4" == "$REAL_TF" ]]; then fail "fixture '$1' did not land"
  elif [[ "$got_sites" == "$2" && "$got_un" == "$3" ]]; then pass
  else fail "fixture '$1': sites '${got_sites}' unlisted=${got_un}, expected '$2' unlisted=$3"; fi
}
fixture "a non-location contains() is not a site" "$EXPECTED_SITES" 0 \
  "$REAL_TF"$'\n    condition     = alltrue([for h in values(var.web_hosts) : contains(["primary", "standby"], h.luks_monitor_profile)])'
fixture "a fourth location site is seen as unlisted" "$EXPECTED_SITES" 1 \
  "$REAL_TF"$'\n    condition     = contains(["ash"], var.backup_location)'
fixture "a commented-out listed site leaves the multiset" "h.location var.location" 0 \
  "$(sed -E 's/^([[:space:]]*)(condition[[:space:]]*=.*var\.registry_location\))/\1# \2/' "$TF")"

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

echo "eu-location-allowset-parity: $passes passed, $fails failed"
[ "$fails" -eq 0 ] || exit 1
