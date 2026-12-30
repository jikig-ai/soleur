#!/usr/bin/env bash
# Drift guard: NO tunnel ingress rule may carry a connector-relative service.
#
# ADR-114 I2 / #6425 / #6483 / #6594. This is ONE tunnel with MULTIPLE connector
# replicas and CF load-balances across them, so a `localhost:` service resolves on
# WHICHEVER replica answers. #6594: the infra-config POST was a coin-flipped WRITE
# self-verified against a separately coin-flipped READ, and the verify gate's retry
# loop laundered it into a green while #6577's ci-deploy.sh never reached web-1.
#
# UNIVERSAL, not per-hostname (review: architecture-strategist P2). I2 governs "any
# route whose correctness depends on which host answers" — so this asserts the
# invariant over EVERY ingress_rule and keeps an explicit (currently empty) allowlist
# for genuinely host-agnostic routes. An enumerated `deploy.`/`ssh.` guard passes
# while a NEW rule ships `localhost:`.
#
# It also closes the shadow-rule defeat (review: test-design-reviewer P1): CF ingress
# is first-match on hostname AND path, so
#     ingress_rule { hostname = "deploy.<base>", path = "/healthz", service = <pinned> }
#     ingress_rule { hostname = "deploy.<base>",                    service = "http://localhost:9000" }
# would satisfy a first-match-wins extractor while the real POST (path /hooks/...)
# falls through to the coin flip. Asserting over ALL rules makes rule ORDER and PATH
# irrelevant — the property is "no rule can serve this route from the wrong host".
#
# COMMENTS ARE STRIPPED BEFORE PARSING (review: test-design-reviewer P1). tunnel.tf's
# prose quotes `ssh://localhost:22` verbatim while explaining why it is wrong, so a
# naive parse can be defeated in BOTH directions: a `#` comment can satisfy the
# invariant, and a `/* */`-commented-out pinned service can shadow a live localhost
# line (awk has no block-comment awareness and last-assignment-wins). Stripping first
# makes the guard comment-blind rather than comment-anchored.
#
# `[[:space:]]*` around `=` rather than a literal space: `terraform fmt` re-aligns the
# equals column when a block gains an attribute (#5132).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF="$SCRIPT_DIR/tunnel.tf"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
INFRA_VALIDATION="$REPO_ROOT/.github/workflows/infra-validation.yml"

# Routes that may legitimately be connector-relative (host-agnostic). EMPTY by design:
# every route on this tunnel today is host-specific. Adding an entry is a deliberate
# I2 exemption and must carry a rationale.
ALLOW_CONNECTOR_RELATIVE=()

# Routes that MUST resolve via var.web_hosts (never a hardcoded IP): deploy. to web-1, ssh. to the jump holder.
REQUIRE_WEB1_ORIGIN=(deploy ssh)

fails=0
pass() { echo "  PASS: $1"; }
fail() {
  echo "  FAIL: $1" >&2
  fails=$((fails + 1))
}

echo "tunnel-origin-relative-ingress.test.sh"

# `-r` not `-f`: an unreadable file must fail with THIS message, not raw awk noise.
if [[ ! -r "$TF" ]]; then
  echo "FATAL: $TF not found or not readable" >&2
  exit 1
fi

# --- Emit "hostname|service" for EVERY ingress_rule, comments stripped ------------
# Two passes: (1) blank /* */ spans and drop whole-line # and // comments, so no
# prose can satisfy or defeat any assertion; (2) walk ingress_rule blocks by brace
# depth (depth-aware, so a nested origin_request {} cannot close the block early)
# and emit one record per rule.
# strip_tf <file>: pass 1 below, on its own so the origin locals are read through the same comment stripping.
strip_tf() {
  awk '
    # --- pass 1: strip comments, STRING-AWARE ---
    # The string tracking is load-bearing, not defensive polish: without it the `//`
    # in `http://localhost:9000` reads as a line comment and the value is truncated to
    # `http:` — which SILENTLY DEFEATS the universal localhost assertion (AC1 can then
    # never fire). Caught by the sandbox baseline, not by reasoning.
    {
      line = $0
      out = ""
      i = 1
      instr = 0
      while (i <= length(line)) {
        ch = substr(line, i, 1)
        c2 = substr(line, i, 2)
        if (inblockcomment) {
          if (c2 == "*/") { inblockcomment = 0; i += 2; continue }
          i++; continue
        }
        if (instr) {
          # A backslash escape inside a string consumes the next char verbatim, so an
          # escaped quote cannot end the string.
          if (ch == "\\") { out = out substr(line, i, 2); i += 2; continue }
          if (ch == "\"") { instr = 0 }
          out = out ch
          i++
          continue
        }
        if (ch == "\"") { instr = 1; out = out ch; i++; continue }
        if (c2 == "/*") { inblockcomment = 1; i += 2; continue }
        if (c2 == "//") { break }
        if (ch == "#") { break }
        out = out ch
        i++
      }
      print out
    }
  ' "$1"
}

# (#12867 C-a, F10) The ingress services name three locals (tunnel_origin_deploy, _ssh, _registry). origin_locals
# prints "<name>\t<expression>" for each quoted-string assignment of a tunnel_origin_* local, comments stripped;
# extract_rules <file> prints the records with every `local.tunnel_origin_*` service RESOLVED to its expression, so
# every assertion below reads the rendered service exactly as before the locals existed. A reference to a local that
# is not defined exactly once stays unresolved, and AC6 reds it. The sentinel first line keeps the locals stream
# non-empty: with an empty first file, awk's NR == FNR would swallow the records as map entries.
origin_locals() {
  strip_tf "$1" | sed -nE 's/^[[:space:]]*(tunnel_origin_[a-z0-9_]+)[[:space:]]*=[[:space:]]*"(.*)"[[:space:]]*$/\1\t\2/p'
}
extract_rules() {
  local raw
  raw="$(extract_rules_raw "$1")"
  awk -F'\t' -v OFS='\t' '
    NR == FNR { n[$1]++; v[$1] = $2; next }
    {
      i = index($2, "|"); host = substr($2, 1, i - 1); svc = substr($2, i + 1)
      if (svc ~ /^local\.tunnel_origin_[a-z0-9_]+$/ && n[substr(svc, 7)] == 1) svc = v[substr(svc, 7)]
      $2 = host "|" svc; print
    }
  ' <(printf '__never_empty__\t\n'; origin_locals "$1") - <<<"$raw"
}
extract_rules_raw() {
  strip_tf "$1" | awk '
    # --- pass 2: extract ingress_rule records ---
    /^resource "cloudflare_zero_trust_tunnel_cloudflared_config"/ { inres = 1; split($0, q, "\""); res = q[4] }
    inres && /ingress_rule[[:space:]]*\{/ {
      inrule = 1; depth = 0; host = ""; svc = ""; orq = ""; inorq = 0
    }
    inrule {
      if ($0 ~ /origin_request[[:space:]]*\{/) { inorq = 1; orqd = depth }
      n = gsub(/\{/, "{"); depth += n
      n = gsub(/\}/, "}"); depth -= n
      if ($0 ~ /^[[:space:]]*hostname[[:space:]]*=/) {
        host = $0
        sub(/^[[:space:]]*hostname[[:space:]]*=[[:space:]]*/, "", host)
        sub(/^"/, "", host); sub(/"[[:space:]]*$/, "", host)
      }
      if ($0 ~ /^[[:space:]]*service[[:space:]]*=/) {
        svc = $0
        sub(/^[[:space:]]*service[[:space:]]*=[[:space:]]*/, "", svc)
        # Strip ONLY the surrounding quote pair — a gsub of every quote also eats the
        # inner quotes of var.web_hosts["web-1"], silently defeating the var assert.
        sub(/^"/, "", svc); sub(/"[[:space:]]*$/, "", svc)
      }
      # origin_request body, whitespace-free and blank-line-free, so AC4 can pin it (#6357 fail-fast).
      if (inorq) { line = $0; gsub(/[[:space:]]+/, "", line); if (line != "") orq = orq line ";"; if (depth <= orqd) inorq = 0 }
      if (depth <= 0) {
        if (svc != "") { print res "\t" host "|" svc "\t" orq }
        inrule = 0
      }
    }
  '
}
rules_by_res="$(extract_rules "$TF")"
rules_by_res_raw="$(extract_rules_raw "$TF")"

# Each record is "<config resource name>\t<hostname>|<service>\t<origin_request body>"; every assertion
# below reads the rule field, and AC4 pins the registry rule's origin_request.
rules="$(cut -f2 <<<"$rules_by_res")"

rule_count=0
[[ -n "$rules" ]] && rule_count=$(printf '%s\n' "$rules" | grep -c '|') || true

# --- AC0: the extractor actually saw the file --------------------------------------
# A REAL cardinality assert: it counts rules EXTRACTED, not turns of a literal list.
# The previous `for host in deploy ssh; do n_checked++` incremented unconditionally
# over a two-element literal, so it was always 2 and could never fire — it asserted
# that bash can iterate (review: test-design-reviewer P2 + pattern-recognition P2).
# tunnel.tf ships deploy./ssh./registry. + one per web host (#12868) + a catch-all; require >= 5 service-bearing
# rules so a blinded extractor fails LOUD instead of vacuously passing AC1.
MIN_RULES=5
if [[ "$rule_count" -lt "$MIN_RULES" ]]; then
  fail "extracted only $rule_count ingress_rule(s) with a service; expected >= $MIN_RULES — the parse broke and every assertion below is vacuous"
else
  pass "extracted $rule_count service-bearing ingress_rule(s)"
fi

# --- AC1 (universal): no rule may be connector-relative -----------------------------
connector_relative=0
while IFS='|' read -r host svc; do
  [[ -z "$svc" ]] && continue
  allowed=0
  for a in ${ALLOW_CONNECTOR_RELATIVE[@]+"${ALLOW_CONNECTOR_RELATIVE[@]}"}; do
    [[ "$host" == "$a" ]] && allowed=1
  done
  if [[ "$svc" == *localhost* || "$svc" == *127.0.0.1* ]]; then
    if [[ "$allowed" -eq 1 ]]; then
      pass "${host:-<no-hostname>}: connector-relative but explicitly allowlisted"
    else
      fail "${host:-<no-hostname>}: service is connector-relative ($svc) — ADR-114 I2. CF load-balances across connector replicas, so this resolves on whichever host answers (#6425/#6594). Pin the origin, or add the hostname to ALLOW_CONNECTOR_RELATIVE with a rationale."
      connector_relative=$((connector_relative + 1))
    fi
  fi
done <<< "$rules"
[[ "$connector_relative" -eq 0 ]] && pass "no ingress_rule is connector-relative (checked $rule_count)"

# --- AC2: deploy. resolves to web-1, ssh. to the jump holder, via var.web_hosts (never a hardcoded IP) ----
for want in "${REQUIRE_WEB1_ORIGIN[@]}"; do
  matched=0
  bad=0
  while IFS='|' read -r host svc; do
    [[ "$host" == "$want."* ]] || continue
    matched=$((matched + 1))
    # #12867 J-a: ssh. targets the jump holder's address, local.jump_holder_private_ip (tunnel.tf's role map over
    # var.web_hosts plus the bastion literal, indexed by local.jump_holder; web-hosts-generic.test.sh pins its shape).
    if [[ "$svc" != *'var.web_hosts["web-1"].private_ip'* && ! ( "$want" == ssh && "$svc" == 'ssh://${local.jump_holder_private_ip}:22' ) ]]; then
      fail "$want.: service ($svc) does not derive its origin from var.web_hosts (the jump holder's role-map address for ssh.) — never hardcode a web address"
      bad=$((bad + 1))
    fi
  done <<< "$rules"

  if [[ "$matched" -eq 0 ]]; then
    fail "$want.: no ingress_rule found — extraction broke, or the route was removed (guard would be blind)"
  elif [[ "$bad" -eq 0 ]]; then
    # Gated on bad==0: an unconditional pass here prints "all origin-pinned" in the
    # same breath as a FAIL naming one that isn't — a PASS line that reports coverage
    # it did not measure is the exact false-reassurance this suite exists to reject.
    pass "$want.: $matched rule(s) found, all origin-pinned via var.web_hosts"
  fi
done

# --- AC4 (#6357): the registry rule keeps its fail-fast origin_request -----------------
# The record set is exact, so a dropped or reshaped origin_request reds. The tunnel config is the ONE
# `_config.web` (#12937 ruling, 2026-11-23); ADR-329's tunnel phase recreated it on the new account (PR #12958).
REG_RULE=$'web\tregistry.${var.app_domain_base}|tcp://${local.registry_endpoint}\torigin_request{;connect_timeout="5s";no_happy_eyeballs=true;};'
has_reg_rule() { grep -qxF "$REG_RULE" <<<"$1"; }
if has_reg_rule "$rules_by_res"; then
  pass "AC4: the registry rule carries the fail-fast origin_request (connect_timeout, no_happy_eyeballs)"
else
  fail "AC4: the registry rule lost its origin_request {connect_timeout, no_happy_eyeballs} (#6357)"
fi
mut_rules="$(sed -E 's#^(web\tregistry\.[^\t]*\t).*#\1#' <<<"$rules_by_res")"
if [[ "$mut_rules" != "$rules_by_res" ]] && ! has_reg_rule "$mut_rules"; then
  pass "AC4 mutation: a registry rule with its origin_request deleted is caught"
else
  fail "AC4 origin_request mutation did not land or was not caught"
fi

# --- AC5 (#12937): the connector census reads the Soleur account the tunnel moved to ----------------------
# The census literal lives in scripts/tunnel-connector-census.sh; the scheduled census step reads it after
# sourcing that file, never Doppler CF_ACCOUNT_ID. Its committed source of truth is the Soleur account literal
# `readonly CF_VERIFY_ACCOUNT=` in scripts/check-cloudflare-token-drift.sh (the scheduled token-drift check's
# verify account). The #12931 migration gate that held the target before is deleted (Phase 5 cleanup).
DRIFT_CHECK="$REPO_ROOT/scripts/check-cloudflare-token-drift.sh"
CENSUS_SH="$REPO_ROOT/scripts/tunnel-connector-census.sh"
P_TMP="$(mktemp -d)"
trap 'rm -rf "$P_TMP"' EXIT
acct_of() { grep -E '^readonly CF_VERIFY_ACCOUNT="[0-9a-f]{32}"$' "$1" | sed -E 's/.*"([0-9a-f]{32})".*/\1/'; }
census_acct_of() { bash -c 'source "$1" >/dev/null 2>&1; printf "%s" "${CF_TUNNEL_ACCOUNT_ID:-}"' _ "$1"; }
# The ONE parity predicate, run on the real files and on every mutated copy below. Empty never equals.
acct_parity() { local t; t="$(acct_of "$1")"; [[ -n "$t" && "$2" == "$t" ]]; }
VERIFY_ACCT="$(acct_of "$DRIFT_CHECK")"
CENSUS_ACCT="$(census_acct_of "$CENSUS_SH")"
if acct_parity "$DRIFT_CHECK" "$CENSUS_ACCT"; then
  pass "census CF_TUNNEL_ACCOUNT_ID equals the token-drift check's CF_VERIFY_ACCOUNT"
else
  fail "census CF_TUNNEL_ACCOUNT_ID ('$CENSUS_ACCT') differs from the token-drift check's CF_VERIFY_ACCOUNT ('$VERIFY_ACCT')"
fi
# Mutation 1: a verify account that differs from the census literal.
sed -E 's/^(readonly CF_VERIFY_ACCOUNT=")[0-9a-f]{32}"/\1ffffffffffffffffffffffffffffffff"/' "$DRIFT_CHECK" >"$P_TMP/drift-mut.sh"
if ! cmp -s "$DRIFT_CHECK" "$P_TMP/drift-mut.sh" && [[ "$(acct_of "$P_TMP/drift-mut.sh")" == "ffffffffffffffffffffffffffffffff" ]] \
  && ! acct_parity "$P_TMP/drift-mut.sh" "$CENSUS_ACCT"; then
  pass "AC5 mutation: a verify account that differs from the census literal is caught"
else
  fail "AC5 mutation did not land or was not caught"
fi
# Mutation 2: the extractor finds no `readonly CF_VERIFY_ACCOUNT=` line (renamed key) -> empty never equals.
# The second call pins "empty never equals" itself: an empty census against an empty extract would be
# equal strings, so only the `-n "$t"` conjunct rejects it (the first call reds only because the census side is set).
sed -E 's/^readonly CF_VERIFY_ACCOUNT=/readonly CF_VERIFY_ACCOUNT_RENAMED=/' "$DRIFT_CHECK" >"$P_TMP/drift-mut2.sh"
if ! cmp -s "$DRIFT_CHECK" "$P_TMP/drift-mut2.sh" && [[ -z "$(acct_of "$P_TMP/drift-mut2.sh")" ]] \
  && ! acct_parity "$P_TMP/drift-mut2.sh" "$CENSUS_ACCT" && ! acct_parity "$P_TMP/drift-mut2.sh" ""; then
  pass "AC5 mutation: a renamed CF_VERIFY_ACCOUNT key (empty extract) is caught, even against an empty census"
else
  fail "AC5 rename mutation did not land or was not caught"
fi
# Mutation 3: a census literal that differs from the verify account.
sed -E 's/^(CF_TUNNEL_ACCOUNT_ID=")[0-9a-f]{32}"/\1ffffffffffffffffffffffffffffffff"/' "$CENSUS_SH" >"$P_TMP/census-lit-mut.sh"
MUT_CENSUS_ACCT="$(census_acct_of "$P_TMP/census-lit-mut.sh")"
if ! cmp -s "$CENSUS_SH" "$P_TMP/census-lit-mut.sh" && [[ "$MUT_CENSUS_ACCT" == "ffffffffffffffffffffffffffffffff" ]] \
  && ! acct_parity "$DRIFT_CHECK" "$MUT_CENSUS_ACCT"; then
  pass "AC5 mutation: a census literal that differs from the verify account is caught"
else
  fail "AC5 census-literal mutation did not land or was not caught"
fi
CENSUS_WF="$REPO_ROOT/.github/workflows/scheduled-inngest-health.yml"
census_step() { awk '/- name: Census tunnel connectors \(ADR-114 I1\)/{f=1} f&&/^      - name: /&&!/Census tunnel connectors/{exit} f' "$1" | grep -vE '^[[:space:]]*#'; }
reads_tunnel_acct() { local cs; cs="$(census_step "$1")"; grep -qF 'CF_ACCOUNT_ID="${CF_TUNNEL_ACCOUNT_ID:-}"' <<<"$cs" && ! grep -qF 'secrets get CF_ACCOUNT_ID' <<<"$cs"; }
if reads_tunnel_acct "$CENSUS_WF"; then
  pass "the census step takes its account from CF_TUNNEL_ACCOUNT_ID, not Doppler CF_ACCOUNT_ID"
else
  fail "the census step does not read CF_TUNNEL_ACCOUNT_ID (or still reads Doppler CF_ACCOUNT_ID)"
fi
sed 's/CF_ACCOUNT_ID="${CF_TUNNEL_ACCOUNT_ID:-}"/CF_ACCOUNT_ID="${CF_ACCOUNT_ID_FROM_DOPPLER:-}"/' "$CENSUS_WF" >"$P_TMP/census-mut.yml"
if ! cmp -s "$CENSUS_WF" "$P_TMP/census-mut.yml" && ! reads_tunnel_acct "$P_TMP/census-mut.yml"; then
  pass "AC5 mutation: a census step that no longer reads CF_TUNNEL_ACCOUNT_ID is caught"
else
  fail "AC5 census mutation did not land or was not caught"
fi
# The tunnel lookup skips deleted namesakes.
lookup_ok() { local cs; cs="$(census_step "$1")"; grep -qF 'cfd_tunnel?name=soleur-web-platform&is_deleted=false"' <<<"$cs"; }
if lookup_ok "$CENSUS_WF"; then
  pass "the census tunnel lookup filters is_deleted=false"
else
  fail "the census tunnel lookup lost is_deleted=false"
fi
sed 's/&is_deleted=false"/"/' "$CENSUS_WF" >"$P_TMP/census-mut2.yml"
if ! cmp -s "$CENSUS_WF" "$P_TMP/census-mut2.yml" && ! lookup_ok "$P_TMP/census-mut2.yml"; then
  pass "AC5 mutation: a lookup without is_deleted=false is caught"
else
  fail "AC5 lookup mutation did not land or was not caught"
fi
# ...and asks for the name tunnel.tf gives the tunnel: a renamed tunnel leaves the census on tunnel_id_unresolved forever.
tf_tunnel_name() { awk '/^resource "cloudflare_zero_trust_tunnel_cloudflared" "web" \{/{f=1} f&&/^\}/{exit} f' "$1" | sed -nE 's/^[[:space:]]*name[[:space:]]*=[[:space:]]*"([^"]+)".*/\1/p'; }
census_name() { census_step "$1" | grep -oE 'cfd_tunnel\?name=[^&"]+' | sed 's/.*name=//' | sort -u; }
name_parity() { local t c; t="$(tf_tunnel_name "$1")"; c="$(census_name "$2")"; [[ -n "$t" && "$c" == "$t" ]]; }
if name_parity "$TF" "$CENSUS_WF"; then
  pass "the census lookup name equals tunnel.tf web's name ('$(tf_tunnel_name "$TF")')"
else
  fail "the census lookup name ('$(census_name "$CENSUS_WF")') differs from tunnel.tf web's name ('$(tf_tunnel_name "$TF")')"
fi
awk '/^resource "cloudflare_zero_trust_tunnel_cloudflared" "web" \{/{f=1} f&&/^[[:space:]]*name[[:space:]]*=/{sub(/"[^"]+"/, "\"soleur-web-platform-2\""); f=0} {print}' "$TF" >"$P_TMP/tunnel-mut2.tf"
if [[ "$(tf_tunnel_name "$P_TMP/tunnel-mut2.tf")" == "soleur-web-platform-2" ]] && ! name_parity "$P_TMP/tunnel-mut2.tf" "$CENSUS_WF"; then
  pass "AC5 mutation: a renamed tunnel is caught"
else
  fail "AC5 name mutation did not land or was not caught"
fi

# --- AC6 (#12867 C-a, F10): the origins are named locals, each pinned to its expression ----------------------
# Each route's service is exactly its local, and each local is assigned exactly once to the expression below. ssh. and
# registry. are byte-for-byte the inline services C-a replaced. deploy. is the one deliberate change since: #13782 PR 2
# moved it from plain HTTP :9000 to web-1's stunnel4 TLS 1.3 terminator on :9443 (ADR-346), still origin-relative.
declare -A WANT_ORIGIN=(
  [deploy]='https://${var.web_hosts["web-1"].private_ip}:9443'
  [ssh]='ssh://${local.jump_holder_private_ip}:22'
  [registry]='tcp://${local.registry_endpoint}'
  [deploy-web-2]='https://${var.web_hosts["web-2"].private_ip}:9443'
)
WANT_ORIGIN[deploy-web-1]="${WANT_ORIGIN[deploy]}"  # today both name web-1; step 7 moves only deploy.
OL="$(origin_locals "$TF")"
for want in deploy ssh registry deploy-web-1 deploy-web-2; do
  loc="tunnel_origin_${want//-/_}"
  raw_svc="$(cut -f2 <<<"$rules_by_res_raw" | awk -F'|' -v h="$want." 'index($1, h) == 1 { print $2 }')"
  if [[ "$raw_svc" == "local.$loc" ]]; then
    pass "AC6: $want.'s service is local.$loc"
  else
    fail "AC6: $want.'s service is [$raw_svc], not exactly local.$loc (one rule, named local)"
  fi
  defs="$(awk -F'\t' -v n="$loc" '$1 == n' <<<"$OL")"
  if [[ "$(grep -c . <<<"$defs")" -eq 1 && "$(cut -f2 <<<"$defs")" == "${WANT_ORIGIN[$want]}" ]]; then
    pass "AC6: local.$loc is assigned once, to ${WANT_ORIGIN[$want]}"
  else
    fail "AC6: local.$loc must be assigned exactly once to ${WANT_ORIGIN[$want]} (found: ${defs:-none})"
  fi
done
if ! grep -qE '^(local|var)\.' <<<"$(cut -f2 <<<"$rules_by_res" | cut -d'|' -f2-)"; then
  pass "AC6: every service resolves to a string (no bare local./var. reference left for AC1 to miss)"
else
  fail "AC6: a service is a bare reference the resolver could not expand: $(cut -f2 <<<"$rules_by_res" | grep -E '\|(local|var)\.' | paste -sd' ' -)"
fi
# Mutation: the deploy. local turned connector-relative must still reach AC1 through the resolver.
sed -E 's#^([[:space:]]*tunnel_origin_deploy[[:space:]]*=[[:space:]]*)".*"#\1"http://localhost:9000"#' "$TF" >"$P_TMP/tunnel-mut-local.tf"
if ! cmp -s "$TF" "$P_TMP/tunnel-mut-local.tf" && grep -qxF 'deploy.${var.app_domain_base}|http://localhost:9000' <<<"$(cut -f2 <<<"$(extract_rules "$P_TMP/tunnel-mut-local.tf")")"; then
  pass "AC6 mutation: a connector-relative tunnel_origin_deploy reaches AC1 through the resolver"
else
  fail "AC6 local mutation did not land or the resolver hid it from AC1"
fi
# Mutation: a second assignment of the ssh. local leaves its reference unresolved, and the bare-reference row reds.
awk '{ print } /^[[:space:]]*tunnel_origin_ssh[[:space:]]*=/ { print "  tunnel_origin_ssh = \"ssh://localhost:22\"" }' "$TF" >"$P_TMP/tunnel-mut-dup.tf"
if ! cmp -s "$TF" "$P_TMP/tunnel-mut-dup.tf" && grep -qxF 'ssh.${var.app_domain_base}|local.tunnel_origin_ssh' <<<"$(cut -f2 <<<"$(extract_rules "$P_TMP/tunnel-mut-dup.tf")")"; then
  pass "AC6 mutation: a doubly assigned tunnel_origin_ssh stays unresolved (and so reds the bare-reference row)"
else
  fail "AC6 duplicate-local mutation did not land or was resolved anyway"
fi

# --- AC3: this guard is actually wired into CI --------------------------------------
# Since #8736 presence under apps/web-platform/infra/ IS registration — the
# deploy-script-tests matrix legs glob-derive and run it — so an unregistered
# suite can no longer ship as zero coverage, and what remains to pin is the
# CONNECTION: the legs' run-registered-suites.sh invocation.
if [[ ! -r "$INFRA_VALIDATION" ]]; then
  fail "infra-validation.yml not readable at $INFRA_VALIDATION — cannot verify this guard is wired into CI"
elif grep -qE 'run: bash apps/web-platform/infra/run-registered-suites\.sh' "$INFRA_VALIDATION"; then
  pass "the suite runner is invoked in infra-validation.yml (glob registration since #8736)"
else
  fail "the suite runner is NOT invoked in infra-validation.yml — no infra suite would run in CI (silent zero coverage)"
fi

if [[ "$fails" -gt 0 ]]; then
  echo "FAILED ($fails)" >&2
  exit 1
fi
echo "OK"
