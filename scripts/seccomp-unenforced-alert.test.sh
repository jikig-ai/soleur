#!/usr/bin/env bash
# Tests for seccomp-unenforced-alert.sh (#6512, ADR-079 Fix 2a).
# Verifies the two-surface actionable alert: a deduped plain-language GitHub issue
# (create-when-absent, comment-when-present) + a Sentry op:seccomp-remediation-failed
# event, and the FAIL-OPEN contract (a telemetry failure never aborts the caller).
set -uo pipefail
SUITE_TMP=$(mktemp -d)
[[ "$SUITE_TMP" == /* ]] || { echo "FATAL: SUITE_TMP is not absolute: $SUITE_TMP" >&2; exit 2; }
trap 'rm -rf "$SUITE_TMP"' EXIT

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/seccomp-unenforced-alert.sh"
PASS=0; FAIL=0

mk_mocks() {
  local dir="$1"
  cat > "$dir/gh" <<'EOF'
#!/usr/bin/env bash
printf 'GH:%s\n' "$*" >> "$MOCK_GH_FILE"
if [[ "${1:-}" == "issue" && "${2:-}" == "list" ]]; then
  [[ "${MOCK_GH_LIST_FAIL:-}" == "1" ]] && exit 3
  [[ -n "${MOCK_EXISTING_ISSUE:-}" ]] && printf '%s\n' "$MOCK_EXISTING_ISSUE"
  exit 0
fi
[[ "${MOCK_GH_WRITE_FAIL:-}" == "1" ]] && exit 4
exit 0
EOF
  chmod +x "$dir/gh"
  cat > "$dir/curl" <<'EOF'
#!/usr/bin/env bash
ARGS=("$@"); URL=""; PAYLOAD=""
for ((i=0; i<${#ARGS[@]}; i++)); do
  [[ "${ARGS[$i]}" == https://* ]] && URL="${ARGS[$i]}"
  [[ "${ARGS[$i]}" == "-d" ]] && PAYLOAD="${ARGS[$((i+1))]}"
done
printf 'CURL_ARG1:%s\n' "${1:-}" >> "$MOCK_CURL_FILE"
printf 'CURL_URL:%s\n' "$URL" >> "$MOCK_CURL_FILE"
[[ " $* " == *" --noproxy * "* ]] && printf 'CURL_NOPROXY\n' >> "$MOCK_CURL_FILE"
[[ "$URL" == *"/store/"* ]] && printf 'CURL_STORE:%s\n' "$PAYLOAD" >> "$MOCK_CURL_FILE"
exit 0
EOF
  chmod +x "$dir/curl"
}

run_alert() {
  # run_alert <detail> ; caller pre-exports MOCK_* + SENTRY_* + arm vars
  local detail="$1"
  ( set -euo pipefail   # mimic the workflow step's strict mode — the fail-open contract
    source "$SCRIPT"     # must hold under set -e
    seccomp_unenforced_alert "$detail"
    echo "RET:$?" )
}

# --- (1) no open issue + Sentry creds present → CREATE issue + Sentry POST ---
T=$(mktemp -d -p "$SUITE_TMP")
export MOCK_GH_FILE="$T/gh.txt"; : > "$MOCK_GH_FILE"
export MOCK_CURL_FILE="$T/curl.txt"; : > "$MOCK_CURL_FILE"
export SENTRY_INGEST_DOMAIN="o1.ingest.sentry.io" SENTRY_PROJECT_ID="42" SENTRY_PUBLIC_KEY="pk"
export SECCOMP_ALERT_RUN_URL="https://ci/run/1" SECCOMP_ALERT_SHA="abc123"
unset MOCK_EXISTING_ISSUE
mk_mocks "$T"
OUT="$(PATH="$T:$PATH" run_alert "image_pull_failed on v0.214.7")"
if grep -q 'GH:issue create' "$MOCK_GH_FILE" \
   && grep -q -- '--label ci/seccomp-unenforced' "$MOCK_GH_FILE" \
   && ! grep -q 'GH:issue comment' "$MOCK_GH_FILE" \
   && grep -q 'seccomp-remediation-failed' "$MOCK_CURL_FILE" \
   && grep -q 'CURL_STORE' "$MOCK_CURL_FILE" \
   && grep -q 'RET:0' <<<"$OUT"; then
  PASS=$((PASS+1)); echo "  PASS: no open issue → create + Sentry op:seccomp-remediation-failed, ret 0"
else
  FAIL=$((FAIL+1)); echo "  FAIL: (1) create+sentry"; echo "    gh:"; sed 's/^/      /' "$MOCK_GH_FILE"; echo "    curl:"; sed 's/^/      /' "$MOCK_CURL_FILE"; echo "    out=$OUT"
fi
unset SENTRY_INGEST_DOMAIN SENTRY_PROJECT_ID SENTRY_PUBLIC_KEY MOCK_EXISTING_ISSUE
rm -rf "$T"

# --- (2) an open issue exists → COMMENT, never CREATE (dedupe) ---
T=$(mktemp -d -p "$SUITE_TMP")
export MOCK_GH_FILE="$T/gh.txt"; : > "$MOCK_GH_FILE"
export MOCK_CURL_FILE="$T/curl.txt"; : > "$MOCK_CURL_FILE"
export MOCK_EXISTING_ISSUE="777"
mk_mocks "$T"
OUT="$(PATH="$T:$PATH" run_alert "recurrence")"
if grep -q 'GH:issue comment 777' "$MOCK_GH_FILE" \
   && ! grep -q 'GH:issue create' "$MOCK_GH_FILE" \
   && grep -q 'RET:0' <<<"$OUT"; then
  PASS=$((PASS+1)); echo "  PASS: open issue present → comment on #777, no duplicate create (dedupe)"
else
  FAIL=$((FAIL+1)); echo "  FAIL: (2) dedupe-comment"; echo "    gh:"; sed 's/^/      /' "$MOCK_GH_FILE"; echo "    out=$OUT"
fi
unset MOCK_EXISTING_ISSUE
rm -rf "$T"

# --- (3) Sentry creds absent → NO curl POST, but the GitHub issue still files (fail-open, independent surfaces) ---
T=$(mktemp -d -p "$SUITE_TMP")
export MOCK_GH_FILE="$T/gh.txt"; : > "$MOCK_GH_FILE"
export MOCK_CURL_FILE="$T/curl.txt"; : > "$MOCK_CURL_FILE"
unset SENTRY_INGEST_DOMAIN SENTRY_PROJECT_ID SENTRY_PUBLIC_KEY MOCK_EXISTING_ISSUE
mk_mocks "$T"
OUT="$(PATH="$T:$PATH" run_alert "no sentry creds")"
if grep -q 'GH:issue create' "$MOCK_GH_FILE" \
   && ! grep -q 'CURL_STORE' "$MOCK_CURL_FILE" \
   && grep -q 'RET:0' <<<"$OUT"; then
  PASS=$((PASS+1)); echo "  PASS: no Sentry creds → issue still filed, no Sentry POST, ret 0"
else
  FAIL=$((FAIL+1)); echo "  FAIL: (3) sentry-absent-failopen"; echo "    gh:"; sed 's/^/      /' "$MOCK_GH_FILE"; echo "    curl:"; sed 's/^/      /' "$MOCK_CURL_FILE"; echo "    out=$OUT"
fi
rm -rf "$T"

# --- (4) gh write fails under set -e → the function STILL returns 0 (fail-open never masks the caller's exit 1) ---
T=$(mktemp -d -p "$SUITE_TMP")
export MOCK_GH_FILE="$T/gh.txt"; : > "$MOCK_GH_FILE"
export MOCK_CURL_FILE="$T/curl.txt"; : > "$MOCK_CURL_FILE"
export MOCK_GH_WRITE_FAIL=1
unset MOCK_EXISTING_ISSUE
mk_mocks "$T"
OUT="$(PATH="$T:$PATH" run_alert "gh down")"
if grep -q 'RET:0' <<<"$OUT"; then
  PASS=$((PASS+1)); echo "  PASS: gh write failure under set -e → fail-open (ret 0), caller's exit 1 not masked"
else
  FAIL=$((FAIL+1)); echo "  FAIL: (4) failopen-on-gh-error"; echo "    out=$OUT"
fi
unset MOCK_GH_WRITE_FAIL
rm -rf "$T"

# --- (5) #13331: the DIRECT-EXEC form writes only with --apply; the sourced function is unchanged ---
# Each row runs the SUT as a program against fresh stubs. A refusal must leave BOTH stub logs empty:
# rc 64 alone is not the property (a gate that writes first and then exits 64 would pass it).
CASES=0
row() { CASES=$((CASES+1)); if eval "$2"; then PASS=$((PASS+1)); echo "  PASS: $1"; else FAIL=$((FAIL+1)); echo "  FAIL: $1"; echo "    rc=$DRC"; echo "    gh:"; sed 's/^/      /' "$MOCK_GH_FILE"; echo "    curl:"; sed 's/^/      /' "$MOCK_CURL_FILE"; echo "    err:"; sed 's/^/      /' "$T/err"; fi; }
direct() {  # direct [env-assignments...] -- <SUT args...>
  T=$(mktemp -d -p "$SUITE_TMP")
  export MOCK_GH_FILE="$T/gh.txt"; : > "$MOCK_GH_FILE"
  export MOCK_CURL_FILE="$T/curl.txt"; : > "$MOCK_CURL_FILE"
  mk_mocks "$T"
  local envs=()
  while [[ "$#" -gt 0 && "$1" != "--" ]]; do envs+=("$1"); shift; done
  shift
  DRC=0
  env -u MOCK_EXISTING_ISSUE PATH="$T:$PATH" SENTRY_INGEST_DOMAIN=o1.ingest.sentry.io SENTRY_PROJECT_ID=42 SENTRY_PUBLIC_KEY=pk \
    ${envs[@]+"${envs[@]}"} bash ${XFLAG:-} "$SCRIPT" "$@" >"$T/out" 2>"$T/err" || DRC=$?
}
stubs_empty() { [[ ! -s "$MOCK_GH_FILE" && ! -s "$MOCK_CURL_FILE" ]]; }

direct --
row "no args: exit 64, usage on stderr, no gh/curl call" '[[ $DRC -eq 64 ]] && grep -qi usage "$T/err" && stubs_empty'
direct -- "image_pull_failed on v1"
row "legacy bare-detail form (no --apply): exit 64, no gh/curl call" '[[ $DRC -eq 64 ]] && stubs_empty'
direct -- --bogus
row "unknown flag: exit 64, no gh/curl call" '[[ $DRC -eq 64 ]] && stubs_empty'
for args in "--apply" "--apply --dry-run" "--apply d extra" "--help extra"; do
  # shellcheck disable=SC2086  # word-split on purpose: each string is one argv
  direct -- $args
  row "'$args': exit 64, no gh/curl call (a detail is required, extra words refuse)" '[[ $DRC -eq 64 ]] && stubs_empty'
done
direct -- --help
row "--help: exit 0, usage on stdout, no gh/curl call" '[[ $DRC -eq 0 ]] && grep -qi usage "$T/out" && stubs_empty'
direct -- --apply "image_pull_failed on v1"
row "--apply: files the issue and posts to the pinned Sentry host" '[[ $DRC -eq 0 ]] && grep -q "GH:issue create" "$MOCK_GH_FILE" && grep -qxF "CURL_URL:https://o1.ingest.sentry.io/api/42/store/" "$MOCK_CURL_FILE"'
row "--apply: the Sentry curl carries --disable FIRST and --noproxy" 'grep -qxF "CURL_ARG1:--disable" "$MOCK_CURL_FILE" && grep -qx CURL_NOPROXY "$MOCK_CURL_FILE"'
direct SENTRY_INGEST_DOMAIN=collector.example -- --apply "d"
row "a non-Sentry ingest domain is refused: no curl, issue still filed" '[[ $DRC -eq 0 ]] && [[ ! -s "$MOCK_CURL_FILE" ]] && grep -q "GH:issue create" "$MOCK_GH_FILE"'
direct SENTRY_PROJECT_ID=42/../x -- --apply "d"
row "a non-numeric project id is refused: no curl, issue still filed" '[[ $DRC -eq 0 ]] && [[ ! -s "$MOCK_CURL_FILE" ]] && grep -q "GH:issue create" "$MOCK_GH_FILE"'
XFLAG=-x direct -- --apply "d"
row "under xtrace: exit 78, no gh/curl call" '[[ $DRC -eq 78 ]] && stubs_empty'
# Sourced under xtrace: `return 78` ends the source (exit would kill the caller's step) and defines nothing.
SRC_OUT="$( ( set -x; source "$SCRIPT" 2>/dev/null; echo "RC:$?"; declare -F seccomp_unenforced_alert >/dev/null && echo DEFINED ) 2>/dev/null )"
DRC=0; T=$(mktemp -d -p "$SUITE_TMP"); : > "$T/err"; MOCK_GH_FILE=/dev/null; MOCK_CURL_FILE=/dev/null
row "sourced under xtrace: source returns 78 and defines no function" '[[ "$SRC_OUT" == "RC:78" ]]'

# The appended block above is floored on its own call-site count, so deleting rows cannot pass silently.
# Known-negative self-test: drive the REAL row() with a false check and assert WHICH counter moved.
# A swapped or neutered row() is invisible to every count; only this sees it (as in
# infra-config-red-alert.test.sh). Subshell, so the tally is untouched.
if ( _p0="$PASS"; _f0="$FAIL"; DRC=0; T=$(mktemp -d -p "$SUITE_TMP"); : > "$T/err"; MOCK_GH_FILE=/dev/null; MOCK_CURL_FILE=/dev/null
     row "self-test (expected -- proves row() records a FAILURE)" 'false' >/dev/null 2>&1
     [[ "$FAIL" -eq $((_f0 + 1)) && "$PASS" -eq "$_p0" ]] ); then :
else
  echo "harness self-test: row() does not record a failing check into FAIL; every gate verdict above is unverifiable." >&2
  exit 1
fi
GATE_MIN_ROWS=14
if [[ "$CASES" -lt "$GATE_MIN_ROWS" ]]; then
  printf '[FATAL] anti-vacuity floor: only %d gate row(s) ran, expected >= %d.\n' "$CASES" "$GATE_MIN_ROWS" >&2
  exit 1
fi

echo ""
echo "=== seccomp-unenforced-alert: $PASS passed, $FAIL failed ==="
[[ "$FAIL" -eq 0 ]]
