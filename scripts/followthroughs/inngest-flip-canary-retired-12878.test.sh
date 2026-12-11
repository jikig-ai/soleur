#!/usr/bin/env bash
# Fixture suite for scripts/followthroughs/inngest-flip-canary-retired-12878.sh.
# The probe is copied into a synthetic checkout (cq-test-fixtures-synthesized-only), so the three files it
# reads and the `gh` it calls are all fixtures.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
NAME=inngest-flip-canary-retired-12878.sh
PROBE="$REPO_ROOT/scripts/followthroughs/$NAME"
TITLE='[ci/betterstack-incident] soleur-inngest-cutover-flip-silent-canary-prd'

passes=0
fails=0
pass() { passes=$((passes + 1)); echo "[ok]   $1"; }
fail() { fails=$((fails + 1)); echo "[FAIL] $1"; }
abort() { printf 'harness: %s\n' "$1" >&2; exit 2; }

pass "instrument self-test (pass path)"
fail "instrument self-test (fail path, EXPECTED and discounted below)"
if [[ "$passes" -ne 1 || "$fails" -ne 1 ]]; then
  printf 'harness: instrument self-test did not move both counters (passes=%s fails=%s)\n' "$passes" "$fails" >&2
  exit 2
fi
passes=0
fails=0
echo "--- instrument verified; counters reset ---"

[[ -f "$PROBE" ]] || abort "the probe is missing at $PROBE"
command -v jq >/dev/null || abort "jq is required"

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

SCRATCH="$(mktemp -d -t ifcr-12878.XXXXXXXX)" || abort "mktemp -d failed"
assert_fixture_dir "$SCRATCH"
readonly SCRATCH
trap 'rm -rf -- "$SCRATCH"' EXIT
ROOT="$SCRATCH/repo"
STUBDIR="$SCRATCH/bin"
FX="$SCRATCH/fx"
OUT="$SCRATCH/out.txt"
TF="$ROOT/apps/web-platform/infra/betterstack-logs-alerts.tf"
WF="$ROOT/.github/workflows/apply-web-platform-infra.yml"
CENSUS="$ROOT/tests/scripts/test-infra-privileged-tier-census.sh"
COPY="$ROOT/scripts/followthroughs/$NAME"
mkdir -p "$STUBDIR" "$FX" "$SCRATCH/home" "${TF%/*}" "${WF%/*}" "${CENSUS%/*}" "${COPY%/*}"

cat > "$STUBDIR/gh" <<'STUB'
#!/usr/bin/env bash
FX="${FX:?}"
want='issue list --repo jikig-ai/soleur --label ci/betterstack-incident --state open --limit 200 --json number,title'
if [[ "$*" != "$want" ]]; then printf '%s\n' "$*" >> "$FX/unexpected"; echo "stub gh: unexpected request: $*" >&2; exit 64; fi
if [[ -f "$FX/gh_fail" ]]; then echo 'stub gh: injected failure' >&2; exit 1; fi
cat "$FX/issues.json"
STUB
chmod +x "$STUBDIR/gh"

retired_world() { # every condition true: the state after the cleanup PR
  assert_fixture_dir "$ROOT"
  assert_fixture_dir "$FX"
  rm -f -- "$FX/gh_fail" "$FX/unexpected" "${TF%/*}/other.tf"
  rm -rf -- "${TF%/*}/sub"
  cp "$PROBE" "$COPY"
  cat > "$TF" <<'H'
# inngest_cutover_flip_silent_canary was retired under #12878.
resource "logtail_exploration" "inngest_cutover_flip_silent" {
}
resource "logtail_exploration_alert" "inngest_cutover_flip_silent" {
}
H
  cat > "$WF" <<'H'
            # -target=logtail_exploration.inngest_cutover_flip_silent_canary removed after its destroy
            terraform plan \
              -target=logtail_exploration.inngest_cutover_flip_silent \
              -target=logtail_exploration_alert.inngest_cutover_flip_silent \
H
  printf '%s\n' 'INTENDED_DESTROYS = {' '    "web": set(),' '}' > "$CENSUS"
  printf '%s\n' '[{"number":7,"title":"[ci/betterstack-incident] soleur-other-prd"}]' > "$FX/issues.json"
}
run_probe() { # [bash args...] -> rc; output in $OUT
  env -i PATH="$STUBDIR:$PATH" HOME="$SCRATCH/home" FX="$FX" GH_TOKEN="${TOKEN-fixture-token}" \
    "$BASH" "$@" "$COPY" > "$OUT" 2>&1
  echo $?
}
expect() { # <name> <rc> [required text]
  local got
  got="$(run_probe)"
  if [[ "$got" == "$2" && ! -s "$FX/unexpected" ]] && { [[ -z "${3:-}" ]] || grep -qF -- "$3" "$OUT"; }; then
    pass "$1 (rc $got)"
  else
    fail "$1 — expected rc $2 ${3:+with '$3'}, got $got"; sed 's/^/        | /' "$OUT" >&2
  fi
}

# expect() must fail on a wrong status, on missing text and on a request the stub refused.
ctl() { # <label> <before: command> <expect args...>
  local out label="$1" before="$2"
  shift 2
  retired_world; eval "$before"
  out="$(expect "$@" 2>/dev/null)"
  if [[ "$out" == "[FAIL]"* ]]; then pass "expect() control: $label"; else fail "expect() control: $label — saw: $out"; fi
}
ctl 'a wrong status fails' ':' x 5 'PASS:'
ctl 'missing text fails' ':' x 0 'NO SUCH TEXT'
# The call marks a request the stub did not model; the probe swallows its failure.
ctl 'an unmodelled gh request fails' "sed -i 's@^issues=@gh issue view 1 >/dev/null 2>\&1; issues=@' \"\$COPY\"" x 0 'PASS:'

retired_world
expect 'retired and cleaned up -> PASS (comments naming the canary do not count)' 0 'PASS:'

printf '%s\n' '  resource "logtail_exploration_alert" "inngest_cutover_flip_silent_canary" {' >> "$TF"
expect 'alert still declared -> 5, condition 1' 5 'condition 1'
retired_world; printf '%s\n' 'resource "logtail_exploration" "inngest_cutover_flip_silent_canary" {' >> "$TF"
expect 'exploration still declared -> 5, condition 1' 5 'condition 1'

retired_world; printf '%s\n' '  inngest_cutover_flip_silent_canary_sql = "x"' >> "$TF"
expect 'SQL local kept -> 5, condition 1' 5 'condition 1'
retired_world; printf '%s\n' 'resource "logtail_exploration" inngest_cutover_flip_silent_canary {' > "${TF%/*}/other.tf"
expect 'canary moved to another .tf file -> 5, condition 1, names the file' 5 'condition 1: the canary is still named in apps/web-platform/infra/other.tf'

retired_world; mkdir -p "${TF%/*}/sub"; printf '%s\n' 'resource "logtail_exploration" "inngest_cutover_flip_silent_canary" {' > "${TF%/*}/sub/x.tf"
expect 'canary in a subdirectory -> 5, condition 1' 5 'condition 1: the canary is still named in apps/web-platform/infra/sub/x.tf'
retired_world; printf '#!/bin/sh\nexit 1\n' > "$STUBDIR/find"; chmod +x "$STUBDIR/find"
expect 'the infra files cannot be listed -> 3, never a pass' 3 'listing the infra .tf files failed'
retired_world; printf '#!/bin/sh\nexit 0\n' > "$STUBDIR/find"
expect 'an empty infra listing -> 3, never a pass' 3 'no infra .tf file was listed'
rm -f -- "$STUBDIR/find"
retired_world; ln -s /nonexistent/x "${TF%/*}/other.tf"
expect 'an unreadable .tf beside the anchor file -> 3, never a pass' 3 'infra/other.tf is not readable'

retired_world; jq -nc --arg t "$TITLE" '[{number:7,title:"x"},{number:12953,title:$t}]' > "$FX/issues.json"
expect 'mirror issue still open -> 5, condition 2, names the issue' 5 'condition 2: open incident issue(s) #12953'
retired_world; jq -nc --arg t "$TITLE" '[{number:8,title:($t + " (known)")}]' > "$FX/issues.json"
expect 'a retitled mirror issue still counts -> 5' 5 'condition 2: open incident issue(s) #8'
retired_world; printf '%s\n' '[{"number":9,"title":"[ci/betterstack-incident] soleur-inngest-cutover-flip-silent-prd"}]' > "$FX/issues.json"
expect 'an open production incident blocks the close -> 5' 5 'condition 2: open incident issue(s) #9'
retired_world; printf '[]\n' > "$FX/issues.json"
expect 'no open incident issues at all -> PASS' 0 'PASS:'

retired_world; printf '%s\n' '              -target=logtail_exploration.inngest_cutover_flip_silent_canary \' >> "$WF"
expect 'exploration target kept -> 5, condition 3, names the workflow' 5 'condition 3: a canary address is still named in .github/workflows/apply-web-platform-infra.yml'
retired_world; printf '%s\n' '              -target=logtail_exploration_alert.inngest_cutover_flip_silent_canary \' >> "$WF"
expect 'alert target kept -> 5, condition 3' 5 'condition 3'
retired_world; printf '%s\n' '    "logtail_exploration_alert.inngest_cutover_flip_silent_canary",' >> "$CENSUS"
expect 'census entry kept -> 5, condition 3, names the census' 5 'condition 3: a canary address is still named in tests/scripts/test-infra-privileged-tier-census.sh'

retired_world
printf '%s\n' 'resource "logtail_exploration" "inngest_cutover_flip_silent_canary" {' >> "$TF"
printf '%s\n' '              -target=logtail_exploration.inngest_cutover_flip_silent_canary \' >> "$WF"
jq -nc --arg t "$TITLE" '[{number:12953,title:$t}]' > "$FX/issues.json"
cases_rc="$(run_probe)"
if [[ "$cases_rc" == 5 ]] && [[ "$(grep -c '^- condition [123]:' "$OUT")" == 3 ]]; then pass 'all three false -> 5 naming all three'
else fail "all three false: rc $cases_rc"; sed 's/^/        | /' "$OUT" >&2; fi

for f in "$TF" "$WF" "$CENSUS"; do
  retired_world; assert_fixture_dir "$f"; rm -f -- "$f"
  expect "${f##*/} missing -> 3, never a pass" 3 'is not readable'
  retired_world; : > "$f"
  expect "${f##*/} empty -> 3, never a pass" 3 'no longer holds its anchor line'
done
retired_world; touch "$FX/gh_fail"
expect 'gh failure -> 3' 3 'listing open ci/betterstack-incident issues failed'
retired_world; printf '{"message":"x"}\n' > "$FX/issues.json"
expect 'issue list is not an array -> 3' 3 'unexpected shape'
retired_world; printf '' > "$FX/issues.json"
expect 'empty gh output -> 3' 3 'unexpected shape'
retired_world; printf '[{"number":7}]\n' > "$FX/issues.json"
expect 'an issue without a title -> 3' 3 'unexpected shape'
retired_world; printf '%s\n' '-target=logtail_exploration_alert.inngest_cutover_flip_silent_canary \' > "$WF"
expect 'workflow holding only the canary target -> 3, the anchor is the production target' 3 'no longer holds its anchor line'
retired_world; jq -nc '[range(200) | {number:., title:"t"}]' > "$FX/issues.json"
expect 'issue list at its limit -> 3' 3 'reached its limit'
retired_world; TOKEN='' expect 'no GH_TOKEN -> 3' 3 'GH_TOKEN is not set'
retired_world; rc="$(run_probe -x)"
if [[ "$rc" == 78 ]] && ! grep -qF 'fixture-token' "$OUT"; then pass 'xtrace with a live token -> 78, token not printed'
else fail "xtrace: rc $rc"; fi

# No fixture may ever produce exit 1 (the sweeper reads 1 as a regression); a sibling literal would.
if ! grep -qE '^[^#]*\bexit 1\b' "$PROBE"; then pass 'the probe holds no exit 1'; else fail 'the probe can exit 1'; fi

echo "passes=$passes fails=$fails"
# The literal stays directly above the `if`: guard-vacuity-floor builds its mutant from that adjacency.
MIN_PASSES=35
if (( passes < MIN_PASSES )); then
  printf 'FATAL: only %s passes, below the floor of %s\n' "$passes" "$MIN_PASSES" >&2
  exit 1
fi
[[ "$fails" -eq 0 ]]
