#!/usr/bin/env bash

# Tests for the #6049 drift-proof chain that keeps bot synthetic check-runs in
# lockstep with the CI Required ruleset.
#
# Run: bash plugins/soleur/test/required-checks-canonical-parity.test.sh
#
# Three guards, all file-vs-file and deterministic (no GitHub API):
#
#   1. PARITY: the CI-Required subset of scripts/required-checks.txt (the SSOT
#      the bot action derives CHECK_NAMES from) equals — as a SET, both ⊆ and ⊇
#      — the `integration_id == 15368` contexts of the canonical ruleset JSON.
#      Computed via `jq select(.integration_id==15368)`, NOT a `CodeQL` string
#      literal, so a future second GHAS/non-15368 required check is handled
#      structurally instead of silently breaking this test.
#   2. COMPOSITE→SSOT: the action derives CHECK_NAMES from required-checks.txt
#      (a `grep`), so a future re-hardcode of the array reintroduces the exact
#      drift #6049 fixed and this test catches it (the action is exempt from
#      lint-bot-synthetic-completeness.sh by construction).
#   3. PIN-PARITY: the gitleaks version + SHA256 pin is identical across all
#      four install files (secret-scan.yml, ci.yml, main-health-monitor.yml, and
#      the action) — a silent divergence would scan the bot diff with a different
#      engine than the required `gitleaks scan` job.
#
# The CLA contexts {cla-check, cla-evidence} live in required-checks.txt AND now
# have their own canonical JSON (scripts/ci-cla-required-ruleset-canonical-
# required-status-checks.json). They are excluded from the CI-parity checks (they
# are a DIFFERENT ruleset) via CLA_EXCLUDE, which is now DERIVED from that CLA
# canonical (not a hardcoded named set) — so a 3rd CLA context flows through
# automatically once the canonical is updated.
#
# CLA drift is now guarded on all three dimensions (#6061), closing the former
# "entirely unguarded" gap:
#   - canonical JSONs (bypass + required-status-checks) mirror the create-script;
#   - daily live↔canonical coverage via the cron-ruleset-bypass-audit Inngest fn
#     (enforcement + bypass_actors + required_status_checks, per-ruleset step);
#   - file-vs-file: Test 7 below (SSOT CLA subset == CLA canonical) + the
#     canonical↔create-script sync gates in tests/scripts/test-audit-ruleset-bypass.sh.
# Test 7 keeps required-checks.txt and the CLA canonical in lockstep: the bot
# composite action synthesizes a green check-run for every name in required-
# checks.txt including cla-check/cla-evidence, so a 3rd CLA context mirrored into
# the canonical but NOT into required-checks.txt would deadlock bot PRs.
#
# Refs: #6049, #6061

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=./test-helpers.sh
# Owning trap installed BEFORE the helper is sourced: test-helpers.sh composes its
# incident-sandbox cleanup over an existing EXIT trap, whereas a trap installed
# afterwards replaces it and leaks the sandbox on every direct run (#8659). The
# `:-` guard keeps it a no-op if the suite exits before allocating the scratch dir
# (e.g. the git-location tripwire's exit 97 inside the source line itself).
trap '[[ -z "${TMP:-}" ]] || rm -rf "$TMP"' EXIT
source "$SCRIPT_DIR/test-helpers.sh"

# Pin C collation so `sort` and `comm` agree on byte order — without this,
# locale-aware `sort` interleaves upper/lowercase (`Bash…` vs `allowlist…`) and
# `comm` (byte order) rejects the input as "not in sorted order".
export LC_ALL=C

REPO_ROOT="$SCRIPT_DIR/../../.."
CONFIG_FILE="$REPO_ROOT/scripts/required-checks.txt"
CANONICAL="$REPO_ROOT/scripts/ci-required-ruleset-canonical-required-status-checks.json"
ACTION_YML="$REPO_ROOT/.github/actions/bot-pr-with-synthetic-checks/action.yml"
ACTION_RUN_GOLDEN="$SCRIPT_DIR/fixtures/bot-pr-with-synthetic-checks-run-block.golden"
SECRET_SCAN_YML="$REPO_ROOT/.github/workflows/secret-scan.yml"
CI_YML="$REPO_ROOT/.github/workflows/ci.yml"
# 4th gitleaks install site (#7307). main-health-monitor.yml runs TEST_GROUP=all,
# so it needs the same gitleaks the gitleaks suites FAIL without under CI=true (#8266:
# they skip per arm and any skip fails under CI); an unregistered
# copy drifts silently and makes the monitor scan with a different gitleaks than CI.
MHM_YML="$REPO_ROOT/.github/workflows/main-health-monitor.yml"
CLA_CANONICAL="$REPO_ROOT/scripts/ci-cla-required-ruleset-canonical-required-status-checks.json"

# CLA exclusion for the CI-parity checks, DERIVED from the CLA canonical (#6061)
# — the CLA contexts belong to a different ruleset and must not be misattributed
# as CI drift. Deriving (vs a hardcoded named set) means a 3rd CLA context is
# handled structurally. GUARD: `mapfile`/`while-read` under `set -euo pipefail`
# does NOT reap a jq failure inside process substitution, so an empty derive
# would silently exclude NOTHING and misread CLA leakage as CI drift — the
# `>= 2` non-empty guard is the real protection.
assert_file_exists "$CLA_CANONICAL" "CLA RSC canonical exists"
CLA_EXCLUDE=()
while IFS= read -r c; do CLA_EXCLUDE+=("$c"); done < <(jq -e -r '.[].context' "$CLA_CANONICAL")
(( ${#CLA_EXCLUDE[@]} >= 2 )) || { echo "FAIL: CLA_EXCLUDE derived < 2 contexts (jq failure or empty canonical)"; exit 1; }

echo "=== required-checks ↔ canonical parity (#6049) ==="
echo ""

# --- Shared parsers -------------------------------------------------------

# Normalize required-check rows with the SAME leading-`#`-only comment and
# quote-as-syntax rules the lint, the action, and the wallclock watch use.
# This is the ONE row-normalization copy in this test file; the CLA-section
# reader below composes it after section extraction rather than carrying a
# second divergent implementation.
normalize_required_rows() {
  local line
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^[[:space:]]*# ]] && continue
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    if [[ "$line" == \"*\" ]]; then
      line="${line#\"}"
      line="${line%\"}"
    fi
    [[ -z "$line" ]] && continue
    printf '%s\n' "$line"
  done
}

# Parse required-checks.txt. Emits one logical required-check name per line;
# CLA rows remain in the population for the wallclock comparator. Validation
# is raw-input validation: invalid bytes are schema violations even inside a
# comment row, because the merged weekly watch rejects the same byte input.
parse_required_population() {
  local file="$1"
  input_rc=0
  python3 - "$file" 2>/dev/null <<'PY' || input_rc=$?
import sys
try:
    data = open(sys.argv[1], "rb").read()
except OSError:
    sys.exit(5)
if b"\0" in data:
    sys.exit(1)
if data and not data.endswith(b"\n"):
    sys.exit(2)
try:
    data.decode("utf-8")
except UnicodeDecodeError:
    sys.exit(4)
PY
  if [[ "$input_rc" -eq 1 ]]; then
    echo "required-checks population contains a NUL byte — cannot represent it in shell keys" >&2
    return 2
  fi
  if [[ "$input_rc" -eq 2 ]]; then
    echo "required-checks population has an unterminated final line — newline-terminate the SSOT row explicitly" >&2
    return 2
  fi
  if [[ "$input_rc" -eq 4 ]]; then
    echo "required-checks population is not valid UTF-8 — measurement keys must have one canonical byte form" >&2
    return 2
  fi
  if [[ "$input_rc" -ne 0 ]]; then
    echo "could not validate the required-checks population byte input" >&2
    return 2
  fi
  normalize_required_rows < "$file"
}

# Apply the canonical-ruleset post-processing to that logical population:
# drop the CLA set. Quote handling belongs to the shared population parser and
# is intentionally not repeated here. Kept in sync with
# scripts/lint-bot-synthetic-completeness.sh.
parse_ci_required() {
  local file="$1" line c skip
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    skip=false
    for c in "${CLA_EXCLUDE[@]}"; do
      [[ "$line" == "$c" ]] && { skip=true; break; }
    done
    $skip && continue
    printf '%s\n' "$line"
  done < <(parse_required_population "$file")
}

# Emit the canonical JSON's `integration_id == 15368` contexts, one per line.
canonical_15368() {
  jq -r '.[] | select(.integration_id == 15368) | .context' "$1"
}

# Test diagnostics are CI-log output. Keep comparisons byte-exact internally,
# but flatten control/format/line-separator bytes and break runner-command
# introducers in any mismatch text printed by this suite.
sanitize_log_text() {
  printf '%s' "$1" | python3 -c 'import re, sys, unicodedata; raw = sys.stdin.buffer.read(); text = raw.decode("utf-8", "replace"); visible = "".join(" " if unicodedata.category(ch) in {"Cc", "Cf", "Zl", "Zp"} else ch for ch in text); visible = re.sub(r":(?=:)", ": ", visible); visible = re.sub(r"#(?=#\[)", "# ", visible); sys.stdout.buffer.write(visible.encode("utf-8"))'
}

# assert_eq with an empty expected value, without printing attacker-controlled
# actual bytes raw when the comparison fails. PASS/FAIL accounting mirrors
# assert_eq so the anti-vacuity floor still counts the assertion exactly once.
assert_empty_sanitized() {
  local actual="$1" label="$2"
  if [[ -z "$actual" ]]; then
    echo "  PASS: $label"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: $label"
    echo "    expected empty, got: $(sanitize_log_text "$actual")"
    FAIL=$((FAIL + 1))
  fi
}

# Given a config file and a canonical JSON, print two blocks separated by a
# `---ONLY-IN-CANONICAL---` sentinel: names only in the config (⊆ violations)
# then names only in canonical (⊇ violations). Both empty == perfect parity.
diff_sets() {
  local cfg="$1" canon="$2" a b
  a=$(parse_ci_required "$cfg" | sort -u)
  b=$(canonical_15368 "$canon" | sort -u)
  comm -23 <(printf '%s\n' "$a") <(printf '%s\n' "$b")
  printf '%s\n' "---ONLY-IN-CANONICAL---"
  comm -13 <(printf '%s\n' "$a") <(printf '%s\n' "$b")
}

only_in_config() { sed -n "1,/^---ONLY-IN-CANONICAL---$/p" <<< "$1" | sed '/^---ONLY-IN-CANONICAL---$/d'; }
only_in_canon()  { sed -n "/^---ONLY-IN-CANONICAL---$/,\$p" <<< "$1" | sed '/^---ONLY-IN-CANONICAL---$/d'; }

# Parse ONLY the CLA Required ruleset section of required-checks.txt (for Test 7).
# The section start is EXACT-anchored on `^#…CLA Required ruleset$` — a loose
# `CLA Required.*ruleset` match would hit the line-7 header comment
# (`#   - "CLA Required" ruleset: cla-check`) and slurp the whole CI section.
# The end is bounded on the next `^#…ruleset$` header OR EOF, so a future section
# appended after CLA is not slurped. Applies the same leading-`#`-only comment
# rule + quote-strip, but deliberately does NOT inherit the CLA_EXCLUDE filter —
# Test 7 WANTS the CLA lines, and a cloned parse_ci_required would exclude them
# and pass vacuously.
parse_cla_section() {
  local file="$1" line
  awk '
    /^#[[:space:]]*CLA Required ruleset[[:space:]]*$/ { in_section=1; next }
    in_section && /^#[[:space:]]*[A-Za-z].*ruleset[[:space:]]*$/ { in_section=0 }
    in_section { print }
  ' "$file" | normalize_required_rows
}

# --- Test 1: real files are in perfect parity (both directions) -----------

echo "Test 1: required-checks.txt CI-subset == canonical 15368 contexts (⊆ and ⊇)"
assert_file_exists "$CONFIG_FILE" "required-checks.txt exists"
assert_file_exists "$CANONICAL" "canonical JSON exists"

real_diff=$(diff_sets "$CONFIG_FILE" "$CANONICAL")
extra_in_config=$(only_in_config "$real_diff" | sed '/^$/d')
missing_from_config=$(only_in_canon "$real_diff" | sed '/^$/d')

assert_empty_sanitized "$extra_in_config" "(1a) no CI name in required-checks.txt absent from canonical-15368 (⊆)"
assert_empty_sanitized "$missing_from_config" "(1b) no canonical-15368 context missing from required-checks.txt (⊇)"

# Sanity: the set is non-empty (a both-empty parse would pass vacuously).
n_ci=$(parse_ci_required "$CONFIG_FILE" | wc -l | tr -d ' ')
n_canon=$(canonical_15368 "$CANONICAL" | wc -l | tr -d ' ')
if [[ "$n_ci" -ge 11 && "$n_canon" -ge 11 ]]; then
  echo "  PASS: (1c) non-vacuous — $n_ci CI names, $n_canon canonical-15368 contexts"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (1c) suspiciously small set — n_ci=$n_ci n_canon=$n_canon"
  FAIL=$((FAIL + 1))
fi

# Probe the diagnostic wrapper in a command-substitution subshell: the probe
# failure must not count against this suite, but its printed bytes must be
# neutralized exactly as a real mismatch would be.
sanitized_mismatch_probe=$(assert_empty_sanitized $'evil##[error]probe\n::error::forged' "(probe)")
if [[ "$sanitized_mismatch_probe" != *"##["* && "$sanitized_mismatch_probe" != *"::"* ]]; then
  echo "  PASS: (1d) canonical mismatch diagnostics do not emit workflow-command introducers"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (1d) canonical mismatch diagnostic emitted raw introducers: $(_th_sanitize_diag "$sanitized_mismatch_probe")"
  FAIL=$((FAIL + 1))
fi
if [[ "$sanitized_mismatch_probe" == *"evil# #[error]probe : :error: :forged"* ]]; then
  echo "  PASS: (1e) sanitized canonical mismatch offender remains readable"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (1e) sanitized canonical mismatch offender unreadable: $(_th_sanitize_diag "$sanitized_mismatch_probe")"
  FAIL=$((FAIL + 1))
fi

# (1f) The sanitizer runs ONLY on the failure path, so a fully green suite
# never exercises it — probe it directly: a deliberately failing
# assert_contains_sanitized in a subprocess must emit the sanitized rendering
# of the hostile haystack and none of its raw bytes. The haystack carries a
# line separator, ESC, and both workflow-command introducer shapes.
hostile_haystack=$(python3 -c 'import sys; sys.stdout.write("pre" + chr(0x2028) + chr(0x1B) + "x##[error]y::error::z")')
sanitize_fail_out=$(assert_contains_sanitized "$hostile_haystack" "never-present-needle" "(probe)" 2>&1)
sanitize_probe_ok=1
[[ "$sanitize_fail_out" == *$'\xe2\x80\xa8'* ]] && sanitize_probe_ok=0
[[ "$sanitize_fail_out" == *$'\x1b'* ]] && sanitize_probe_ok=0
[[ "$sanitize_fail_out" == *"##["* ]] && sanitize_probe_ok=0
[[ "$sanitize_fail_out" == *"::"* ]] && sanitize_probe_ok=0
if [[ "$sanitize_probe_ok" -eq 1 && "$sanitize_fail_out" == *"# #["* && "$sanitize_fail_out" == *": :error"* ]]; then
  echo "  PASS: (1f) failing assert_contains_sanitized emits the sanitized rendering and no raw hostile bytes"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (1f) failing assert_contains_sanitized leaked raw bytes or lost readability: $(_th_sanitize_diag "$sanitize_fail_out")"
  FAIL=$((FAIL + 1))
fi
# (1g) The comparison itself stays byte-exact: a haystack differing from the
# needle ONLY by hostile bytes must NOT match even though both render alike
# after sanitization.
byte_exact_probe=$(assert_contains_sanitized "$(python3 -c 'import sys; sys.stdout.write("pre" + chr(0x2028) + "xpost")')" "pre xpost" "(probe)" 2>&1)
if [[ "$byte_exact_probe" == *"FAIL:"* ]]; then
  echo "  PASS: (1g) assert_contains_sanitized comparison remains byte-exact (no sanitized-vs-sanitized weakening)"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (1g) assert_contains_sanitized matched a byte-distinct needle"
  FAIL=$((FAIL + 1))
fi
echo ""

# --- Test 2: mutation — extra canonical context is caught (⊇ violation) ----

echo "Test 2: adding a canonical-15368 context not in required-checks.txt FAILS (⊇)"
TMP=$(mktemp -d)
jq '. + [{"context": "z-fake-context", "integration_id": 15368}]' "$CANONICAL" > "$TMP/canon-extra.json"
mut_diff=$(diff_sets "$CONFIG_FILE" "$TMP/canon-extra.json")
mut_missing=$(only_in_canon "$mut_diff" | sed '/^$/d')
assert_contains_sanitized "$mut_missing" "z-fake-context" "(2) fake canonical context surfaces as a ⊇ violation"
echo ""

# --- Test 3: mutation — a dropped required-checks name is caught (⊇) --------
# Dropping a name FROM required-checks.txt that canonical still has is a ⊇
# violation (canonical ⊄ config): the name surfaces in `only_in_canon`.

echo "Test 3: removing a name from required-checks.txt FAILS (⊇)"
# Drop 'guards-ruleset' from a config copy; it must then surface as canonical-only.
grep -v '^guards-ruleset$' "$CONFIG_FILE" > "$TMP/cfg-drop.txt"
drop_diff=$(diff_sets "$TMP/cfg-drop.txt" "$CANONICAL")
drop_missing=$(only_in_canon "$drop_diff" | sed '/^$/d')
assert_contains_sanitized "$drop_missing" "guards-ruleset" "(3) dropped name surfaces as a ⊇ violation (canonical has it, config doesn't)"
echo ""

# --- Test 3b: mutation — an EXTRA required-checks name is caught (⊆) --------
# Negative control for the `only_in_config` / `comm -23` slice: Tests 2 & 3
# both land in `only_in_canon`, so without this the ⊆-detection path is only
# ever asserted empty (Test 1a) and a broken slice would pass vacuously.

echo "Test 3b: adding a name to required-checks.txt not in canonical FAILS (⊆)"
{ cat "$CONFIG_FILE"; printf '\nz-config-only-fake\n'; } > "$TMP/cfg-extra.txt"
extra_diff=$(diff_sets "$TMP/cfg-extra.txt" "$CANONICAL")
extra_present=$(only_in_config "$extra_diff" | sed '/^$/d')
assert_contains_sanitized "$extra_present" "z-config-only-fake" "(3b) config-only name surfaces as a ⊆ violation (config has it, canonical doesn't)"
echo ""

# --- Test 4: composite→SSOT guard (future re-hardcode caught) ---------------
# The action is exempt from lint-bot-synthetic-completeness.sh by construction,
# so this is its ONLY synchronous protection. Assert the SSOT is actually READ
# (a loop `done < "$REQUIRED_CHECKS_FILE"` + the exact assignment) — a bare
# `grep required-checks.txt` matches the comment block too, so a re-hardcode
# that deletes the read-loop but keeps the comments would pass a mention-grep.

echo "Test 4: action.yml derives CHECK_NAMES from scripts/required-checks.txt"
assert_file_exists "$ACTION_YML" "action.yml exists"
if grep -qE 'REQUIRED_CHECKS_FILE=.*required-checks\.txt' "$ACTION_YML"; then
  echo "  PASS: (4a) action.yml assigns REQUIRED_CHECKS_FILE=scripts/required-checks.txt"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (4a) action.yml does NOT assign REQUIRED_CHECKS_FILE to required-checks.txt"
  FAIL=$((FAIL + 1))
fi
if grep -qE 'done[[:space:]]*<[[:space:]]*"\$REQUIRED_CHECKS_FILE"' "$ACTION_YML"; then
  echo "  PASS: (4b) action.yml READS the SSOT in a loop (done < \$REQUIRED_CHECKS_FILE)"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (4b) action.yml does NOT read the SSOT in a loop — CHECK_NAMES may be re-hardcoded"
  FAIL=$((FAIL + 1))
fi
# Negative guard: no hardcoded CHECK_NAMES array literal (any first element, not
# just `test`) — matches `CHECK_NAMES=(` followed by a non-`)` token.
if grep -qE 'CHECK_NAMES=\([[:space:]]*[^)[:space:]]' "$ACTION_YML"; then
  echo "  FAIL: (4c) action.yml hardcodes a non-empty CHECK_NAMES=(...) array"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: (4c) no hardcoded non-empty CHECK_NAMES=(...) array in action.yml"
  PASS=$((PASS + 1))
fi
echo ""

# --- Test 5: gitleaks pin-parity across all four install files --------------

echo "Test 5: gitleaks version + SHA256 pin is identical across all 4 sites"
extract_version() {
  grep -oE 'GITLEAKS_VERSION["]?[[:space:]]*[:=][[:space:]]*"?[0-9]+\.[0-9]+\.[0-9]+' "$1" \
    | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1
}
extract_sha() {
  grep -oE 'GITLEAKS_SHA256["]?[[:space:]]*[:=][[:space:]]*"?[0-9a-f]{64}' "$1" \
    | grep -oE '[0-9a-f]{64}' | head -1
}
# IN-FILE duplicates are a parity surface too. `test-scripts-heavy` clones the
# gitleaks env block inside ci.yml, so the same pin now lives twice in one file —
# and the `head -1` extractors above would never see the second copy diverge.
extract_versions_all() {
  grep -oE 'GITLEAKS_VERSION["]?[[:space:]]*[:=][[:space:]]*"?[0-9]+\.[0-9]+\.[0-9]+' "$1" \
    | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | sort -u
}
extract_shas_all() {
  grep -oE 'GITLEAKS_SHA256["]?[[:space:]]*[:=][[:space:]]*"?[0-9a-f]{64}' "$1" \
    | grep -oE '[0-9a-f]{64}' | sort -u
}

for f in "$SECRET_SCAN_YML" "$CI_YML" "$ACTION_YML" "$MHM_YML"; do
  assert_file_exists "$f" "pin site exists: ${f##*/}"
done

ss_v=$(extract_version "$SECRET_SCAN_YML"); ss_s=$(extract_sha "$SECRET_SCAN_YML")
ci_v=$(extract_version "$CI_YML");          ci_s=$(extract_sha "$CI_YML")
ac_v=$(extract_version "$ACTION_YML");       ac_s=$(extract_sha "$ACTION_YML")
mhm_v=$(extract_version "$MHM_YML");         mhm_s=$(extract_sha "$MHM_YML")

# Non-empty guard first — a missing pin would make two empties compare equal.
if [[ -n "$ss_v" && -n "$ss_s" && -n "$ci_v" && -n "$ci_s" && -n "$ac_v" && -n "$ac_s" && -n "$mhm_v" && -n "$mhm_s" ]]; then
  echo "  PASS: (5a) all four sites declare a gitleaks version + SHA256 pin"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (5a) a gitleaks pin is missing — ss=[$ss_v/$ss_s] ci=[$ci_v/$ci_s] action=[$ac_v/$ac_s] mhm=[$mhm_v/$mhm_s]"
  FAIL=$((FAIL + 1))
fi
assert_eq "$ss_v" "$ci_v" "(5b) secret-scan.yml version == ci.yml version"
assert_eq "$ss_v" "$ac_v" "(5c) secret-scan.yml version == action version"
assert_eq "$ss_s" "$ci_s" "(5d) secret-scan.yml SHA256 == ci.yml SHA256"
assert_eq "$ss_s" "$ac_s" "(5e) secret-scan.yml SHA256 == action SHA256"
assert_eq "$ss_v" "$mhm_v" "(5f) secret-scan.yml version == main-health-monitor version"
assert_eq "$ss_s" "$mhm_s" "(5g) secret-scan.yml SHA256 == main-health-monitor SHA256"

# (5g2/5g3) Every in-file declaration of the pin must agree — a file that says
# the same thing twice must say it ONCE. ci.yml now carries the gitleaks env in
# both test-scripts jobs; a bump that edits only the first copy stays green
# under 5b-5g while the heavy leg runs a different binary.
for f in "$SECRET_SCAN_YML" "$CI_YML" "$ACTION_YML" "$MHM_YML"; do
  _nv="$(extract_versions_all "$f" | grep -c . || true)"
  _ns="$(extract_shas_all "$f" | grep -c . || true)"
  assert_eq "1" "$_nv" "(5g2) ${f##*/} declares exactly one distinct gitleaks version"
  assert_eq "1" "$_ns" "(5g3) ${f##*/} declares exactly one distinct gitleaks SHA256"
done

# (5h/5i) The OPERATOR-FACING remediation strings carry the same version. These are
# a 5th and 6th declaration site the four-workflow comparison above cannot see: both
# GL_REMEDIATION literals tell a developer which gitleaks to install, and on a bump
# they go stale silently while 5a-5g stay green. The suites that assert "8.24.2" are
# no backstop — they would red, and the cheapest fix is to bump the TEST literal,
# leaving the remediation pointing at a version CI no longer uses.
extract_remediation_version() {
  grep -oE 'GL_REMEDIATION="[^"]*gitleaks [0-9]+\.[0-9]+\.[0-9]+' "$1" \
    | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1
}
HOOK_SCAN="$REPO_ROOT/.claude/hooks/git-commit-secret-scan.sh"
PRD_SCAN="$REPO_ROOT/plugins/soleur/skills/code-to-prd/scripts/code-to-prd.sh"
hook_rv=$(extract_remediation_version "$HOOK_SCAN")
prd_rv=$(extract_remediation_version "$PRD_SCAN")
if [[ -n "$hook_rv" && -n "$prd_rv" ]]; then
  echo "  PASS: (5h) both GL_REMEDIATION strings declare a gitleaks version"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (5h) a GL_REMEDIATION version is missing or unparseable — hook=[$hook_rv] prd=[$prd_rv]"
  FAIL=$((FAIL + 1))
fi
assert_eq "$ss_v" "$hook_rv" "(5i) secret-scan.yml version == git-commit-secret-scan.sh remediation"
assert_eq "$ss_v" "$prd_rv"  "(5j) secret-scan.yml version == code-to-prd.sh remediation"
echo ""

# --- Test 6: parser logic-parity across the parser-carrying copies ----------
# The leading-`#`-only required-checks.txt parser is replicated in the ACTION
# run block (the copy that actually posts checks in CI), the wallclock watch's
# ingestion copy, and parse_required_population above — plus the byte-pinned
# golden, which is a derived copy drift-locked to the action by the Test-6
# byte binding rather than an independent parser. A revert of any copy to
# truncating inline `#` comment stripping re-introduces the #6049 stall on
# `waiver discipline (issue:#NNN trailer)` silently. The textual checks below
# are only the recurrence tripwire: the action parser is extracted and
# executed here, this suite's own parser is behaviorally green on
# `multi word #hash` in Test 13, and the watch has T21e-g.
# scripts/lint-bot-synthetic-completeness.sh was REMOVED from this list in the
# round-4 containment contraction: it no longer reads the required-checks
# population at all — its remaining leading-# regex shape is the exemption
# table's comment skipping, which vacuously satisfied these greps without
# evidencing any parser.

echo "Test 6: all 3 required-checks parsers use leading-#-only (no #-truncation)"
PARSER_FILES=(
  "$ACTION_YML"
  "$REPO_ROOT/scripts/watch-wallclock-p90-11774.sh"
  "${BASH_SOURCE[0]}"
)
for f in "${PARSER_FILES[@]}"; do
  base="${f##*/}"
  if grep -qE '=~[[:space:]]+\^\[\[:space:\]\]\*#' "$f"; then
    echo "  PASS: (6) $base uses the leading-#-only comment rule"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: (6) $base is missing the leading-#-only comment rule"
    FAIL=$((FAIL + 1))
  fi
  # Negative: the truncating `${line...}` / `${rcline...}` inline comment strip
  # must not return in CODE. Filter full-line comments first — every parser file
  # (and this test) documents the old form in prose, which a bare grep would
  # false-match (the grep-over-own-comments trap).
  if grep -qE '\$\{[A-Za-z_][A-Za-z0-9_]*%%[^}]*#' < <(grep -vE '^[[:space:]]*#' "$f" || true); then
    echo "  FAIL: (6) $base contains a truncating inline #-strip in code — re-introduces #6049"
    FAIL=$((FAIL + 1))
  else
    echo "  PASS: (6) $base has no truncating inline #-strip on any shell variable"
    PASS=$((PASS + 1))
  fi
done

# Census the parser population instead of trusting the hardcoded four-name list:
# every tracked file that both uses the leading-# parser regex and names the
# required-checks domain must be exactly one of the registered copies. This is a
# registration mechanism, not a claim that arbitrary obfuscation is impossible.
parser_census=""
if parser_census=$(python3 - "$REPO_ROOT" <<'PY'
import re
import subprocess
import sys

root = sys.argv[1]
files = subprocess.check_output(["git", "-C", root, "ls-files"], text=True).splitlines()
parser_row = re.compile(r"^\s*\[\[.*=~.*\^\[\[:space:\]\]\*#.*\]\]")
expected = {
    ".github/actions/bot-pr-with-synthetic-checks/action.yml": 1,
    # The byte-pin golden is a derived copy of the action.yml parser, not an
    # independent one: the Test 6 byte binding makes drift between the two
    # impossible, so registering it here cannot hide an independent edit.
    "plugins/soleur/test/fixtures/bot-pr-with-synthetic-checks-run-block.golden": 1,
    "plugins/soleur/test/required-checks-canonical-parity.test.sh": 1,
    # scripts/lint-bot-synthetic-completeness.sh carried a copy until the
    # round-4 containment contraction deleted its evidence-validation layer:
    # the lint no longer reads the required-checks population at all, so it
    # has no parser to census.
    "scripts/watch-wallclock-p90-11774.sh": 1,
}
actual = {}
for path in files:
    try:
        text = open(root + "/" + path, encoding="utf-8").read()
    except (OSError, UnicodeDecodeError):
        continue
    count = sum(
        1
        for line in text.splitlines()
        if parser_row.search(line)
    )
    has_domain = any(marker in text for marker in (
        "required-checks", "REQUIRED_CHECKS", "required_checks", "parse_required_population",
    ))
    if count and has_domain:
        actual[path] = count
if actual != expected:
    print("expected=" + ",".join("%s:%d" % (p, expected[p]) for p in sorted(expected)))
    print("actual=" + ",".join("%s:%d" % (p, actual[p]) for p in sorted(actual)))
    sys.exit(1)
print("registered=4 copies=4")
PY
); then
  echo "  PASS: (6c) required-checks parser census matches the four registered copies exactly once each"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (6c) parser census drifted: $parser_census"
  FAIL=$((FAIL + 1))
fi

# Execute the action YAML's exact parser block against the #6049 shape. The
# production shell text is bound byte-for-byte to a golden fixture rather than
# certified by textual reachability inference: the round-2 review proved no
# static prefix oracle can be sound (unterminated-heredoc cemeteries exit-0
# under `bash -n`; a trailing continuation can glue an anchor into the previous
# command's arguments), so ANY deviation from the golden bytes — wrapper, seam
# write, glue, or a shape not yet invented — fails the binding instead. The
# parser/posting spans executed below are derived from the byte-verified text,
# so the behavioral fixtures certify production bytes exactly. The golden is
# regenerated mechanically after legitimate run-block edits (see
# plugins/soleur/test/fixtures/regen-bot-action-golden.py).
python3 - "$TMP/action-parser-required.txt" <<'PY'
import sys
open(sys.argv[1], "w", encoding="utf-8").write(
    "# fixture comment\n"
    "   # indented fixture comment\n"
    "waiver discipline (issue:#NNN trailer)\n"
    "   padded required   \n"
    "\n"
    "\"quoted #hash\"\n"
    "\"unmatched #quote\n"
    + chr(0x2000) + "edge" + chr(0x2000) + "\n"
)
PY
cat > "$TMP/extract-action-run-block.py" <<'PYEXTRACT'
import sys

try:
    import yaml
except ImportError:
    print("PyYAML is required for action run-block extraction", file=sys.stderr)
    sys.exit(2)

src, golden_path, dst = sys.argv[1:4]

# Binding proof, not reachability inference: the production shell text of the
# composite action's run block is byte-compared against a golden fixture
# (plugins/soleur/test/fixtures/bot-pr-with-synthetic-checks-run-block.golden).
# The behavioral fixtures below execute spans derived from the verified text, so
# the tested parser/posting semantics ARE the production bytes — no textual
# reachability oracle is needed or sufficient. The round-2 review proved no
# static shell prefix check can be sound: `bash -n` exits 0 with only a stderr
# warning on an unterminated heredoc (a heredoc cemetery around the parser
# passes), and a trailing line continuation can glue an anchor line into the
# preceding command's arguments in production while the extracted copy executes
# it as a statement — the converse implication (complete prefix => top-level
# boundary) simply does not hold. Byte identity is content-agnostic and covers
# every wrapper/glue/seam shape at once, including ones not yet invented.
#
# YAML extraction uses PyYAML rather than fixed-indent line stripping so the
# extracted scalar is what a YAML parser actually produces (block-scalar
# indentation auto-detection, chomping, folded forms) — the fixed-8-space
# stripper was only correct while the first content line happened to sit at the
# canonical indent. PyYAML is a YAML-1.1 parser and GitHub's runner is not, but
# literal block-scalar content semantics are stable across the dialects; the
# residual differential is documented in decision-challenges.md.
#
# The golden file is regenerated mechanically after any legitimate action.yml
# run-block edit (see the failure output below). A PR that weakens the parser
# AND regenerates the golden is caught by the behavioral fixtures (6d/6e/6e2+),
# which pin parser semantics independently of the byte binding.
try:
    raw_src = open(src, encoding="utf-8").read()
except OSError:
    sys.exit(1)
# Anchor/alias/merge-key/duplicate-key rejection runs on the yaml.compose
# node graph BEFORE safe_load resolution: PyYAML silently resolves all four
# constructs, but the actions/runner manifest loader rejects anchors and the
# template evaluator errors on duplicate keys — so a manifest that passes a
# resolved-value byte pin can be one production cannot even load. Worse,
# silent resolution hides semantic duplication a reviewer reading the raw
# file would never accept. Aliases reuse the SAME node object in the compose
# graph, merge keys surface as a literal `<<` key, and duplicates are visible
# as repeated keys inside one mapping — all three are exact graph properties,
# not text greps, so block-scalar shell content (full of `&`/`*` bytes) does
# not false-positive.
# Bare anchors are invisible in the compose graph unless aliased (only aliases
# reuse node objects), but the runner rejects anchor SYNTAX whether or not it
# is ever referenced — so anchors/aliases are detected on the yaml.parse event
# stream, where every anchored node carries its anchor name and every alias is
# an AliasEvent. The compose walk below remains for merge keys and duplicate
# mapping keys, which are structural properties events do not disambiguate.
try:
    events = list(yaml.parse(raw_src))
except yaml.YAMLError:
    sys.exit(1)
if any(
    type(e).__name__ == "AliasEvent" or getattr(e, "anchor", None) is not None
    for e in events
):
    print(
        "action.yml uses YAML anchors or aliases — the actions/runner manifest "
        "loader rejects anchor syntax, so the byte pin would certify semantics "
        "production cannot load",
        file=sys.stderr,
    )
    sys.exit(1)
try:
    node_graph = yaml.compose(raw_src)
except yaml.YAMLError:
    sys.exit(1)
if node_graph is None:
    sys.exit(1)
_seen_nodes = set()
_construct_violation = False
def _walk(n):
    global _construct_violation
    if id(n) in _seen_nodes:
        _construct_violation = True
        return
    _seen_nodes.add(id(n))
    if isinstance(n, yaml.MappingNode):
        keys = []
        for k, v in n.value:
            if getattr(k, "value", None) == "<<":
                _construct_violation = True
            keys.append(getattr(k, "value", None))
            _walk(k)
            _walk(v)
        if len(keys) != len(set(keys)):
            _construct_violation = True
    elif isinstance(n, yaml.SequenceNode):
        for c in n.value:
            _walk(c)
_walk(node_graph)
if _construct_violation:
    print(
        "action.yml uses YAML anchors/aliases, merge keys, or duplicate mapping "
        "keys — PyYAML resolves these silently but the actions/runner loader "
        "rejects them, so the byte pin would certify semantics production "
        "cannot load",
        file=sys.stderr,
    )
    sys.exit(1)
try:
    doc = yaml.safe_load(raw_src)
except yaml.YAMLError:
    sys.exit(1)
if not isinstance(doc, dict):
    sys.exit(1)
runs_section = doc.get("runs")
if not isinstance(runs_section, dict):
    sys.exit(1)
# Execution-envelope binding: the byte pin certifies the run scalar, but the
# runner executes that scalar inside an envelope — the runtime (`using`), the
# shell, the injected env, and step conditionals all change what production
# does while leaving the run bytes identical. The envelope is therefore pinned
# structurally: exactly `using: composite` with no sibling keys, exactly one
# step carrying exactly the keys {name, shell, env, run} (an added `if: false`
# or `working-directory` fails the set equality loud), the shell exactly
# `bash`, and the env mapping exactly the documented input-pass-through key
# set. Values inside env are ${{ inputs.* }} pass-throughs — runtime inputs,
# not pinnable bytes — so the pin covers key identity, not values.
if set(runs_section.keys()) != {"using", "steps"}:
    sys.exit(1)
if runs_section.get("using") != "composite":
    sys.exit(1)
steps = runs_section.get("steps")
if not isinstance(steps, list):
    sys.exit(1)
# The census counts every step carrying a `run` key REGARDLESS of value type:
# PyYAML is YAML 1.1 (plain `yes`/`on` type as bools) but GitHub's runner reads
# scalars with the YAML 1.2 core schema, where they are strings and the step
# EXECUTES — filtering by isinstance-str would make a hidden second run step
# invisible to the singleton invariant.
run_steps = [s for s in steps if isinstance(s, dict) and "run" in s]
if len(run_steps) != 1:
    sys.exit(1)
# The byte binding covers THE run block. Composite actions also support
# `uses:` steps, which invoke other actions outside the binding entirely —
# so the census pins the total step count as well: any added step of any
# kind fails extraction loud and forces conscious review of the binding
# scope rather than silently widening production behavior outside the pin.
if len(steps) != 1:
    sys.exit(1)
the_step = run_steps[0]
if set(the_step.keys()) != {"name", "shell", "env", "run"}:
    print(
        "action step keys diverge from the pinned {name, shell, env, run} set — "
        "an added conditional/working-directory/timeout changes the execution "
        "envelope outside the byte binding",
        file=sys.stderr,
    )
    sys.exit(1)
if the_step.get("shell") != "bash":
    sys.exit(1)
env_map = the_step.get("env")
if not isinstance(env_map, dict):
    sys.exit(1)
if set(env_map.keys()) != {
    "PR_TOKEN", "GATE_TOKEN", "ADD_PATHS", "BRANCH_PREFIX", "COMMIT_MESSAGE",
    "PR_TITLE_PREFIX", "PR_BODY", "CHANGE_SUMMARY", "DRAFT",
    "SKIP_AUTO_MERGE", "LABELS", "REPO",
}:
    print(
        "action step env keys diverge from the pinned input-pass-through set",
        file=sys.stderr,
    )
    sys.exit(1)
# Key identity alone does not bind the key-to-input correspondence: swapping
# the pass-through expressions (PR_TOKEN fed by gh-token and vice versa)
# leaves the key set byte-identical while silently crossing the token lanes.
# The expressions are static bytes in the YAML — pin them exactly.
EXPECTED_ENV = {
    "PR_TOKEN": "${{ inputs.pr-token }}",
    "GATE_TOKEN": "${{ inputs.gh-token }}",
    "ADD_PATHS": "${{ inputs.add-paths }}",
    "BRANCH_PREFIX": "${{ inputs.branch-prefix }}",
    "COMMIT_MESSAGE": "${{ inputs.commit-message }}",
    "PR_TITLE_PREFIX": "${{ inputs.pr-title-prefix }}",
    "PR_BODY": "${{ inputs.pr-body }}",
    "CHANGE_SUMMARY": "${{ inputs.change-summary }}",
    "DRAFT": "${{ inputs.draft }}",
    "SKIP_AUTO_MERGE": "${{ inputs.skip-auto-merge }}",
    "LABELS": "${{ inputs.labels }}",
    "REPO": "${{ github.repository }}",
}
for _k, _v in EXPECTED_ENV.items():
    if env_map.get(_k) != _v:
        print(
            "action env pass-through correspondence diverged for %s" % _k,
            file=sys.stderr,
        )
        sys.exit(1)
if not isinstance(the_step["run"], str):
    sys.exit(1)
shell_text = run_steps[0]["run"]
# GitHub evaluates ${{ ... }} expressions in run blocks BEFORE invoking the
# shell, so a scalar containing an expression is not the bytes production
# executes — the byte binding would certify template text while the runner
# executes the expansion. Expressions are therefore rejected outright: the
# pin is only honest while unevaluated bytes == executed bytes.
if "${{" in shell_text:
    print(
        "action run block contains a ${{ }} expression — the byte binding "
        "certifies unevaluated template text, not the bytes production executes",
        file=sys.stderr,
    )
    sys.exit(1)

# Byte-for-byte comparison, not text equality: universal-newline decoding
# would silently normalize a CRLF/CR-corrupted golden into equality, so the
# golden is read as raw bytes and the extracted scalar is encoded once. YAML
# block scalars never carry CR bytes in content (section 5.4 normalization),
# so a byte-exact golden is stable across checkout platforms only because the
# extraction side can never produce CR bytes either.
golden = open(golden_path, "rb").read()
if shell_text.encode("utf-8") != golden:
    # Report the first divergence for developer ergonomics; never more than a
    # few lines, and the bytes are committer-controlled rather than hostile in
    # this diagnostic context.
    import difflib
    # Both sides are decoded losslessly for the diagnostic only — the decisive
    # comparison above already ran on exact bytes; mixing bytes.splitlines()
    # with str.splitlines() here would TypeError and mask the controlled
    # rejection behind a traceback.
    diff = list(difflib.unified_diff(
        golden.decode("utf-8", "backslashreplace").splitlines(),
        shell_text.splitlines(),
        fromfile="golden", tofile="action.yml-run-block", lineterm="",
    ))
    print("action run block diverges from the golden fixture:", file=sys.stderr)
    for line in diff[:24]:
        print(line, file=sys.stderr)
    print(
        "If this run-block edit is legitimate, regenerate the golden with: "
        "python3 plugins/soleur/test/fixtures/regen-bot-action-golden.py — and review "
        "the semantic diff of the run block itself, which the byte pin exists to surface.",
        file=sys.stderr,
    )
    sys.exit(1)

with open(dst, "w", encoding="utf-8") as out:
    out.write(shell_text)
PYEXTRACT
cat > "$TMP/derive-action-spans.py" <<'PYDERIVE'
import sys

# Derive the parser fixture and the posting-loop fixture from the byte-verified
# run-block text. Anchors must each appear exactly once and in canonical order;
# because the text is byte-pinned this is nominally guaranteed, but the checks
# stay so a golden regeneration that drops an anchor fails here loudly rather
# than silently certifying a truncated span.
verified_path, parser_out, post_out = sys.argv[1:4]
lines = open(verified_path, encoding="utf-8").read().splitlines(True)

anchors = {
    "start": 'if [[ ! -f "$REQUIRED_CHECKS_FILE" ]]; then',
    "export": "export LC_ALL=C",
    "init": "CHECK_NAMES=()",
    "end": 'done < "$REQUIRED_CHECKS_FILE"',
    "post_comment": "# Post one check-run per name, exactly once. cla-check / cla-evidence",
    "post": 'for check in "${CHECK_NAMES[@]}"; do',
}
indexes = {}
for key, text in anchors.items():
    found = [i for i, line in enumerate(lines) if line.strip() == text]
    if len(found) != 1:
        sys.exit(1)
    indexes[key] = found[0]
if not (
    indexes["start"]
    < indexes["export"]
    < indexes["init"]
    < indexes["end"]
    < indexes["post_comment"]
    < indexes["post"]
):
    sys.exit(1)

with open(parser_out, "w", encoding="utf-8") as out:
    out.writelines(lines[indexes["start"]:indexes["post_comment"]])
    out.write('printf "%s\n" "${CHECK_NAMES[@]}"\n')

post_done = None
for idx in range(indexes["post"] + 1, len(lines)):
    if lines[idx].strip() == "done":
        post_done = idx
        break
if post_done is None:
    sys.exit(1)
with open(post_out, "w", encoding="utf-8") as out:
    out.writelines(lines[indexes["post"]:post_done + 1])
PYDERIVE
# check_semantic_invariants FILE — the security-critical semantics of the
# composite run block, pinned independently of the byte binding so a good-faith
# golden regeneration cannot silently re-base them away. Prints the failing
# invariant on stdout; returns 1 on any regression. Used by the (6s) pin and
# the 6e25–6e27 regenerated-golden mutation pins.
#
# HONEST SCOPE (round-5 security finding 4): these are presence greps — an
# adversarial edit can satisfy them in a comment while dead-coding the real
# arm, and several such decoy mutants pass the suite. The claim is therefore
# GOOD-FAITH DRIFT DETECTION, not adversarial certification: the adversarial
# layer is bounded by CODEOWNERS review of the action + suite (the same PR
# can edit both), exactly like the lint's own guardrail boundary. The
# pre-push execution oracle (Test 11) is the stronger layer — it pins
# invocation ordering and refusal behavior, not byte presence.
check_semantic_invariants() {
  local f="$1" bad=0
  grep -q -- '-f conclusion=success' "$f" || { echo "  semantic-pin: posting loop no longer posts conclusion=success"; bad=1; }
  grep -q 'repos/${REPO}/check-runs' "$f" || { echo "  semantic-pin: posting endpoint drifted from repos/\${REPO}/check-runs"; bad=1; }
  grep -q -- '-f head_sha="$COMMIT_SHA"' "$f" || { echo "  semantic-pin: check-run head_sha is no longer bound to COMMIT_SHA"; bad=1; }
  grep -q 'gitleaks" git --pre-commit' "$f" || { echo "  semantic-pin: gitleaks pre-commit scan arm missing"; bad=1; }
  grep -q 'lint-fixture-content.mjs' "$f" || { echo "  semantic-pin: lint-fixture-content scan arm missing"; bad=1; }
  grep -q 'compare/main...' "$f" || { echo "  semantic-pin: HEAD containment check (compare base=main ahead_by) missing — confused-deputy base commits unbounded"; bad=1; }
  grep -q 'ahead_by' "$f" || { echo "  semantic-pin: ahead_by verification missing"; bad=1; }
  grep -q 'the git index is not empty before staging' "$f" || { echo "  semantic-pin: pre-staging index-empty containment check missing — pre-staged content rides the bot commit"; bad=1; }
  grep -q 'git -c core.hooksPath=/dev/null checkout -b "$BRANCH" "$HEAD_SHA_BEFORE"' "$f" || { echo "  semantic-pin: branch no longer cut from the verified pinned SHA — HEAD-movement TOCTOU regressed"; bad=1; }
  grep -q 'core.hooksPath=/dev/null' "$f" || { echo "  semantic-pin: hooks-disable git hardening missing — caller-planted hooks execute inside composite git operations"; bad=1; }
  # Every direct git verb invocation must carry the prefix — a bare one is a
  # hook-execution hole the per-invocation model makes visible line by line.
  if grep -q . < <(grep -vE '^[[:space:]]*#' "$f" | grep -E '\bgit (config|add|diff|checkout|commit|rev-parse)\b' | grep -v 'core\.hooksPath=/dev/null'); then
    echo "  semantic-pin: a git verb invocation in the composite lacks the hooks-disable prefix"; bad=1
  fi
  grep -q 'worktree-dirty path outside add-paths' "$f" || { echo "  semantic-pin: dirty-worktree containment check missing — validators execute caller-modified bytes"; bad=1; }
  [[ "$bad" -eq 0 ]]
}

if python3 "$TMP/extract-action-run-block.py" "$ACTION_YML" "$ACTION_RUN_GOLDEN" "$TMP/action-run-verified.sh" \
  && python3 "$TMP/derive-action-spans.py" "$TMP/action-run-verified.sh" "$TMP/action-parser.sh" "$TMP/action-post-loop.sh"; then
  # Semantic-invariant layer (round-4 security review): the byte pin certifies
  # identical bytes, but a legitimate regeneration of the golden re-bases the
  # pin onto whatever the bytes now say. These greps pin the security-critical
  # SEMANTICS the containment claim relies on, so a semantic regression fails
  # loudly even when the golden was regenerated in good faith. They are
  # deliberately redundant with the byte pin in the steady state.
  sem_fail=0
  check_semantic_invariants "$TMP/action-run-verified.sh" || sem_fail=1
  if [[ "$sem_fail" -eq 0 ]]; then
    echo "  PASS: (6s) security-critical semantics pinned beyond the byte binding (conclusion=success, endpoint, head_sha binding, gitleaks/lint-fixture arms, HEAD containment)"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: (6s) semantic-invariant regression in the byte-verified run block"
    FAIL=$((FAIL + 1))
  fi
  action_parser_out=""
  if action_parser_out=$(LC_ALL=C.UTF-8 REQUIRED_CHECKS_FILE="$TMP/action-parser-required.txt" bash "$TMP/action-parser.sh" 2>&1); then
    echo "  PASS: (6d) extracted action parser executes"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: (6d) extracted action parser failed: $action_parser_out"
    FAIL=$((FAIL + 1))
    action_parser_out=""
  fi
  expected_action_parse=$'waiver discipline (issue:#NNN trailer)
padded required
quoted #hash
"unmatched #quote
\xe2\x80\x80edge\xe2\x80\x80'
  if [[ "$action_parser_out" == "$expected_action_parse" ]]; then
    echo "  PASS: (6e) action parser preserves inline-#, paired/unmatched quotes, ASCII trimming, blank-line skipping, and Unicode edge bytes exactly"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: (6e) action parser output drifted: '$action_parser_out'"
    FAIL=$((FAIL + 1))
  fi

  # The extracted parser is also the action's byte-schema boundary. These
  # fixtures execute that exact extracted block, not a test-local clone.
  python3 - "$TMP/action-parser-invalid-utf8.txt" <<'PY'
import sys
open(sys.argv[1], "wb").write(b"# invalid bytes in a comment still invalidate the input\xff\nvalid\n")
PY
  action_schema_rc=0
  LC_ALL=C.UTF-8 REQUIRED_CHECKS_FILE="$TMP/action-parser-invalid-utf8.txt" \
    bash "$TMP/action-parser.sh" >"$TMP/action-schema-out" 2>"$TMP/action-schema-err" || action_schema_rc=$?
  if [[ "$action_schema_rc" -ne 0 ]]; then
    echo "  PASS: (6e2) action parser rejects invalid UTF-8 even in a comment row"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: (6e2) action parser accepted invalid UTF-8"
    FAIL=$((FAIL + 1))
  fi
  if python3 - "$TMP/action-schema-out" "$TMP/action-schema-err" <<'PY'
import sys
data = open(sys.argv[1], "rb").read() + open(sys.argv[2], "rb").read()
sys.exit(1 if b"\xff" in data else 0)
PY
  then
    echo "  PASS: (6e3) invalid input bytes are not echoed by the action parser diagnostic"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: (6e3) raw invalid byte survived the action parser diagnostic"
    FAIL=$((FAIL + 1))
  fi

  printf 'foo\n"foo"\n' > "$TMP/action-parser-duplicate.txt"
  action_schema_rc=0
  action_schema_err=$(LC_ALL=C.UTF-8 REQUIRED_CHECKS_FILE="$TMP/action-parser-duplicate.txt" \
    bash "$TMP/action-parser.sh" 2>&1 >/dev/null) || action_schema_rc=$?
  if [[ "$action_schema_rc" -ne 0 ]]; then
    echo "  PASS: (6e4) action parser rejects duplicate logical names"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: (6e4) action parser accepted duplicate logical names"
    FAIL=$((FAIL + 1))
  fi
  if [[ "$action_schema_err" == *"duplicate logical check names"* ]]; then
    echo "  PASS: (6e5) duplicate logical-name rejection is diagnosed"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: (6e5) duplicate logical-name rejection was silent: '$action_schema_err'"
    FAIL=$((FAIL + 1))
  fi

  printf 'foo' > "$TMP/action-parser-unterminated.txt"
  action_schema_rc=0
  action_schema_err=$(LC_ALL=C.UTF-8 REQUIRED_CHECKS_FILE="$TMP/action-parser-unterminated.txt" \
    bash "$TMP/action-parser.sh" 2>&1 >/dev/null) || action_schema_rc=$?
  if [[ "$action_schema_rc" -ne 0 ]]; then
    echo "  PASS: (6e6) action parser rejects an unterminated final row"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: (6e6) action parser accepted an unterminated final row"
    FAIL=$((FAIL + 1))
  fi
  if [[ "$action_schema_err" == *"unterminated final line"* ]]; then
    echo "  PASS: (6e7) unterminated-row rejection is diagnosed"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: (6e7) unterminated-row rejection was silent: '$action_schema_err'"
    FAIL=$((FAIL + 1))
  fi

  python3 - "$TMP/action-parser-nul.txt" <<'PY'
import sys
open(sys.argv[1], "wb").write(b"alpha\nextra\x00name\n")
PY
  action_schema_rc=0
  action_schema_err=$(LC_ALL=C.UTF-8 REQUIRED_CHECKS_FILE="$TMP/action-parser-nul.txt" \
    bash "$TMP/action-parser.sh" 2>&1 >/dev/null) || action_schema_rc=$?
  if [[ "$action_schema_rc" -ne 0 ]]; then
    echo "  PASS: (6e8) action parser rejects NUL-bearing input"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: (6e8) action parser accepted NUL-bearing input"
    FAIL=$((FAIL + 1))
  fi
  if [[ "$action_schema_err" == *"NUL byte"* ]]; then
    echo "  PASS: (6e9) NUL rejection is diagnosed"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: (6e9) NUL rejection was silent: '$action_schema_err'"
    FAIL=$((FAIL + 1))
  fi

  python3 - "$TMP/action-parser-cr.txt" <<'PY'
import sys
open(sys.argv[1], "wb").write(b"evil\rrealcheck\n")
PY
  action_schema_rc=0
  LC_ALL=C.UTF-8 REQUIRED_CHECKS_FILE="$TMP/action-parser-cr.txt" \
    bash "$TMP/action-parser.sh" >"$TMP/action-parser-cr.out" 2>"$TMP/action-schema-err" || action_schema_rc=$?
  if [[ "$action_schema_rc" -eq 0 ]]; then
    echo "  PASS: (6e10) embedded-CR key remains valid parser input"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: (6e10) embedded-CR key was rejected (rc=$action_schema_rc)"
    FAIL=$((FAIL + 1))
  fi
  if python3 - "$TMP/action-parser-cr.out" <<'PY'
import sys
sys.exit(0 if open(sys.argv[1], "rb").read() == b"evil\rrealcheck\n" else 1)
PY
  then
    echo "  PASS: (6e11) embedded CR survives as exact measurement-key bytes"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: (6e11) embedded CR key bytes drifted"
    FAIL=$((FAIL + 1))
  fi

  python3 - "$ACTION_YML" "$TMP/action-dead-wrapper.yml" <<'PY'
import sys
src, dst = sys.argv[1:3]
text = open(src, encoding="utf-8").read()
assignment = '        REQUIRED_CHECKS_FILE="scripts/required-checks.txt"\n'
post_comment = "        # Post one check-run per name, exactly once. cla-check / cla-evidence\n"
if assignment not in text or post_comment not in text:
    sys.exit(2)
text = text.replace(assignment, "        if false; then\n" + assignment, 1)
text = text.replace(post_comment, "        fi\n" + post_comment, 1)
open(dst, "w", encoding="utf-8").write(text)
PY
  if python3 "$TMP/extract-action-run-block.py" "$TMP/action-dead-wrapper.yml" "$ACTION_RUN_GOLDEN" "$TMP/action-dead-wrapper.sh" 2>/dev/null; then
    echo "  FAIL: (6e12) byte binding accepted a parser wrapped in dead control flow"
    FAIL=$((FAIL + 1))
  else
    echo "  PASS: (6e12) byte binding rejects a parser wrapped in dead control flow"
    PASS=$((PASS + 1))
  fi

  # 6e13: the dead-DEFERRED-region class beyond `if false` — an uncalled shell
  # function wrapping the parser leaves every textual anchor in place while the
  # production shell never executes it. The byte binding is indifferent to the
  # wrapper's shape: any deviation from the golden bytes fails the comparison.
  python3 - "$ACTION_YML" "$TMP/action-dead-function.yml" <<'PY'
import sys
src, dst = sys.argv[1:3]
text = open(src, encoding="utf-8").read()
assignment = '        REQUIRED_CHECKS_FILE="scripts/required-checks.txt"\n'
post_comment = "        # Post one check-run per name, exactly once. cla-check / cla-evidence\n"
if assignment not in text or post_comment not in text:
    sys.exit(2)
text = text.replace(assignment, "        dead_function() {\n" + assignment, 1)
text = text.replace(post_comment, "        }\n" + post_comment, 1)
open(dst, "w", encoding="utf-8").write(text)
PY
  if python3 "$TMP/extract-action-run-block.py" "$TMP/action-dead-function.yml" "$ACTION_RUN_GOLDEN" "$TMP/action-dead-function.sh" 2>/dev/null; then
    echo "  FAIL: (6e13) byte binding accepted a parser wrapped in an uncalled function"
    FAIL=$((FAIL + 1))
  else
    echo "  PASS: (6e13) byte binding rejects a parser wrapped in an uncalled function"
    PASS=$((PASS + 1))
  fi

  # 6e14: the extraction seam — a CHECK_NAMES append inserted after the parser
  # extraction boundary and before the posting loop. The byte binding closes the
  # whole seam class (same-line writes, continuation-split writes, eval and
  # indirection included) because the inserted bytes cannot match the golden.
  python3 - "$ACTION_YML" "$TMP/action-seam-append.yml" <<'PY'
import sys
src, dst = sys.argv[1:3]
text = open(src, encoding="utf-8").read()
for_anchor = '        for check in "${CHECK_NAMES[@]}"; do\n'
if for_anchor not in text:
    sys.exit(2)
text = text.replace(for_anchor, '        CHECK_NAMES+=("out-of-band-check")\n' + for_anchor, 1)
open(dst, "w", encoding="utf-8").write(text)
PY
  if python3 "$TMP/extract-action-run-block.py" "$TMP/action-seam-append.yml" "$ACTION_RUN_GOLDEN" "$TMP/action-seam-append.sh" 2>/dev/null; then
    echo "  FAIL: (6e14) byte binding accepted an out-of-band CHECK_NAMES append in the extraction seam"
    FAIL=$((FAIL + 1))
  else
    echo "  PASS: (6e14) byte binding rejects an out-of-band CHECK_NAMES append in the extraction seam"
    PASS=$((PASS + 1))
  fi

  # 6e15: the heredoc cemetery — the parser text demoted to here-document
  # content is unreachable in production while every anchor remains textually
  # present. This shape defeated the round-1 `bash -n` prefix oracle because
  # bash exits 0 with only a stderr warning on an unterminated heredoc; the
  # byte binding is indifferent to shell grammar and rejects it.
  python3 - "$ACTION_YML" "$TMP/action-heredoc-cemetery.yml" <<'PY'
import sys
src, dst = sys.argv[1:3]
text = open(src, encoding="utf-8").read()
assignment = '        REQUIRED_CHECKS_FILE="scripts/required-checks.txt"\n'
post_comment = "        # Post one check-run per name, exactly once. cla-check / cla-evidence\n"
if assignment not in text or post_comment not in text:
    sys.exit(2)
text = text.replace(assignment, "        cat >/dev/null <<'PARSER_CEMETERY'\n" + assignment, 1)
text = text.replace(post_comment, "        PARSER_CEMETERY\n" + post_comment, 1)
open(dst, "w", encoding="utf-8").write(text)
PY
  if python3 "$TMP/extract-action-run-block.py" "$TMP/action-heredoc-cemetery.yml" "$ACTION_RUN_GOLDEN" "$TMP/action-heredoc-cemetery.sh" 2>/dev/null; then
    echo "  FAIL: (6e15) byte binding accepted a parser demoted to heredoc content"
    FAIL=$((FAIL + 1))
  else
    echo "  PASS: (6e15) byte binding rejects a parser demoted to heredoc content"
    PASS=$((PASS + 1))
  fi

  # 6e16: continuation glue — a trailing backslash on the preceding line glues
  # the anchor into the previous command's arguments in production, so the
  # certified statement never executes as a statement. No static prefix check
  # can see this (the glued text is still valid shell); the byte binding can.
  python3 - "$ACTION_YML" "$TMP/action-continuation-glue.yml" <<'PY'
import sys
src, dst = sys.argv[1:3]
text = open(src, encoding="utf-8").read()
export_line = "        export LC_ALL=C\n"
if export_line not in text:
    sys.exit(2)
text = text.replace(export_line, "        true \\\n" + export_line, 1)
open(dst, "w", encoding="utf-8").write(text)
PY
  if python3 "$TMP/extract-action-run-block.py" "$TMP/action-continuation-glue.yml" "$ACTION_RUN_GOLDEN" "$TMP/action-continuation-glue.sh" 2>/dev/null; then
    echo "  FAIL: (6e16) byte binding accepted continuation-glued anchor text"
    FAIL=$((FAIL + 1))
  else
    echo "  PASS: (6e16) byte binding rejects continuation-glued anchor text"
    PASS=$((PASS + 1))
  fi

  # 6e17: expression injection — a ${{ }} line inside the run block is shell-
  # inert (a comment or bad substitution in the fixture) but template-evaluated
  # in production, so the byte-pinned text diverges from executed bytes even
  # when the golden is regenerated honestly. The extractor must reject it
  # before the byte comparison is even consulted.
  python3 - "$ACTION_YML" "$TMP/action-expression-injection.yml" <<'PY'
import sys
src, dst = sys.argv[1:3]
text = open(src, encoding="utf-8").read()
export_line = "        export LC_ALL=C\n"
if export_line not in text:
    sys.exit(2)
text = text.replace(export_line, "        # ${{ inputs.change-summary }}\n" + export_line, 1)
open(dst, "w", encoding="utf-8").write(text)
PY
  # The extraction must run against a golden REGENERATED from the mutated
  # file: with the original golden the byte comparison alone rejects the
  # mutated run block even if the expression check is deleted entirely, so
  # the pin could not distinguish the expression rejection from ordinary
  # byte divergence. With an expression-matched golden only the expression
  # check can reject — and the stderr diagnostic is asserted so the pin dies
  # if the rejection ever moves back to the byte comparison.
  python3 - "$TMP/action-expression-injection.yml" "$TMP/expression-matched.golden" <<'PY'
import sys
import yaml
src, dst = sys.argv[1:3]
doc = yaml.safe_load(open(src, encoding="utf-8"))
steps = doc["runs"]["steps"]
run_steps = [s for s in steps if isinstance(s, dict) and "run" in s]
open(dst, "w", encoding="utf-8").write(run_steps[0]["run"])
PY
  expr_err=""
  if expr_err=$(python3 "$TMP/extract-action-run-block.py" "$TMP/action-expression-injection.yml" "$TMP/expression-matched.golden" "$TMP/action-expression-injection.sh" 2>&1); then
    echo "  FAIL: (6e17) extraction accepted a run block carrying a template expression"
    FAIL=$((FAIL + 1))
  elif grep -q "expression" <<<"$expr_err"; then
    echo "  PASS: (6e17) extraction rejects a run block carrying a template expression"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: (6e17) rejection did not come from the expression check (stderr: $(printf '%s' "$expr_err" | head -1))"
    FAIL=$((FAIL + 1))
  fi

  # 6e18: parser-differential hidden step — a second run step whose plain
  # scalar types as a bool under YAML 1.1 (PyYAML) but is a string under the
  # runner's YAML 1.2 core schema, so production executes it while a
  # string-typed census cannot see it. The census must count the key, not the
  # type.
  python3 - "$ACTION_YML" "$TMP/action-hidden-step.yml" <<'PY'
import sys
src, dst = sys.argv[1:3]
text = open(src, encoding="utf-8").read()
# The scalar must be the literal plain text `yes`: a bool under YAML 1.1
# (PyYAML) but a STRING under the runner's YAML 1.2 core schema — `true`
# would be a bool in both and prove nothing about the differential.
text = text.rstrip("\n") + "\n    - name: hidden\n      shell: bash\n      run: yes\n"
open(dst, "w", encoding="utf-8").write(text)
PY
  if python3 "$TMP/extract-action-run-block.py" "$TMP/action-hidden-step.yml" "$ACTION_RUN_GOLDEN" "$TMP/action-hidden-step.sh" 2>/dev/null; then
    echo "  FAIL: (6e18) extraction census missed a non-string run step"
    FAIL=$((FAIL + 1))
  else
    echo "  PASS: (6e18) extraction census counts run keys regardless of scalar type"
    PASS=$((PASS + 1))
  fi

  # 6e19–6e24: execution-envelope mutation pins. The byte binding covers the
  # run scalar, but the runner executes that scalar inside an envelope —
  # each mutation below leaves the run bytes IDENTICAL while changing what
  # production does, so only the structural envelope validation can reject
  # them. Every pin would green against a validation-free extractor.
  envelope_pin() {
    # $1 pin-id, $2 description, $3 mutated-action-path — extraction must fail
    if python3 "$TMP/extract-action-run-block.py" "$3" "$ACTION_RUN_GOLDEN" "$TMP/action-env-$1.sh" 2>/dev/null; then
      echo "  FAIL: ($1) extraction accepted $2"
      FAIL=$((FAIL + 1))
    else
      echo "  PASS: ($1) extraction rejects $2"
      PASS=$((PASS + 1))
    fi
  }

  python3 - "$ACTION_YML" "$TMP" <<'PY'
import sys
src, tmp = sys.argv[1:3]
text = open(src, encoding="utf-8").read()

# 6e19: if: false injected — the step never runs while the byte pin greens
m = text.replace("      shell: bash\n", "      if: false\n      shell: bash\n", 1)
assert m != text
open(tmp + "/action-mut-iffalse.yml", "w").write(m)

# 6e20: shell swapped — the behavioral fixtures execute bash regardless
m = text.replace("      shell: bash\n", "      shell: sh\n", 1)
assert m != text
open(tmp + "/action-mut-shellsh.yml", "w").write(m)

# 6e21: runtime swapped
m = text.replace("  using: composite\n", "  using: node20\n", 1)
assert m != text
open(tmp + "/action-mut-using.yml", "w").write(m)

# 6e22: env key dropped — the run scalar depends on the pass-through
m = text.replace("        REPO: ${{ github.repository }}\n", "", 1)
assert m != text
open(tmp + "/action-mut-env.yml", "w").write(m)

# 6e23: bare anchor on the run scalar — runner-rejected syntax invisible
# in the compose graph unless aliased, caught on the parse event stream
m = text.replace("      run: |\n", "      run: &rs |\n", 1)
assert m != text
open(tmp + "/action-mut-anchor.yml", "w").write(m)

# 6e24: duplicate mapping key — PyYAML keeps the last silently, the runner
# template evaluator errors
m = text.replace("      shell: bash\n", "      shell: sh\n      shell: bash\n", 1)
assert m != text
open(tmp + "/action-mut-dupkey.yml", "w").write(m)
PY

  # 6e25–6e27: semantic-layer mutation pins. These mutations REGENERATE the
  # golden alongside the action — the byte pin passes by construction, so
  # only the semantic-invariant layer (6s) or the env-correspondence pin can
  # reject them. Each pin extracts the mutant run block with PyYAML (the
  # regeneration path) and asserts the semantic layer fails on it.
  python3 - "$ACTION_YML" "$TMP" <<'PY'
import sys
import yaml
src, tmp = sys.argv[1:3]
text = open(src, encoding="utf-8").read()
def extract_run(yaml_text):
    doc = yaml.safe_load(yaml_text)
    for step in doc["runs"]["steps"]:
        if isinstance(step, dict) and isinstance(step.get("run"), str):
            return step["run"]
    raise SystemExit("no run step in mutant")
def write_run(name, mutated_text):
    run = extract_run(mutated_text)
    open(tmp + "/" + name, "w").write(run)

# 6e25: the posting loop greens inverted — conclusion=failure for every
# synthetic. Byte pin neutralized by regeneration.
m = text.replace("-f conclusion=success", "-f conclusion=failure", 1)
assert m != text
write_run("action-mut-concl.run", m)

# 6e26: the gitleaks pre-commit scan arm deleted — the earned-green ceiling
# gone. Byte pin neutralized by regeneration.
lines = text.split("\n")
gi = [i for i, l in enumerate(lines) if 'gitleaks" git --pre-commit' in l]
assert len(gi) == 1
end = gi[0]
while 'exit 1' not in lines[end]:
    end += 1
end += 2  # past the closing fi of the error arm
del lines[gi[0]:end]
write_run("action-mut-nogitleaks.run", "\n".join(lines))

# 6e27: token lanes crossed at the envelope — PR_TOKEN fed by gh-token and
# vice versa. The run bytes are identical; only the env correspondence pin
# catches it. Written as a full mutant action for the extractor.
m = text.replace("        PR_TOKEN: ${{ inputs.pr-token }}\n        GATE_TOKEN: ${{ inputs.gh-token }}\n",
                 "        PR_TOKEN: ${{ inputs.gh-token }}\n        GATE_TOKEN: ${{ inputs.pr-token }}\n", 1)
assert m != text
open(tmp + "/action-mut-tokenswap.yml", "w").write(m)
PY

  sem_pin() {
    # $1 pin-id, $2 description, $3 mutant-run-file — semantic layer must fail
    if check_semantic_invariants "$3" >/dev/null 2>&1; then
      echo "  FAIL: ($1) semantic layer green on $2"
      FAIL=$((FAIL + 1))
    else
      echo "  PASS: ($1) semantic layer rejects $2"
      PASS=$((PASS + 1))
    fi
  }
  sem_pin "6e25" "a posting loop with conclusion=failure (regenerated golden)" "$TMP/action-mut-concl.run"
  sem_pin "6e26" "a run block with the gitleaks scan arm deleted (regenerated golden)" "$TMP/action-mut-nogitleaks.run"

  if python3 "$TMP/extract-action-run-block.py" "$TMP/action-mut-tokenswap.yml" "$ACTION_RUN_GOLDEN" "$TMP/action-mut-tokenswap.sh" 2>/dev/null; then
    echo "  FAIL: (6e27) extraction accepted crossed token lanes (PR_TOKEN/GATE_TOKEN input swap)"
    FAIL=$((FAIL + 1))
  else
    echo "  PASS: (6e27) extraction rejects crossed token lanes (PR_TOKEN/GATE_TOKEN input swap)"
    PASS=$((PASS + 1))
  fi

  envelope_pin "6e19" "a step carrying an injected if:false conditional" "$TMP/action-mut-iffalse.yml"
  envelope_pin "6e20" "a step whose shell diverges from the pinned bash" "$TMP/action-mut-shellsh.yml"
  envelope_pin "6e21" "a runtime diverging from composite" "$TMP/action-mut-using.yml"
  envelope_pin "6e22" "an env mapping missing a pinned pass-through key" "$TMP/action-mut-env.yml"
  envelope_pin "6e23" "a bare YAML anchor on the run scalar" "$TMP/action-mut-anchor.yml"
  envelope_pin "6e24" "a duplicate mapping key in the step" "$TMP/action-mut-dupkey.yml"

  # Execute the exact posting loop with a fake gh_gate. The success arm proves
  # the response body is suppressed even when gh prints a check-name echo; the
  # failure arm proves error details cannot reintroduce attacker-controlled
  # workflow-command bytes while the failure itself remains visible.
  if [[ -s "$TMP/action-post-loop.sh" ]]; then
    cat > "$TMP/action-post-success.sh" <<'EOF'
CHECK_NAMES=("ordinary ##[stop-commands]pause suffix")
REPO="owner/repo"
COMMIT_SHA="0123456789abcdef"
CHANGE_SUMMARY="synthetic fixture"
gh_gate() {
  printf '%s\n' '{"name":"ordinary ##[stop-commands]pause suffix","conclusion":"success"}'
  return 0
}
EOF
    cat "$TMP/action-post-loop.sh" >> "$TMP/action-post-success.sh"
    action_post_rc=0
    bash "$TMP/action-post-success.sh" >"$TMP/action-post-out" 2>"$TMP/action-post-err" || action_post_rc=$?
    if [[ "$action_post_rc" -eq 0 ]]; then
      echo "  PASS: (6f) extracted posting loop executes against a fake successful gh"
      PASS=$((PASS + 1))
    else
      echo "  FAIL: (6f) extracted posting loop failed against fake success (rc=$action_post_rc)"
      FAIL=$((FAIL + 1))
    fi
    if [[ ! -s "$TMP/action-post-out" && ! -s "$TMP/action-post-err" ]]; then
      echo "  PASS: (6g) successful gh response output never reaches workflow logs"
      PASS=$((PASS + 1))
    else
      echo "  FAIL: (6g) gh response output reached stdout/stderr: $(_th_sanitize_diag "$(cat "$TMP/action-post-out" "$TMP/action-post-err")")"
      FAIL=$((FAIL + 1))
    fi

    cat > "$TMP/action-post-failure.sh" <<'EOF'
CHECK_NAMES=("ordinary ##[stop-commands]pause suffix")
REPO="owner/repo"
COMMIT_SHA="0123456789abcdef"
CHANGE_SUMMARY="synthetic fixture"
gh_gate() {
  printf '%s\n' '{"message":"ordinary ##[stop-commands]pause suffix"}' >&2
  return 22
}
EOF
    cat "$TMP/action-post-loop.sh" >> "$TMP/action-post-failure.sh"
    action_post_rc=0
    bash "$TMP/action-post-failure.sh" >"$TMP/action-post-out" 2>"$TMP/action-post-err" || action_post_rc=$?
    if [[ "$action_post_rc" -ne 0 ]] && python3 - "$TMP/action-post-out" "$TMP/action-post-err" <<'PY'
import sys
data = open(sys.argv[1], "rb").read() + open(sys.argv[2], "rb").read()
sys.exit(0 if b"##[" not in data else 1)
PY
    then
      echo "  PASS: (6h) failing gh response details are suppressed without leaking command bytes"
      PASS=$((PASS + 1))
    else
      echo "  FAIL: (6h) failing gh response handling leaked or did not fail (rc=$action_post_rc)"
      FAIL=$((FAIL + 1))
    fi
    if grep -qF 'posting synthetic check-run failed' "$TMP/action-post-err"; then
      echo "  PASS: (6i) posting failure remains a visible workflow error"
      PASS=$((PASS + 1))
    else
      echo "  FAIL: (6i) posting failure diagnostic missing: $(_th_sanitize_diag "$(cat "$TMP/action-post-err")")"
      FAIL=$((FAIL + 1))
    fi
  else
    echo "  FAIL: (6f) could not extract the posting loop"
    FAIL=$((FAIL + 1))
    echo "  FAIL: (6g) posting-output suppression is unproven because extraction failed"
    FAIL=$((FAIL + 1))
    echo "  FAIL: (6h) posting-error suppression is unproven because extraction failed"
    FAIL=$((FAIL + 1))
    echo "  FAIL: (6i) posting-error visibility is unproven because extraction failed"
    FAIL=$((FAIL + 1))
  fi
else
  echo "  FAIL: (6d) could not extract the action parser block"
  FAIL=$((FAIL + 1))
  echo "  FAIL: (6e) action parser behavior is unproven because extraction failed"
  FAIL=$((FAIL + 1))
fi
echo ""

# --- Test 7: SSOT CLA subset == CLA canonical (⊆ and ⊇, non-vacuous) [#6061] --
# The bot composite action synthesizes a green check-run for EVERY name in
# required-checks.txt including the CLA contexts, so required-checks.txt and the
# CLA canonical must stay in lockstep: a 3rd CLA context in the canonical but not
# in required-checks.txt → no synthetic posted → bot PR deadlocks.

echo "Test 7: required-checks.txt CLA-subset == CLA canonical contexts (⊆ and ⊇) [#6061]"
cla_ssot=$(parse_cla_section "$CONFIG_FILE" | sort -u)
cla_canon=$(jq -r '.[].context' "$CLA_CANONICAL" | sort -u)
cla_extra=$(comm -23 <(printf '%s\n' "$cla_ssot") <(printf '%s\n' "$cla_canon") | sed '/^$/d')
cla_missing=$(comm -13 <(printf '%s\n' "$cla_ssot") <(printf '%s\n' "$cla_canon") | sed '/^$/d')

assert_empty_sanitized "$cla_extra" "(7a) no CLA name in required-checks.txt absent from CLA canonical (⊆)"
assert_empty_sanitized "$cla_missing" "(7b) no CLA canonical context missing from required-checks.txt (⊇)"

# Quote stripping inside the CLA-section reader is behaviorally pinned on a
# fixture even though today's committed CLA contexts are bare words.
cat > "$TMP/cla-quoted-fixture.txt" <<'EOF'
# CI Required ruleset
test
# CLA Required ruleset
"cla-check"
cla-evidence
# Another ruleset
not-cla
EOF
cla_fixture_rows=$(parse_cla_section "$TMP/cla-quoted-fixture.txt")
if [[ "$cla_fixture_rows" == $'cla-check\ncla-evidence' ]]; then
  echo "  PASS: (7d) CLA-section parser strips quote syntax and stops at the next section"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (7d) CLA-section parser output drifted: '$cla_fixture_rows'"
  FAIL=$((FAIL + 1))
fi

# Non-vacuous: a both-empty parse (broken anchor) would pass 7a/7b vacuously.
n_cla_ssot=$(printf '%s\n' "$cla_ssot" | sed '/^$/d' | wc -l | tr -d ' ')
n_cla_canon=$(printf '%s\n' "$cla_canon" | sed '/^$/d' | wc -l | tr -d ' ')
if [[ "$n_cla_ssot" -ge 2 && "$n_cla_canon" -ge 2 ]]; then
  echo "  PASS: (7c) non-vacuous — $n_cla_ssot CLA SSOT names, $n_cla_canon CLA canonical contexts"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (7c) suspiciously small CLA set — n_ssot=$n_cla_ssot n_canon=$n_cla_canon"
  FAIL=$((FAIL + 1))
fi
echo ""

# --- Test 8: credential-path green is EARNED, not fabricated (#6882/ADR-139) --
#
# `credential-path-guard` is a required 15368 context, so the composite action
# posts an unconditional green synthetic check-run for it on every bot PR. That
# is sound ONLY because the action reproduces the scan over its own staged paths
# first (the same earned-green pattern as the real gitleaks run).
#
# It canNOT rely on the FABRICATED-NOT-EARNED / unreachability argument used by
# `rule-body-lint` (#6103) and `sentry-destroy-required` (#6589): those guard
# surfaces sit OUTSIDE the action's ALLOWED_PATHS, whereas
# lint-credential-path-literals.py scans tracked *.md under plugins/ and
# knowledge-base/ — which INCLUDES knowledge-base/project/weakness-digest.md,
# one of exactly two paths the action is allowed to write. ALLOWED_PATHS ∩
# SCAN_DIRS is NON-empty, so deleting the preflight would fabricate a pass over
# a reachable surface. This test is the enforcement teeth for that invariant.
#
# Anchors are syntactic (`^\s*if ! python3 …`), never a bare script name — the
# action.yml comment block names the script too, and a mention-grep would pass
# against a deleted preflight. The reproduction lives INLINE in the same Phase-4
# `run:` block as the gitleaks / lint-fixture-content arms, matching their
# `if ! <cmd>; then ::error::; exit 1; fi` shape.

echo "Test 8: action.yml EARNS the credential-path green (#6882 / ADR-139)"
# `|| true` is load-bearing: this file runs under `set -euo pipefail`, so a
# no-match grep inside a command substitution aborts the WHOLE suite before the
# FAIL branch can print (and an early `head -1` close can SIGPIPE grep to 141).
# The RED state must report a clean failure, not kill the runner.
preflight_line=$(grep -nE '^[[:space:]]*if ! python3 scripts/lint-credential-path-literals\.py "\$\{PATHS\[@\]\}"; then' "$ACTION_YML" | head -1 | cut -d: -f1 || true)
# The EARLIEST outward/irreversible side-effect the preflight must precede is the
# branch push (the local `git checkout -b` above it is not outward). Anchoring on
# `git push` rather than the far-downstream check-run POST catches a reorder that
# pushes the bot branch BEFORE scanning it (test-design review of PR #6883). The
# check-run POST anchor is retained below as an independent, weaker upper bound.
# Since #9454 (ADR-285) the push is `git_remote push ...` (the App token as a per-command header) and
# the check-run POST is `gh_gate api ...` (the workflow token); the bare spellings stay accepted.
sideeffect_line=$(grep -nE '^[[:space:]]*(git push |git_remote push )' "$ACTION_YML" | head -1 | cut -d: -f1 || true)
postrun_line=$(grep -nE '^[[:space:]]*(if ! )?(gh|gh_gate) api "repos/\$\{REPO\}/check-runs"' "$ACTION_YML" | head -1 | cut -d: -f1 || true)

if [[ -n "$preflight_line" ]]; then
  echo "  PASS: (8a) action.yml runs lint-credential-path-literals.py over \"\${PATHS[@]}\" (line $preflight_line)"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (8a) action.yml does NOT reproduce the credential-path scan over its staged paths."
  echo "        Without it the synthetic green for 'credential-path-guard' is FABRICATED over a"
  echo "        REACHABLE surface (weakness-digest.md). See ADR-139 + scripts/required-checks.txt."
  FAIL=$((FAIL + 1))
fi

# (8d) ENFORCEMENT LEG — the then-body must actually fail the step. Presence +
# ordering of the `if !` line (8a/8b) is satisfied by an INERT guard whose body
# was neutralized (`exit 1` → `:` / `true`, or the body deleted) — the scan then
# runs, prints its ::error::, and falls through to push+PR+synthetic anyway. Walk
# from the `if` line to the FIRST closing `fi` and require a non-zero `exit` in
# between. Without this, a one-token mutation defangs the gate while 8a/8b stay
# green (test-design review of PR #6883). `awk` exits 0 regardless; `|| true`
# keeps the substitution safe under `set -euo pipefail`.
enforce_exit=""
if [[ -n "$preflight_line" ]]; then
  enforce_exit=$(awk -v s="$preflight_line" '
    NR > s && /^[[:space:]]*fi[[:space:]]*$/ { exit }
    NR > s && /^[[:space:]]*exit[[:space:]]+[1-9]/ { print "yes"; exit }
  ' "$ACTION_YML" || true)
fi
if [[ "$enforce_exit" == "yes" ]]; then
  echo "  PASS: (8d) the credential-path then-body exits non-zero (guard is enforcing, not inert)"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (8d) the credential-path then-body does NOT exit non-zero before its closing 'fi'."
  echo "        The scan runs but does not fail the step — a bot PR with a credential path in"
  echo "        weakness-digest.md would push + post a fabricated green. See ADR-139."
  FAIL=$((FAIL + 1))
fi

# Non-vacuity: (8b) is meaningless if the git-push anchor stops resolving.
if [[ -n "$sideeffect_line" ]]; then
  echo "  PASS: (8c) non-vacuous — git-push side-effect anchor resolves (line $sideeffect_line)"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (8c) could not locate the branch push — (8b) ordering check would be vacuous"
  FAIL=$((FAIL + 1))
fi

if [[ -n "$preflight_line" && -n "$sideeffect_line" && "$preflight_line" -lt "$sideeffect_line" ]]; then
  echo "  PASS: (8b) preflight runs BEFORE the branch is pushed ($preflight_line < $sideeffect_line)"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (8b) preflight does not precede the branch push (preflight=$preflight_line push=$sideeffect_line)"
  FAIL=$((FAIL + 1))
fi

# (8e) Defense-in-depth upper bound: preflight also precedes the synthetic
# check-run POST. Weaker than 8b (a reorder between push and POST still passes)
# but pins the far end of the ordering invariant independently.
if [[ -n "$preflight_line" && -n "$postrun_line" && "$preflight_line" -lt "$postrun_line" ]]; then
  echo "  PASS: (8e) preflight also precedes the synthetic check-run POST ($preflight_line < $postrun_line)"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (8e) preflight does not precede the synthetic check-run POST (preflight=$preflight_line post=$postrun_line)"
  FAIL=$((FAIL + 1))
fi

# --- Test 9: waiver-discipline green is EARNED, not fabricated (#12276) ------
#
# `waiver-discipline` is a member of the required `secret-guards` context, so
# the composite action posts an unconditional green synthetic for it on every
# bot PR. The pre-fold justification argued unreachability: the only file a bot
# PR may write, knowledge-base/project/weakness-digest.md, contains no
# `gitleaks:allow` token. But that file is emitted verbatim by
# weakness-miner.sh — the argument was a claim about a GENERATOR's current
# output format, not a bound on the format. The action now mirrors the member's
# own predicate over the staged diff, so the green is earned whatever the
# digest's format becomes.
#
# Same anchor discipline as Test 8: the presence anchor is syntactic
# (`^\s*violations=$(git diff --cached`), never a bare token — the arm's own
# comment names `gitleaks:allow`, and a mention-grep would pass against a
# deleted arm. The enforcement leg walks the `if [[ -n ... ]]` line to its `fi`
# requiring a non-zero exit, same defang class as (8d).

echo "Test 9: action.yml EARNS the waiver-discipline green (#12276)"
waiver_scan_line=$(grep -nE '^[[:space:]]*violations=\$\(git -c core\.hooksPath=/dev/null diff --cached --unified=0' "$ACTION_YML" | head -1 | cut -d: -f1 || true)
waiver_gate_line=$(grep -nE '^[[:space:]]*if \[\[ -n "\$violations" \]\]; then' "$ACTION_YML" | head -1 | cut -d: -f1 || true)

if [[ -n "$waiver_scan_line" && -n "$waiver_gate_line" ]]; then
  echo "  PASS: (9a) action.yml reproduces the waiver-discipline scan over the staged diff (scan=$waiver_scan_line gate=$waiver_gate_line)"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (9a) action.yml does NOT reproduce the waiver-discipline scan/gate."
  echo "        Without it the synthetic green for 'waiver discipline (issue:#NNN trailer)' is"
  echo "        unearned — defensible only by an argument about a generated file's format. See #12276."
  FAIL=$((FAIL + 1))
fi

# (9b) the predicate must actually mirror the member's: the trailer grep
# `issue:#[0-9]+` inside the pipeline is the discriminating stage — without it
# any gitleaks:allow mention trips the arm (a false-positive gate), and the
# member would still red what the synthetic greened.
waiver_pred=$(awk -v s="$waiver_scan_line" 'NR > s && /issue:#\[0-9\]/ { print "yes"; exit } NR > s && /\|\| true\)/ { exit }' "$ACTION_YML" || true)
if [[ "$waiver_pred" == "yes" ]]; then
  echo "  PASS: (9b) the staged-diff pipeline carries the issue:#NNN trailer predicate"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (9b) the staged-diff pipeline lacks the issue:#NNN trailer predicate."
  echo "        A bare gitleaks:allow grep does not mirror the member's trailer requirement."
  FAIL=$((FAIL + 1))
fi

# (9c) ENFORCEMENT LEG — the then-body must fail the step, same defang class as (8d).
waiver_enforce=""
if [[ -n "$waiver_gate_line" ]]; then
  waiver_enforce=$(awk -v s="$waiver_gate_line" '
    NR > s && /^[[:space:]]*fi[[:space:]]*$/ { exit }
    NR > s && /^[[:space:]]*exit[[:space:]]+[1-9]/ { print "yes"; exit }
  ' "$ACTION_YML" || true)
fi
if [[ "$waiver_enforce" == "yes" ]]; then
  echo "  PASS: (9c) the waiver-discipline then-body exits non-zero (guard is enforcing, not inert)"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (9c) the waiver-discipline then-body does NOT exit non-zero before its closing 'fi'."
  FAIL=$((FAIL + 1))
fi

# (9d) ordering — the scan must precede the branch push (anchors resolved in Test 8).
if [[ -n "$waiver_scan_line" && -n "$sideeffect_line" && "$waiver_scan_line" -lt "$sideeffect_line" ]]; then
  echo "  PASS: (9d) waiver scan runs BEFORE the branch is pushed ($waiver_scan_line < $sideeffect_line)"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (9d) waiver scan does not precede the branch push (scan=$waiver_scan_line push=$sideeffect_line)"
  FAIL=$((FAIL + 1))
fi
echo ""

# --- Test 10: pinned release-download curls carry --fail/--retry 5/--retry-all-errors
#
# Every `curl` that downloads a pinned gitleaks or actionlint release in a workflow
# or composite action must carry `--fail`, `--retry 5` and `--retry-all-errors` as
# exact tokens on the logical command (continuation lines joined, whole-line `#`
# comments dropped). `-f`/`-fsSL` does NOT satisfy `--fail` (the owner named the long
# flag), and `--retry 50` / `--fail-with-body` / a bare `--retry-all-errors` do not
# satisfy the others. Flags in a comment or an `echo` line near the curl are not on it.
# The retry budget is about 31 s: this survives a blip, not a multi-hour outage.
#
# scan_curl_flags prints one line per matching curl: FILE|LINE|KIND|OK or
# FILE|LINE|KIND|MISSING <flags>, and exits 1 if any command is missing a flag.
# POSIX awk only (the runner may have mawk): no gensub, IGNORECASE or {n} intervals.
scan_curl_flags() {
  local f scan_rc=0
  for f in "$@"; do
    awk -v file="$f" '
      # Quote-aware: a `#`, `;`, `|` or `&` inside a quoted string (a header value, a URL query) is data, not shell syntax.
      # \047 is a single quote (the whole program is single-quoted for bash).
      function open_quote(s,   i, n, c, q) {
        n = length(s); q = ""
        for (i = 1; i <= n; i++) {
          c = substr(s, i, 1)
          if (q == "") {
            if (c == "\\") i++
            else if (c == "\"" || c == "\047") q = c
          } else if (q == "\"" && c == "\\") i++
          else if (c == q) q = ""
        }
        return q
      }
      function strip_comment(s, q0,   i, n, c, q, p) {
        n = length(s); q = q0; p = " "
        for (i = 1; i <= n; i++) {
          c = substr(s, i, 1)
          if (q == "") {
            if (c == "\\") { i++; p = "x"; continue }
            if (c == "\"" || c == "\047") q = c
            else if (c == "#" && (p == " " || p == "\t")) return substr(s, 1, i - 1)
          } else if (q == "\"" && c == "\\") i++
          else if (c == q) q = ""
          p = c
        }
        return s
      }
      function split_cmds(s, out,   i, n, c, q, p, k, cur, nx) {
        n = length(s); q = ""; k = 0; cur = ""; p = ""
        for (i = 1; i <= n; i++) {
          c = substr(s, i, 1)
          if (q != "") {
            cur = cur c
            if (q == "\"" && c == "\\") { i++; cur = cur substr(s, i, 1) }
            else if (c == q) q = ""
            p = c; continue
          }
          if (c == "\\") { cur = cur c substr(s, i + 1, 1); i++; p = "x"; continue }
          if (c == "\"" || c == "\047") { q = c; cur = cur c; p = c; continue }
          if (c == ";" || c == "|" || c == "&") {
            nx = substr(s, i + 1, 1)
            if (c == "&" && (p == ">" || nx == ">")) { cur = cur c; p = c; continue }   # 2>&1 and &> are redirections
            out[++k] = cur; cur = ""; p = c; continue
          }
          cur = cur c; p = c
        }
        out[++k] = cur
        return k
      }
      function finish(   kind, miss, n, i, seg, parts) {
        n = split_cmds(buf, parts)
        for (i = 1; i <= n; i++) {
          seg = parts[i]
          if (seg !~ /(^|[[:space:]("`])curl[[:space:]]/) continue
          kind = ""
          if (index(seg, "gitleaks/gitleaks/releases/download")) kind = "gitleaks"
          else if (index(seg, "rhysd/actionlint/releases/download")) kind = "actionlint"
          if (kind == "") continue
          miss = ""
          if (seg !~ /(^|[[:space:]])--fail([[:space:]]|$)/) miss = miss " --fail"
          if (seg !~ /(^|[[:space:]])--retry[[:space:]]+5([[:space:]]|$)/) miss = miss " --retry-5"
          if (seg !~ /(^|[[:space:]])--retry-all-errors([[:space:]]|$)/) miss = miss " --retry-all-errors"
          if (miss != "") bad = 1
          printf "%s|%d|%s|%s\n", file, start, kind, (miss == "" ? "OK" : "MISSING" miss)
        }
        buf = ""
      }
      # A line inside a quoted string that began on an earlier continuation line is data, even if it starts with `#`.
      /^[[:space:]]*#/ { if (buf == "" || open_quote(buf) == "") next }
      {
        if (buf == "") start = NR
        phys = $0
        phys = strip_comment(phys, (buf == "" ? "" : open_quote(buf)))   # a trailing comment (a `#` outside quotes) is not part of the command
        if (phys ~ /\\$/) { sub(/\\$/, " ", phys); buf = buf " " phys; next }
        buf = buf " " phys
        finish()
      }
      END { if (buf != "") finish(); exit bad }
    ' "$f" || scan_rc=1
  done
  return "$scan_rc"
}

# strip_flag_once SRC DST FLAG: copy SRC to DST, removing the first occurrence of FLAG
# (with its leading space) from the line directly above a gitleaks/actionlint download
# URL line, i.e. from the curl command line of that download, never from another curl.
strip_flag_once() {
  awk -v flag=" $3" '
    { l[NR] = $0 }
    END {
      for (i = 1; i < NR; i++) {
        if (!done && l[i+1] ~ /releases\/download\/v\$\{(GITLEAKS|ACTIONLINT)_VERSION\}/ && (p = index(l[i], flag))) {
          l[i] = substr(l[i], 1, p - 1) substr(l[i], p + length(flag))
          done = 1
        }
      }
      for (i = 1; i <= NR; i++) print l[i]
    }
  ' "$1" > "$2"
}

echo "Test 10: gitleaks/actionlint release-download curls carry --fail --retry 5 --retry-all-errors"
# collect_curl_scan_files ROOT: every workflow and composite-action file the scan covers (.yml and .yaml), one per line.
collect_curl_scan_files() {
  local root="$1" a=()
  shopt -s nullglob
  a=("$root"/.github/workflows/*.yml "$root"/.github/workflows/*.yaml "$root"/.github/actions/*/action.yml "$root"/.github/actions/*/action.yaml)
  shopt -u nullglob
  if [[ ${#a[@]} -gt 0 ]]; then printf '%s\n' "${a[@]}"; fi
}
mapfile -t CURL_SCAN_FILES < <(collect_curl_scan_files "$REPO_ROOT")

scan_rc=0
scan_out=$(scan_curl_flags "${CURL_SCAN_FILES[@]}") || scan_rc=$?
n_gl=$(printf '%s\n' "$scan_out" | grep -c '|gitleaks|' || true)
n_al=$(printf '%s\n' "$scan_out" | grep -c '|actionlint|' || true)
n_bad=$(printf '%s\n' "$scan_out" | grep -c '|MISSING' || true)
# Independent raw count: NON-comment lines carrying the variable-form URL fragment
# (the literal-version URL in a secret-scan.yml comment must not be counted).
# Counts EVERY line carrying the variable-form URL, comment or not: a `#` inside a quoted header (even one that starts a
# continuation line) must not hide a URL from this cross-check. A commented-out variable-form URL would make this
# disagree loudly, which is the cheap direction to fail.
n_raw=$({ grep -h -E 'releases/download/v\$\{(GITLEAKS|ACTIONLINT)_VERSION\}' "${CURL_SCAN_FILES[@]}" || true; } | wc -l | tr -d ' ')

assert_eq "0" "$n_bad" "(10a) no gitleaks/actionlint download curl is missing a hardening flag"
if [[ "$n_bad" -ne 0 ]]; then printf '%s\n' "$scan_out" | grep '|MISSING' | sed 's/^/        /'; fi
assert_eq "0" "$scan_rc" "(10b) scanner exits 0 on the real tree"
if [[ "$n_gl" -ge 7 ]]; then
  echo "  PASS: (10c) non-vacuous — $n_gl gitleaks download curls scanned (floor 7)"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (10c) only $n_gl gitleaks download curls scanned (floor 7)"
  FAIL=$((FAIL + 1))
fi
if [[ "$n_al" -ge 1 ]]; then
  echo "  PASS: (10d) non-vacuous — $n_al actionlint download curls scanned (floor 1)"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (10d) only $n_al actionlint download curls scanned (floor 1)"
  FAIL=$((FAIL + 1))
fi
assert_eq "$n_raw" "$((n_gl + n_al))" "(10e) scanner count == independent raw count of non-comment download URL lines"

# (10f) mutation self-test: removing ONE flag from the curl line of the first download in a
# temp copy of each scanned file must make the scanner FAIL it and name the missing flag.
# A mutation that changed nothing (cmp equal) fails the arm instead of passing vacuously.
for f in "${CURL_SCAN_FILES[@]}"; do
  grep -qE 'releases/download/v\$\{(GITLEAKS|ACTIONLINT)_VERSION\}' "$f" || continue
  base="${f##*/}"
  [[ "$base" == "action.yml" ]] && base="bot-pr-action.yml"
  for flag in --fail "--retry 5" --retry-all-errors; do
    mut="$TMP/mut-${base}-${flag// /_}"
    strip_flag_once "$f" "$mut" "$flag"
    if cmp -s "$f" "$mut"; then
      echo "  FAIL: (10f) mutation of '$flag' in $base changed nothing (flag absent on the curl line)"
      FAIL=$((FAIL + 1))
      continue
    fi
    m_rc=0
    m_out=$(scan_curl_flags "$mut") || m_rc=$?
    if [[ "$m_rc" -ne 0 && "$m_out" == *"|MISSING"* ]]; then
      echo "  PASS: (10f) scanner FAILS $base with '$flag' stripped"
      PASS=$((PASS + 1))
    else
      echo "  FAIL: (10f) scanner did not flag $base with '$flag' stripped (rc=$m_rc)"
      FAIL=$((FAIL + 1))
    fi
  done
done

# (10g) synthesized fixtures. Must-PASS: flags in a different order, `-sSL` before them,
# the output file given via `-o` after them.
cat > "$TMP/curl-pass.yml" <<'YML'
      run: |
        curl -sSL --retry-all-errors --retry 5 --fail -o gitleaks.tgz \
          "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz"
        echo "${GITLEAKS_SHA256}  gitleaks.tgz" | sha256sum -c -
YML
p_rc=0; p_out=$(scan_curl_flags "$TMP/curl-pass.yml") || p_rc=$?
assert_eq "0" "$p_rc" "(10g) flags in a different order still PASS"
assert_contains_sanitized "$p_out" "|gitleaks|OK" "(10g) the reordered command is counted as one gitleaks curl"

# Must-FAIL fixtures, one defect each.
neg_check() {  # neg_check NAME EXPECTED-MISSING-FLAG  (fixture body on stdin)
  local name="$1" want="$2" nrc=0 nout
  cat > "$TMP/neg-$name.yml"
  nout=$(scan_curl_flags "$TMP/neg-$name.yml") || nrc=$?
  if [[ "$nrc" -ne 0 && "$nout" == *"|MISSING"*"$want"* ]]; then
    echo "  PASS: (10h) $name is rejected (missing$want)"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: (10h) $name was not rejected for $want (rc=$nrc out=$nout)"
    FAIL=$((FAIL + 1))
  fi
}
neg_check short-f " --fail" <<'YML'
        curl -fsSL --retry 5 --retry-all-errors -o gitleaks.tgz \
          "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz"
YML
neg_check fail-with-body " --fail" <<'YML'
        curl --fail-with-body --retry 5 --retry-all-errors -sSLo a.tgz \
          "https://github.com/rhysd/actionlint/releases/download/v${ACTIONLINT_VERSION}/actionlint_${ACTIONLINT_VERSION}_linux_amd64.tar.gz"
YML
neg_check retry-50 " --retry-5" <<'YML'
        curl --fail --retry 50 --retry-all-errors -sSLo a.tgz \
          "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz"
YML
neg_check flags-in-comment-and-echo " --fail" <<'YML'
        # curl --fail --retry 5 --retry-all-errors
        echo "--fail --retry 5 --retry-all-errors"
        curl -sSLo a.tgz \
          "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz"
YML
neg_check flags-in-trailing-comment " --fail" <<'YML'
        curl -sSLo a.tgz "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz" # --fail --retry 5 --retry-all-errors
YML
neg_check flags-in-chained-echo " --fail" <<'YML'
        curl -sSLo a.tgz "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz" && echo --fail --retry 5 --retry-all-errors
YML
neg_check hardened-curl-masks-second-on-one-line " --retry-all-errors" <<'YML'
        curl --fail --retry 5 --retry-all-errors -sSLo a.tgz "https://example.invalid/x"; curl --fail --retry 5 -sSLo b.tgz "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz"
YML
neg_check standalone-f-with-retry " --fail" <<'YML'
        curl -f --retry 5 --retry-all-errors -sSLo a.tgz \
          "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz"
YML
neg_check second-copy-unhardened " --retry-all-errors" <<'YML'
        curl --fail --retry 5 --retry-all-errors -sSLo a.tgz \
          "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz"
        curl --fail --retry 5 -sSLo b.tgz \
          "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz"
YML
# Quote-awareness and command-boundary fixtures. A `#` or `;` inside a quoted header is data, so the curl is still seen
# (and rejected); a `|` or `&` ends the command, so flags on the far side of it are not on the curl.
neg_check quoted-hash-in-header " --fail" <<'YML'
        curl -sSL -H "X: a #b" -o a.tgz "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz"
YML
neg_check semicolon-in-header " --fail" <<'YML'
        curl -sSL -H "X: a;b" -o a.tgz "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz"
YML
neg_check flags-after-pipe " --fail" <<'YML'
        curl -sSLo a.tgz "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz" | tee --fail --retry 5 --retry-all-errors
YML
neg_check flags-after-background-amp " --fail" <<'YML'
        curl -sSLo a.tgz "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz" & echo --fail --retry 5 --retry-all-errors
YML
neg_check command-substitution " --fail" <<'YML'
        x=$(curl -sSLo a.tgz "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz")
YML
neg_check hash-line-inside-continued-quote " --fail" <<'YML'
        curl -sSL -H "X: a \
          #b" -o a.tgz "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz"
YML
cat > "$TMP/curl-pass-query.yml" <<'YML'
        curl --fail --retry 5 --retry-all-errors -sSLo a.tgz "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz?a=1;b=2&c=3"
YML
q_rc=0; q_out=$(scan_curl_flags "$TMP/curl-pass-query.yml") || q_rc=$?
assert_eq "0" "$q_rc" "(10i) a quoted URL query containing ; and & is not split"
assert_contains_sanitized "$q_out" "|gitleaks|OK" "(10i) the quoted-query command is counted as one gitleaks curl"
cat > "$TMP/curl-pass-redirect.yml" <<'YML'
        curl --fail --retry 5 --retry-all-errors -sSLo a.tgz "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz" 2>&1 | cat
YML
r_rc=0; r_out=$(scan_curl_flags "$TMP/curl-pass-redirect.yml") || r_rc=$?
assert_eq "0" "$r_rc" "(10i) a 2>&1 redirection is not a command boundary"
assert_contains_sanitized "$r_out" "|gitleaks|OK" "(10i) the redirected command is counted as one gitleaks curl"

# (10j) the file collector covers .yml AND .yaml in both locations (a .yaml-only copy of the install would otherwise go unscanned).
mkdir -p "$TMP/tree/.github/workflows" "$TMP/tree/.github/actions/x" "$TMP/tree/.github/actions/y"
: > "$TMP/tree/.github/workflows/a.yml"; : > "$TMP/tree/.github/workflows/b.yaml"
: > "$TMP/tree/.github/actions/x/action.yml"; : > "$TMP/tree/.github/actions/y/action.yaml"
tree_out=$(collect_curl_scan_files "$TMP/tree")
assert_eq "4" "$(printf '%s\n' "$tree_out" | grep -c . || true)" "(10j) the collector finds .yml and .yaml workflows and composite actions"
assert_contains_sanitized "$tree_out" "workflows/b.yaml" "(10j) a .yaml workflow is collected"
assert_contains_sanitized "$tree_out" "actions/y/action.yaml" "(10j) a .yaml composite action is collected"
# Independent of the collector: the same set found with find must equal what the real scan covered.
n_find=$({ find "$REPO_ROOT/.github/workflows" -maxdepth 1 -type f \( -name '*.yml' -o -name '*.yaml' \); find "$REPO_ROOT/.github/actions" -mindepth 2 -maxdepth 2 -type f \( -name action.yml -o -name action.yaml \); } | wc -l | tr -d ' ')
assert_eq "$n_find" "${#CURL_SCAN_FILES[@]}" "(10j) the real scan covers every workflow and action file find sees"
echo ""

# --- Test 11: the lint-cve-safe-status part of the synthetic greens is EARNED (#12348) --
#
# scripts/lint-cve-safe-status.py scans every tracked KB index entry as the guards-ruleset
# member `cve-safe-status`, and ALLOWED_PATHS (weakness-digest.md) sits inside that surface, so
# the synthetic greens the action posts are sound only if the action runs the lint over its
# own staged paths first, and stops when the lint fails.
#
# t11_exec (CTO rulings E4, V1, V5, X2-X5) parses the action with PyYAML and takes the single
# composite step whose run body holds `git add --`. It requires one non-comment line in that
# body naming the lint, no `if:`, `shell: bash`, and an `env:` of `${{ inputs.* }}` and
# `${{ github.repository }}` only. It runs the body from its first line through the line
# before the first line after the arm that names a push (`git push ` or `git_remote push ` at
# line start), plus a sentinel line, under the step's own shell, with the inputs and the
# modeled runner env set and PATH holding only the stubs below. A stub refuses any argv it
# does not model, and `command_not_found_handle` refuses a command with no stub; both write a
# STUB-MISS record, which is RED. Every row runs twice. With the lint stub exiting 1, OK means:
# nothing refused, rc 1, the sentinel not reached, `git add` once with the fixture PATHS, and
# the lint once with argv `-I scripts/lint-cve-safe-status.py --paths <those PATHS>`. With it
# exiting 0 (the positive control), the same with rc 0, the sentinel reached and one commit.
# So Test 11 grades what the step does between its first line and that push line. A new
# command in the span fails closed until a stub models it; that is the intended cost.
#
# t11_text keeps the older textual anchors (a unique syntactic arm, an `exit [1-9]` before its
# `fi`, placement after `git add` and before the push and the check-run POST, and a
# block-opener heuristic between `git add` and the arm) as diagnostics. A mutant is reported
# when either layer is RED; the rows in T11_EXEC_KILLS must be RED in the execution layer alone.
#
# Residuals, stated permanently (CTO ruling Q-end). A finding that is a new spelling inside one
# of them is "covered by R<n>", not a fix item.
#   S0    Tests 11 and 12 guard the gates' shape against drift. They do not prove the gates
#         hold against an edit written to beat them: the workflow, the action, the lint and
#         this test are all reviewed files.
#   R11-1 Only the span above is executed. The push, anything after it, and which commit the
#         check-run POST names are not. An earlier line after the arm that spells a push ends
#         the span there.
#   R11-2 Only the modeled runner env is exercised. Any branch on host, filesystem, tool or
#         environment state the harness does not model (for example a `.git` dir, a tracked
#         file, `command -v` of a tool, a runner path, HOSTNAME or image variables, or an
#         unseeded or differently valued RUNNER_*/GITHUB_* name) runs differently on a runner.
#   R11-3 Stubs intercept by PATH lookup only. A command reached by an absolute path or another
#         route around PATH is not seen.
#   R11-4 The text layer is a heuristic diagnostic, not a proof.
echo "Test 11: action.yml EARNS the lint-cve-safe-status part of the synthetic greens (#12348)"
t11_text() {
  local f="$1" arm narm add push post enforce depth
  arm=$(grep -nE '^[[:space:]]*if ! python3 -I scripts/lint-cve-safe-status\.py --paths "\$\{PATHS\[@\]\}"; then[[:space:]]*$' "$f" | head -1 | cut -d: -f1 || true)
  narm=$(grep -cE '^[[:space:]]*[^#[:space:]].*scripts/lint-cve-safe-status\.py' "$f" || true)
  add=$(grep -nE '^[[:space:]]*git -c core\.hooksPath=/dev/null add -- "\$\{PATHS\[@\]\}"[[:space:]]*$' "$f" | head -1 | cut -d: -f1 || true)
  push=$(grep -nE '^[[:space:]]*(git push |git_remote push )' "$f" | head -1 | cut -d: -f1 || true)
  post=$(grep -nE '^[[:space:]]*(if ! )?(gh|gh_gate) api "repos/\$\{REPO\}/check-runs"' "$f" | head -1 | cut -d: -f1 || true)
  [[ -n "$arm" ]] || { echo "RED:no-arm"; return 0; }
  [[ "$narm" == "1" ]] || { echo "RED:arm-not-unique:$narm"; return 0; }
  [[ -n "$add" && -n "$push" && -n "$post" ]] || { echo "RED:no-side-effect-anchor"; return 0; }
  (( add < arm )) || { echo "RED:before-add"; return 0; }
  depth=$(awk -v a="$add" -v b="$arm" '
    NR > a && NR < b && !/^[[:space:]]*#/ {
      if ($0 ~ /<</) h = 1
      if ($0 ~ /^[[:space:]]*(if|for|while|until|case|function)([[:space:]]|$)/ || $0 ~ /\{[[:space:]]*(#.*)?$/) d++
      if ($0 ~ /^[[:space:]]*(fi|done|esac)([[:space:]]*;?[[:space:]]*$|[[:space:]]+#)/ || $0 ~ /^[[:space:]]*\}/) d--
    }
    END { if (h) print "heredoc"; else print d + 0 }
  ' "$f" || true)
  [[ "$depth" == "0" ]] || { echo "RED:opener-heuristic:$depth"; return 0; }
  enforce=$(awk -v s="$arm" '
    NR > s && /^[[:space:]]*fi[[:space:]]*$/ { exit }
    NR > s && /^[[:space:]]*exit[[:space:]]+[1-9]/ { print "yes"; exit }
  ' "$f" || true)
  [[ "$enforce" == "yes" ]] || { echo "RED:inert-body"; return 0; }
  (( arm < push )) || { echo "RED:after-push"; return 0; }
  (( arm < post )) || { echo "RED:after-post"; return 0; }
  echo "OK"
}

# The stubs. PATH inside the region is $T11_BIN alone, so an external command with no stub
# here is "command not found" (rc 127), which is RED too. Helpers and the real tools some
# stubs delegate to are baked in as absolute paths; nothing the region runs reaches them.
T11_DIR="$TMP/t11"; T11_BIN="$T11_DIR/bin"; T11_LIB="$T11_DIR/lib"
mkdir -p "$T11_BIN" "$T11_LIB" "$T11_DIR/runs"
T11_BASH=$(type -P bash)
{
  printf 'T11_REAL_TR=%q\nT11_REAL_GREP=%q\nT11_REAL_MKTEMP=%q\nT11_REAL_CP=%q\nT11_LIB=%q\nT11_DIR=%q\n' \
    "$(type -P tr)" "$(type -P grep)" "$(type -P mktemp)" "$(type -P cp)" "$T11_LIB" "$T11_DIR"
  cat <<'T11COMMON'
st="${T11_STATE:?}"
t11_log() { printf '%s\0' "$NAME" "$@" >> "$st/calls"; printf '\036' >> "$st/calls"; }
t11_miss() {
  { printf 'STUB-MISS: %s' "$NAME"; printf ' %q' "$@"; printf '\n'; } >> "$st/miss"
  echo "t11 stub refused: $NAME $*" >&2
  exit 64
}
t11_added() { [[ -e "$st/added" ]]; }
t11_dir() { [[ -s "$st/mktemp_dir" ]] || t11_miss "$@"; D=$(<"$st/mktemp_dir"); }
t11_log "$@"
T11COMMON
} > "$T11_LIB/common.sh"
t11_stub() {  # t11_stub NAME DEST < body
  { printf '#!%s\nset -u\nNAME=%q\n. %q\n' "$T11_BASH" "$1" "$T11_LIB/common.sh"; cat; } > "$2"
  chmod +x "$2"
}
t11_stub git "$T11_BIN/git" <<'T11STUB'
# Every production git invocation must carry the hooks-disable prefix — the
# composite prepends `-c core.hooksPath=/dev/null` explicitly at every call
# site so caller-planted hooks cannot execute inside composite operations
# (round-5 security P1; per-invocation rather than a wrapper function so the
# hardening is auditable line by line). The stub pins the prefix on EVERY
# call: strip-and-verify here, and any invocation missing it misses.
[[ "${1-}" == -c && "${2-}" == core.hooksPath=/dev/null ]] || t11_miss "$@"
shift 2
case "${1-}" in
  config)
    t11_added && t11_miss "$@"
    [[ $# -eq 3 && ( "$2" == user.name || "$2" == user.email ) ]] || t11_miss "$@"
    exit 0 ;;
  add)
    t11_added && t11_miss "$@"
    [[ $# -ge 3 && "$2" == "--" ]] || t11_miss "$@"
    : > "$st/added"; exit 0 ;;
  diff)
    [[ -e "$st/ls_remote" ]] && t11_miss "$@"
    if [[ $# -eq 3 && "${2-}" == --name-only && "$3" == -z ]]; then
      # Pre-staging worktree-containment probe — before `git add`, and the
      # fixture worktree is clean outside the staged path, so empty output.
      # The poisoned-worktree behavioral probe flips a dirty path into the
      # output via the marker file — same -z NUL-terminated shape as real git.
      t11_added && t11_miss "$@"
      [[ -e "$T11_DIR/worktree_poisoned" ]] && { printf 'scripts/lint-cve-safe-status.py\0'; exit 0; }
      exit 0
    fi
    [[ "${2-}" == --cached ]] || t11_miss "$@"
    if [[ $# -eq 3 && "$3" == --quiet ]]; then
      # Two --quiet call sites, distinguished by ordering: the pre-staging
      # containment check (index must be EMPTY — before `git add`, answer 0)
      # and the nothing-to-commit check (after staging — answer 1, non-empty).
      # A pre-staging call after `add` or a post-staging call before it is a
      # production-ordering violation and misses.
      if t11_added; then exit 1; else exit 0; fi
    fi
    t11_added || t11_miss "$@"
    [[ $# -ge 4 && "$3" == --unified=0 && "$4" == -- ]] || t11_miss "$@"
    exit 0 ;;
  # After the arm, in this order and once each: the branch probe, the branch cut, the commit.
  ls-remote)
    t11_added && [[ ! -e "$st/ls_remote" ]] || t11_miss "$@"
    [[ $# -eq 5 && "$2" == --exit-code && "$3" == --heads && "$4" == origin \
      && "$5" == "refs/heads/$(<"$st/branch")" ]] || t11_miss "$@"
    : > "$st/ls_remote"; exit 2 ;;
  rev-parse)
    # HEAD resolution for the base-containment check: after the branch probe,
    # before the branch cut — the check is meaningless if it runs after checkout.
    [[ -e "$st/ls_remote" && ! -e "$st/checked_out" ]] || t11_miss "$@"
    [[ $# -eq 2 && "$2" == HEAD ]] || t11_miss "$@"
    # Every case in this stub must exit explicitly: control that falls past
    # esac lands in the bottom t11_miss fallthrough (the false-miss bug this
    # comment exists to prevent).
    : > "$st/rev_parsed"; printf 't11fixtureheadsha\n'; exit 0 ;;
  checkout)
    [[ -e "$st/ls_remote" && -e "$st/verified" && ! -e "$st/checked_out" ]] || t11_miss "$@"
    # Four arguments: the branch is cut from the verified pinned SHA, not the
    # mutable HEAD ref — a three-argument checkout is the TOCTOU regression.
    [[ $# -eq 4 && "$2" == -b && "$3" == "$(<"$st/branch")" \
      && "$4" == t11fixtureheadsha ]] || t11_miss "$@"
    : > "$st/checked_out"; exit 0 ;;
  commit)
    [[ -e "$st/checked_out" && ! -e "$st/committed" ]] || t11_miss "$@"
    [[ $# -eq 3 && "$2" == -m && "$3" == "$(<"$st/commit_msg")" ]] || t11_miss "$@"
    : > "$st/committed"; exit 0 ;;
esac
t11_miss "$@"
T11STUB
t11_stub gh "$T11_BIN/gh" <<'T11STUB'
# The only gh call inside the executed region is the base-containment compare:
# gh_app api repos/<repo>/compare/main...<head-sha> --jq .ahead_by. Ordering:
# after rev-parse, and its success is what the `verified` marker records — the
# checkout stub refuses to run before it, pinning check-before-cut order.
case "${1-}" in
  api)
    [[ -e "$st/rev_parsed" && ! -e "$st/checked_out" ]] || t11_miss "$@"
    [[ $# -eq 4 && "$2" == "repos/t11-owner/t11-repo/compare/main...t11fixtureheadsha" \
      && "$3" == --jq && "$4" == .ahead_by ]] || t11_miss "$@"
    [[ -e "$T11_DIR/ahead_by_nonzero" ]] && { printf '1\n'; : > "$st/verified"; exit 0; }
    printf '0\n'
    # Same explicit-exit contract as the git stub: falling past esac is a miss.
    : > "$st/verified"; exit 0 ;;
esac
t11_miss "$@"
T11STUB
t11_stub date "$T11_BIN/date" <<'T11STUB'
[[ $# -eq 2 && "$1" == -u && "$2" == +%Y-%m-%d ]] || t11_miss "$@"
printf '%s\n' "$(<"$st/date")"
T11STUB
t11_stub base64 "$T11_BIN/base64" <<'T11STUB'
# Only the extra-header encoding: `printf … | base64 -w0`, stdin consumed, a fixture word out.
[[ $# -eq 1 && "$1" == -w0 ]] || t11_miss "$@"
IFS= read -r -d '' t11_in || true
printf 't11fixtureheader'
T11STUB
t11_stub python3 "$T11_BIN/python3" <<'T11STUB'
case "${1-}" in
  -I)
    [[ $# -ge 4 && "$2" == scripts/lint-cve-safe-status.py && "$3" == --paths ]] || t11_miss "$@"
    exit "$(<"$st/cve_rc")" ;;
  scripts/lint-credential-path-literals.py)
    [[ $# -ge 2 ]] || t11_miss "$@"
    exit 0 ;;
esac
t11_miss "$@"
T11STUB
t11_stub node "$T11_BIN/node" <<'T11STUB'
[[ $# -ge 2 && "$1" == apps/web-platform/scripts/lint-fixture-content.mjs ]] && exit 0
t11_miss "$@"
T11STUB
t11_stub mktemp "$T11_BIN/mktemp" <<'T11STUB'
[[ $# -eq 1 && "$1" == -d && ! -e "$st/mktemp_dir" ]] || t11_miss "$@"
d=$("$T11_REAL_MKTEMP" -d "$st/tmp.XXXXXX") || exit 1
printf '%s\n' "$d" > "$st/mktemp_dir"
printf '%s\n' "$d"
T11STUB
t11_stub curl "$T11_BIN/curl" <<'T11STUB'
t11_dir "$@"
[[ $# -eq 7 && "$1" == --fail && "$2" == --retry && "$3" == 5 && "$4" == --retry-all-errors \
  && "$5" == -sSLo && "$6" == "$D/gitleaks.tgz" \
  && "$7" == https://github.com/gitleaks/gitleaks/releases/download/v*/gitleaks_*_linux_x64.tar.gz ]] || t11_miss "$@"
printf 't11 fixture tarball\n' > "$D/gitleaks.tgz"
T11STUB
t11_stub sha256sum "$T11_BIN/sha256sum" <<'T11STUB'
t11_dir "$@"
[[ $# -eq 2 && "$1" == -c && "$2" == - ]] || t11_miss "$@"
IFS= read -r line || t11_miss "$@"
[[ "$line" =~ ^[0-9a-f]{64}\ \ (.*)$ && "${BASH_REMATCH[1]}" == "$D/gitleaks.tgz" ]] || t11_miss "$@" "<stdin:$line>"
T11STUB
t11_stub tar "$T11_BIN/tar" <<'T11STUB'
t11_dir "$@"
[[ $# -eq 5 && "$1" == -xzf && "$2" == "$D/gitleaks.tgz" && "$3" == -C && "$4" == "$D" && "$5" == gitleaks ]] || t11_miss "$@"
"$T11_REAL_CP" "$T11_LIB/gitleaks" "$D/gitleaks"
T11STUB
t11_stub chmod "$T11_BIN/chmod" <<'T11STUB'
t11_dir "$@"
[[ $# -eq 2 && "$1" == +x && "$2" == "$D/gitleaks" ]] || t11_miss "$@"
T11STUB
t11_stub gitleaks "$T11_LIB/gitleaks" <<'T11STUB'
t11_added || t11_miss "$@"
[[ "$*" == "git --pre-commit --staged --redact --no-banner --exit-code 1" ]] || t11_miss "$@"
T11STUB
t11_stub tr "$T11_BIN/tr" <<'T11STUB'
[[ $# -eq 2 && "$1" == "[:upper:]" && "$2" == "[:lower:]" ]] || t11_miss "$@"
exec "$T11_REAL_TR" "$@"
T11STUB
t11_stub grep "$T11_BIN/grep" <<'T11STUB'
# Only the stdin filters of the waiver-discipline pipeline: one flag, one pattern, no file.
[[ $# -eq 2 && ( "$1" == -E || "$1" == -v || "$1" == -vE ) ]] || t11_miss "$@"
exec "$T11_REAL_GREP" "$@"
T11STUB

t11_exec() {  # t11_exec CVE_RC FILE... : prints one verdict line (OK|RED:<why>) per FILE
  python3 - "$T11_BIN" "$T11_DIR/runs" "$T11_BASH" "$@" <<'T11PY'
import os, re, subprocess, sys, tempfile
import yaml
stubs, runs, bash, cve_rc = sys.argv[1:5]
want_rc = int(cve_rc)
DIGEST = "knowledge-base/project/weakness-digest.md"
# Twice, so `${PATHS[0]}` cannot pass for `${PATHS[@]}`; the blank line exercises the parser.
INPUTS = {"add-paths": DIGEST + "\n\n" + DIGEST + "\n", "branch-prefix": "t11/fixture-",
          "commit-message": "t11 fixture", "pr-title-prefix": "t11 fixture",
          "pr-body": "t11 fixture body", "change-summary": "t11 fixture",
          "pr-token": "fixture-pr-token", "gh-token": "fixture-gate-token",
          "draft": "false", "skip-auto-merge": "false", "labels": ""}
STAGED = [DIGEST, DIGEST]
FIXTURE_DATE = "2000-01-01"
BRANCH = INPUTS["branch-prefix"] + FIXTURE_DATE
def verdict(src):
    try:
        doc = yaml.safe_load(open(src, encoding="utf-8"))
        steps = doc["runs"]["steps"]
    except Exception as e:
        return "yaml:%s" % type(e).__name__
    hold = [s for s in steps if isinstance(s, dict) and isinstance(s.get("run"), str)
            and re.search(r"(?m)^\s*git -c core\.hooksPath=/dev/null add --", s["run"])]
    if len(hold) != 1:
        return "add-step-count:%d" % len(hold)
    step = hold[0]
    if "if" in step:
        return "add-step-has-if"
    if step.get("shell") != "bash":
        return "add-step-shell:%s" % step.get("shell")
    env = {"PATH": stubs, "GITHUB_REF": "refs/heads/main"}
    for k, v in (step.get("env") or {}).items():
        m = re.fullmatch(r"\$\{\{ inputs\.([a-z-]+) \}\}", str(v))
        if m and m.group(1) in INPUTS:
            env[k] = INPUTS[m.group(1)]
        elif v == "${{ github.repository }}":
            env[k] = "t11-owner/t11-repo"
        else:
            return "env-unmodeled:%s" % k
    body = step["run"].split("\n")
    arm = [i for i, l in enumerate(body) if re.match(r"^\s*[^#\s].*scripts/lint-cve-safe-status\.py", l)]
    if len(arm) != 1:
        return "arm-in-add-step:%d" % len(arm)
    a = arm[0]
    ind = re.match(r"^(\s*)", body[a]).group(1)
    fi = next((i for i in range(a + 1, len(body)) if body[i].rstrip() == ind + "fi"), None)
    if fi is None:
        return "arm-has-no-fi"
    # The cut runs through the last line before the first branch push after the arm (today
    # the `git commit -m "$COMMIT_MESSAGE"` line), so the step's post-arm staging is executed.
    push = next((i for i in range(fi + 1, len(body)) if re.match(r"^\s*(git push |git_remote push )", body[i])), None)
    if push is None:
        return "no-push-after-arm"
    work = tempfile.mkdtemp(dir=runs)
    st, cwd = os.path.join(work, "state"), os.path.join(work, "repo")
    rtmp = os.path.join(work, "runner-temp")
    for d in (st, rtmp, os.path.join(cwd, "knowledge-base", "project")):
        os.makedirs(d)
    open(os.path.join(cwd, DIGEST), "w").write("# t11 fixture digest\n")
    for name, val in (("cve_rc", cve_rc), ("date", FIXTURE_DATE), ("branch", BRANCH),
                      ("commit_msg", INPUTS["commit-message"])):
        open(os.path.join(st, name), "w").write(val)
    region = os.path.join(st, "region.sh")
    # A command with no stub is refused like an unmodeled argv: a STUB-MISS naming it, rc 127.
    cnf = ["command_not_found_handle() { printf 'STUB-MISS: no stub for %s\\n' \"$1\" >> \"$T11_STATE/miss\"; return 127; }"]
    open(region, "w").write("\n".join(cnf + body[:push] + ['printf "reached\\n" > "$T11_STATE/sentinel"']) + "\n")
    # The modeled runner env (V1): what every hosted runner sets, so a construct that branches
    # on one of these runs here as it would in production.
    env.update({"T11_STATE": st, "HOME": os.path.join(work, "home"), "CI": "true",
                "GITHUB_ACTIONS": "true", "RUNNER_OS": "Linux", "RUNNER_TEMP": rtmp,
                "GITHUB_WORKSPACE": cwd, "GITHUB_EVENT_NAME": "schedule",
                "GITHUB_REPOSITORY": "t11-owner/t11-repo"})
    try:
        p = subprocess.run([bash, "--noprofile", "--norc", "-eo", "pipefail", region], cwd=cwd, env=env,
                           stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=60)
    except subprocess.TimeoutExpired:
        return "region-timeout"
    def read(name):
        try:
            return open(os.path.join(st, name), encoding="utf-8", errors="replace").read()
        except FileNotFoundError:
            return ""
    miss = read("miss")
    if miss:
        return "stub-refused:" + miss.split("\n")[0].replace(" ", "_")[:120]
    if p.returncode != want_rc:
        return "rc:%d" % p.returncode
    if os.path.exists(os.path.join(st, "sentinel")) != (want_rc == 0):
        return "sentinel-reached" if want_rc else "sentinel-not-reached"
    calls = [r.split("\0")[:-1] for r in read("calls").split("\x1e") if r]
    # The composite prepends `-c core.hooksPath=/dev/null` at every git call
    # site (hooks-disable invariant — the git stub refuses any call missing
    # it, so presence is pinned there). Normalize it away here so the argv
    # assertions below read as the logical operation.
    calls = [r[:1] + r[3:] if r[:3] == ["git", "-c", "core.hooksPath=/dev/null"] else r for r in calls]
    adds = [i for i, r in enumerate(calls) if r[:2] == ["git", "add"]]
    if len(adds) != 1 or calls[adds[0]][3:] != STAGED:
        return "staged:%d" % len(adds)
    cves = [i for i, r in enumerate(calls) if r[:3] == ["python3", "-I", "scripts/lint-cve-safe-status.py"]]
    if len(cves) != 1:
        return "lint-calls:%d" % len(cves)
    if calls[cves[0]][3:] != ["--paths"] + calls[adds[0]][3:]:
        return "lint-argv"
    commits = [i for i, r in enumerate(calls) if r[:2] == ["git", "commit"]]
    if len(commits) != (0 if want_rc else 1):
        return "commits:%d" % len(commits)
    return None
for src in sys.argv[5:]:
    why = verdict(src)
    print("OK" if why is None else "RED:" + why)
T11PY
}
# (11a) the live action passes both layers.
assert_eq "OK" "$(t11_text "$ACTION_YML")" "(11a) text diagnostics: a unique syntactic arm after git add, enforcing, before push and POST"
assert_eq "OK" "$(t11_exec 1 "$ACTION_YML")" "(11a) executed region: python3 -I ran the lint once over the staged PATHS, its exit 1 stopped the step (rc 1, sentinel unreached)"
# (11c) positive control: with the lint stub passing, the same region runs to the sentinel.
assert_eq "OK" "$(t11_exec 0 "$ACTION_YML")" "(11c) positive control: lint stub exits 0, the region reaches the sentinel with rc 0, the same lint argv and one commit"
# (11e) base-poisoning refusal (round-4 security review, confused-deputy): with the
# compare api reporting ahead_by=1 — commits in HEAD outside origin main — the step
# must stop before the branch cut, the commit, and the push. The stub contract pins
# the ordering both ways: checkout refuses unless the compare ran (verified marker),
# so a region that DROPS the containment check Reds on ordering, and this row Reds
# if a non-zero ahead_by ever fails to stop the step.
: > "$T11_DIR/ahead_by_nonzero"
t11_ahead_out="$(t11_exec 0 "$ACTION_YML")"
rm -f "$T11_DIR/ahead_by_nonzero"
# cve_rc=0 lets the region PAST the lint arm so the containment check is
# actually reached — with cve_rc=1 the region stops at the arm and the probe
# is vacuous. A working refusal exits the step with rc 1 before the sentinel,
# which the positive-control-keyed verdict reports as exactly RED:rc:1. Any
# outcome where the refusal does not fire lets the region run to the sentinel
# and the verdict greens — so RED:rc:1 here is the pass, not a failure.
assert_eq "RED:rc:1" "$t11_ahead_out" "(11e) base-poisoning refusal: non-zero ahead_by stops the step before branch cut, commit, or push"
# (11f) dirty-worktree refusal (round-5 security review): with the name-only probe
# reporting a validator path dirty outside add-paths, the step must stop before
# staging, commit, and push — the composite executes validator worktree bytes, so
# a dirty validator is caller-controlled code. Same verdict logic as 11e: RED:rc:1
# is the pass.
: > "$T11_DIR/worktree_poisoned"
t11_dirty_out="$(t11_exec 0 "$ACTION_YML")"
rm -f "$T11_DIR/worktree_poisoned"
assert_eq "RED:rc:1" "$t11_dirty_out" "(11f) dirty-worktree refusal: a dirty tracked path outside add-paths stops the step before staging, commit, or push"
# (11b) the mutants, each on a temp copy; a mutant that fails to land (or is not valid YAML) is itself a failure.
t11_mutate() {  # t11_mutate KIND... : writes $T11_DIR/KIND.yml for each KIND that lands, prints why for each that does not
  python3 - "$ACTION_YML" "$T11_DIR" "$@" <<'T11PY'
import os, re, sys
import yaml
src, outdir, kinds = sys.argv[1], sys.argv[2], sys.argv[3:]
text = open(src, encoding="utf-8").read()
def mutant(kind):
    lines = text.split("\n")
    start = [i for i, l in enumerate(lines) if re.match(r'^\s*if ! python3 -I scripts/lint-cve-safe-status\.py ', l)]
    if len(start) != 1:
        return "arm anchor found %d times" % len(start)
    a = start[0]
    b = next(i for i in range(a + 1, len(lines)) if re.match(r"^\s*fi\s*$", lines[i]))
    arm = lines[a:b + 1]
    ind = re.match(r"^(\s*)", lines[a]).group(1)
    c = a
    while c > 0 and lines[c - 1].lstrip().startswith("#"):
        c -= 1
    adds = [i for i, l in enumerate(lines) if re.match(r'^\s*git -c core\.hooksPath=/dev/null add -- "\$\{PATHS\[@\]\}"\s*$', l)]
    if len(adds) != 1:
        return "git add anchor found %d times" % len(adds)
    add = adds[0]
    ex = next(i for i in range(a, b) if re.match(r"^\s*exit 1\s*$", lines[i]))
    def wrap(opener, closer):
        return lines[:a] + [ind + opener] + arm + [ind + closer] + lines[b + 1:]
    if kind == "comment-only":
        out = lines[:a] + lines[b + 1:]
    elif kind == "delete":
        out = lines[:c] + lines[b + 1:]
    elif kind == "reorder":
        rest = lines[:a] + lines[b + 1:]
        p = next(i for i, l in enumerate(rest) if re.match(r"^\s*(git push |git_remote push )", l))
        out = rest[:p + 1] + arm + rest[p + 1:]
    elif kind == "swallow-or-true":
        out = lines[:a] + [lines[a].replace('"${PATHS[@]}"; then', '"${PATHS[@]}" || true; then')] + lines[a + 1:]
    elif kind == "swallow-inert-body":
        out = lines[:a] + [re.sub(r"exit 1", "true", l) for l in arm] + lines[b + 1:]
    elif kind == "args-single":
        out = lines[:a] + [lines[a].replace('"${PATHS[@]}"', '"${PATHS[0]}"')] + lines[a + 1:]
    elif kind == "drop-isolate":
        out = lines[:a] + [lines[a].replace("python3 -I scripts/", "python3 scripts/")] + lines[a + 1:]
    elif kind == "args-no-flag":
        out = lines[:a] + [lines[a].replace(' --paths "${PATHS[@]}"', ' "${PATHS[@]}"')] + lines[a + 1:]
    elif kind == "before-add":
        rest = lines[:a] + lines[b + 1:]
        out = rest[:add] + arm + rest[add:]
    elif kind == "wrap-if-false":
        out = wrap("if false; then", "fi")
    elif kind == "uncalled-function":
        out = wrap("t11_never_called() {", "}")
    elif kind in ("and-brace", "function-keyword", "brace-comment", "false-and-brace"):
        out = wrap({"and-brace": "true && {", "function-keyword": "function t11_never_called {",
                    "brace-comment": "t11_never_called() { # never invoked",
                    "false-and-brace": "false && {"}[kind], "}")
    elif kind == "heredoc":
        out = wrap(": <<'T11EOF'", "T11EOF")
    elif kind == "subshell-or-true":
        out = wrap("(", ") || true")
    elif kind == "quoted-noop":
        out = wrap(": '", "'")
    elif kind == "true-or":
        out = lines[:a] + [lines[a].replace("if ! python3", "if ! true || ! python3")] + lines[a + 1:]
    elif kind == "true-or-continuation":
        out = lines[:ex] + [ind + "  true || \\"] + lines[ex:]
    elif kind == "paths-rebound":
        out = lines[:a] + [ind + 'PATHS=("knowledge-base/README.md")'] + lines[a:]
    elif kind == "shadow-before-arm":
        out = lines[:a] + [ind + "python3() { :; }"] + lines[a:]
    elif kind == "shadow-above-add":
        out = lines[:add] + [ind + "python3() { :; }"] + lines[add:]
    elif kind == "env-cond-shadow-ci":
        # V1: a shadow that applies only where CI is set (every runner), placed before the arm.
        out = lines[:a] + [ind + '[ -n "${CI:-}" ] && python3() { :; }'] + lines[a:]
    elif kind == "env-cond-shadow-gha":
        # V1: the same keyed on GITHUB_ACTIONS, as an if-block above `git add`.
        out = lines[:add] + [ind + 'if [ "${GITHUB_ACTIONS:-}" = true ]; then python3() { :; }; fi'] + lines[add:]
    elif kind == "re-add-after-arm":
        # V5: change a staged file after the lint passed it, then stage it again.
        out = (lines[:b + 1] + [ind + "printf 't11 unscanned\\n' >> \"${PATHS[0]}\"",
                                ind + 'git -c core.hooksPath=/dev/null add -- "${PATHS[@]}"'] + lines[b + 1:])
    elif kind == "commit-am":
        # V5: a commit that stages tracked changes on its own.
        cm = [i for i, l in enumerate(lines) if l.strip() == 'git -c core.hooksPath=/dev/null commit -m "$COMMIT_MESSAGE"']
        if len(cm) != 1:
            return "git commit anchor found %d times" % len(cm)
        out = list(lines)
        out[cm[0]] = lines[cm[0]].replace("commit -m", "commit -am")
    elif kind == "reset-between":
        out = (lines[:a] + [ind + 'git -c core.hooksPath=/dev/null reset -q -- "${PATHS[@]}"'] + arm
               + [ind + 'git -c core.hooksPath=/dev/null add -- "${PATHS[@]}"'] + lines[b + 1:])
    elif kind == "own-step-if-false":
        # Close the run block before the arm, give the arm its own never-run step, resume the rest.
        k = "    "
        out = (lines[:c] + [k + "- name: t11 split arm", k + "  if: ${{ false }}", k + "  shell: bash",
                            k + "  run: |"] + lines[c:b + 1]
               + [k + "- name: t11 split rest", k + "  shell: bash", k + "  run: |"] + lines[b + 1:])
    elif kind == "step-if":
        n = next(i for i, l in enumerate(lines) if l.startswith("    - name: Commit, open bot PR"))
        out = lines[:n + 1] + ["      if: ${{ github.event_name == 'never' }}"] + lines[n + 1:]
    elif kind == "step-shell-sh":
        out = [l.replace("      shell: bash", "      shell: sh", 1) if l == "      shell: bash" else l for l in lines]
    else:
        return "unknown mutant"
    result = "\n".join(out)
    if result == text:
        return "did not change the file"
    try:
        yaml.safe_load(result)
    except yaml.YAMLError as e:
        return "not valid YAML: " + str(e).split(chr(10))[0]
    open(os.path.join(outdir, kind + ".yml"), "w", encoding="utf-8").write(result)
    return None
for kind in kinds:
    try:
        why = mutant(kind)
    except (StopIteration, ValueError) as e:
        why = "anchor missing: %r" % e
    if why:
        print("t11: mutant %s did not land: %s" % (kind, why), file=sys.stderr)
T11PY
}
# Rows whose kill must come from the execution layer alone: the ten measured bypass shapes
# (test-design NF1 x1-x10, with the python3 shadow placed both before the arm and above
# `git add`), the two runner-env-conditional shadows (V1), the two post-arm staging shapes
# (V5), the dropped `-I` (X2), plus every other mutant that changes what the region does. Each
# landed mutant runs twice, with the lint stub exiting 1 and then 0; its execution verdict is
# the first RED of the two (exec1/exec0), so a change after the arm is graded by the run that
# reaches it. swallow-or-true (`if ! python3 … || true; then`) is not in the list: it parses as
# `(! python3 …) || true`, so the step exits 1 whatever the lint says (a stalled bot, never a
# fabricated green; exec0 reports it as rc:1).
# T11_CONTROLS are safe rewrites of the arm, not bypasses: true-or (`if ! true || ! python3 …`)
# and and-brace (`true && { <arm> }`) still run the lint and stop on its exit 1. Both execution
# runs must be OK, so the harness is shown not to false-red on safe syntax; the text layer's
# verdict on them is printed and not graded.
T11_CONTROLS=" true-or and-brace "
T11_EXEC_KILLS=" drop-isolate subshell-or-true false-and-brace function-keyword heredoc quoted-noop own-step-if-false true-or-continuation paths-rebound shadow-before-arm shadow-above-add reset-between comment-only delete reorder swallow-inert-body args-single args-no-flag before-add wrap-if-false uncalled-function brace-comment step-if step-shell-sh env-cond-shadow-ci env-cond-shadow-gha re-add-after-arm commit-am "
T11_KINDS=(comment-only reorder delete swallow-or-true swallow-inert-body args-single args-no-flag drop-isolate before-add
  wrap-if-false uncalled-function true-or and-brace function-keyword brace-comment heredoc
  subshell-or-true false-and-brace quoted-noop own-step-if-false true-or-continuation paths-rebound
  shadow-before-arm shadow-above-add reset-between step-if step-shell-sh
  env-cond-shadow-ci env-cond-shadow-gha re-add-after-arm commit-am)
t11_mutate "${T11_KINDS[@]}"
T11_FILES=()
for t11_kind in "${T11_KINDS[@]}"; do
  if [[ -s "$T11_DIR/$t11_kind.yml" ]]; then T11_FILES+=("$T11_DIR/$t11_kind.yml"); else T11_FILES+=(""); fi
done
# One interpreter for every landed mutant's execution verdict (the per-row cost is the region run).
T11_LANDED=(); for f in "${T11_FILES[@]}"; do [[ -n "$f" ]] && T11_LANDED+=("$f"); done
T11_EXEC_OUT=(); T11_EXEC0_OUT=()
if (( ${#T11_LANDED[@]} > 0 )); then
  mapfile -t T11_EXEC_OUT < <(t11_exec 1 "${T11_LANDED[@]}")
  mapfile -t T11_EXEC0_OUT < <(t11_exec 0 "${T11_LANDED[@]}")
fi
t11_j=0
for t11_i in "${!T11_KINDS[@]}"; do
  t11_kind="${T11_KINDS[$t11_i]}"
  if [[ -z "${T11_FILES[$t11_i]}" ]]; then
    echo "  FAIL: (11b) mutant $t11_kind did not land"
    FAIL=$((FAIL + 1)); continue
  fi
  t11_e1="${T11_EXEC_OUT[$t11_j]:-MISSING}"; t11_e0="${T11_EXEC0_OUT[$t11_j]:-MISSING}"; t11_j=$((t11_j + 1))
  # Only a RED:<why> line counts as a kill; OK, or a MISSING verdict, never does.
  if [[ "$t11_e1" == RED:* ]]; then t11_ev="exec1 $t11_e1"; elif [[ "$t11_e0" == RED:* ]]; then t11_ev="exec0 $t11_e0"
  else t11_ev="not-red(exec1 $t11_e1, exec0 $t11_e0)"; fi
  t11_tv=$(t11_text "${T11_FILES[$t11_i]}")
  if [[ "$T11_CONTROLS" == *" $t11_kind "* ]]; then
    if [[ "$t11_e1" == OK && "$t11_e0" == OK ]]; then
      echo "  PASS: (11d) control $t11_kind runs OK in both execution runs (text $t11_tv, not graded)"
      PASS=$((PASS + 1))
    else
      echo "  FAIL: (11d) control $t11_kind is not OK in both execution runs (exec1 $t11_e1, exec0 $t11_e0)"
      FAIL=$((FAIL + 1))
    fi
  elif [[ "$T11_EXEC_KILLS" == *" $t11_kind "* && "$t11_ev" == not-red* ]]; then
    echo "  FAIL: (11b) mutant $t11_kind survived the execution layer ($t11_ev; text $t11_tv)"
    FAIL=$((FAIL + 1))
  elif [[ "$t11_tv" == RED:* || "$t11_ev" != not-red* ]]; then
    echo "  PASS: (11b) mutant $t11_kind is reported ($t11_ev; text $t11_tv)"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: (11b) mutant $t11_kind survived Test 11 ($t11_ev; text $t11_tv)"
    FAIL=$((FAIL + 1))
  fi
done
echo ""

# --- Test 12: the `guards-ruleset` member `cve-safe-status` is a full, enforcing scan (#12348) --
#
# The oracle lane skips the `test` sweep on KB-markdown-only diffs, so this ci.yml member
# is the gate that always runs (CTO ruling D1). Every check reads a real YAML parse (PyYAML,
# with a loader that refuses duplicate keys anywhere in the file, because PyYAML would
# otherwise keep the last one silently): exactly one step with this id in the whole file,
# inside the guards-ruleset job; its keys are EXACTLY id/if/name/run; its `if` is
# `${{ !cancelled() }}` and its `run` EQUALS `python3 -I scripts/lint-cve-safe-status.py`. It is
# the job's second step, and the first is exactly the SHA-pinned checkout (keys uses/with,
# `actions/checkout@<40-hex sha>`, `with` exactly fetch-depth 0 and persist-credentials false),
# so no step runs before it that could change its environment (CTO ruling X3). The job has no
# `container:` and no `services:`. Neither the job nor the workflow sets an `env:` key named
# LINT_CVE_SAFE_STATUS_*, GIT_*, PATH, BASH_ENV, ENV, PYTHON* or LD_*, or a `defaults.run` the
# step would inherit. The one exception is the checkout stall bound in the workflow `env:`, exact
# keys and values (#14911): the member's own git calls are local, so an HTTP limit cannot reach them.
# The job text has no sparse-checkout, and its aggregate has exactly one member line reading this
# step's conclusion and outcome.
#
# Residuals (CTO ruling Q-end; S0 above applies here too):
#   R12-1 The member is pinned as the first step after the SHA-pinned checkout. The runner
#         image, `runs-on` and the checkout action's own code are trusted, not checked.
#   R12-2 The env refusal is the named key list above. Other names are not refused, and `-I`
#         makes the interpreter ignore PYTHON* variables, user site-packages and the script
#         directory, but not a modified interpreter or stdlib on the image.
echo "Test 12: ci.yml guards-ruleset runs lint-cve-safe-status as an enforcing full scan (#12348)"
T12_DIR="$TMP/t12"; mkdir -p "$T12_DIR"
t12_py() {  # t12_py MODE SRC [KIND DST]: MODE=verdict prints OK|RED:<why>; MODE=mutate writes DST
  python3 - "$@" <<'T12PY'
import re, sys
import yaml
mode, src = sys.argv[1], sys.argv[2]
text = open(src, encoding="utf-8").read()
lines = text.split("\n")
RUN = "python3 -I scripts/lint-cve-safe-status.py"
IF = "${{ !cancelled() }}"
SEAM = re.compile(r"^(LINT_CVE_SAFE_STATUS_|GIT_|PYTHON|LD_)|^(PATH|BASH_ENV|ENV)$")
BOUND = {"GIT_HTTP_LOW_SPEED_LIMIT": "1000", "GIT_HTTP_LOW_SPEED_TIME": "60"}
CHECKOUT_USES = re.compile(r"actions/checkout@[0-9a-f]{40}")
CHECKOUT_WITH = {"fetch-depth": 0, "persist-credentials": False}
FAST = getattr(yaml, "CSafeLoader", yaml.SafeLoader)  # libyaml parser when present; same constructors
class StrictLoader(FAST):
    pass
def strict_mapping(loader, node, deep=False):
    out = {}
    for kn, vn in node.value:
        k = loader.construct_object(kn, deep=deep)
        if k in out:
            raise ValueError("duplicate-key:%s@%d" % (k, kn.start_mark.line + 1))
        out[k] = loader.construct_object(vn, deep=deep)
    return out
StrictLoader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, strict_mapping)
def job_bounds(ls):
    s = [i for i, l in enumerate(ls) if re.match(r"^  guards-ruleset:\s*$", l)]
    if len(s) != 1:
        return None
    e = next((i for i in range(s[0] + 1, len(ls)) if re.match(r"^  [A-Za-z0-9_-]+:\s*$", ls[i])), len(ls))
    return s[0], e
def step_bounds(ls, a, e):
    ids = [i for i in range(a, e) if re.match(r"^\s*- id: cve-safe-status\s*$", ls[i])]
    if len(ids) != 1:
        return None
    i = ids[0]
    ind = len(ls[i]) - len(ls[i].lstrip())
    j = i + 1
    while j < e and not (ls[j].strip() and (len(ls[j]) - len(ls[j].lstrip())) <= ind):
        j += 1
    return i, j
def verdict():
    try:
        doc = yaml.load(text, Loader=StrictLoader)
    except ValueError as e:
        return str(e)
    jobs = doc.get("jobs") or {}
    if "guards-ruleset" not in jobs:
        return "no-guards-ruleset-job"
    hits = [(name, s) for name, j in jobs.items() for s in (j.get("steps") or [])
            if isinstance(s, dict) and s.get("id") == "cve-safe-status"]
    if len(hits) != 1:
        return "step-count:%d" % len(hits)
    name, step = hits[0]
    if name != "guards-ruleset":
        return "step-outside-job"
    if sorted(step) != ["id", "if", "name", "run"]:
        return "step-keys:" + ",".join(sorted(step))
    if step["if"] != IF:
        return "if-not-uncancelled"
    if step["run"] != RUN:
        return "run-argv"
    job = jobs["guards-ruleset"]
    for key in ("container", "services"):
        if key in job:
            return "job-" + key
    steps = job.get("steps") or []
    at = next(k for k, s in enumerate(steps) if isinstance(s, dict) and s.get("id") == "cve-safe-status")
    if at != 1:
        return "member-is-step-%d-not-2" % (at + 1)
    co = steps[0]
    if not (isinstance(co, dict) and sorted(co) == ["uses", "with"]
            and CHECKOUT_USES.fullmatch(str(co["uses"])) and co["with"] == CHECKOUT_WITH):
        return "step-before-member-not-the-pinned-checkout"
    for where, holder in (("workflow", doc), ("job", job)):
        seams = [k for k, v in (holder.get("env") or {}).items()
                 if SEAM.match(str(k)) and not (where == "workflow" and (k, v) in BOUND.items())]
        if seams:
            return "%s-env-seam:%s" % (where, ",".join(seams))
        if "run" in (holder.get("defaults") or {}):
            return "%s-defaults-run" % where
    jb = job_bounds(lines)
    if jb is None:
        return "no-guards-ruleset-job-text"
    a, e = jb
    jt = [l for l in lines[a:e] if not l.lstrip().startswith("#")]
    if any("sparse-checkout" in l for l in jt):
        return "sparse-checkout"
    member = "member cve-safe-status '*' 'cve-safe-status' '${{ steps.cve-safe-status.conclusion }}' '${{ steps.cve-safe-status.outcome }}' || failed=1"
    if sum(1 for l in jt if l.strip() == member) != 1:
        return "aggregate-member"
    return None
if mode == "verdict":
    why = verdict()
    print("OK" if why is None else "RED:" + why)
    sys.exit(0)
kind, dst = sys.argv[3], sys.argv[4]
a, e = job_bounds(lines)
i, j = step_bounds(lines, a, e)
step = lines[i:j]
run_i = next(k for k in range(i, j) if lines[k].strip().startswith("run:"))
if_i = next(k for k in range(i, j) if lines[k].strip().startswith("if:"))
ind = lines[if_i].split("if:")[0]
out = list(lines)
if kind == "delete-step":
    out = lines[:i] + lines[j:]
elif kind == "run-paths":
    out[run_i] = lines[run_i] + " --paths knowledge-base/README.md"
elif kind == "run-help":
    out[run_i] = lines[run_i] + " --help"
elif kind == "run-or-true":
    out[run_i] = lines[run_i] + " || true"
elif kind == "if-pr-only":
    out[if_i] = lines[if_i].replace(IF, "${{ github.event_name == 'pull_request' }}")
elif kind in ("continue-on-error", "shell-override", "working-directory", "timeout-minutes", "duplicate-if"):
    extra = {"continue-on-error": "continue-on-error: true", "shell-override": "shell: true {0}",
             "working-directory": "working-directory: knowledge-base/project",
             "timeout-minutes": "timeout-minutes: 0", "duplicate-if": "if: ${{ false }}"}[kind]
    out = lines[:j] + [ind + extra] + lines[j:]
elif kind == "decoy-if-env":
    out = (lines[:if_i] + [ind + "if: ${{ false }}"] + lines[if_i + 1:j]
           + [ind + "env:", ind + "  T12_DECOY: |", ind + "    " + "if: " + IF] + lines[j:])
elif kind in ("job-env-seam", "job-env-path", "job-env-pythonpath"):
    k = next(k for k in range(a, e) if lines[k] == "    env:")
    extra = {"job-env-seam": 'LINT_CVE_SAFE_STATUS_MIN_FILES: "0"', "job-env-path": "PATH: /tmp/t12-bin:/usr/bin:/bin",
             "job-env-pythonpath": "PYTHONPATH: scripts/t12-fixture"}[kind]
    out = lines[:k + 1] + ["      " + extra] + lines[k + 1:]
elif kind == "job-container":
    k = next(k for k in range(a, e) if lines[k].startswith("    runs-on:"))
    out = lines[:k + 1] + ["    container: t12-fixture-image"] + lines[k + 1:]
elif kind == "drop-isolate":
    out[run_i] = lines[run_i].replace("python3 -I scripts/", "python3 scripts/")
elif kind.startswith(("workflow-env ", "job-env ")):  # "<where>-env KEY: VALUE" sets one key, replacing its line if present
    where, entry = kind.split(" ", 1)
    k = lines.index("env:") if where == "workflow-env" else next(k for k in range(a, e) if lines[k] == "    env:")
    pad = "  " if where == "workflow-env" else "      "
    old = pad + entry.split(":")[0] + ":"
    end = next(n for n in range(k + 1, len(lines)) if not lines[n].startswith(pad))  # the block ends here
    out = lines[:k + 1] + [pad + entry] + [l for l in lines[k + 1:end] if not l.startswith(old)] + lines[end:]
elif kind == "job-defaults-shell":
    k = next(k for k in range(a, e) if lines[k].startswith("    runs-on:"))
    out = lines[:k + 1] + ["    defaults:", "      run:", "        shell: true {0}"] + lines[k + 1:]
elif kind == "prior-step-inserted":
    # A step between the checkout and the member, here one that puts a directory first on PATH.
    dash = lines[i][:len(lines[i]) - len(lines[i].lstrip())]
    out = lines[:i] + [dash + "- name: t12 prior step", ind + "run: |",
                       ind + "  mkdir -p \"$RUNNER_TEMP/t12-bin\"",
                       ind + "  echo \"$RUNNER_TEMP/t12-bin\" >> \"$GITHUB_PATH\""] + lines[i:]
elif kind == "delete-member":
    out = [l for l in lines if not l.strip().startswith("member cve-safe-status ")]
elif kind == "sparse-checkout":
    out = lines[:i] + [lines[i].replace("- id: cve-safe-status", "- uses: actions/checkout@v4"), ind + "with: { sparse-checkout: scripts }"] + lines[i:]
elif kind == "move-out-of-job":
    # into the LAST job of the file (guards-ruleset is not last: guards-advisory follows it)
    rest = lines[:i] + lines[j:]
    while rest and not rest[-1].strip():
        rest.pop()
    out = rest + step + [""]
else:
    sys.exit("t12: unknown mutant " + kind)
res = "\n".join(out)
if res == text:
    sys.exit("t12: mutant %s did not change the file" % kind)
try:
    yaml.load(res, Loader=FAST)  # plain PyYAML: every mutant, the duplicate-key one included, must parse
except yaml.YAMLError as e:
    sys.exit("t12: mutant %s is not valid YAML: %s" % (kind, str(e).split(chr(10))[0]))
open(dst, "w", encoding="utf-8").write(res)
T12PY
}
assert_eq "OK" "$(t12_py verdict "$CI_YML")" "(12a) the live ci.yml guards-ruleset job runs lint-cve-safe-status as an uncancelled, enforcing, no-argument full scan with an aggregate member line"
for t12_kind in delete-step run-paths run-help run-or-true if-pr-only continue-on-error shell-override delete-member sparse-checkout move-out-of-job \
    decoy-if-env working-directory timeout-minutes duplicate-if job-env-seam job-defaults-shell \
    prior-step-inserted job-env-path job-env-pythonpath job-container drop-isolate; do
  if t12_py mutate "$CI_YML" "$t12_kind" "$T12_DIR/$t12_kind.yml"; then
    t12_v=$(t12_py verdict "$T12_DIR/$t12_kind.yml")
    if [[ "$t12_v" == RED:* ]]; then
      echo "  PASS: (12b) mutant $t12_kind is reported ($t12_v)"
      PASS=$((PASS + 1))
    else
      echo "  FAIL: (12b) mutant $t12_kind survived Test 12 (verdict $t12_v)"
      FAIL=$((FAIL + 1))
    fi
  else
    echo "  FAIL: (12b) mutant $t12_kind did not land"
    FAIL=$((FAIL + 1))
  fi
done
# 12c: the width of the stall-bound exception. Every entry is refused by name; one without a value loads as null.
while IFS= read -r t12_kind; do
  t12_v="did-not-land"
  t12_py mutate "$CI_YML" "$t12_kind" "$T12_DIR/12c.yml" && t12_v=$(t12_py verdict "$T12_DIR/12c.yml")
  t12_entry=${t12_kind#* }
  assert_eq "RED:${t12_kind%% *}-seam:${t12_entry%%:*}" "$t12_v" "(12c) $t12_kind"
done <<'T12C'
workflow-env GIT_DIR: /dev/null
workflow-env GIT_DIR:
workflow-env GIT_HTTP_PROXY: "1000"
workflow-env GIT_HTTP_LOW_SPEED_LIMIT: "2000"
workflow-env GIT_HTTP_LOW_SPEED_TIME: "0"
job-env PATH:
job-env GIT_HTTP_LOW_SPEED_TIME: "60"
T12C
echo ""

# Comparator for Test 13. Kept as a shell function so every fixture below can
# exercise the exact production comparison against copied files. The committed-file
# invocation below passes both input paths as visible python3 argv operands so
# scripts/test-all.sh's affected-test derive can mint the bounds-TSV edge.
cat > "$TMP/wallclock-required-bounds-parity.py" <<'PY'
import re
import sys
import unicodedata

req_path, bounds_path = sys.argv[1], sys.argv[2]
errors = []
ascii_ws = " \t\r\n\v\f"

def trim(value):
    return value.strip(ascii_ws)

def display(value):
    visible = "".join(
        " " if unicodedata.category(ch) in {"Cc", "Cf", "Zl", "Zp"} else ch
        for ch in value
    )
    # Comparator diagnostics are CI-log output. Break both runner command
    # introducers themselves: `::` is still parsed after leading whitespace is
    # trimmed, while legacy `##[` is parsed even mid-line.
    visible = re.sub(r":(?=:)", ": ", visible)
    visible = re.sub(r"#(?=#\[)", "# ", visible)
    return visible

def logical_lines(text):
    lines = text.split("\n")
    if lines and lines[-1] == "":
        lines.pop()
    return lines

def read_lines(path, label):
    try:
        with open(path, "rb") as handle:
            data = handle.read()
    except OSError as exc:
        errors.append("unreadable %s: %s" % (label, exc))
        return []
    if b"\0" in data:
        errors.append("NUL byte in %s — shell measurement keys cannot represent it" % label)
        return []
    if data and not data.endswith(b"\n"):
        errors.append("unterminated final line in %s" % label)
        return []
    try:
        text = data.decode("utf-8")
    except UnicodeDecodeError as exc:
        errors.append("undecodable %s: %s" % (label, exc))
        return []
    return logical_lines(text)

def parse_required(path):
    rows = []
    seen = set()
    for lineno, name in enumerate(read_lines(path, "normalized required-checks file"), 1):
        if not name:
            errors.append("malformed normalized required line %d: empty row" % lineno)
            continue
        if "\t" in name:
            errors.append("malformed normalized required line %d: tab in check name: %s" % (lineno, display(name)))
            continue
        if name.startswith("#") or name != trim(name):
            errors.append("unsupported normalized required line %d: check name cannot be represented in the bounds TSV (leading '#' or ASCII edge whitespace): %s" % (lineno, display(name)))
            continue
        if name in seen:
            errors.append("duplicate required-check row: %s" % display(name))
            continue
        seen.add(name)
        rows.append(name)
    if not rows:
        errors.append("empty required-check population")
    return rows

def parse_bounds(path):
    rows = []
    seen = set()
    number = re.compile(r"^[0-9]+$")
    margin_re = re.compile(r"^[0-9]+(\.[0-9]+)?$")
    for lineno, raw in enumerate(read_lines(path, "bounds TSV"), 1):
        probe = trim(raw)
        if not probe:
            continue
        fields = raw.split("\t")
        first = trim(fields[0])
        if first.startswith("#"):
            continue
        if len(fields) != 4:
            errors.append("malformed bounds line %d: exactly 4 columns required" % lineno)
            continue
        name, pr_bound, mq_bound, margin = fields
        name = trim(name)
        if not name:
            errors.append("malformed bounds line %d: empty check_name" % lineno)
            continue
        if name in seen:
            errors.append("duplicate bounds check_name: %s" % display(name))
            continue
        valid = True
        if not number.match(pr_bound) or not number.match(mq_bound) or not margin_re.match(margin):
            errors.append("malformed bounds line %d: unparsable number for %s" % (lineno, display(name)))
            valid = False
        elif pr_bound.strip("0") == "" or mq_bound.strip("0") == "":
            errors.append("malformed bounds line %d: bound must be > 0 for %s" % (lineno, display(name)))
            valid = False
        else:
            # Compare the margin to 2 as exact decimal input, not through
            # floating point: 1.99999999999999999999 is below 2 even though a
            # binary float rounds it upward. Since the grammar is nonnegative
            # decimal, the integer part alone decides the <2 predicate.
            margin_whole = margin.split(".", 1)[0].lstrip("0") or "0"
            if len(margin_whole) > 1 or margin_whole not in "01":
                errors.append("malformed bounds line %d: margin >= 2 for %s" % (lineno, display(name)))
                valid = False
        if valid:
            seen.add(name)
            rows.append(name)
    if not rows:
        errors.append("empty bounds population")
    return rows

required = parse_required(req_path)
bounds = parse_bounds(bounds_path)

for message in errors:
    print("PARITY_ERROR " + message)
if errors:
    sys.exit(1)

required_set = set(required)
bounds_set = set(bounds)
for name in sorted(required_set - bounds_set):
    print("PARITY_ERROR required-only: " + display(name))
for name in sorted(bounds_set - required_set):
    print("PARITY_ERROR bounds-only: " + display(name))
if required_set != bounds_set:
    sys.exit(1)
print("PARITY_OK required=%d bounds=%d" % (len(required_set), len(bounds_set)))
PY
PARITY_COMPARATOR="$TMP/wallclock-required-bounds-parity.py"
wallclock_required_bounds_parity() {
  local req_file="$1" bounds_file="$2" normalized
  normalized="$(mktemp "$TMP/parity-required.XXXXXX")" || return 2
  parse_required_population "$req_file" >"$normalized" || return 2
  python3 "$PARITY_COMPARATOR" "$normalized" "$bounds_file"
}

# --- Test 13: committed required-checks population == wallclock bounds ------
# The weekly wall-clock watch treats a required check without a bound row as a
# ratchet finding, but it runs only after merge. This block makes the same
# drift pre-merge and bidirectional: a stale bound row left behind by a removed
# required check is drift too. Fixture copies exercise the comparator; the
# committed files are the real green baseline.

echo "Test 13: required-checks population == wallclock bounds check_name population"
# Test 13 is the terminal block. Run it from the repo root so BOUNDS_FILE can
# remain the repo-relative operand the affected-test derivation resolves.
cd "$REPO_ROOT"
BOUNDS_FILE="scripts/required-check-wallclock-bounds.tsv"
assert_file_exists "$BOUNDS_FILE" "(13a) required-check-wallclock-bounds.tsv exists"

PARITY_OUT=""
assert_parity_red() {
  local msg="$1" req="$2" bnd="$3" out=""
  if out=$(wallclock_required_bounds_parity "$req" "$bnd" 2>&1); then
    echo "  FAIL: $msg — comparator unexpectedly exited green"
    echo "    output: '$(sanitize_log_text "$out")'"
    FAIL=$((FAIL + 1))
    PARITY_OUT=""
  else
    echo "  PASS: $msg"
    PASS=$((PASS + 1))
    PARITY_OUT="$out"
  fi
}

real_parity_out=""
REAL_REQUIRED_NORMALIZED="$TMP/required-population.normalized"
parse_required_population "$CONFIG_FILE" >"$REAL_REQUIRED_NORMALIZED"
if real_parity_out=$(python3 "$PARITY_COMPARATOR" "$REAL_REQUIRED_NORMALIZED" "$BOUNDS_FILE" 2>&1); then
  echo "  PASS: (13b) committed required-checks and wallclock-bounds populations are at parity"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (13b) committed required-checks/wallclock-bounds parity failed: $(sanitize_log_text "$real_parity_out")"
  FAIL=$((FAIL + 1))
fi
if [[ "$real_parity_out" =~ ^PARITY_OK\ required=([0-9]+)\ bounds=([0-9]+)$ ]] \
  && (( BASH_REMATCH[1] >= 10 && BASH_REMATCH[2] >= 10 )); then
  echo "  PASS: (13c) non-vacuous committed populations (${BASH_REMATCH[1]}/${BASH_REMATCH[2]} names)"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (13c) missing or suspiciously small parity populations: '$(sanitize_log_text "$real_parity_out")'"
  FAIL=$((FAIL + 1))
fi

# Compact fixture base. It deliberately exercises the parser's positive
# controls in the base files: interior spaces, inline `#`, CLA inclusion, and
# the established quote-as-syntax form (the logical check name is unquoted).
cat > "$TMP/wreq-base.txt" <<'EOF'
# fixture required population
alpha check
multi word #hash
cla-check
"quoted name"
zeta
EOF
cat > "$TMP/wbnd-base.tsv" <<'EOF'
# fixture bounds
alpha check	600	600	0.30
multi word #hash	600	600	0.30
cla-check	600	600	0.30
quoted name	600	600	0.30
zeta	600	600	0.30
EOF

positive_out=""
if positive_out=$(wallclock_required_bounds_parity "$TMP/wreq-base.txt" "$TMP/wbnd-base.tsv" 2>&1); then
  echo "  PASS: (13d) parser control fixture is green"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (13d) parser control fixture should be green: $positive_out"
  FAIL=$((FAIL + 1))
fi
assert_contains_sanitized "$positive_out" "PARITY_OK required=5 bounds=5" "(13e) positive-control count is exact, not vacuous"

# Reordering rows and adding blank/comment rows must not change set parity.
{
  printf '# leading comment\n\n'
  printf 'zeta\t600\t600\t0.30\n'
  printf '   # leading-whitespace comment\n'
  printf 'quoted name\t600\t600\t0.30\n'
  printf 'cla-check\t600\t600\t0.30\n'
  printf 'multi word #hash\t600\t600\t0.30\n'
  printf 'alpha check\t600\t600\t0.30\n\n'
} > "$TMP/wbnd-reordered.tsv"
reordered_out=""
if reordered_out=$(wallclock_required_bounds_parity "$TMP/wreq-base.txt" "$TMP/wbnd-reordered.tsv" 2>&1); then
  echo "  PASS: (13f) row order/comments/blank lines do not affect set parity"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (13f) reordered equivalent fixture should be green: $reordered_out"
  FAIL=$((FAIL + 1))
fi

{ cat "$TMP/wreq-base.txt"; printf 'z-unbound-required\n'; } > "$TMP/wreq-extra.txt"
assert_parity_red "(13g) required-only offender exits red" "$TMP/wreq-extra.txt" "$TMP/wbnd-base.tsv"
assert_contains_sanitized "$PARITY_OUT" "required-only: z-unbound-required" "(13h) required-only offender is named"

{ cat "$TMP/wbnd-base.tsv"; printf 'z-stale-bound\t600\t600\t0.30\n'; } > "$TMP/wbnd-extra.tsv"
assert_parity_red "(13i) bounds-only offender exits red" "$TMP/wreq-base.txt" "$TMP/wbnd-extra.tsv"
assert_contains_sanitized "$PARITY_OUT" "bounds-only: z-stale-bound" "(13j) bounds-only offender is named"

{ cat "$TMP/wreq-base.txt"; printf 'z-required-one\n'; } > "$TMP/wreq-two.txt"
{ cat "$TMP/wbnd-base.tsv"; printf 'z-bound-two\t600\t600\t0.30\n'; } > "$TMP/wbnd-two.tsv"
assert_parity_red "(13k) two-direction drift exits red" "$TMP/wreq-two.txt" "$TMP/wbnd-two.tsv"
assert_contains_sanitized "$PARITY_OUT" "required-only: z-required-one" "(13l) first simultaneous offender is reported"
assert_contains_sanitized "$PARITY_OUT" "bounds-only: z-bound-two" "(13m) second simultaneous offender is reported"

# Quote syntax: the simple surrounding-quote form in required-checks.txt is an
# operator spelling aid, not part of the logical check-run name. It must match
# the unquoted TSV key; a literally quoted TSV key remains drift.
printf '"quoted name"\n' > "$TMP/wreq-quoted.txt"
printf 'quoted name\t600\t600\t0.30\n' > "$TMP/wbnd-unquoted.tsv"
quote_out=""
if quote_out=$(wallclock_required_bounds_parity "$TMP/wreq-quoted.txt" "$TMP/wbnd-unquoted.tsv" 2>&1); then
  echo "  PASS: (13n) quoted required row matches its unquoted logical bounds key"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (13n) quote-as-syntax pairing should be green: $quote_out"
  FAIL=$((FAIL + 1))
fi
assert_contains_sanitized "$quote_out" "PARITY_OK required=1 bounds=1" "(13o) quote-as-syntax positive-control count is exact"
printf '"quoted name"\t600\t600\t0.30\n' > "$TMP/wbnd-quoted.tsv"
printf 'quoted name\n' > "$TMP/wreq-unquoted.txt"
assert_parity_red "(13p) literal quoted bounds key exits red" "$TMP/wreq-unquoted.txt" "$TMP/wbnd-quoted.tsv"

# Structural failures fail closed; none may be silently skipped as a matching row.
printf 'alpha check\t600\t600\n' > "$TMP/wbnd-arity.tsv"
assert_parity_red "(13q) malformed column count exits red" "$TMP/wreq-base.txt" "$TMP/wbnd-arity.tsv"
assert_contains_sanitized "$PARITY_OUT" "exactly 4 columns" "(13r) malformed column count is diagnosed"

printf 'alpha check\t600x\t600\t0.30\n' > "$TMP/wbnd-nonnumeric.tsv"
assert_parity_red "(13s) nonnumeric bound exits red" "$TMP/wreq-base.txt" "$TMP/wbnd-nonnumeric.tsv"
assert_contains_sanitized "$PARITY_OUT" "unparsable number" "(13t) nonnumeric bound is diagnosed"

printf 'alpha check\t0\t600\t0.30\n' > "$TMP/wbnd-zero.tsv"
assert_parity_red "(13u) nonpositive bound exits red" "$TMP/wreq-base.txt" "$TMP/wbnd-zero.tsv"
assert_contains_sanitized "$PARITY_OUT" "bound must be > 0" "(13v) nonpositive bound is diagnosed"

printf 'alpha check\t600\t600\t2\n' > "$TMP/wbnd-margin.tsv"
assert_parity_red "(13w) vacuous margin exits red" "$TMP/wreq-base.txt" "$TMP/wbnd-margin.tsv"
assert_contains_sanitized "$PARITY_OUT" "margin >= 2" "(13x) vacuous margin is diagnosed"

printf 'alpha check\t600\t600\t0.30\nalpha check\t700\t700\t0.30\n' > "$TMP/wbnd-dupe.tsv"
assert_parity_red "(13y) duplicate bounds key exits red" "$TMP/wreq-base.txt" "$TMP/wbnd-dupe.tsv"
assert_contains_sanitized "$PARITY_OUT" "duplicate bounds check_name: alpha check" "(13z) duplicate bounds key is named"

printf 'alpha check\nalpha check\n' > "$TMP/wreq-dupe.txt"
assert_parity_red "(13aa) duplicate required row exits red" "$TMP/wreq-dupe.txt" "$TMP/wbnd-base.tsv"
assert_contains_sanitized "$PARITY_OUT" "duplicate required-check row: alpha check" "(13ab) duplicate required row is named"

printf '# every row commented\n# alpha check\n' > "$TMP/wreq-empty.txt"
assert_parity_red "(13ac) empty required population exits red" "$TMP/wreq-empty.txt" "$TMP/wbnd-base.tsv"
assert_contains_sanitized "$PARITY_OUT" "empty required-check population" "(13ad) empty required population is diagnosed"

printf '# every row commented\n# alpha check\t600\t600\t0.30\n' > "$TMP/wbnd-empty.tsv"
assert_parity_red "(13ae) empty bounds population exits red" "$TMP/wreq-base.txt" "$TMP/wbnd-empty.tsv"
assert_contains_sanitized "$PARITY_OUT" "empty bounds population" "(13af) empty bounds population is diagnosed"

printf '\t600\t600\t0.30\n' > "$TMP/wbnd-empty-key.tsv"
assert_parity_red "(13ag) empty bounds key exits red" "$TMP/wreq-base.txt" "$TMP/wbnd-empty-key.tsv"
assert_contains_sanitized "$PARITY_OUT" "empty check_name" "(13ah) empty bounds key is diagnosed"

# A leading empty first column is structural data, not a comment leader, even
# when the second column starts with # after whole-line trimming.
printf '\t#junk\t600\t0.30\n' > "$TMP/wbnd-empty-comment-key.tsv"
assert_parity_red "(13aq) empty-key comment-shaped bounds row exits red" "$TMP/wreq-base.txt" "$TMP/wbnd-empty-comment-key.tsv"
assert_contains_sanitized "$PARITY_OUT" "empty check_name" "(13ar) empty-key comment-shaped row is diagnosed"

# Byte-constructed U+00A0 is not POSIX [[:space:]]. Wrapping on both sides is
# exact data and passes; wrapping on only one side must remain a mismatch.
python3 - "$TMP" <<'PY'
import sys
root = sys.argv[1]
name = chr(0xa0) + "alpha check" + chr(0xa0)
open(root + "/wreq-nbsp-both.txt", "w", encoding="utf-8").write(name + "\n")
open(root + "/wreq-nbsp-one.txt", "w", encoding="utf-8").write("alpha check\n")
open(root + "/wbnd-nbsp.tsv", "w", encoding="utf-8").write(name + "\t600\t600\t0.30\n")
PY
nbsp_name=$'\xc2\xa0alpha check\xc2\xa0'
nbsp_out=""
if nbsp_out=$(wallclock_required_bounds_parity "$TMP/wreq-nbsp-both.txt" "$TMP/wbnd-nbsp.tsv" 2>&1); then
  echo "  PASS: (13ai) U+00A0 wrapping present on both sides is exact data"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (13ai) U+00A0-wrapped parity should be green: $nbsp_out"
  FAIL=$((FAIL + 1))
fi
assert_parity_red "(13aj) U+00A0 wrapping on only one side exits red" "$TMP/wreq-nbsp-one.txt" "$TMP/wbnd-nbsp.tsv"
assert_contains_sanitized "$PARITY_OUT" "bounds-only: $nbsp_name" "(13ak) U+00A0-wrapped bounds offender is named exactly"

python3 - "$TMP/wreq-tabbed.txt" <<'PYFIX'
import sys
open(sys.argv[1], "w", encoding="utf-8").write("bad\t" + chr(0x2028) + "name\n")
PYFIX
assert_parity_red "(13al) tab-bearing required name exits red" "$TMP/wreq-tabbed.txt" "$TMP/wbnd-base.tsv"
assert_contains_sanitized "$PARITY_OUT" "tab in check name" "(13am) tab-bearing required name is diagnosed"
if [[ "$PARITY_OUT" == *$'\xe2\x80\xa8'* ]]; then
  echo "  FAIL: (13am2) raw U+2028 survived the tab-in-name diagnostic"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: (13am2) raw U+2028 is absent from the tab-in-name diagnostic"
  PASS=$((PASS + 1))
fi
assert_contains_sanitized "$PARITY_OUT" "bad  name" "(13am3) tab-bearing offender remains visibly sanitized"

python3 - "$TMP/wreq-nul.txt" <<'PYFIX'
import sys
open(sys.argv[1], "wb").write(b"ab\x00cd\n")
PYFIX
assert_parity_red "(13as) NUL-bearing required input exits red" "$TMP/wreq-nul.txt" "$TMP/wbnd-base.tsv"
assert_contains_sanitized "$PARITY_OUT" "required-checks population contains a NUL byte" "(13at) NUL-bearing required input is diagnosed"

printf 'alpha check' > "$TMP/wreq-unterminated.txt"
assert_parity_red "(13au) unterminated final required row exits red" "$TMP/wreq-unterminated.txt" "$TMP/wbnd-base.tsv"
assert_contains_sanitized "$PARITY_OUT" "unterminated final line" "(13av) unterminated final row is diagnosed"

python3 - "$TMP/wreq-invalid-comment.txt" <<'PYFIX'
import sys
open(sys.argv[1], "wb").write(b"# invalid bytes in a comment still invalidate the input\xff\nalpha check\n")
PYFIX
assert_parity_red "(13au2) invalid UTF-8 confined to a comment row exits red" "$TMP/wreq-invalid-comment.txt" "$TMP/wbnd-base.tsv"
assert_contains_sanitized "$PARITY_OUT" "not valid UTF-8" "(13au3) invalid UTF-8 in a comment row is diagnosed"

# The bounds side is byte input too. Its validator must apply the same NUL,
# UTF-8, and explicit-newline contract as the required population instead of
# relying on most truncations accidentally becoming arity/schema errors.
python3 - "$TMP/wbnd-invalid-comment.tsv" <<'PYFIX'
import sys
open(sys.argv[1], "wb").write(b"# invalid bytes in a comment still invalidate the input\xff\nalpha check\t600\t600\t0.30\n")
PYFIX
assert_parity_red "(13ca) invalid UTF-8 in a bounds comment row exits red" "$TMP/wreq-base.txt" "$TMP/wbnd-invalid-comment.tsv"
assert_contains_sanitized "$PARITY_OUT" "undecodable bounds TSV" "(13cb) invalid UTF-8 in a bounds comment row is diagnosed"

printf 'alpha check\t600\t600\t0.30' > "$TMP/wbnd-unterminated.tsv"
assert_parity_red "(13cc) unterminated final bounds row exits red" "$TMP/wreq-base.txt" "$TMP/wbnd-unterminated.tsv"
assert_contains_sanitized "$PARITY_OUT" "unterminated final line in bounds TSV" "(13cd) unterminated final bounds row is diagnosed"

# Required-row normalization is byte-oriented but not whitespace-preserving at
# ASCII edges: empty rows, whitespace-only rows, and ASCII edge padding are
# syntax. Pin that positive path explicitly; the Unicode-edge fixtures above
# prove the same trimming does not widen into Unicode whitespace.
printf '\n \t \n  alpha check  \n' > "$TMP/wreq-padded.txt"
printf 'alpha check\t600\t600\t0.30\n' > "$TMP/wbnd-one.tsv"
padded_out=""
if padded_out=$(wallclock_required_bounds_parity "$TMP/wreq-padded.txt" "$TMP/wbnd-one.tsv" 2>&1); then
  echo "  PASS: (13ce) ASCII padding and blank rows normalize before parity"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (13ce) padded logical row should be green: $padded_out"
  FAIL=$((FAIL + 1))
fi
assert_contains_sanitized "$padded_out" "PARITY_OK required=1 bounds=1" "(13cf) padded normalization positive-control count is exact"

# Only paired surrounding quotes are syntax. An unmatched leading quote remains
# measurement-key data on both sides and must not be silently stripped.
printf '"unmatched multi word\n' > "$TMP/wreq-unmatched-quote.txt"
printf '"unmatched multi word\t600\t600\t0.30\n' > "$TMP/wbnd-unmatched-quote.tsv"
unmatched_out=""
if unmatched_out=$(wallclock_required_bounds_parity "$TMP/wreq-unmatched-quote.txt" "$TMP/wbnd-unmatched-quote.tsv" 2>&1); then
  echo "  PASS: (13cg) unmatched leading quote remains exact key data"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (13cg) unmatched-quote exact pair should be green: $unmatched_out"
  FAIL=$((FAIL + 1))
fi
assert_contains_sanitized "$unmatched_out" "PARITY_OK required=1 bounds=1" "(13ch) unmatched-quote positive-control count is exact"

# Comparator diagnostics are CI-log output too: offender names must not carry
# line-separator, bidi, or terminal-control bytes into that log merely because
# the parity guard is doing its job and failing red.
python3 - "$TMP" <<'PY'
import sys
root = sys.argv[1]
name = "z" + chr(0x2028) + chr(0x1b) + "unbound"
open(root + "/wreq-hostile.txt", "w", encoding="utf-8").write("alpha check\n" + name + "\n")
PY
assert_parity_red "(13an) hostile required-only offender exits red" "$TMP/wreq-hostile.txt" "$TMP/wbnd-base.tsv"
hostile_raw=0
[[ "$PARITY_OUT" == *$'\xe2\x80\xa8'* ]] && hostile_raw=1
[[ "$PARITY_OUT" == *$'\x1b'* ]] && hostile_raw=1
if [[ "$hostile_raw" -eq 0 ]]; then
  echo "  PASS: (13ao) hostile separator/control bytes are absent from comparator output"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (13ao) raw hostile bytes survived comparator output"
  FAIL=$((FAIL + 1))
fi
assert_contains_sanitized "$PARITY_OUT" "required-only: z  unbound" "(13ap) sanitized hostile offender remains readable"

# Embedded carriage returns are key data, not record separators. The positive
# control proves an exact CR-bearing pair remains one row on each side; the
# negative control proves CR cannot forge separate `evil` / `realcheck` rows.
python3 - "$TMP" <<'PY'
import sys
root = sys.argv[1]
name = "evil" + chr(0x0d) + "realcheck"
open(root + "/wreq-cr.txt", "w", encoding="utf-8", newline="").write(name + "\n")
open(root + "/wbnd-cr-exact.tsv", "w", encoding="utf-8", newline="").write(name + "\t600\t600\t0.30\n")
open(root + "/wbnd-cr-split.tsv", "w", encoding="utf-8", newline="").write(
    "evil\t600\t600\t0.30\nrealcheck\t600\t600\t0.30\n"
)
PY
cr_exact_out=""
if cr_exact_out=$(wallclock_required_bounds_parity "$TMP/wreq-cr.txt" "$TMP/wbnd-cr-exact.tsv" 2>&1); then
  echo "  PASS: (13aw) exact CR-bearing key pair is green"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (13aw) exact CR-bearing key pair should be green: $cr_exact_out"
  FAIL=$((FAIL + 1))
fi
assert_contains_sanitized "$cr_exact_out" "PARITY_OK required=1 bounds=1" "(13ax) CR positive-control count is exact"
assert_parity_red "(13ay) CR cannot forge separate rows exits red" "$TMP/wreq-cr.txt" "$TMP/wbnd-cr-split.tsv"
assert_contains_sanitized "$PARITY_OUT" "required-only: evil realcheck" "(13az) CR-bearing offender remains one sanitized logical key"

# Field-specific schema mutations: MQ and margin validation are independent
# branches, not passengers on the PR-bound fixtures above.
printf 'alpha check\t600\tnonsense\t0.30\n' > "$TMP/wbnd-mq-nonnumeric.tsv"
assert_parity_red "(13ba) nonnumeric MQ bound exits red" "$TMP/wreq-base.txt" "$TMP/wbnd-mq-nonnumeric.tsv"
assert_contains_sanitized "$PARITY_OUT" "unparsable number" "(13bb) nonnumeric MQ bound is diagnosed"
printf 'alpha check\t600\t000\t0.30\n' > "$TMP/wbnd-mq-zero.tsv"
assert_parity_red "(13bc) zero MQ bound exits red" "$TMP/wreq-base.txt" "$TMP/wbnd-mq-zero.tsv"
assert_contains_sanitized "$PARITY_OUT" "bound must be > 0" "(13bd) zero MQ bound is diagnosed"
printf 'alpha check\t600\t600\tnonsense\n' > "$TMP/wbnd-margin-nonnumeric.tsv"
assert_parity_red "(13be) nonnumeric margin exits red" "$TMP/wreq-base.txt" "$TMP/wbnd-margin-nonnumeric.tsv"
assert_contains_sanitized "$PARITY_OUT" "unparsable number" "(13bf) nonnumeric margin is diagnosed"
python3 - "$TMP" <<'PY'
import sys
root = sys.argv[1]
lines = open(root + "/wbnd-base.tsv", encoding="utf-8").read().splitlines()
assert lines[1] == "alpha check\t600\t600\t0.30", lines[1]
lines[1] = "alpha check\t600\t600\t1.99999999999999999999"
open(root + "/wbnd-margin-high-precision.tsv", "w", encoding="utf-8").write("\n".join(lines) + "\n")
PY
high_precision_margin_out=""
if high_precision_margin_out=$(wallclock_required_bounds_parity "$TMP/wreq-base.txt" "$TMP/wbnd-margin-high-precision.tsv" 2>&1); then
  echo "  PASS: (13be2) high-precision margin just below 2 is exact decimal data"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (13be2) high-precision margin just below 2 should be green: $high_precision_margin_out"
  FAIL=$((FAIL + 1))
fi
assert_contains_sanitized "$high_precision_margin_out" "PARITY_OK required=5 bounds=5" "(13be3) high-precision margin positive-control count is exact"

# Oversized positive integers are lexical data. Python's integer-string digit
# cap must not turn schema validation into a traceback, and zeroness is a
# string property rather than a host-width conversion.
python3 - "$TMP" <<'PY'
import sys
root = sys.argv[1]
# Lexically positive but able to wrap to zero in a host-width conversion. Build
# the row directly after asserting the base row shape; a replacement that did
# not land would make this positive control vacuous.
huge = "1" + ("0" * 5000)
lines = open(root + "/wbnd-base.tsv", encoding="utf-8").read().splitlines()
assert lines[1] == "alpha check\t600\t600\t0.30", lines[1]
lines[1] = "alpha check\t" + huge + "\t600\t0.30"
open(root + "/wbnd-oversized.tsv", "w", encoding="utf-8").write("\n".join(lines) + "\n")
PY
oversized_out=""
if oversized_out=$(wallclock_required_bounds_parity "$TMP/wreq-base.txt" "$TMP/wbnd-oversized.tsv" 2>&1); then
  echo "  PASS: (13bg) oversized positive integer bound is green"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (13bg) oversized positive integer bound should be green: $oversized_out"
  FAIL=$((FAIL + 1))
fi
assert_contains_sanitized "$oversized_out" "PARITY_OK required=5 bounds=5" "(13bh) oversized positive-control count is exact"

python3 - "$TMP" <<'PY'
import sys
root = sys.argv[1]
huge = "1" + ("0" * 5000)
lines = open(root + "/wbnd-base.tsv", encoding="utf-8").read().splitlines()
assert lines[1] == "alpha check\t600\t600\t0.30", lines[1]
lines[1] = "alpha check\t600\t" + huge + "\t0.30"
open(root + "/wbnd-oversized-mq.tsv", "w", encoding="utf-8").write("\n".join(lines) + "\n")
PY
oversized_mq_out=""
if oversized_mq_out=$(wallclock_required_bounds_parity "$TMP/wreq-base.txt" "$TMP/wbnd-oversized-mq.tsv" 2>&1); then
  echo "  PASS: (13bh2) oversized positive integer MQ bound is green"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (13bh2) oversized positive integer MQ bound should be green: $oversized_mq_out"
  FAIL=$((FAIL + 1))
fi
assert_contains_sanitized "$oversized_mq_out" "PARITY_OK required=5 bounds=5" "(13bh3) oversized MQ positive-control count is exact"

# Comparator diagnostics are workflow-log output too. Modern and legacy runner
# command introducers inside offender names must be broken at the output
# boundary, including the legacy form the runner recognizes mid-line.
python3 - "$TMP" <<'PY'
import sys
root = sys.argv[1]
modern = "::error::forged"
legacy = "ordinary ##[error]forged suffix"
open(root + "/wreq-workflow-cmds.txt", "w", encoding="utf-8").write(
    "alpha check\n" + modern + "\n" + legacy + "\n"
)
PY
assert_parity_red "(13bm) workflow-command-shaped offenders exit red" "$TMP/wreq-workflow-cmds.txt" "$TMP/wbnd-base.tsv"
workflow_raw=0
[[ "$PARITY_OUT" == *"::"* ]] && workflow_raw=1
[[ "$PARITY_OUT" == *"##["* ]] && workflow_raw=1
if [[ "$workflow_raw" -eq 0 ]]; then
  echo "  PASS: (13bn) workflow-command introducers are absent from comparator output"
  PASS=$((PASS + 1))
else
  echo "  FAIL: (13bn) workflow-command introducers survived comparator output"
  FAIL=$((FAIL + 1))
fi
assert_contains_sanitized "$PARITY_OUT" "required-only: : :error: :forged" "(13bo) neutralized modern command text remains readable"
assert_contains_sanitized "$PARITY_OUT" "required-only: ordinary # #[error]forged suffix" "(13bp) neutralized legacy command text remains readable"

# The bounds-only drift branch has its own attacker-interpolating emission
# site. U+00A0 is not rewritten by display(), so this fixture uses U+2028:
# removing display() here must be visible as raw bytes in the diagnostic.
python3 - "$TMP" <<'PY'
import sys
root = sys.argv[1]
name = "z" + chr(0x2028) + "stale"
base = open(root + "/wbnd-base.tsv", encoding="utf-8").read()
open(root + "/wbnd-hostile-extra.tsv", "w", encoding="utf-8").write(base + name + "\t600\t600\t0.30\n")
PY
assert_parity_red "(13bp2) hostile bounds-only offender exits red" "$TMP/wreq-base.txt" "$TMP/wbnd-hostile-extra.tsv"
if [[ "$PARITY_OUT" == *$'\xe2\x80\xa8'* ]]; then
  echo "  FAIL: (13bp3) raw U+2028 survived the bounds-only diagnostic"
  FAIL=$((FAIL + 1))
else
  echo "  PASS: (13bp3) raw U+2028 is absent from the bounds-only diagnostic"
  PASS=$((PASS + 1))
fi
assert_contains_sanitized "$PARITY_OUT" "bounds-only: z stale" "(13bp4) sanitized bounds-only offender remains readable"

# Hostile-key validation coverage: every attacker-interpolating schema branch
# must sanitize at its own emission site, not merely inherit coverage from the
# required-only drift branch.
assert_parity_hostile() { # <id-prefix> <kind> <expected diagnostic>
  local id="$1" kind="$2" expected="$3"
  python3 - "$TMP" "$kind" <<'PY'
import sys
root, kind = sys.argv[1:3]
key = "bad" + chr(0x2028) + "key"
base_req = open(root + "/wreq-base.txt", encoding="utf-8").read()
base_bnd = open(root + "/wbnd-base.tsv", encoding="utf-8").read()
if kind == "required-duplicate":
    open(root + "/wreq-hostile-schema.txt", "w", encoding="utf-8").write(key + "\n" + key + "\n")
    open(root + "/wbnd-hostile-schema.tsv", "w", encoding="utf-8").write(base_bnd)
elif kind == "bounds-duplicate":
    rows = key + "\t600\t600\t0.30\n" + key + "\t700\t700\t0.30\n"
    open(root + "/wreq-hostile-schema.txt", "w", encoding="utf-8").write(base_req)
    open(root + "/wbnd-hostile-schema.tsv", "w", encoding="utf-8").write(rows)
elif kind in {"number", "zero", "margin"}:
    row = {
        "number": key + "\tnonsense\t600\t0.30\n",
        "zero": key + "\t0\t600\t0.30\n",
        "margin": key + "\t600\t600\t2\n",
    }[kind]
    open(root + "/wreq-hostile-schema.txt", "w", encoding="utf-8").write(base_req)
    open(root + "/wbnd-hostile-schema.tsv", "w", encoding="utf-8").write(row)
elif kind == "unsupported-edge":
    open(root + "/wreq-hostile-schema.txt", "w", encoding="utf-8").write('" bad' + chr(0x2028) + 'key "\n')
    open(root + "/wbnd-hostile-schema.tsv", "w", encoding="utf-8").write(base_bnd)
elif kind == "unsupported-hash":
    open(root + "/wreq-hostile-schema.txt", "w", encoding="utf-8").write('"#bad' + chr(0x2028) + 'key"\n')
    open(root + "/wbnd-hostile-schema.tsv", "w", encoding="utf-8").write(base_bnd)
else:
    raise SystemExit(2)
PY
  assert_parity_red "($id-1) hostile $kind schema validation exits red" "$TMP/wreq-hostile-schema.txt" "$TMP/wbnd-hostile-schema.tsv"
  if [[ "$PARITY_OUT" == *$'\xe2\x80\xa8'* ]]; then
    echo "  FAIL: ($id-2) raw U+2028 survived the hostile $kind diagnostic"
    FAIL=$((FAIL + 1))
  else
    echo "  PASS: ($id-2) raw U+2028 is absent from the hostile $kind diagnostic"
    PASS=$((PASS + 1))
  fi
  assert_contains_sanitized "$PARITY_OUT" "$expected" "($id-3) hostile $kind diagnostic keeps its schema prefix"
  assert_contains_sanitized "$PARITY_OUT" "bad key" "($id-4) hostile $kind offender remains visibly sanitized"
}
assert_parity_hostile 13bq required-duplicate "duplicate required-check row"
assert_parity_hostile 13br bounds-duplicate "duplicate bounds check_name"
assert_parity_hostile 13bs number "unparsable number"
assert_parity_hostile 13bt zero "bound must be > 0"
assert_parity_hostile 13bu margin "margin >= 2"
assert_parity_hostile 13bv unsupported-edge "cannot be represented in the bounds TSV"
assert_parity_hostile 13bw unsupported-hash "cannot be represented in the bounds TSV"

# Names that the logical required parser can represent but the bounds grammar
# cannot must fail with a dedicated schema diagnostic, not as perpetual drift.
# The leading-# and ASCII-edge-whitespace disjuncts are independent arms, so
# they are split rather than allowed to mask one another in one fixture.
printf '"#hash-leading"\n' > "$TMP/wreq-unsupported-hash.txt"
assert_parity_red "(13bi) hash-leading logical name exits red" "$TMP/wreq-unsupported-hash.txt" "$TMP/wbnd-base.tsv"
assert_contains_sanitized "$PARITY_OUT" "cannot be represented in the bounds TSV" "(13bj) hash-leading logical name is diagnosed"
assert_contains_sanitized "$PARITY_OUT" "#hash-leading" "(13bj2) hash-leading offender is named"
printf '" edge spaced "\n' > "$TMP/wreq-unsupported-edge.txt"
assert_parity_red "(13bj3) edge-whitespace logical name exits red" "$TMP/wreq-unsupported-edge.txt" "$TMP/wbnd-base.tsv"
assert_contains_sanitized "$PARITY_OUT" "cannot be represented in the bounds TSV" "(13bj4) edge-whitespace logical name is diagnosed"
assert_contains_sanitized "$PARITY_OUT" " edge spaced " "(13bj5) edge-whitespace offender is named"

python3 - "$TMP/wbnd-nul.tsv" <<'PYFIX'
import sys
open(sys.argv[1], "wb").write(b"bad\x00key\t600\t600\t0.30\n")
PYFIX
assert_parity_red "(13bk) NUL-bearing bounds input exits red" "$TMP/wreq-base.txt" "$TMP/wbnd-nul.tsv"
assert_contains_sanitized "$PARITY_OUT" "NUL byte in bounds TSV" "(13bl) NUL-bearing bounds input is diagnosed"

echo ""

print_results 312
