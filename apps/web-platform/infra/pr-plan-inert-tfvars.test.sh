#!/usr/bin/env bash
# Guard 1 of #13461: the inert PR-plan fixture apps/web-platform/infra/tests/pr-plan-inert.tfvars is consumed ONLY by the
# pull_request `plan` job of .github/workflows/infra-validation.yml, only for the apps/web-platform/infra root, is tracked,
# and is shape-valid for every server.tf precondition that reads it; that workflow never spells a deploy-channel stem.
#
# PROPERTY. The fixture holds low-entropy placeholders for the root's no-default deploy-channel variables. If an apply ever
# read it, the placeholder webhook secret would be pushed to the hosts. So the closed sets below are over the WHOLE tracked
# tree, not over the files that consume it today.
#
# ROWS (plan Phase 5 step 4; every check is a function of its INPUT FILES, so the mutation rows feed it temporary copies):
#   1  the fixture is tracked and not ignored; the .gitignore carries the exact negation; the auto-loading siblings
#      (tests/x.auto.tfvars, tests/terraform.tfvars, terraform.tfvars) stay ignored; no tracked *.tfvars* file under the root
#      is one the rules ignore (a force-added copy).
#   2  the fixture assigns exactly four names, each declared in variables.tf, equal to the census stems (lower-cased) plus the
#      declared `_next` partner. Terraform only WARNS on an undeclared var-file name, so this is the only typo defence.
#   3  the webhook value matches the regex read from the ONE server.tf line `webhook_hmac_shape_ok =` (never file-wide: the
#      `_next` line carries the same regex), and a 31-character copy does not (also catches an empty extraction).
#   4  exactly three non-empty values, each containing `placeholder`, each with Shannon entropy below 3.0 bits/char.
#   5  the plan step carries the root-keyed fail-closed form as the LAST VAR_ARGS element, after the ssh_key_path
#      conditional and before `set +e`; the plan job `if:` opens with the pull_request conjunct and holds no `||`; the raw
#      count of the fixture path in the workflow equals its count inside that `run:` (YAML parsed with PyYAML).
#   6  closed sets over `git ls-files` (knowledge-base/ excluded): (a) the files naming the fixture path are exactly this
#      suite, the workflow and the root .gitignore (plus the fixture itself, optional); (b) every `-var-file` line is the
#      workflow's single plan-step line, this suite, or the fixture; (c) the tracked *.tfvars* under the root are exactly
#      the fixture. FLOOR: the walk saw exactly `git ls-files | wc -l` files (derived, never typed).
#   7  every stem of the `@stems` record in tests/scripts/trio-baseline.tsv occurs 0 times in the workflow, comments
#      included, case-insensitive substring. FLOOR: at least 3 stems parsed.
#
# DEVIATION FROM THE PLAN TEXT (row 6b), measured at HEAD 5a098321d0: four tracked TEST-CLASS files already spell
# `-var-file` (two `.test.sh` suites and two files under tests/scripts/, as prose or as scanner fixtures). Row 6b therefore
# skips files in the census-exempt test class, read at runtime from the `@exempt` record of trio-baseline.tsv (never under
# .github/, as the census rules). Disclosed residual: a `-var-file` with a glob or variable operand inside a test-class
# file is not caught by 6b; a test-class file that NAMES the fixture path is still caught by 6a.
# Other disclosed residuals: a comment-only alias spelling in the workflow is not scanned by row 7 (the census matches
# aliases in code lines); a local `--affected` run of a workflow-only diff does not select this suite (CI's
# pull_request.paths does).
#
# MUTATION MATRIX (Guard 1). Each mutant is a temporary copy fed to the same row functions; each must change from
# "no violation" to the named row(s), and each must LAND (differ from its source):
#   M1 second -var-file consumer of the fixture in apply-web-platform-infra.yml   -> 6a, 6b
#   M2 a glob -var-file in scripts/inngest-key-rotate.sh                           -> 6b
#   M3 a tracked tests/pr-plan-inert.auto.tfvars copy                              -> 6c, 1 (tracked-but-ignored)
#   M4 the plan step reverted to the silent `[[ -f ]]` form                       -> 5
#   M5 the plan job `if:` widened with `||` to push                                -> 5
#   M6 the webhook value shortened to 31 characters                                -> 3
#   M7 a `TF_VAR_<stem>` comment line in the workflow                              -> 7
#   M8 a fifth assignment / a misspelled `_next` name in the fixture               -> 2
#   M9 the .gitignore negation line deleted                                        -> 1
#   M10 a tracked-file walk that returns zero files                                -> walk floor
# Harness: (a) an empty `@stems` record trips the 3-stem floor; (b) a different 64-character [A-Za-z0-9] placeholder webhook
# value PASSES rows 2-4 (a non-canonical input the rows must accept).
#
# This suite holds no credential read shape and spells no stem: stems are read from trio-baseline.tsv at runtime. It is
# registered by presence (ADR-252); it has no run_suite line and no AFFECTED_* block (F7).
#
# ANTI-VACUITY. `cases` moves at every assertion call site; the floor, passes+fails==cases and the verdict are reported by
# printf + exit, never through pass()/fail().
set -uo pipefail

export TMPDIR="${TMPDIR:-/var/tmp}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_TOP="$(cd "$SCRIPT_DIR/../../.." && pwd)"
cd "$REPO_TOP" || { printf '[FATAL] cannot enter %s\n' "$REPO_TOP" >&2; exit 2; }

ROOT_REL='apps/web-platform/infra'
FIXTURE_REL="$ROOT_REL/tests/pr-plan-inert.tfvars"
SUITE_REL="$ROOT_REL/pr-plan-inert-tfvars.test.sh"
GI_REL="$ROOT_REL/.gitignore"
WF_REL='.github/workflows/infra-validation.yml'
TSV_REL='tests/scripts/trio-baseline.tsv'
VARS_REL="$ROOT_REL/variables.tf"
SERVER_REL="$ROOT_REL/server.tf"
NEG_LINE='!tests/pr-plan-inert.tfvars'

cases=0
passes=0
fails=0
pass() { passes=$((passes + 1)); printf '  PASS: %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL: %s\n' "$1" >&2; }

pass "instrument self-test (pass)"
fail "instrument self-test (fail) - EXPECTED, subtracted below"
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then
  printf '[FATAL] INSTRUMENT BROKEN: self-test left passes=%d fails=%d, expected 1/1.\n' "$passes" "$fails" >&2
  exit 2
fi
passes=0
fails=0

eq() { # <name> <actual> <expected>
  cases=$((cases + 1))
  if [[ "$2" == "$3" ]]; then pass "$1"; else fail "$1 (got [$2], want [$3])"; fi
}
has() { # <name> <haystack> <needle>: the needle line-prefix occurs in the haystack
  cases=$((cases + 1))
  if [[ $'\n'"$2" == *$'\n'"$3"* ]]; then pass "$1"; else fail "$1 (no [$3] in [$2])"; fi
}
ST_P="$passes"; ST_F="$fails"; ST_C="$cases"
{
  eq "selftest eq (must fail)" "a" "b"
  has "selftest has (must fail)" "x1" "y"
  eq "selftest eq (must pass)" "a" "a"
  has "selftest has (must pass)" $'q\nx1' "x"
} > /dev/null 2>&1
if [[ "$fails" -ne $((ST_F + 2)) || "$passes" -ne $((ST_P + 2)) || "$cases" -ne $((ST_C + 4)) ]]; then
  printf '[FATAL] INSTRUMENT BROKEN: eq/has self-test left passes=%d fails=%d cases=%d, expected +2/+2/+4.\n' "$passes" "$fails" "$cases" >&2
  exit 2
fi
passes="$ST_P"; fails="$ST_F"; cases="$ST_C"

command -v python3 > /dev/null 2>&1 || { printf '[FATAL] python3 is required\n' >&2; exit 2; }
python3 -c 'import yaml' > /dev/null 2>&1 || { printf '[FATAL] PyYAML is required\n' >&2; exit 2; }
for f in "$WF_REL" "$GI_REL" "$TSV_REL" "$VARS_REL" "$SERVER_REL"; do
  [[ -f "$f" ]] || { printf 'pr-plan-inert-tfvars: FAIL (input %s is missing)\n' "$f" >&2; exit 1; }
done
# A missing fixture is a hard FAIL, never a skip.
[[ -f "$FIXTURE_REL" ]] || { printf 'pr-plan-inert-tfvars: FAIL (the fixture %s is missing)\n' "$FIXTURE_REL" >&2; exit 1; }

# Canonical assert_fixture_dir - byte-identical copy (fixture-scan.py requires the verbatim body).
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

WORK="$(mktemp -d "${TMPDIR}/pr-plan-inert-tfvars.XXXXXXXX")" || { echo "FATAL: mktemp failed" >&2; exit 2; }
assert_fixture_dir "$WORK"
cleanup() { [[ -n "${WORK:-}" && -d "$WORK" ]] && rm -rf -- "$WORK"; return 0; }
trap cleanup EXIT

# ---------------------------------------------------------------------------------------------------------------------
# Single sources read at runtime
# ---------------------------------------------------------------------------------------------------------------------

read_stems() { # <tsv> -> stems, one per line, from the single ^@stems record
  awk '$1 == "@stems" { n++; s = $2 } END { if (n == 1 && s != "") { k = split(s, a, ","); for (i = 1; i <= k; i++) if (a[i] != "") print a[i] } }' "$1"
}
stem_floor() { # <stems-file> -> violation line when fewer than 3 stems were parsed
  local n
  n="$(grep -c . "$1")" || true
  if [[ "${n:-0}" -lt 3 ]]; then printf '7 floor: only %s stems parsed (want >= 3)\n' "${n:-0}"; fi
}
read_exempt() { # <tsv> -> "dirs<TAB>suffixes" from the single ^@exempt record (dirs ',' list; suffix globs ',' list)
  awk '$1 == "@exempt" { n++; s = $2 } END { if (n == 1) { split(s, a, ";"); printf "%s\t%s\n", a[1], a[2] } }' "$1"
}

TSV_STEMS="$WORK/stems.txt"
read_stems "$TSV_REL" > "$TSV_STEMS"
EXEMPT="$(read_exempt "$TSV_REL")"
EXEMPT_DIRS="${EXEMPT%%$'\t'*}"
EXEMPT_SUFFIXES="${EXEMPT#*$'\t'}"

is_test_class() { # <path>: the census-exempt structural test class; never anything under .github/
  local p="$1" d g base
  [[ "$p" == .github/* ]] && return 1
  base="${p##*/}"
  local IFS=','
  for d in $EXEMPT_DIRS; do
    [[ -n "$d" ]] || continue
    [[ "/$p" == */"$d"/* ]] && return 0
  done
  for g in $EXEMPT_SUFFIXES; do
    [[ -n "$g" ]] || continue
    # shellcheck disable=SC2053  # the right-hand side is a glob read from @exempt (e.g. .test.*), matched on purpose
    [[ "$base" == *$g ]] && return 0
  done
  return 1
}

# ---------------------------------------------------------------------------------------------------------------------
# Fixture parsing (rows 2-4)
# ---------------------------------------------------------------------------------------------------------------------

fixture_pairs() { # <fixture> -> "name<TAB>value" per assignment; "!unparsed<TAB>lineno" for any other code line
  local line n=0 re='^[[:space:]]*([a-z_][a-z0-9_]*)[[:space:]]*=[[:space:]]*"([^"]*)"[[:space:]]*$'
  while IFS= read -r line || [[ -n "$line" ]]; do
    n=$((n + 1))
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    if [[ "$line" =~ $re ]]; then
      printf '%s\t%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
    else
      printf '!unparsed\t%s\n' "$n"
    fi
  done < "$1"
}
fixture_value() { # <fixture> <name> -> its value (empty when absent)
  fixture_pairs "$1" | awk -F'\t' -v n="$2" '$1 == n { print $2; exit }'
}
fixture_set() { # <in> <out> <name> <new-value>: rewrite one assignment's value into a copy
  awk -v n="$3" -v v="$4" '
    { if (match($0, "^[[:space:]]*" n "[[:space:]]*=")) { print substr($0, 1, RLENGTH) " \"" v "\""; next } print }' "$1" > "$2"
}
entropy() { # <string> -> Shannon entropy in bits/char, 3 decimals
  awk -v s="$1" 'BEGIN { n = length(s); if (n == 0) { printf "0.000\n"; exit }
    for (i = 1; i <= n; i++) c[substr(s, i, 1)]++
    h = 0; for (k in c) { p = c[k] / n; h -= p * log(p) / log(2) } printf "%.3f\n", h }'
}

# Shape regex and the variable it guards: from the ONE `webhook_hmac_shape_ok =` line of a server.tf.
shape_line() { # <server.tf> -> the anchor lines (expect exactly one)
  grep -E '^[[:space:]]*webhook_hmac_shape_ok[[:space:]]*=' "$1" || true
}

r2() { # <fixture> <variables.tf> <stems-file>
  local fx="$1" vars="$2" stems="$3" pairs names n s lc expected
  pairs="$(fixture_pairs "$fx")"
  if [[ "$pairs" == *'!unparsed'* ]]; then printf '2 unparsed: a code line that is not one "name = \\"value\\"" assignment\n'; fi
  names="$(printf '%s\n' "$pairs" | awk -F'\t' '$1 != "" && $1 != "!unparsed" { print $1 }' | sort)"
  n="$(printf '%s\n' "$names" | grep -c .)" || true
  if [[ "$n" -ne 4 ]]; then printf '2 count: %s assignments (want 4)\n' "$n"; fi
  if [[ -n "$(printf '%s\n' "$names" | uniq -d)" ]]; then printf '2 duplicate assignment\n'; fi
  while IFS= read -r s; do
    [[ -n "$s" ]] || continue
    if ! grep -qE "^variable \"${s}\"[[:space:]]*\\{" "$vars"; then printf '2 undeclared: %s\n' "$s"; fi
  done <<< "$names"
  expected="$(
    while IFS= read -r s; do
      [[ -n "$s" ]] || continue
      lc="$(printf '%s' "$s" | tr '[:upper:]' '[:lower:]')"
      printf '%s\n' "$lc"
      if grep -qE "^variable \"${lc}_next\"[[:space:]]*\\{" "$vars"; then printf '%s_next\n' "$lc"; fi
    done < "$stems" | sort)"
  if [[ "$names" != "$expected" ]]; then printf '2 set: the assigned names are not the stems plus the declared _next partner\n'; fi
}

r3() { # <fixture> <server.tf>
  local fx="$1" srv="$2" anchor n re var v short
  anchor="$(shape_line "$srv")"
  n="$(printf '%s\n' "$anchor" | grep -c .)" || true
  if [[ "$n" -ne 1 ]]; then printf '3 anchor: %s webhook_hmac_shape_ok lines (want 1)\n' "$n"; return 0; fi
  re="$(printf '%s\n' "$anchor" | sed -nE 's/.*regex\("([^"]*)".*/\1/p')"
  re="${re//\\\\/\\}"
  var="$(printf '%s\n' "$anchor" | sed -nE 's/.*var\.([a-z0-9_]+).*/\1/p')"
  if [[ -z "$re" || -z "$var" ]]; then printf '3 extraction: empty regex or variable from the anchor line\n'; return 0; fi
  v="$(fixture_value "$fx" "$var")"
  if ! [[ "$v" =~ $re ]]; then printf '3 value: the webhook value (%d chars) fails the server.tf shape regex\n' "${#v}"; fi
  short="${v:0:31}"
  if [[ "$short" =~ $re ]]; then printf '3 short: a 31-character copy passes the extracted regex (weak or empty regex)\n'; fi
}

r4() { # <fixture>
  local fx="$1" vals n v h
  vals="$(fixture_pairs "$fx" | awk -F'\t' '$1 != "!unparsed" && $2 != "" { print $2 }')"
  n="$(printf '%s\n' "$vals" | grep -c .)" || true
  if [[ "$n" -ne 3 ]]; then printf '4 count: %s non-empty values (want 3)\n' "$n"; fi
  while IFS= read -r v; do
    [[ -n "$v" ]] || continue
    if [[ "$v" != *placeholder* ]]; then printf '4 marker: a non-empty value without the placeholder marker\n'; fi
    h="$(entropy "$v")"
    if ! awk -v h="$h" 'BEGIN { exit !(h < 3.0) }'; then printf '4 entropy: %s bits/char (want < 3.0)\n' "$h"; fi
  done <<< "$vals"
}

# ---------------------------------------------------------------------------------------------------------------------
# Row 5: the plan step, read from the PARSED workflow
# ---------------------------------------------------------------------------------------------------------------------

r5() { # <workflow>
  python3 - "$1" <<'PY'
import sys, yaml
path = sys.argv[1]
fixture = "tests/pr-plan-inert" + ".tfvars"
raw = open(path, encoding="utf-8").read()
try:
    doc = yaml.safe_load(raw)
    job = doc["jobs"]["plan"]
    steps = [s for s in job["steps"] if isinstance(s, dict) and s.get("name") == "Terraform plan"]
except Exception as exc:  # noqa: BLE001 - any parse/shape failure is the violation
    print("5 parse: %s" % type(exc).__name__)
    sys.exit(0)
if len(steps) != 1:
    print("5 step: %d 'Terraform plan' steps in the plan job (want 1)" % len(steps))
    sys.exit(0)
cond = str(job.get("if", ""))
first = cond.split("\n", 1)[0].strip()
if first != "github.event_name == 'pull_request' &&":
    print("5 if-first-line: [%s]" % first)
if "||" in cond:
    print("5 if-or: the plan job if: holds ||")
run = str(steps[0].get("run", ""))
lines = [l.strip() for l in run.split("\n")]
block = [
    'if [[ "$PWD" == */apps/web-platform/infra ]]; then',
    "if [[ ! -f " + fixture + " ]]; then",
    'echo "::error::pr-plan-inert fixture missing (#13461)"',
    "exit 1",
    "fi",
    "VAR_ARGS+=(-var-file=" + fixture + ")",
    "fi",
]
at = [i for i in range(len(lines)) if lines[i:i + len(block)] == block]
if len(at) != 1:
    print("5 block: the root-keyed fail-closed form occurs %d times in the run: (want 1)" % len(at))
else:
    i = at[0]
    end = i + len(block)
    ssh = [k for k, l in enumerate(lines) if l.startswith('VAR_ARGS+=(-var="ssh_key_path=')]
    sete = [k for k, l in enumerate(lines) if l == "set +e"]
    if not ssh or max(ssh) > i:
        print("5 order: the form is not after the ssh_key_path conditional")
    if not sete or min(sete) < end:
        print("5 order: the form is not before set +e")
    if any(l.startswith("VAR_ARGS+=") or l.startswith("VAR_ARGS=") for l in lines[end:]):
        print("5 last: a VAR_ARGS element is added after the form")
if raw.count(fixture) != run.count(fixture):
    print("5 count: the fixture path occurs %d times in the file, %d inside the plan step run:" % (raw.count(fixture), run.count(fixture)))
PY
}

# ---------------------------------------------------------------------------------------------------------------------
# Row 6 + walk floor: closed sets over the tracked tree
# ---------------------------------------------------------------------------------------------------------------------

# walk <listing> <override-dir> [<cached-hits> <cached-listing>] -> hits on stdout, "path:lineno:text" for the two
# closed-set needles; the number of files handed to grep is written to $WORK/walk.count. Every listed path is read from the
# override dir when a copy sits there, else from the checkout. A mutant walk may pass the real walk's hits as a cache: the
# checkout files it did not override are then taken from the cache instead of re-reading ~24k files (only when the cached
# listing covers every one of them; row "M1 cached == full" proves the two agree).
walk() {
  local listing="$1" ovr="$2" cache_hits="${3:-}" cache_listing="${4:-}"
  local ovr_list="$WORK/walk.ovr" ovr_sel="$WORK/walk.sel" base_list="$WORK/walk.base" nb no
  if [[ -n "$ovr" && -d "$ovr" ]]; then
    (cd "$ovr" && find . -type f | sed 's|^\./||') > "$ovr_list"
  else
    : > "$ovr_list"
  fi
  if [[ -s "$ovr_list" ]]; then
    grep -vxF -f "$ovr_list" "$listing" > "$base_list" || true
    grep -xF -f "$ovr_list" "$listing" > "$ovr_sel" || true
    (cd "$ovr" && tr '\n' '\0' < "$ovr_sel" | xargs -0 -r grep -H -n -I -s -E -e 'pr-plan-inert\.tfvars' -e '-var-file' --) || true
  else
    cp "$listing" "$base_list"
    : > "$ovr_sel"
  fi
  if [[ -n "$cache_hits" && -f "$cache_hits" && -f "$cache_listing" \
        && -z "$(comm -23 <(sort -u "$base_list") <(sort -u "$cache_listing"))" ]]; then
    awk -F: 'NR == FNR { keep[$0] = 1; next } ($1 in keep)' "$base_list" "$cache_hits"
  else
    (tr '\n' '\0' < "$base_list" | xargs -0 -r grep -H -n -I -s -E -e 'pr-plan-inert\.tfvars' -e '-var-file' --) || true
  fi
  nb="$(grep -c . "$base_list")" || true
  no="$(grep -c . "$ovr_sel")" || true
  printf '%s\n' "$(( ${nb:-0} + ${no:-0} ))" > "$WORK/walk.count"
}

walk_floor() { # <walked> <expected>
  if [[ "$1" -ne "$2" ]]; then printf 'floor: the walk saw %s tracked files, git ls-files lists %s\n' "$1" "$2"; fi
}

r6() { # <hits> <listing>
  local hits="$1" listing="$2" f p rest text want n
  local -A seen=()
  # (a) the files naming the fixture path, outside knowledge-base/
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    seen["$f"]=1
    case "$f" in
      "$FIXTURE_REL"|"$SUITE_REL"|"$WF_REL"|"$GI_REL") : ;;
      *) printf '6a extra: %s names the fixture path\n' "$f" ;;
    esac
  done < <(grep -F 'pr-plan-inert.tfvars' "$hits" | cut -d: -f1 | grep -v '^knowledge-base/' | sort -u)
  for want in "$SUITE_REL" "$WF_REL" "$GI_REL"; do
    [[ -n "${seen[$want]:-}" ]] || printf '6a missing: %s does not name the fixture path\n' "$want"
  done
  # (b) every -var-file line
  n=0
  while IFS= read -r p; do
    [[ -n "$p" ]] || continue
    f="${p%%:*}"; rest="${p#*:}"; text="${rest#*:}"
    case "$f" in
      knowledge-base/*|"$SUITE_REL"|"$FIXTURE_REL") continue ;;
      "$WF_REL")
        n=$((n + 1))
        text="${text#"${text%%[![:space:]]*}"}"
        if [[ "$text" != "VAR_ARGS+=(-var-file=tests/pr-plan-inert.tfvars)" ]]; then printf '6b workflow line: %s\n' "${rest%%:*}"; fi
        continue ;;
    esac
    if is_test_class "$f"; then continue; fi
    printf '6b consumer: %s:%s carries -var-file\n' "$f" "${rest%%:*}"
  done < <(grep -F -e '-var-file' "$hits")
  if [[ "$n" -ne 1 ]]; then printf '6b workflow: %s -var-file lines in %s (want 1)\n' "$n" "$WF_REL"; fi
  # (c) the tracked *.tfvars* under the root
  local tv
  tv="$(grep -E "^${ROOT_REL}/(.*/)?[^/]*\\.tfvars[^/]*\$" "$listing" | sort)" || true
  if [[ "$tv" != "$FIXTURE_REL" ]]; then printf '6c tfvars set: [%s]\n' "$(printf '%s' "$tv" | paste -sd, -)"; fi
}

# ---------------------------------------------------------------------------------------------------------------------
# Row 1: tracking and ignore rules
# ---------------------------------------------------------------------------------------------------------------------

# ignored <gitignore> <path>: rc 0 when the root .gitignore given ignores <path> (a scratch repository holds only that file)
ignored() {
  local gi="$1" p="$2" d
  d="$(mktemp -d "$WORK/gi.XXXXXX")" || return 2
  assert_fixture_dir "$d"
  git init -q "$d" > /dev/null 2>&1 || return 2
  mkdir -p "$d/$ROOT_REL"
  cp "$gi" "$d/$ROOT_REL/.gitignore"
  git -C "$d" -c core.excludesFile=/dev/null check-ignore -q --no-index -- "$p"
}

r1() { # <gitignore> <listing>
  local gi="$1" listing="$2" s t
  grep -qxF "$FIXTURE_REL" "$listing" || printf '1 untracked: the fixture is not in git ls-files\n'
  grep -qxF -- "$NEG_LINE" "$gi" || printf '1 negation: the exact line %s is absent\n' "$NEG_LINE"
  if ignored "$gi" "$FIXTURE_REL"; then printf '1 ignored: the rules ignore the fixture\n'; fi
  for s in "$ROOT_REL/tests/x.auto.tfvars" "$ROOT_REL/tests/terraform.tfvars" "$ROOT_REL/terraform.tfvars"; do
    ignored "$gi" "$s" || printf '1 sibling: %s is no longer ignored\n' "$s"
  done
  while IFS= read -r t; do
    [[ -n "$t" ]] || continue
    if ignored "$gi" "$t"; then printf '1 tracked-but-ignored: %s\n' "$t"; fi
  done < <(grep -E "^${ROOT_REL}/(.*/)?[^/]*\\.tfvars[^/]*\$" "$listing" || true)
}

r7() { # <workflow> <stems-file>
  local wf="$1" stems="$2" s k=0 c
  while IFS= read -r s; do
    [[ -n "$s" ]] || continue
    k=$((k + 1))
    c="$(grep -ciF -- "$s" "$wf")" || true
    if [[ "${c:-0}" -ne 0 ]]; then printf '7 stem #%d: %s lines of the workflow spell it\n' "$k" "$c"; fi
  done < "$stems"
}

# ---------------------------------------------------------------------------------------------------------------------
# REAL TREE
# ---------------------------------------------------------------------------------------------------------------------

echo "=== real tree ==="
LISTING="$WORK/listing.txt"
git -c core.quotePath=false ls-files > "$LISTING"
TRACKED_N="$(git ls-files | wc -l | tr -d ' ')"
HITS="$WORK/hits.txt"
walk "$LISTING" "" > "$HITS"
WALKED="$(cat "$WORK/walk.count")"

eq "1 git ls-files --error-unmatch finds the fixture" "$(git ls-files --error-unmatch -- "$FIXTURE_REL" > /dev/null 2>&1; echo $?)" "0"
eq "1 git check-ignore (full repository rules) does not match the fixture" "$(git check-ignore -q -- "$FIXTURE_REL"; echo $?)" "1"
eq "1 tracking and ignore rules hold" "$(r1 "$GI_REL" "$LISTING")" ""
eq "2 the fixture assigns exactly the four declared names" "$(r2 "$FIXTURE_REL" "$VARS_REL" "$TSV_STEMS")" ""
eq "3 the webhook value fits the server.tf shape regex; a 31-char copy does not" "$(r3 "$FIXTURE_REL" "$SERVER_REL")" ""
eq "4 three non-empty low-entropy placeholder values" "$(r4 "$FIXTURE_REL")" ""
eq "5 the plan step carries the root-keyed fail-closed form, last, under a pull_request-only if:" "$(r5 "$WF_REL")" ""
eq "6 closed sets (a) fixture-path files, (b) -var-file lines, (c) tracked tfvars" "$(r6 "$HITS" "$LISTING")" ""
eq "6 floor: the walk saw exactly the git ls-files count ($TRACKED_N)" "$(walk_floor "$WALKED" "$TRACKED_N")" ""
eq "7 at least 3 stems parsed from @stems" "$(stem_floor "$TSV_STEMS")" ""
eq "7 no stem is spelled anywhere in the workflow" "$(r7 "$WF_REL" "$TSV_STEMS")" ""
eq "6b the @exempt record parsed into directory and suffix lists" "$([[ -n "$EXEMPT_DIRS" && -n "$EXEMPT_SUFFIXES" && "$EXEMPT_DIRS" != "$EXEMPT" ]] && echo ok)" "ok"

# ---------------------------------------------------------------------------------------------------------------------
# MUTATION MATRIX (temporary copies, same row functions)
# ---------------------------------------------------------------------------------------------------------------------

echo "=== mutation matrix ==="
landed() { # <name> <original> <mutant>
  eq "$1 landed (the mutant differs from its source)" "$(cmp -s "$2" "$3"; echo $?)" "1"
}
M="$WORK/m"; mkdir -p "$M"
FX_WEBHOOK_VAR="$(shape_line "$SERVER_REL" | sed -nE 's/.*var\.([a-z0-9_]+).*/\1/p')"
STEM0_LC="$(head -n 1 "$TSV_STEMS" | tr '[:upper:]' '[:lower:]')"

# M1: a second consumer of the fixture in apply-web-platform-infra.yml
O1="$M/o1"; mkdir -p "$O1/.github/workflows"
cp .github/workflows/apply-web-platform-infra.yml "$O1/.github/workflows/apply-web-platform-infra.yml"
printf '          terraform apply -var-file=tests/pr-plan-inert.tfvars\n' >> "$O1/.github/workflows/apply-web-platform-infra.yml"
landed "M1" .github/workflows/apply-web-platform-infra.yml "$O1/.github/workflows/apply-web-platform-infra.yml"
walk "$LISTING" "$O1" "$HITS" "$LISTING" > "$M/h1"
# The cache is an optimisation, never a different answer: one full uncached re-walk of the same mutant must agree.
walk "$LISTING" "$O1" > "$M/h1.full"
eq "M1 the cached mutant walk equals a full re-walk ($(grep -c . "$M/h1") hit lines)" "$(cmp -s <(sort "$M/h1") <(sort "$M/h1.full"); echo $?)" "0"
OUT="$(r6 "$M/h1" "$LISTING")"
has "M1 RED on 6a (a second file names the fixture)" "$OUT" "6a extra: .github/workflows/apply-web-platform-infra.yml"
has "M1 RED on 6b (a -var-file outside the plan step)" "$OUT" "6b consumer: .github/workflows/apply-web-platform-infra.yml"

# M2: a glob -var-file (no fixture name) in scripts/inngest-key-rotate.sh
O2="$M/o2"; mkdir -p "$O2/scripts"
cp scripts/inngest-key-rotate.sh "$O2/scripts/inngest-key-rotate.sh"
printf '  terraform plan -var-file=tests/*.tfvars\n' >> "$O2/scripts/inngest-key-rotate.sh"
landed "M2" scripts/inngest-key-rotate.sh "$O2/scripts/inngest-key-rotate.sh"
walk "$LISTING" "$O2" "$HITS" "$LISTING" > "$M/h2"
OUT="$(r6 "$M/h2" "$LISTING")"
has "M2 RED on 6b (a glob -var-file outside the plan step)" "$OUT" "6b consumer: scripts/inngest-key-rotate.sh"
eq "M2 is not caught by 6a (no fixture name), so 6b is what turns it red" "$(printf '%s\n' "$OUT" | grep -c '^6a extra')" "0"

# M3: a tracked auto-loading copy of the fixture
O3="$M/o3"; mkdir -p "$O3/$ROOT_REL/tests"
cp "$FIXTURE_REL" "$O3/$ROOT_REL/tests/pr-plan-inert.auto.tfvars"
L3="$M/listing3.txt"; { cat "$LISTING"; printf '%s\n' "$ROOT_REL/tests/pr-plan-inert.auto.tfvars"; } > "$L3"
landed "M3" "$LISTING" "$L3"
walk "$L3" "$O3" "$HITS" "$LISTING" > "$M/h3"
has "M3 RED on 6c (a second tracked tfvars under the root)" "$(r6 "$M/h3" "$L3")" "6c tfvars set:"
has "M3 RED on 1 (a tracked file the rules ignore)" "$(r1 "$GI_REL" "$L3")" "1 tracked-but-ignored: $ROOT_REL/tests/pr-plan-inert.auto.tfvars"

# M4: the silent [[ -f ]] form
W4="$M/wf4.yml"
python3 - "$WF_REL" "$W4" <<'PY'
import sys
src = open(sys.argv[1], encoding="utf-8").read()
fx = "tests/pr-plan-inert" + ".tfvars"
old_head = '          if [[ "$PWD" == */apps/web-platform/infra ]]; then\n            if [[ ! -f ' + fx + ' ]]; then\n              echo "::error::pr-plan-inert fixture missing (#13461)"\n              exit 1\n            fi\n            VAR_ARGS+=(-var-file=' + fx + ')\n          fi\n'
new = '          if [[ -f ' + fx + ' ]]; then\n            VAR_ARGS+=(-var-file=' + fx + ')\n          fi\n'
open(sys.argv[2], "w", encoding="utf-8").write(src.replace(old_head, new, 1))
PY
landed "M4" "$WF_REL" "$W4"
has "M4 RED on 5 (the fail-closed form is gone)" "$(r5 "$W4")" "5 block:"

# M5: the plan job if: widened with ||
W5="$M/wf5.yml"
python3 - "$WF_REL" "$W5" <<'PY'
import sys
src = open(sys.argv[1], encoding="utf-8").read()
old = "    if: |\n      github.event_name == 'pull_request' &&\n      needs.detect-changes.outputs.plan_directories"
new = "    if: |\n      github.event_name == 'pull_request' || github.event_name == 'push' &&\n      needs.detect-changes.outputs.plan_directories"
open(sys.argv[2], "w", encoding="utf-8").write(src.replace(old, new, 1))
PY
landed "M5" "$WF_REL" "$W5"
OUT="$(r5 "$W5")"
has "M5 RED on 5 (the if: first line is no longer the bare pull_request conjunct)" "$OUT" "5 if-first-line:"
has "M5 RED on 5 (the if: holds ||)" "$OUT" "5 if-or:"

# M6: the webhook value shortened to 31 characters
F6="$M/fx6.tfvars"
V0="$(fixture_value "$FIXTURE_REL" "$FX_WEBHOOK_VAR")"
fixture_set "$FIXTURE_REL" "$F6" "$FX_WEBHOOK_VAR" "${V0:0:31}"
landed "M6" "$FIXTURE_REL" "$F6"
has "M6 RED on 3 (a 31-character webhook value)" "$(r3 "$F6" "$SERVER_REL")" "3 value:"

# M7: a TF_VAR_<stem> comment line in the workflow
W7="$M/wf7.yml"
{ cat "$WF_REL"; printf '# TF_VAR_%s\n' "$STEM0_LC"; } > "$W7"
landed "M7" "$WF_REL" "$W7"
has "M7 RED on 7 (a comment spells a stem)" "$(r7 "$W7" "$TSV_STEMS")" "7 stem #1:"

# M8a: a fifth assignment; M8b: the _next name misspelled
F8A="$M/fx8a.tfvars"
{ cat "$FIXTURE_REL"; printf 'extra_inert_name = "0000placeholder"\n'; } > "$F8A"
landed "M8a" "$FIXTURE_REL" "$F8A"
has "M8a RED on 2 (a fifth assignment)" "$(r2 "$F8A" "$VARS_REL" "$TSV_STEMS")" "2 count:"
F8B="$M/fx8b.tfvars"
sed -E "s/^${FX_WEBHOOK_VAR}_next([[:space:]]*=)/${FX_WEBHOOK_VAR}_nxet\\1/" "$FIXTURE_REL" > "$F8B"
landed "M8b" "$FIXTURE_REL" "$F8B"
OUT="$(r2 "$F8B" "$VARS_REL" "$TSV_STEMS")"
has "M8b RED on 2 (a misspelled name is undeclared)" "$OUT" "2 undeclared: ${FX_WEBHOOK_VAR}_nxet"
has "M8b RED on 2 (the name set no longer equals the stems plus _next)" "$OUT" "2 set:"

# M9: the .gitignore negation deleted
G9="$M/gitignore9"
grep -vxF -- "$NEG_LINE" "$GI_REL" > "$G9" || true
landed "M9" "$GI_REL" "$G9"
OUT="$(r1 "$G9" "$LISTING")"
has "M9 RED on 1 (the exact negation line is absent)" "$OUT" "1 negation:"
has "M9 RED on 1 (the rules now ignore the fixture)" "$OUT" "1 ignored:"

# M10: a walk that checked nothing
L10="$M/listing10.txt"; : > "$L10"
landed "M10" "$LISTING" "$L10"
walk "$L10" "" > "$M/h10"
W10="$(cat "$WORK/walk.count")"
has "M10 RED on the walk floor (0 files walked)" "$(walk_floor "$W10" "$TRACKED_N")" "floor: the walk saw 0 tracked files"

echo "=== harness rows ==="
# (a) an empty @stems record trips the floor of 3
T_A="$M/tsv_a.tsv"
sed -E 's/^@stems[[:space:]].*$/@stems /' "$TSV_REL" > "$T_A"
landed "Ha" "$TSV_REL" "$T_A"
read_stems "$T_A" > "$M/stems_a.txt"
has "Ha an empty @stems record trips the 3-stem floor" "$(stem_floor "$M/stems_a.txt")" "7 floor: only 0 stems parsed"

# (b) a non-canonical 64-character placeholder webhook value must PASS rows 2-4
F_B="$M/fx_b.tfvars"
fixture_set "$FIXTURE_REL" "$F_B" "$FX_WEBHOOK_VAR" "00000000000000000000000000000000000000000000000000000placeholder"
landed "Hb" "$FIXTURE_REL" "$F_B"
eq "Hb the 64-character value is what the row was meant to test" "$(V="$(fixture_value "$F_B" "$FX_WEBHOOK_VAR")"; [[ "$V" =~ ^[A-Za-z0-9]{64}$ && "$V" == *placeholder* ]] && echo 64)" "64"
eq "Hb passes row 2" "$(r2 "$F_B" "$VARS_REL" "$TSV_STEMS")" ""
eq "Hb passes row 3" "$(r3 "$F_B" "$SERVER_REL")" ""
eq "Hb passes row 4" "$(r4 "$F_B")" ""

echo
# MIN_CASES is the measured count; a `-lt` floor (only a removed assertion trips it), moved up by hand when rows are added.
MIN_CASES=48
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf 'pr-plan-inert-tfvars: FAIL (only %d assertions ran; floor %d - the suite may have been truncated)\n' "$cases" "$MIN_CASES" >&2
  exit 1
fi
if [[ $((passes + fails)) -ne "$cases" ]]; then
  printf 'pr-plan-inert-tfvars: FAIL (accounting: passes+fails=%d != cases=%d; a verdict helper was neutered)\n' "$((passes + fails))" "$cases" >&2
  exit 1
fi
if [[ "$fails" -gt 0 ]]; then
  printf 'pr-plan-inert-tfvars: FAIL (%d of %d assertions failed)\n' "$fails" "$cases" >&2
  exit 1
fi
printf '%d assertions passed\n' "$cases"
printf 'pr-plan-inert-tfvars: PASS\n'
