#!/usr/bin/env bash
# Test harness for scripts/followthroughs/orphan-sweep-reap-13388.sh (#13388 / PR #13821).
# Drives the real probe script with a stubbed BETTERSTACK_QUERY_SH across all 6 exit codes
# (0 PASS, 1 FAIL, 2 NOT YET, 3 CANNOT ESTABLISH, 5 ACTION REQUIRED, 78 xtrace REFUSED),
# spoofed non-web-container rejection, malformed JSON, and mutation controls.

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PROBE="${REPO_ROOT}/scripts/followthroughs/orphan-sweep-reap-13388.sh"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

PASS=0
FAIL=0

assert_fixture_dir() {
  local d="$1"
  [[ -n "$d" && "$d" == /* && "$d" != "/" && "$d" == "${TMP}"* && -d "$d" ]] || {
    printf 'FATAL: unsafe fixture dir %q\n' "$d" >&2
    exit 99
  }
}

pass() { PASS=$((PASS + 1)); printf 'PASS: %s\n' "$1"; }
fail() { FAIL=$((FAIL + 1)); printf 'FAIL: %s\n' "$1" >&2; }

check_eq() {
  local name="$1" want="$2" got="$3"
  if [[ "$want" == "$got" ]]; then pass "$name"; else fail "$name (want=$want got=$got)"; fi
}

check_contains() {
  local name="$1" needle="$2" hay="$3"
  if [[ "$hay" == *"$needle"* ]]; then pass "$name"; else fail "$name (missing '$needle' in '$hay')"; fi
}

# Instrument self-test (ADR-193): prove check_eq moves both counters before real assertions.
_p0=$PASS; _f0=$FAIL
check_eq "instrument-self-test-pass" "a" "a" >/dev/null
check_eq "instrument-self-test-fail" "a" "b" >/dev/null 2>&1
if (( PASS != _p0 + 1 || FAIL != _f0 + 1 )); then
  printf 'FATAL: test instrument self-test failed\n' >&2
  exit 99
fi
PASS=$_p0; FAIL=$_f0

assert_fixture_dir "$TMP"
STUB="${TMP}/bs-stub.sh"
cat <<'EOF' > "$STUB"
#!/usr/bin/env bash
set -uo pipefail
if [[ -n "${STUB_EXIT:-}" ]]; then
  exit "$STUB_EXIT"
fi
cat "${STUB_FIXTURE}"
EOF
chmod +x "$STUB"

mk_row() {
  local ts="$1" cname="$2" unit="$3" prio="$4" msg="$5"
  jq -cn --arg ts "$ts" --arg cn "$cname" --arg u "$unit" --arg p "$prio" --arg m "$msg" '
    {
      dt: $ts,
      raw: ({ CONTAINER_NAME: $cn, _SYSTEMD_UNIT: $u, PRIORITY: $p, timestamp: $ts, message: $m } | tojson)
    }
  '
}

run_probe() {
  local script="$1" fixture="$2" extra_exit="${3:-}"
  local out_file="${TMP}/run.out"
  local rc=0
  BETTERSTACK_QUERY_HOST="eu-nbg-2-connect.betterstackdata.com" \
  BETTERSTACK_QUERY_USERNAME="u" \
  BETTERSTACK_QUERY_PASSWORD="p" \
  BETTERSTACK_QUERY_SH="$STUB" \
  STUB_FIXTURE="$fixture" \
  STUB_EXIT="$extra_exit" \
    bash "$script" >"$out_file" 2>&1 || rc=$?
  RUN_RC=$rc
  RUN_OUT="$(cat "$out_file")"
}

# 1. Exit 0 (PASS): all 4 pairs in mode=reap clean (including concatenated journald message)
F_PASS="${TMP}/pass.jsonl"
{
  mk_row "2026-12-09T11:00:00Z" "soleur-web-platform" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-1 root=workspaces build=abc scanned=10 owner_gone=0 reaped=0 skipped_live=0 not_gone=10 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes=workspace_tree_orphan_sweep host=web-1 root=worktree build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
  mk_row "2026-12-09T11:01:00Z" "soleur-web-platform" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-2 root=workspaces build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
  mk_row "2026-12-09T11:01:01Z" "soleur-web-platform" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-2 root=worktree build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
} > "$F_PASS"
run_probe "$PROBE" "$F_PASS"
check_eq "all-4-reap-clean-rc" "0" "$RUN_RC"
check_contains "all-4-reap-clean-msg" "PASS:" "$RUN_OUT"

# 2. Exit 5 (ACTION REQUIRED): all observed pairs are report_only
F_RO="${TMP}/ro.jsonl"
{
  mk_row "2026-12-09T11:00:00Z" "soleur-web-platform" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-1 root=workspaces build=abc scanned=10 owner_gone=0 errors=0 mode=report_only hash_prefixes="
  mk_row "2026-12-09T11:01:00Z" "soleur-web-platform" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-2 root=workspaces build=abc scanned=0 owner_gone=0 errors=0 mode=report_only hash_prefixes="
} > "$F_RO"
run_probe "$PROBE" "$F_RO"
check_eq "report-only-rc" "5" "$RUN_RC"
check_contains "report-only-msg" "ACTION REQUIRED:" "$RUN_OUT"

# 3. Exit 2 (NOT YET): web-1 reap clean, web-2 still report_only
F_PARTIAL="${TMP}/partial.jsonl"
{
  mk_row "2026-12-09T11:00:00Z" "soleur-web-platform" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-1 root=workspaces build=abc scanned=10 owner_gone=0 reaped=0 skipped_live=0 not_gone=10 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
  mk_row "2026-12-09T11:00:01Z" "soleur-web-platform" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-1 root=worktree build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
  mk_row "2026-12-09T11:01:00Z" "soleur-web-platform" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-2 root=workspaces build=abc scanned=0 owner_gone=0 errors=0 mode=report_only hash_prefixes="
} > "$F_PARTIAL"
run_probe "$PROBE" "$F_PARTIAL"
check_eq "partial-reap-rc" "2" "$RUN_RC"
check_contains "partial-reap-msg" "NOT YET:" "$RUN_OUT"

# 4. Exit 2 (NOT YET): all 4 mode=reap healthy, but owner_gone=1 (reaped=1, awaiting next pass owner_gone=0)
F_REAPING="${TMP}/reaping.jsonl"
{
  mk_row "2026-12-09T11:00:00Z" "soleur-web-platform" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-1 root=workspaces build=abc scanned=10 owner_gone=1 reaped=1 skipped_live=0 not_gone=9 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes=01234567"
  mk_row "2026-12-09T11:00:01Z" "soleur-web-platform" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-1 root=worktree build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
  mk_row "2026-12-09T11:01:00Z" "soleur-web-platform" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-2 root=workspaces build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
  mk_row "2026-12-09T11:01:01Z" "soleur-web-platform" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-2 root=worktree build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
} > "$F_REAPING"
run_probe "$PROBE" "$F_REAPING"
check_eq "reaping-owner-gone-gt0-rc" "2" "$RUN_RC"

# 5. Exit 1 (FAIL): errors=1 / root_proof=unverified / paused=1 in mode=reap
F_FAIL_ERR="${TMP}/fail-err.jsonl"
mk_row "2026-12-09T11:00:00Z" "soleur-web-platform" "docker.service" "6" \
  "workspace_tree_orphan_sweep host=web-2 root=workspaces build=abc scanned=1 owner_gone=1 reaped=0 skipped_live=0 not_gone=0 reap_failed=1 errors=1 root_proof=ok paused=0 mode=reap hash_prefixes=01234567" > "$F_FAIL_ERR"
run_probe "$PROBE" "$F_FAIL_ERR"
check_eq "reap-errors-fail-rc" "1" "$RUN_RC"
check_contains "reap-errors-fail-msg" "FAIL:" "$RUN_OUT"

F_FAIL_ROOT="${TMP}/fail-root.jsonl"
mk_row "2026-12-09T11:00:00Z" "soleur-web-platform" "docker.service" "6" \
  "workspace_tree_orphan_sweep host=web-2 root=workspaces build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=unverified paused=0 reason=workspaces_root_empty_unmapped mode=reap hash_prefixes=" > "$F_FAIL_ROOT"
run_probe "$PROBE" "$F_FAIL_ROOT"
check_eq "reap-root-unverified-fail-rc" "1" "$RUN_RC"

F_FAIL_PAUSED="${TMP}/fail-paused.jsonl"
mk_row "2026-12-09T11:00:00Z" "soleur-web-platform" "docker.service" "6" \
  "workspace_tree_orphan_sweep host=web-2 root=workspaces build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=skipped paused=1 reason=paused mode=reap hash_prefixes=" > "$F_FAIL_PAUSED"
run_probe "$PROBE" "$F_FAIL_PAUSED"
check_eq "reap-paused-fail-rc" "1" "$RUN_RC"

# 6. Exit 3 (CANNOT ESTABLISH): spoofed non-web-container rows ignored -> empty
F_SPOOF="${TMP}/spoof.jsonl"
{
  mk_row "2026-12-09T11:00:00Z" "other-container" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-1 root=workspaces build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
  mk_row "2026-12-09T11:00:01Z" "soleur-web-platform" "sshd.service" "6" \
    "workspace_tree_orphan_sweep host=web-1 root=worktree build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
  mk_row "2026-12-09T11:00:02Z" "soleur-web-platform" "docker.service" "4" \
    "workspace_tree_orphan_sweep host=web-2 root=workspaces build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
} > "$F_SPOOF"
run_probe "$PROBE" "$F_SPOOF"
check_eq "spoofed-rows-ignored-rc" "3" "$RUN_RC"
check_contains "spoofed-rows-ignored-msg" "CANNOT ESTABLISH:" "$RUN_OUT"

# 7. Exit 3 (CANNOT ESTABLISH): malformed JSON, query failure, missing creds
F_BAD="${TMP}/bad.jsonl"
printf 'not-json\n' > "$F_BAD"
run_probe "$PROBE" "$F_BAD"
check_eq "malformed-json-rc" "3" "$RUN_RC"

run_probe "$PROBE" "$F_PASS" "7"
check_eq "query-failure-rc" "3" "$RUN_RC"

no_cred_rc=0
env -i PATH="$PATH" BETTERSTACK_QUERY_SH="$STUB" bash "$PROBE" >/dev/null 2>&1 || no_cred_rc=$?
check_eq "missing-creds-rc" "3" "$no_cred_rc"

# 8. Exit 78 (REFUSED): xtrace enabled with live creds
xtrace_rc=0
BETTERSTACK_QUERY_HOST="h" BETTERSTACK_QUERY_USERNAME="u" BETTERSTACK_QUERY_PASSWORD="p" \
  bash -x "$PROBE" >/dev/null 2>&1 || xtrace_rc=$?
check_eq "xtrace-refused-rc" "78" "$xtrace_rc"

# 9. Mutation control 1: drop CONTAINER_NAME filter -> spoofed rows wrongly accepted (Guard 3 row 1)
M_NOSPOOF="${TMP}/mut-nospoof.sh"
# shellcheck disable=SC2016  # sed pattern matches literal jq variable $r
sed 's/and \$r\.CONTAINER_NAME == "soleur-web-platform"//' "$PROBE" > "$M_NOSPOOF"
F_SPOOF4="${TMP}/spoof4.jsonl"
{
  mk_row "2026-12-09T11:00:00Z" "evil-container" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-1 root=workspaces build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
  mk_row "2026-12-09T11:00:01Z" "evil-container" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-1 root=worktree build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
  mk_row "2026-12-09T11:00:02Z" "evil-container" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-2 root=workspaces build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
  mk_row "2026-12-09T11:00:03Z" "evil-container" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-2 root=worktree build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
} > "$F_SPOOF4"
run_probe "$PROBE" "$F_SPOOF4"
check_eq "real-rejects-4-spoofed-rc" "3" "$RUN_RC"
run_probe "$M_NOSPOOF" "$F_SPOOF4"
check_eq "mutant-nospoof-accepts-rc" "0" "$RUN_RC"

# 10. Mutation control 2: drop xtrace refusal -> xtrace no longer exits 78 (Guard 3 row 2)
M_NOXTRACE="${TMP}/mut-noxtrace.sh"
sed 's/exit 78/:/' "$PROBE" > "$M_NOXTRACE"
mut_xt_rc=0
BETTERSTACK_QUERY_HOST="h" BETTERSTACK_QUERY_USERNAME="u" BETTERSTACK_QUERY_PASSWORD="p" \
  BETTERSTACK_QUERY_SH="$STUB" STUB_FIXTURE="$F_PASS" \
  bash -x "$M_NOXTRACE" >/dev/null 2>&1 || mut_xt_rc=$?
check_eq "mutant-noxtrace-exits-0" "0" "$mut_xt_rc"

# 11. Mid-line JSON spoof rejected (including hash_prefixes=workspace_tree_orphan_sweep inside JSON) -> exit 3
F_MIDLINE="${TMP}/midline.jsonl"
{
  mk_row "2026-12-09T11:00:00Z" "soleur-web-platform" "docker.service" "6" \
    '{"level":40,"msg":"hash_prefixes=workspace_tree_orphan_sweep host=web-1 root=workspaces build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="}'
} > "$F_MIDLINE"
run_probe "$PROBE" "$F_MIDLINE"
check_eq "midline-json-spoof-ignored-rc" "3" "$RUN_RC"

# 12. Trailing key=value overwrite after hash_prefixes= cannot mask errors=1 -> exit 1
F_TRAIL="${TMP}/trail.jsonl"
mk_row "2026-12-09T11:00:00Z" "soleur-web-platform" "docker.service" "6" \
  "workspace_tree_orphan_sweep host=web-2 root=workspaces build=abc scanned=1 owner_gone=1 reaped=0 skipped_live=0 not_gone=0 reap_failed=1 errors=1 root_proof=ok paused=0 reason=reap_failed mode=reap hash_prefixes=01234567 trailing errors=0 reap_failed=0 root=ok" > "$F_TRAIL"
run_probe "$PROBE" "$F_TRAIL"
check_eq "trailing-overwrite-still-fails-rc" "1" "$RUN_RC"
check_contains "trailing-overwrite-keeps-reason" "reason=reap_failed" "$RUN_OUT"

# 13. Non-empty concatenated hash_prefixes=01234567workspace_tree_orphan_sweep splits cleanly -> exit 2 (owner_gone=1 on workspaces)
F_CONCAT_NE="${TMP}/concat-ne.jsonl"
{
  mk_row "2026-12-09T11:00:00Z" "soleur-web-platform" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-1 root=workspaces build=abc scanned=1 owner_gone=1 reaped=1 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes=01234567workspace_tree_orphan_sweep host=web-1 root=worktree build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
  mk_row "2026-12-09T11:01:00Z" "soleur-web-platform" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-2 root=workspaces build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
  mk_row "2026-12-09T11:01:01Z" "soleur-web-platform" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-2 root=worktree build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
} > "$F_CONCAT_NE"
run_probe "$PROBE" "$F_CONCAT_NE"
check_eq "concat-nonempty-hash-rc" "2" "$RUN_RC"
check_contains "concat-nonempty-hash-clean3" "web-1:worktree,web-2:workspaces,web-2:worktree" "$RUN_OUT"

# 14. Unknown or missing mode= fails closed with exit 3 (CANNOT ESTABLISH)
F_UNK="${TMP}/unk-mode.jsonl"
mk_row "2026-12-09T11:00:00Z" "soleur-web-platform" "docker.service" "6" \
  "workspace_tree_orphan_sweep host=web-1 root=workspaces build=abc scanned=0 owner_gone=0 errors=0 mode=bogus hash_prefixes=" > "$F_UNK"
run_probe "$PROBE" "$F_UNK"
check_eq "unknown-mode-rc" "3" "$RUN_RC"
check_contains "unknown-mode-msg" "unrecognized or missing mode=" "$RUN_OUT"

# 15. Corrupted negative count fails closed with exit 1 (FAIL)
F_NEG="${TMP}/neg.jsonl"
mk_row "2026-12-09T11:00:00Z" "soleur-web-platform" "docker.service" "6" \
  "workspace_tree_orphan_sweep host=web-1 root=workspaces build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=-1 root_proof=ok paused=0 mode=reap hash_prefixes=" > "$F_NEG"
run_probe "$PROBE" "$F_NEG"
check_eq "negative-errors-fail-rc" "1" "$RUN_RC"

# 16. Multi-timestamp latest-wins ordering uses canonical ClickHouse dt ($obj.dt > $r.timestamp)
F_MULTI="${TMP}/multi-ts.jsonl"
{
  # Older row (10:00) has ISO timestamp in raw and errors=1; newer row (11:00) has space-separated ClickHouse dt and clean PASS
  jq -cn '{dt:"2026-12-09 10:00:00", raw:({CONTAINER_NAME:"soleur-web-platform",_SYSTEMD_UNIT:"docker.service",PRIORITY:"6",timestamp:"2026-12-09T10:00:00Z",message:"workspace_tree_orphan_sweep host=web-1 root=workspaces build=abc scanned=1 owner_gone=1 reaped=0 skipped_live=0 not_gone=0 reap_failed=1 errors=1 root_proof=ok paused=0 mode=reap hash_prefixes=01234567"}|tojson)}'
  jq -cn '{dt:"2026-12-09 11:00:00", raw:({CONTAINER_NAME:"soleur-web-platform",_SYSTEMD_UNIT:"docker.service",PRIORITY:"6",message:"workspace_tree_orphan_sweep host=web-1 root=workspaces build=abc scanned=1 owner_gone=0 reaped=0 skipped_live=0 not_gone=1 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="}|tojson)}'
  mk_row "2026-12-09 11:00:01" "soleur-web-platform" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-1 root=worktree build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
  mk_row "2026-12-09 11:00:02" "soleur-web-platform" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-2 root=workspaces build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
  mk_row "2026-12-09 11:00:03" "soleur-web-platform" "docker.service" "6" \
    "workspace_tree_orphan_sweep host=web-2 root=worktree build=abc scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes="
} > "$F_MULTI"
run_probe "$PROBE" "$F_MULTI"
check_eq "multi-ts-canonical-dt-wins-rc" "0" "$RUN_RC"

# Anti-vacuity floor (ADR-193)
MIN_PASS=29
if (( PASS < MIN_PASS )); then
  printf 'FAIL: assertion floor breach: %d passed < %d\n' "$PASS" "$MIN_PASS" >&2
  exit 1
fi
printf 'Summary: %d passed, %d failed\n' "$PASS" "$FAIL"
(( FAIL == 0 ))
