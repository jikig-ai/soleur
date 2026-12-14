#!/usr/bin/env bash
# Guard for scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh — verifies the
# post-merge 5-run merge_group timing & ADR-242 repricing probe for #13881 across all 6 exit
# codes (0, 1, 2, 3, 5, 78) using hermetic staged fixtures under env -i.
#
# PROPERTY. The probe exits 0 ONLY when PR #14184 is merged, 5 post-merge green merge_group
# runs have median <= 180,000 ms AND max < 300,000 ms, AND $ROOT/scripts/suite-durations.tsv
# records the suite at <= 180,000 ms with src == measured.
#
# STUB. Only `gh` is stubbed on PATH; jq and python3 are real. Error arms drain stdin before
# exiting so ignored-SIGPIPE CI fidelity holds. Fixtures are staged under $FIXTURE_DIR/scripts/
# and executed via the staged probe copy (zero extra env vars in production probe).
set -uo pipefail
trap '' PIPE

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROBE_SRC="$HERE/no-tofu-ssh-mutation-runtime-13881.sh"
TARGET_SUITE="tests/scripts/no-tofu-ssh-mutation"
PREF_LEG_1B="7"
PREF_ART="suite-timings-scripts-6"
OTHER_ART="suite-timings-scripts-0"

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
trap 'rm -rf -- "$WORK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
ZIP_CACHE="$WORK/zip-cache"
mkdir -p "$ZIP_CACHE"

FIXTURE_DIR=""
STAGED_PROBE=""
setup() {
  FIXTURE_DIR="$WORK/fx"
  rm -rf -- "$FIXTURE_DIR"
  mkdir -p "$FIXTURE_DIR/bin" "$FIXTURE_DIR/scripts/followthroughs"
  cp "$PROBE_SRC" "$FIXTURE_DIR/scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh"
  chmod +x "$FIXTURE_DIR/scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh"
  STAGED_PROBE="$FIXTURE_DIR/scripts/followthroughs/no-tofu-ssh-mutation-runtime-13881.sh"
  : > "$FIXTURE_DIR/calls.log"

  # Default staged manifests: preferred leg 7 and repriced 180000 measured (tests override as needed).
  printf '# suite-shard-legs.tsv (fixture)\n%s\t%s\n' "$TARGET_SUITE" "$PREF_LEG_1B" \
    > "$FIXTURE_DIR/scripts/suite-shard-legs.tsv"
  printf '# suite-durations.tsv (fixture)\n%s\t180000\tmeasured\n' "$TARGET_SUITE" \
    > "$FIXTURE_DIR/scripts/suite-durations.tsv"

  cat > "$FIXTURE_DIR/bin/gh" <<'STUB'
#!/usr/bin/env bash
set -u
printf '%s\n' "$*" >> "$FIXTURE_DIR/calls.log"
jqargs=()
api_args=()
saw_paginate=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --jq) jqargs+=("$2"); shift 2 ;;
    --paginate) saw_paginate=1; shift ;;
    api) shift ;;
    -f|-F|-X|--method|--field|--raw-field)
      echo "STUB-UNEXPECTED-FLAG: $1" >> "$FIXTURE_DIR/calls.log"
      [ -t 0 ] || cat >/dev/null
      exit 64 ;;
    -*)
      echo "STUB-UNEXPECTED-OPT: $1" >> "$FIXTURE_DIR/calls.log"
      [ -t 0 ] || cat >/dev/null
      exit 64 ;;
    *) api_args+=("$1"); shift ;;
  esac
done
if [[ "${#api_args[@]}" -ne 1 ]]; then
  echo "STUB-UNEXPECTED-ARGC: ${api_args[*]}" >> "$FIXTURE_DIR/calls.log"
  [ -t 0 ] || cat >/dev/null
  exit 64
fi
url="${api_args[0]}"
target=""
case "$url" in
  "repos/jikig-ai/soleur/pulls/14184")
    target="$FIXTURE_DIR/pr.json" ;;
  "repos/jikig-ai/soleur/actions/workflows/ci.yml/runs?event=merge_group&status=completed&per_page=100")
    target="$FIXTURE_DIR/runs.json" ;;
  repos/jikig-ai/soleur/actions/runs/[0-9]*/artifacts\?per_page=100)
    if [[ "$saw_paginate" -ne 1 || "${#jqargs[@]}" -gt 0 ]]; then
      echo "STUB-UNEXPECTED-PAGINATE-OR-JQ: paginate=$saw_paginate jq=${#jqargs[@]}" >> "$FIXTURE_DIR/calls.log"
      [ -t 0 ] || cat >/dev/null
      exit 64
    fi
    id="$(printf '%s' "$url" | sed -nE 's#.*/runs/([0-9]+)/artifacts\?per_page=100$#\1#p')"
    target="$FIXTURE_DIR/arts-$id.json" ;;
  repos/jikig-ai/soleur/actions/artifacts/[0-9]*/zip)
    aid="$(printf '%s' "$url" | sed -nE 's#.*/artifacts/([0-9]+)/zip$#\1#p')"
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

set_durations() { # <raw_content>
  printf '%s' "$1" > "$FIXTURE_DIR/scripts/suite-durations.tsv"
}

mk_pr() { # <state> <merged_at_json_value>
  printf '{"number": 14184, "state": "%s", "merged_at": %s}\n' "$1" "$2" > "$FIXTURE_DIR/pr.json"
}

mk_runs() {
  {
    printf '{"workflow_runs": ['
    local first=1 rec rid created concl rest
    for rec in "$@"; do
      [[ "$first" -eq 1 ]] || printf ','
      first=0
      rid="${rec%%|*}"
      rest="${rec#*|}"
      if [[ "$rest" == *"|"* ]]; then
        created="${rest%%|*}"
        concl="${rest#*|}"
      else
        created="$rest"
        concl="success"
      fi
      printf '{"id": %s, "created_at": "%s", "conclusion": "%s"}' "$rid" "$created" "$concl"
    done
    printf ']}\n'
  } > "$FIXTURE_DIR/runs.json"
}

mk_arts() {
  local rid="$1"; shift
  {
    printf '{"artifacts": ['
    local first=1 pair aid rest aname exp
    for pair in "$@"; do
      [[ "$first" -eq 1 ]] || printf ','
      first=0
      aid="${pair%%:*}"
      rest="${pair#*:}"
      if [[ "$rest" == *":"* ]]; then
        aname="${rest%%:*}"
        exp="${rest#*:}"
      else
        aname="$rest"
        exp="false"
      fi
      printf '{"id": %s, "name": "%s", "expired": %s}' "$aid" "$aname" "$exp"
    done
    printf ']}\n'
  } > "$FIXTURE_DIR/arts-$rid.json"
}

mk_zip() {
  local aid="$1" body="$2" key cached
  key="$(printf '%s' "$body" | cksum | awk '{print $1 "_" $2}')"
  cached="$ZIP_CACHE/z-$key.zip"
  if [[ ! -f "$cached" ]]; then
    python3 -I - "$cached" "$body" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("suite-timings.tsv", sys.argv[2])
PY
  fi
  cp "$cached" "$FIXTURE_DIR/art-$aid.zip"
}

mk_zip_no_tsv() {
  local aid="$1" cached="$ZIP_CACHE/z-notsv.zip"
  if [[ ! -f "$cached" ]]; then
    python3 -I - "$cached" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("other.txt", "no timings here\n")
PY
  fi
  cp "$cached" "$FIXTURE_DIR/art-$aid.zip"
}

mk_zip_corrupt() {
  printf 'not-a-valid-zip-archive\n' > "$FIXTURE_DIR/art-$1.zip"
}

mk_ok_run() { # <rid> <ms> [extra_cols_tab_prefixed]
  local rid="$1" ms="$2" extra="${3-	tmp_delta=0}"
  mk_arts "$rid" "${rid}01:$OTHER_ART" "${rid}02:$PREF_ART"
  mk_zip "${rid}01" "$(printf 'other-suite\t250\ttmp_delta=0\n')"
  mk_zip "${rid}02" "$(printf 'unrelated\t120\ttmp_delta=0\n%s\t%s%s\n' "$TARGET_SUITE" "$ms" "$extra")"
}

run_probe() {
  local rc=0
  local probe_path="$FIXTURE_DIR/bin:$PATH"
  env -i \
    "PATH=$probe_path" \
    "HOME=$WORK" \
    "TMPDIR=$WORK" \
    "GH_TOKEN=${TEST_GH_TOKEN-fake-token}" \
    "FIXTURE_DIR=$FIXTURE_DIR" \
    "SOLEUR_FT_EARLIEST=${SOLEUR_FT_EARLIEST:-}" \
    bash "$STAGED_PROBE" </dev/null > "$FIXTURE_DIR/out.log" 2>&1 || rc=$?
  return "$rc"
}

echo "=== no-tofu-ssh-mutation-runtime-13881 guard ==="

# --- Case 1: PASS exact boundary (median==180000, max==299999, repriced 180000 measured) -------
setup
mk_pr "closed" '"2099-06-01T12:00:00Z"'
mk_runs \
  "9108|2099-06-08T12:00:00Z|failure" \
  "9106|2099-06-06T12:00:00Z" \
  "9105|2099-06-05T12:00:00Z" \
  "9104|2099-06-04T12:00:00Z" \
  "9103|2099-06-03T12:00:00Z" \
  "9102|2099-06-02T12:00:00Z" \
  "9101|2099-06-01T18:00:00Z" \
  "9107|2099-06-01T15:00:00Z" \
  "9100|2099-06-01T06:00:00Z"
mk_ok_run 9108 450000  # conclusion=failure -> ignored
mk_ok_run 9106 70000
mk_arts 9105           # docs-only merge_group run -> ignored
mk_ok_run 9104 90000
mk_ok_run 9103 180000
mk_ok_run 9102 299999
mk_ok_run 9101 250000 ""  # 2-column row also valid
mk_ok_run 9107 450000  # 6th older run -> must stop at MIN_RUNS=5
mk_ok_run 9100 450000  # pre-merge -> ignored
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
zip_downloads="$(grep -c '/artifacts/.*/zip' "$FIXTURE_DIR/calls.log" || true)"
unexpected_calls="$(grep -c 'STUB-UNEXPECTED' "$FIXTURE_DIR/calls.log" || true)"
art_calls="$(grep -E '/actions/runs/.*/artifacts' "$FIXTURE_DIR/calls.log" | grep -vc '/zip' || true)"
art_paginated="$(grep -E '/actions/runs/.*/artifacts' "$FIXTURE_DIR/calls.log" | grep -v '/zip' | grep -c -- '--paginate' || true)"
cases=$((cases + 1))
if [[ "$rc" -eq 0 && "$out" == *"PASS:"* && "$out" == *"median=180000ms"* && "$out" == *"max=299999ms"* \
   && "$out" == *"9106"* && "$out" != *"9100"* && "$out" != *"9107"* && "$out" != *"9108"* \
   && "$zip_downloads" -eq 5 && "$unexpected_calls" -eq 0 \
   && "$art_calls" -gt 0 && "$art_calls" -eq "$art_paginated" ]]; then
  ok "PASS boundary (median=180000ms, max=299999ms, repriced measured, 5 zips, all paginated, failed/pre-merge/6th ignored)"
else
  bad "PASS boundary failed: rc=$rc zips=$zip_downloads unexp=$unexpected_calls pag=$art_paginated/$art_calls out=[$out]"
fi

# --- Case 2: FAIL on max == 300000 (strict < 300000) EVEN WITH stale suite-durations.tsv -------
setup
set_durations "$(printf '# stale\n%s\t337702\tmeasured\n' "$TARGET_SUITE")"
mk_pr "closed" '"2099-06-01T12:00:00Z"'
mk_runs "9205|2099-06-06T00:00:00Z" "9204|2099-06-05T00:00:00Z" "9203|2099-06-04T00:00:00Z" "9202|2099-06-03T00:00:00Z" "9201|2099-06-02T00:00:00Z"
mk_ok_run 9205 80000; mk_ok_run 9204 80000; mk_ok_run 9203 300000; mk_ok_run 9202 80000; mk_ok_run 9201 80000
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 1 && "$out" == *"FAIL:"* && "$out" == *"max=300000ms"* ]]; then
  ok "FAIL on max == 300000ms (strict <300s boundary, precedes durations check)"
else
  bad "FAIL max==300000 failed: rc=$rc out=[$out]"
fi

# --- Case 3: FAIL on median == 180001 (all runs < 300000) EVEN WITH missing durations file -----
# Deleting suite-durations.tsv here pins exit-1 precedence over exit-3.
setup
rm -f "$FIXTURE_DIR/scripts/suite-durations.tsv"
mk_pr "closed" '"2099-06-01T12:00:00Z"'
mk_runs "9215|2099-06-06T00:00:00Z" "9214|2099-06-05T00:00:00Z" "9213|2099-06-04T00:00:00Z" "9212|2099-06-03T00:00:00Z" "9211|2099-06-02T00:00:00Z"
mk_ok_run 9215 100000; mk_ok_run 9214 150000; mk_ok_run 9213 180001; mk_ok_run 9212 200000; mk_ok_run 9211 210000
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 1 && "$out" == *"FAIL:"* && "$out" == *"median=180001ms"* ]]; then
  ok "FAIL on median == 180001ms despite max < 300000ms (precedes missing suite-durations.tsv exit-3)"
else
  bad "FAIL median==180001 failed: rc=$rc out=[$out]"
fi

# --- Case 4: ACTION REQUIRED (rc=5) when timing passes but suite-durations.tsv stale (337702 & 180001) ---
setup
set_durations "$(printf '# stale\n%s\t337702\tmeasured\n' "$TARGET_SUITE")"
mk_pr "closed" '"2099-06-01T12:00:00Z"'
mk_runs "9225|2099-06-06T00:00:00Z" "9224|2099-06-05T00:00:00Z" "9223|2099-06-04T00:00:00Z" "9222|2099-06-03T00:00:00Z" "9221|2099-06-02T00:00:00Z"
mk_ok_run 9225 65000; mk_ok_run 9224 70000; mk_ok_run 9223 75000; mk_ok_run 9222 95000; mk_ok_run 9221 120000
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
out_bytes="$(wc -c < "$FIXTURE_DIR/out.log" | tr -d ' ')"
set_durations "$(printf '# boundary\n%s\t180001\tmeasured\n' "$TARGET_SUITE")"
rc_b=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc_b=$?
out_b="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 5 && "$out" == *"ACTION REQUIRED:"* && "$out" == *"337702ms"* \
   && "$out" == *"--runs 5 --write"* && "$out" == *"--incremental --durations"* \
   && "$out" == *"9225"* && "$out" == *"9221"* && "$out_bytes" -lt 4096 \
   && "$rc_b" -eq 5 && "$out_b" == *"ACTION REQUIRED:"* && "$out_b" == *"180001ms"* ]]; then
  ok "ACTION REQUIRED (rc=5) on stale 337702ms & boundary 180001ms measured rows (<4KB, valid CLI)"
else
  bad "ACTION REQUIRED stale/boundary failed: rc=$rc rc_b=$rc_b bytes=$out_bytes out=[$out] out_b=[$out_b]"
fi

# --- Case 5: ACTION REQUIRED (rc=5) when src is floor or estimate ------------------------------
setup
set_durations "$(printf '# floor\n%s\t1746\tfloor\n' "$TARGET_SUITE")"
mk_pr "closed" '"2099-06-01T12:00:00Z"'
mk_runs "9235|2099-06-06T00:00:00Z" "9234|2099-06-05T00:00:00Z" "9233|2099-06-04T00:00:00Z" "9232|2099-06-03T00:00:00Z" "9231|2099-06-02T00:00:00Z"
mk_ok_run 9235 65000; mk_ok_run 9234 70000; mk_ok_run 9233 75000; mk_ok_run 9232 80000; mk_ok_run 9231 85000
rc_fl=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc_fl=$?
out_fl="$(cat "$FIXTURE_DIR/out.log")"
set_durations "$(printf '# estimate\n%s\t90000\testimate\n' "$TARGET_SUITE")"
rc_es=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc_es=$?
out_es="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc_fl" -eq 5 && "$out_fl" == *"ACTION REQUIRED:"* && "$out_fl" == *"(floor)"* \
   && "$out_fl" != *"--incremental --durations"* \
   && "$rc_es" -eq 5 && "$out_es" == *"ACTION REQUIRED:"* && "$out_es" == *"(estimate)"* \
   && "$out_es" != *"--incremental --durations"* ]]; then
  ok "ACTION REQUIRED (rc=5) when suite-durations.tsv src is floor or estimate (no hand-edit hint)"
else
  bad "ACTION REQUIRED floor/estimate failed: rc_fl=$rc_fl out_fl=[$out_fl] rc_es=$rc_es out_es=[$out_es]"
fi

# --- Case 6: PR #14184 still open -> NOT YET (rc=2) --------------------------------------------
setup
mk_pr "open" "null"
mk_runs "9301|2099-06-02T12:00:00Z"
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 2 && "$out" == *"NOT YET"* && "$out" == *"14184"* ]]; then
  ok "PR #14184 still open -> NOT YET (rc=2)"
else
  bad "PR open failed: rc=$rc out=[$out]"
fi

# --- Case 7: PR #14184 closed without merge -> CANNOT ESTABLISH (rc=3) -------------------------
setup
mk_pr "closed" "null"
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 3 && "$out" == *"CANNOT ESTABLISH"* && "$out" == *"14184"* ]]; then
  ok "PR #14184 closed without merge -> CANNOT ESTABLISH (rc=3)"
else
  bad "PR closed-unmerged failed: rc=$rc out=[$out]"
fi

# --- Case 8: Pre-merge runs excluded (4 post-merge + 2 pre-merge -> NOT YET rc=2) --------------
setup
mk_pr "closed" '"2099-06-05T00:00:00Z"'
mk_runs \
  "9406|2099-06-09T00:00:00Z" \
  "9405|2099-06-08T00:00:00Z" \
  "9404|2099-06-07T00:00:00Z" \
  "9403|2099-06-06T00:00:00Z" \
  "9402|2099-06-05T00:00:00Z" \
  "9401|2099-06-04T00:00:00Z"
mk_ok_run 9406 60000; mk_ok_run 9405 60000; mk_ok_run 9404 60000; mk_ok_run 9403 60000; mk_ok_run 9402 60000; mk_ok_run 9401 60000
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 2 && "$out" == *"NOT YET"* && "$out" == *"only 4 qualifying"* ]]; then
  ok "pre-merge runs excluded (<= merged_at; 4/5 -> NOT YET rc=2)"
else
  bad "pre-merge exclusion failed: rc=$rc out=[$out]"
fi

# --- Case 9: SOLEUR_FT_EARLIEST > merged_at enforced -> NOT YET (rc=2) -------------------------
setup
mk_pr "closed" '"2099-06-01T00:00:00Z"'
mk_runs \
  "9415|2099-06-09T00:00:00Z" \
  "9414|2099-06-08T00:00:00Z" \
  "9413|2099-06-07T00:00:00Z" \
  "9412|2099-06-06T00:00:00Z" \
  "9411|2099-06-05T00:00:00Z"
mk_ok_run 9415 60000; mk_ok_run 9414 60000; mk_ok_run 9413 60000; mk_ok_run 9412 60000; mk_ok_run 9411 60000
rc=0; SOLEUR_FT_EARLIEST="2099-06-05T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 2 && "$out" == *"NOT YET"* && "$out" == *"only 4 qualifying"* ]]; then
  ok "SOLEUR_FT_EARLIEST > merged_at enforced (created_at == earliest excluded; 4/5 -> rc=2)"
else
  bad "earliest > merged_at failed: rc=$rc out=[$out]"
fi

# --- Case 10: 0ms, SKIP, and 4th-column FAIL rows rejected -> NOT YET (rc=2) -------------------
setup
mk_pr "closed" '"2099-06-01T00:00:00Z"'
mk_runs \
  "9507|2099-06-08T00:00:00Z" \
  "9506|2099-06-07T00:00:00Z" \
  "9505|2099-06-06T00:00:00Z" \
  "9504|2099-06-05T00:00:00Z" \
  "9503|2099-06-04T00:00:00Z" \
  "9502|2099-06-03T00:00:00Z" \
  "9501|2099-06-02T00:00:00Z"
mk_ok_run 9507 60000; mk_ok_run 9506 60000; mk_ok_run 9505 60000; mk_ok_run 9504 60000
mk_ok_run 9503 0                   # 0 ms sentinel -> rejected
mk_ok_run 9502 60000 $'\tSKIP'     # col3 SKIP -> rejected
mk_ok_run 9501 60000 $'\ttmp_delta=0\tFAIL'  # col4 FAIL -> rejected
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 2 && "$out" == *"NOT YET"* && "$out" == *"only 4 qualifying"* ]]; then
  ok "0ms, col3 SKIP, and col4 FAIL rows rejected as non-qualifying (4/5 -> rc=2)"
else
  bad "0ms/SKIP/col4-FAIL rejection failed: rc=$rc out=[$out]"
fi

# --- Case 11: Re-run duplicate artifact tie-break (-id newest wins) & expired filtered ---------
setup
mk_pr "closed" '"2099-06-01T00:00:00Z"'
mk_runs "9605|2099-06-06T00:00:00Z" "9604|2099-06-05T00:00:00Z" "9603|2099-06-04T00:00:00Z" "9602|2099-06-03T00:00:00Z" "9601|2099-06-02T00:00:00Z"
mk_ok_run 9605 60000; mk_ok_run 9604 60000; mk_ok_run 9603 60000; mk_ok_run 9602 60000
mk_arts 9601 "960101:$PREF_ART:false" "960102:$PREF_ART:false" "960199:$PREF_ART:true"
mk_zip 960101 "$(printf '%s\t60000\ttmp_delta=0\n' "$TARGET_SUITE")"
mk_zip 960102 "$(printf '%s\t300000\ttmp_delta=0\n' "$TARGET_SUITE")"
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 1 && "$out" == *"FAIL:"* && "$out" == *"9601=300000ms"* ]]; then
  ok "re-run duplicate artifact picks newest non-expired id (-id tie-break -> FAIL rc=1; expired ignored)"
else
  bad "re-run tie-break failed: rc=$rc out=[$out]"
fi

# --- Case 12: Corrupt zip & missing suite-timings.tsv -> CANNOT ESTABLISH (rc=3) ---------------
setup
mk_pr "closed" '"2099-06-01T00:00:00Z"'
mk_runs "9701|2099-06-02T00:00:00Z"
mk_arts 9701 "970101:$PREF_ART"
mk_zip_corrupt 970101
rc_c=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc_c=$?
out_c="$(cat "$FIXTURE_DIR/out.log")"
mk_zip_no_tsv 970101
rc_m=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc_m=$?
out_m="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc_c" -eq 3 && "$out_c" == *"corrupt or missing suite-timings.tsv"* \
   && "$rc_m" -eq 3 && "$out_m" == *"corrupt or missing suite-timings.tsv"* ]]; then
  ok "corrupt zip & missing suite-timings.tsv -> CANNOT ESTABLISH (rc=3, exact diagnostic)"
else
  bad "corrupt/missing zip failed: rc_c=$rc_c out_c=[$out_c] rc_m=$rc_m out_m=[$out_m]"
fi

# --- Case 13: gh api failure -> CANNOT ESTABLISH (rc=3) ----------------------------------------
setup
# pr.json intentionally absent -> gh stub exits 64
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 3 && "$out" == *"CANNOT ESTABLISH: gh api pulls/14184 failed"* ]]; then
  ok "gh api failure -> CANNOT ESTABLISH (rc=3)"
else
  bad "gh api failure case failed: rc=$rc out=[$out]"
fi

# --- Case 14: Absent/missing-row/duplicate/2-col/0ms/unknown-src suite-durations.tsv -> rc=3 ---
setup
mk_pr "closed" '"2099-06-01T00:00:00Z"'
mk_runs "9805|2099-06-06T00:00:00Z" "9804|2099-06-05T00:00:00Z" "9803|2099-06-04T00:00:00Z" "9802|2099-06-03T00:00:00Z" "9801|2099-06-02T00:00:00Z"
mk_ok_run 9805 60000; mk_ok_run 9804 60000; mk_ok_run 9803 60000; mk_ok_run 9802 60000; mk_ok_run 9801 60000
rm -f "$FIXTURE_DIR/scripts/suite-durations.tsv"
rc_abs=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc_abs=$?; out_abs="$(cat "$FIXTURE_DIR/out.log")"
set_durations "$(printf '# empty\nother-suite\t1000\tmeasured\n')"
rc_mis=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc_mis=$?; out_mis="$(cat "$FIXTURE_DIR/out.log")"
set_durations "$(printf '%s\t60000\tmeasured\n%s\t70000\tmeasured\n' "$TARGET_SUITE" "$TARGET_SUITE")"
rc_dup=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc_dup=$?; out_dup="$(cat "$FIXTURE_DIR/out.log")"
set_durations "$(printf '%s\t60000\n' "$TARGET_SUITE")"
rc_col=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc_col=$?; out_col="$(cat "$FIXTURE_DIR/out.log")"
set_durations "$(printf '%s\t0\tmeasured\n' "$TARGET_SUITE")"
rc_zero=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc_zero=$?; out_zero="$(cat "$FIXTURE_DIR/out.log")"
set_durations "$(printf '%s\t60000\tbogus\n' "$TARGET_SUITE")"
rc_src=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc_src=$?; out_src="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc_abs" -eq 3 && "$out_abs" == *"not readable"* \
   && "$rc_mis" -eq 3 && "$out_mis" == *"ERR missing"* \
   && "$rc_dup" -eq 3 && "$out_dup" == *"ERR duplicate"* \
   && "$rc_col" -eq 3 && "$out_col" == *"ERR malformed"* \
   && "$rc_zero" -eq 3 && "$out_zero" == *"ERR bad-ms"* \
   && "$rc_src" -eq 3 && "$out_src" == *"ERR unknown-src"* ]]; then
  ok "suite-durations.tsv absent/missing/duplicate/2-col/0ms/unknown-src -> CANNOT ESTABLISH (rc=3, exact reasons)"
else
  bad "suite-durations.tsv validation failed: abs=$rc_abs([$out_abs]) mis=$rc_mis([$out_mis]) dup=$rc_dup([$out_dup]) col=$rc_col([$out_col]) zero=$rc_zero([$out_zero]) src=$rc_src([$out_src])"
fi

# --- Case 15: Missing GH_TOKEN & unset/non-canonical/invalid-calendar SOLEUR_FT_EARLIEST -> rc=2 -
setup
rc_tok=0; TEST_GH_TOKEN="" SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc_tok=$?; out_tok="$(cat "$FIXTURE_DIR/out.log")"
rc_uns=0; SOLEUR_FT_EARLIEST="" run_probe || rc_uns=$?; out_uns="$(cat "$FIXTURE_DIR/out.log")"
rc_bad=0; SOLEUR_FT_EARLIEST="2099-06-01" run_probe || rc_bad=$?; out_bad="$(cat "$FIXTURE_DIR/out.log")"
rc_cal=0; SOLEUR_FT_EARLIEST="2099-02-30T00:00:00Z" run_probe || rc_cal=$?; out_cal="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc_tok" -eq 2 && "$out_tok" == *"GH_TOKEN not set"* \
   && "$rc_uns" -eq 2 && "$out_uns" == *"SOLEUR_FT_EARLIEST unset"* \
   && "$rc_bad" -eq 2 && "$out_bad" == *"not canonical ISO-8601 UTC"* \
   && "$rc_cal" -eq 2 && "$out_cal" == *"not a valid calendar UTC timestamp"* ]]; then
  ok "missing GH_TOKEN and unset/non-canonical/invalid-calendar SOLEUR_FT_EARLIEST -> NOT YET (rc=2, exact reasons)"
else
  bad "prereq validation failed: tok=$rc_tok([$out_tok]) uns=$rc_uns([$out_uns]) bad=$rc_bad([$out_bad]) cal=$rc_cal([$out_cal])"
fi

# --- Case 16: Zip download cap (60) reached before MIN_RUNS -> NOT YET (rc=2) ------------------
# 6 runs x 12 artifacts each = 72 total (hits cap 60 on run 6 with 54 fewer gh/jq cycles).
setup
mk_pr "closed" '"2099-06-01T00:00:00Z"'
run_specs=()
for i in 1 2 3 4 5 6; do
  rid=$((99000 + i))
  day_pad="$(printf '%02d' $((i + 1)))"
  run_specs+=("${rid}|2099-06-${day_pad}T00:00:00Z")
  art_args=()
  for leg in 0 1 2 3 4 5 6 7 8 9 10 11; do
    aid=$((rid * 100 + leg))
    art_args+=("${aid}:suite-timings-scripts-${leg}")
    mk_zip "$aid" "$(printf 'other-suite\t100\ttmp_delta=0\n')"
  done
  mk_arts "$rid" "${art_args[@]}"
done
mk_runs "${run_specs[@]}"
rc=0; SOLEUR_FT_EARLIEST="2099-06-01T00:00:00Z" run_probe || rc=$?
out="$(cat "$FIXTURE_DIR/out.log")"
cases=$((cases + 1))
if [[ "$rc" -eq 2 && "$out" == *"zip download cap"* ]]; then
  ok "zip download cap (60) reached -> NOT YET (rc=2)"
else
  bad "zip cap case failed: rc=$rc out=[$out]"
fi

# --- Case 17: Rule A xtrace refusal across all 3 GitHub token vars + zero sentinel leakage -----
setup
_xt_ok=1
_xt_detail=""
for _tokvar in GH_TOKEN GITHUB_TOKEN GH_ENTERPRISE_TOKEN; do
  _sentinel="tok-sentinel-${_tokvar}-987654"
  _xt_rc=0
  env -i "PATH=$FIXTURE_DIR/bin:$PATH" "${_tokvar}=${_sentinel}" bash -x "$STAGED_PROBE" </dev/null > "$FIXTURE_DIR/out.log" 2>&1 || _xt_rc=$?
  _xt_out="$(cat "$FIXTURE_DIR/out.log")"
  if [[ "$_xt_rc" -ne 78 || "$_xt_out" != *"refusing to trace"* || "$_xt_out" == *"$_sentinel"* ]]; then
    _xt_ok=0
    _xt_detail="${_xt_detail} ${_tokvar}:rc=${_xt_rc}"
  fi
done
cases=$((cases + 1))
if [[ "$_xt_ok" -eq 1 ]]; then
  ok "Rule A xtrace refusal across GH_TOKEN/GITHUB_TOKEN/GH_ENTERPRISE_TOKEN -> exit 78 (zero token leak)"
else
  bad "xtrace refusal failed:${_xt_detail}"
fi

# --- ADR-193 accounting conservation (MUST precede MIN_CASES; unquoted $((pass + fail))) -------
if [[ $((pass + fail)) -ne "$cases" ]]; then
  printf '\n[FATAL] accounting: pass+fail (%d) != cases (%d).\n' "$((pass + fail))" "$cases" >&2
  echo "no-tofu-ssh-mutation-runtime-13881.test.sh: $pass passed, $fail failed ($cases rows)"
  exit 1
fi

# --- ADR-193 anti-vacuity floor (literal MIN_CASES directly above standalone multi-line if) ----
MIN_CASES=17
if [[ "$cases" -lt "$MIN_CASES" ]]; then
  printf '\n[FATAL] anti-vacuity floor: only %d row(s) ran, expected >= %d.\n' "$cases" "$MIN_CASES" >&2
  echo "no-tofu-ssh-mutation-runtime-13881.test.sh: $pass passed, $fail failed ($cases rows)"
  exit 1
fi

echo "no-tofu-ssh-mutation-runtime-13881.test.sh: $pass passed, $fail failed ($cases rows)"
[[ "$fail" -eq 0 ]]
