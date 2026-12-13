#!/usr/bin/env bash
# Guard for scripts/followthroughs/debug-probe-residue-budget-13882.sh — verifies the
# post-merge 5-run merge_group fast-tier budget probe for #13882 cannot pass on stale,
# pre-merge, partial, skipped, or slow-VM-spiking runs, and enforces Rule A xtrace refusal.
#
# PROPERTY. The probe exits 0 ONLY when PR #14120 is merged AND at least 5 completed,
# successful merge_group runs of ci.yml strictly after max(SOLEUR_FT_EARLIEST, merged_at)
# each carry a valid non-skipped/non-failed suite-timings.tsv row for
# plugins/soleur/test/debug-probe-residue.test.sh and EVERY sampled run is <= 10000 ms.
#
# STUB. Only `gh` (a producer, never a pipe consumer) is stubbed on PATH; jq and python3
# are real. Error arms drain stdin before exiting so ignored-SIGPIPE CI fidelity holds.
# All fixtures are synthesized (cq-test-fixtures-synthesized-only) and written directly
# under $FIXTURE_DIR (zero fixture-relative-assert sites).
set -uo pipefail
trap '' PIPE

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE="$HERE/debug-probe-residue-budget-13882.sh"
TARGET_SUITE="plugins/soleur/test/debug-probe-residue.test.sh"

pass=0
fail=0
cases=0
ok()  { printf 'ok   - %s\n' "$1"; pass=$((pass + 1)); }
bad() { printf 'FAIL - %s\n' "$1" >&2; fail=$((fail + 1)); }

# ADR-193 instrument self-test: proves ok() and bad() move the intended counters.
bad "instrument self-test (expected)" >/dev/null 2>&1
ok  "instrument self-test (expected)" >/dev/null
if [[ "$fail" != "1" || "$pass" != "1" ]]; then
  printf '[FATAL] HELPER CONTROL BROKEN: fail=%s pass=%s (want 1/1)\n' "$fail" "$pass" >&2
  exit 1
fi
pass=0; fail=0

WORK="$(mktemp -d)"
case "$WORK" in
  /?*) : ;;
  *) printf '[FATAL] mktemp gave non-absolute path: %q\n' "$WORK" >&2; exit 2 ;;
esac
trap 'rm -rf -- "$WORK"' EXIT INT TERM

# Derive current 1-based leg for TARGET_SUITE from scripts/suite-shard-legs.tsv so the
# preferred-leg efficiency assertion stays grounded if shards rebalance.
PREF_LEG_1B="$(awk -F'\t' -v s="$TARGET_SUITE" '$1 == s { print $2; exit }' "$HERE/../suite-shard-legs.tsv" 2>/dev/null || true)"
if [[ ! "$PREF_LEG_1B" =~ ^[0-9]+$ ]] || (( 10#$PREF_LEG_1B < 1 )); then
  printf '[FATAL] cannot derive 1-based leg for %s from scripts/suite-shard-legs.tsv\n' "$TARGET_SUITE" >&2
  exit 2
fi
PREF_ART="suite-timings-scripts-$((10#$PREF_LEG_1B - 1))"
OTHER_ART="suite-timings-scripts-0"
if [[ "$PREF_ART" == "$OTHER_ART" ]]; then
  OTHER_ART="suite-timings-scripts-1"
fi
FALLBACK_ART="suite-timings-scripts-11"
if [[ "$PREF_ART" == "$FALLBACK_ART" ]]; then
  FALLBACK_ART="suite-timings-scripts-10"
fi

FIXTURE_DIR=""
setup() {
  FIXTURE_DIR="$WORK/fx"
  rm -rf -- "$FIXTURE_DIR"
  mkdir -p "$FIXTURE_DIR/bin"
  : > "$FIXTURE_DIR/calls.log"

  cat > "$FIXTURE_DIR/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >> "$FIXTURE_DIR/calls.log"
jqargs=()
api_args=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --jq) jqargs+=("$2"); shift 2 ;;
    --paginate) shift ;;
    api) shift ;;
    *) api_args+=("$1"); shift ;;
  esac
done
url="${api_args[0]:-}"
target=""
case "$url" in
  repos/jikig-ai/soleur/pulls/14120)
    target="$FIXTURE_DIR/pr.json" ;;
  repos/jikig-ai/soleur/actions/workflows/ci.yml/runs*)
    target="$FIXTURE_DIR/runs.json" ;;
  repos/jikig-ai/soleur/actions/runs/*/artifacts*)
    id="$(printf '%s' "$url" | sed -nE 's#.*/runs/([0-9]+)/artifacts.*#\1#p')"
    target="$FIXTURE_DIR/arts-$id.json" ;;
  repos/jikig-ai/soleur/actions/artifacts/*/zip)
    aid="$(printf '%s' "$url" | sed -nE 's#.*/artifacts/([0-9]+)/zip.*#\1#p')"
    if [[ -f "$FIXTURE_DIR/art-$aid.zip" ]]; then
      cat "$FIXTURE_DIR/art-$aid.zip"
      exit 0
    fi
    [ -t 0 ] || cat >/dev/null
    echo "STUB-MISSING-FIXTURE: art-$aid.zip" >&2
    exit 64 ;;
  *)
    echo "STUB-UNEXPECTED: $url" >> "$FIXTURE_DIR/calls.log"
    [ -t 0 ] || cat >/dev/null
    exit 64 ;;
esac
if [[ ! -f "$target" ]]; then
  [ -t 0 ] || cat >/dev/null
  echo "STUB-MISSING-FIXTURE: $target" >&2
  exit 64
fi
if [[ "${#jqargs[@]}" -gt 0 ]]; then
  jq -r "${jqargs[0]}" < "$target"
else
  cat "$target"
fi
STUB
  chmod +x "$FIXTURE_DIR/bin/gh"
}

mk_pr() { # <state> <merged_at_json_value>
  local state="$1" merged="$2"
  printf '{"number": 14120, "state": "%s", "merged_at": %s}\n' "$state" "$merged" > "$FIXTURE_DIR/pr.json"
}

mk_runs() { # <id:created pairs...>
  {
    printf '{"workflow_runs": ['
    local first=1 pair
    for pair in "$@"; do
      [[ "$first" -eq 1 ]] || printf ','
      first=0
      printf '{"id": %s, "created_at": "%s", "conclusion": "success"}' \
        "${pair%%:*}" "${pair#*:}"
    done
    printf ']}\n'
  } > "$FIXTURE_DIR/runs.json"
}

mk_arts() { # <rid> <art_id:art_name pairs...>
  local rid="$1"; shift
  {
    printf '{"artifacts": ['
    local first=1 pair
    for pair in "$@"; do
      [[ "$first" -eq 1 ]] || printf ','
      first=0
      printf '{"id": %s, "name": "%s"}' "${pair%%:*}" "${pair#*:}"
    done
    printf ']}\n'
  } > "$FIXTURE_DIR/arts-$rid.json"
}

mk_zip() { # <aid> <tsv_content>
  local aid="$1" body="$2"
  python3 - "$FIXTURE_DIR" "$aid" "$body" <<'PY'
import os, sys, zipfile
d, aid, body = sys.argv[1], sys.argv[2], sys.argv[3]
with zipfile.ZipFile(os.path.join(d, f"art-{aid}.zip"), "w") as z:
    z.writestr("suite-timings.tsv", body)
PY
}

mk_zip_no_tsv() { # <aid>
  local aid="$1"
  python3 - "$FIXTURE_DIR" "$aid" <<'PY'
import os, sys, zipfile
d, aid = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(os.path.join(d, f"art-{aid}.zip"), "w") as z:
    z.writestr("other.txt", "no timings here\n")
PY
}

mk_zip_corrupt() { # <aid>
  local aid="$1"
  printf 'not-a-valid-zip-archive\n' > "$FIXTURE_DIR/art-$aid.zip"
}

mk_ok_run() { # <rid> <ms> [col3]
  local rid="$1" ms="$2" col3="${3-tmp_delta=0}"
  mk_arts "$rid" "${rid}01:$OTHER_ART" "${rid}02:$PREF_ART"
  mk_zip "${rid}01" "$(printf 'other-suite.test.sh\t250\ttmp_delta=0\n')"
  if [[ -n "$col3" ]]; then
    mk_zip "${rid}02" "$(printf 'unrelated.test.sh\t120\ttmp_delta=0\n%s\t%s\t%s\n' "$TARGET_SUITE" "$ms" "$col3")"
  else
    mk_zip "${rid}02" "$(printf '%s\t%s\n' "$TARGET_SUITE" "$ms")"
  fi
}

run_probe() { # [env overrides via exported vars] -> writes $FIXTURE_DIR/out.log, returns probe rc
  local rc=0
  local probe_path="$FIXTURE_DIR/bin:$PATH"
  env "PATH=$probe_path" \
    "GH_TOKEN=${TEST_GH_TOKEN-fake-token}" \
    "FIXTURE_DIR=$FIXTURE_DIR" \
    "SOLEUR_FT_EARLIEST=${SOLEUR_FT_EARLIEST:-}" \
    bash "$PROBE" > "$FIXTURE_DIR/out.log" 2>&1 || rc=$?
  return "$rc"
}

echo "=== debug-probe-residue-budget-13882 guard ==="

# --- Case 1: PASS boundary (<=10000 ms), pre-merge & docs-only ignored, preferred-leg 5 zips ---
setup
mk_pr "closed" '"2099-06-01T12:00:00Z"'
mk_runs \
  "9106:2099-06-06T12:00:00Z" \
  "9105:2099-06-05T12:00:00Z" \
  "9104:2099-06-04T12:00:00Z" \
  "9103:2099-06-03T12:00:00Z" \
  "9102:2099-06-02T12:00:00Z" \
  "9101:2099-06-01T18:00:00Z" \
  "9100:2099-06-01T06:00:00Z"
mk_ok_run 9106 820
mk_arts 9105  # docs-only merge_group run (0 suite-timings-scripts-* artifacts)
mk_ok_run 9104 1450
mk_ok_run 9103 2100
mk_ok_run 9102 10000
mk_ok_run 9101 990
mk_ok_run 9100 54648  # pre-merge (between earliest and merged_at) — MUST be ignored
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
zip_downloads="$(grep -c '/artifacts/.*/zip' "$FIXTURE_DIR/calls.log" || true)"
art_calls="$(grep -E '/actions/runs/.*/artifacts' "$FIXTURE_DIR/calls.log" | grep -vc '/zip' || true)"
art_paginated="$(grep -E '/actions/runs/.*/artifacts' "$FIXTURE_DIR/calls.log" | grep -v '/zip' | grep -c -- '--paginate' || true)"
cases=$((cases + 1))
if [[ "$rc" -eq 0 \
   && "$out" == *"PASS:"* \
   && "$out" == *"9106"* && "$out" == *"9104"* && "$out" == *"9103"* && "$out" == *"9102"* && "$out" == *"9101"* \
   && "$out" != *"9100"* \
   && "$out" == *"median=1450"* && "$out" == *"max=10000"* \
   && "$zip_downloads" -eq 5 \
   && "$art_calls" -gt 0 && "$art_calls" -eq "$art_paginated" ]]; then
  ok "PASS boundary (5 runs <=10000ms, pre-merge & docs-only ignored, preferred-leg 5 zip downloads, all paginated)"
else
  bad "PASS boundary failed: rc=$rc zips=$zip_downloads pag=$art_paginated/$art_calls out=[$out]"
fi

# --- Case 2: FAIL slow-VM spike (10001 ms) -----------------------------------------------------
setup
mk_pr "closed" '"2099-06-01T12:00:00Z"'
mk_runs \
  "9205:2099-06-06T12:00:00Z" \
  "9204:2099-06-05T12:00:00Z" \
  "9203:2099-06-04T12:00:00Z" \
  "9202:2099-06-03T12:00:00Z" \
  "9201:2099-06-02T12:00:00Z"
mk_ok_run 9205 900
mk_ok_run 9204 900
mk_ok_run 9203 10001
mk_ok_run 9202 900
mk_ok_run 9201 900
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 1 && "$out" == *"FAIL:"* && "$out" == *"9203"* && "$out" == *"10001"* ]]; then
  ok "FAIL on single slow-VM spike (10001ms > 10000ms cap despite 900ms median)"
else
  bad "FAIL spike case failed: rc=$rc out=[$out]"
fi

# --- Case 3: PR #14120 still open (merged_at=null) -> NOT YET (rc=2) ---------------------------
setup
mk_pr "open" "null"
mk_runs "9301:2099-06-02T12:00:00Z"
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 2 && "$out" == *"NOT YET"* && "$out" == *"14120"* ]]; then
  ok "PR #14120 still open -> NOT YET (rc=2)"
else
  bad "PR open case failed: rc=$rc out=[$out]"
fi

# --- Case 4: PR #14120 closed without merge -> CANNOT ESTABLISH (rc=3) -------------------------
setup
mk_pr "closed" "null"
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 3 && "$out" == *"CANNOT ESTABLISH"* && "$out" == *"14120"* ]]; then
  ok "PR #14120 closed without merge -> CANNOT ESTABLISH (rc=3)"
else
  bad "PR closed-unmerged case failed: rc=$rc out=[$out]"
fi

# --- Case 5: Pre-merge runs between earliest and merged_at ignored (<5 post-merge -> rc=2) -----
setup
mk_pr "closed" '"2099-06-05T00:00:00Z"'
mk_runs \
  "9407:2099-06-09T00:00:00Z" \
  "9406:2099-06-08T00:00:00Z" \
  "9405:2099-06-07T00:00:00Z" \
  "9404:2099-06-06T00:00:00Z" \
  "9403:2099-06-05T00:00:00Z" \
  "9402:2099-06-04T00:00:00Z" \
  "9401:2099-06-03T00:00:00Z"
for rid in 9407 9406 9405 9404 9403 9402 9401; do mk_ok_run "$rid" 800; done
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 2 && "$out" == *"NOT YET"* ]]; then
  ok "runs at or before PR #14120 merged_at excluded (4 of 5 post-merge -> NOT YET rc=2)"
else
  bad "pre-merge exclusion failed: rc=$rc out=[$out]"
fi

# --- Case 6: Docs-only run (0 artifacts) skipped (<5 qualifying -> rc=2) -----------------------
setup
mk_pr "closed" '"2099-06-01T00:00:00Z"'
mk_runs \
  "9505:2099-06-06T00:00:00Z" \
  "9504:2099-06-05T00:00:00Z" \
  "9503:2099-06-04T00:00:00Z" \
  "9502:2099-06-03T00:00:00Z" \
  "9501:2099-06-02T00:00:00Z"
mk_ok_run 9505 800; mk_ok_run 9504 800; mk_ok_run 9503 800; mk_ok_run 9502 800
mk_arts 9501
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 2 && "$out" == *"NOT YET"* ]]; then
  ok "docs-only run (0 timing artifacts) skipped as non-qualifying (4/5 -> NOT YET rc=2)"
else
  bad "docs-only case failed: rc=$rc out=[$out]"
fi

# --- Case 7: Partial-leg upload (valid zips without target suite) skipped -> NOT YET (rc=2) ----
setup
mk_pr "closed" '"2099-06-01T00:00:00Z"'
mk_runs \
  "9605:2099-06-06T00:00:00Z" \
  "9604:2099-06-05T00:00:00Z" \
  "9603:2099-06-04T00:00:00Z" \
  "9602:2099-06-03T00:00:00Z" \
  "9601:2099-06-02T00:00:00Z"
mk_ok_run 9605 800; mk_ok_run 9604 800; mk_ok_run 9603 800; mk_ok_run 9602 800
mk_arts 9601 "960101:$OTHER_ART"
mk_zip 960101 "$(printf 'some-other.test.sh\t300\ttmp_delta=0\n')"
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 2 && "$out" == *"NOT YET"* ]]; then
  ok "partial-leg upload missing target suite row skipped as non-qualifying (4/5 -> NOT YET rc=2)"
else
  bad "partial-leg case failed: rc=$rc out=[$out]"
fi

# --- Case 8: skip=affected and FAIL verdict rows ignored as non-qualifying -> NOT YET (rc=2) ---
setup
mk_pr "closed" '"2099-06-01T00:00:00Z"'
mk_runs \
  "9706:2099-06-07T00:00:00Z" \
  "9705:2099-06-06T00:00:00Z" \
  "9704:2099-06-05T00:00:00Z" \
  "9703:2099-06-04T00:00:00Z" \
  "9702:2099-06-03T00:00:00Z" \
  "9701:2099-06-02T00:00:00Z"
mk_ok_run 9706 800
mk_ok_run 9705 800
mk_ok_run 9704 800
mk_ok_run 9703 800
mk_ok_run 9702 100 "skip=affected"
mk_ok_run 9701 100 "FAIL"
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 2 && "$out" == *"NOT YET"* ]]; then
  ok "skip=affected and FAIL column-3 verdict rows rejected as non-qualifying (4/5 -> NOT YET rc=2)"
else
  bad "skip/FAIL verdict case failed: rc=$rc out=[$out]"
fi

# --- Case 9: Multi-leg fallback (target moved to non-preferred leg -> PASS rc=0) ---------------
setup
mk_pr "closed" '"2099-06-01T00:00:00Z"'
mk_runs \
  "9805:2099-06-06T00:00:00Z" \
  "9804:2099-06-05T00:00:00Z" \
  "9803:2099-06-04T00:00:00Z" \
  "9802:2099-06-03T00:00:00Z" \
  "9801:2099-06-02T00:00:00Z"
for pair in "9805:800" "9804:900" "9803:1000" "9802:1100" "9801:1200"; do
  rid="${pair%%:*}"; ms="${pair#*:}"
  mk_arts "$rid" "${rid}01:$PREF_ART" "${rid}02:$FALLBACK_ART"
  mk_zip "${rid}01" "$(printf 'other-suite.test.sh\t200\ttmp_delta=0\n')"
  mk_zip "${rid}02" "$(printf '%s\t%s\ttmp_delta=0\n' "$TARGET_SUITE" "$ms")"
done
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS:"* && "$out" == *"median=1000"* && "$out" == *"max=1200"* ]]; then
  ok "multi-leg fallback finds target row on non-preferred leg ($FALLBACK_ART -> PASS rc=0)"
else
  bad "multi-leg fallback failed: rc=$rc out=[$out]"
fi

# --- Case 10: Invalid / unset / non-calendar SOLEUR_FT_EARLIEST -> NOT YET (rc=2) --------------
setup
rc_unset=0; SOLEUR_FT_EARLIEST="" run_probe || rc_unset=$?
rc_now=0;   SOLEUR_FT_EARLIEST="now" run_probe || rc_now=$?
rc_cal=0;   SOLEUR_FT_EARLIEST="2026-02-31T00:00:00Z" run_probe || rc_cal=$?
cases=$((cases + 1))
if [[ "$rc_unset" -eq 2 && "$rc_now" -eq 2 && "$rc_cal" -eq 2 ]]; then
  ok "unset, non-canonical ('now'), and invalid-calendar ('2026-02-31T00:00:00Z') cutoff -> NOT YET (rc=2)"
else
  bad "invalid cutoff checks failed: unset=$rc_unset now=$rc_now cal=$rc_cal (want 2/2/2)"
fi

# --- Case 11: Unset GH_TOKEN -> NOT YET (rc=2) -------------------------------------------------
setup
rc=0
env -u GH_TOKEN "PATH=$FIXTURE_DIR/bin:$PATH" "FIXTURE_DIR=$FIXTURE_DIR" \
  "SOLEUR_FT_EARLIEST=2099-06-01T00:00:00Z" \
  bash "$PROBE" > "$FIXTURE_DIR/out.log" 2>&1 || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 2 && "$out" == *"NOT YET"* ]]; then
  ok "unset GH_TOKEN -> NOT YET (rc=2)"
else
  bad "unset GH_TOKEN failed: rc=$rc out=[$out]"
fi

# --- Case 12: gh api failure (PR / runs / artifacts / zip) -> CANNOT ESTABLISH (rc=3) ----------
setup  # missing pr.json
rc_pr=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc_pr=$?
setup; mk_pr "closed" '"2099-06-01T00:00:00Z"'  # missing runs.json
rc_runs=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc_runs=$?
setup; mk_pr "closed" '"2099-06-01T00:00:00Z"'; mk_runs "9901:2099-06-02T00:00:00Z"  # missing arts-9901.json
rc_arts=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc_arts=$?
setup; mk_pr "closed" '"2099-06-01T00:00:00Z"'; mk_runs "9901:2099-06-02T00:00:00Z"; mk_arts 9901 "990101:$PREF_ART"  # missing art-990101.zip
rc_zip=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc_zip=$?
cases=$((cases + 1))
if [[ "$rc_pr" -eq 3 && "$rc_runs" -eq 3 && "$rc_arts" -eq 3 && "$rc_zip" -eq 3 ]]; then
  ok "gh api failures (PR, runs, artifacts, zip) all fail closed -> CANNOT ESTABLISH (rc=3)"
else
  bad "gh api failure checks failed: pr=$rc_pr runs=$rc_runs arts=$rc_arts zip=$rc_zip (want 3/3/3/3)"
fi

# --- Case 13: Corrupt zip and zip missing suite-timings.tsv -> CANNOT ESTABLISH (rc=3) ---------
setup; mk_pr "closed" '"2099-06-01T00:00:00Z"'; mk_runs "9911:2099-06-02T00:00:00Z"; mk_arts 9911 "991101:$PREF_ART"
mk_zip_corrupt 991101
rc_corrupt=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc_corrupt=$?
setup; mk_pr "closed" '"2099-06-01T00:00:00Z"'; mk_runs "9912:2099-06-02T00:00:00Z"; mk_arts 9912 "991201:$PREF_ART"
mk_zip_no_tsv 991201
rc_notsv=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc_notsv=$?
cases=$((cases + 1))
if [[ "$rc_corrupt" -eq 3 && "$rc_notsv" -eq 3 ]]; then
  ok "corrupt zip and zip missing suite-timings.tsv -> CANNOT ESTABLISH (rc=3)"
else
  bad "corrupt/missing-tsv checks failed: corrupt=$rc_corrupt notsv=$rc_notsv (want 3/3)"
fi

# --- Case 14: Rule A xtrace refusal (bash -x) across GH_TOKEN / GITHUB_TOKEN / GH_ENTERPRISE_TOKEN ---
setup
xt_ok=1
xt_err=""
for var in GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN; do
  sentinel="SYNTHETIC_XTRACE_SENTINEL_${var}_99999"
  xt_rc=0
  xt_out="$(env -u GH_TOKEN -u GITHUB_TOKEN -u GH_ENTERPRISE_TOKEN "$var=$sentinel" \
    SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" \
    bash -x "$PROBE" 2>&1)" || xt_rc=$?
  if [[ "$xt_rc" -ne 78 || "$xt_out" == *"$sentinel"* ]]; then
    xt_ok=0
    xt_err="${xt_err} $var(rc=$xt_rc)"
  fi
done
cases=$((cases + 1))
if [[ "$xt_ok" -eq 1 ]]; then
  ok "Rule A xtrace refusal exits 78 with zero token leak across GH_TOKEN, GITHUB_TOKEN, GH_ENTERPRISE_TOKEN"
else
  bad "Rule A xtrace refusal failed:$xt_err"
fi

# --- ADR-193 accounting conservation (MUST precede MIN_CASES; unquoted $((pass + fail))) -------
if [[ $((pass + fail)) -ne "$cases" ]]; then
  printf '\n[FATAL] accounting: pass+fail (%d) != cases (%d).\n' "$((pass + fail))" "$cases" >&2
  echo "debug-probe-residue-budget-13882.test.sh: $pass passed, $fail failed ($cases rows)"
  exit 1
fi

# --- ADR-193 anti-vacuity floor (literal MIN_CASES directly above standalone multi-line if) ----
MIN_CASES=14
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf '\n[FATAL] anti-vacuity floor: only %d row(s) ran, expected >= %d.\n' "$cases" "$MIN_CASES" >&2
  echo "debug-probe-residue-budget-13882.test.sh: $pass passed, $fail failed ($cases rows)"
  exit 1
fi

echo "debug-probe-residue-budget-13882.test.sh: $pass passed, $fail failed ($cases rows)"
[[ "$fail" -eq 0 ]]
