#!/usr/bin/env bash
# test-affected-derive-cache.test.sh — the cross-run derive cache (#9812).
#
# PROPERTY. `scripts/lib/test-affected-derive-cache.sh` lets a local `--affected` walk serve a
# registration's `_affected_classify` result from a per-record cache under `.soleur/cache/
# affected-derive/v<schema>/`, keyed on schema + derive-code hash + label + argv and validated
# against the recorded read-file blob ids and probe outcomes. The contract has three legs:
#
#   1. byte-identical replay — a hit restores _AC_CLASS, the ordered _AC_EDGES, the _AC_ESET
#      shadow and _AC_SUITE_FILE exactly as a fresh derive would;
#   2. exact invalidation — a changed read file, a flipped probe outcome, an argv change, a
#      corrupt or wrong-schema record each re-derive that record ONLY;
#   3. advisory-only — no cache failure path can narrow the selection or exit nonzero;
#      `SOLEUR_AFFECTED_DERIVE_CACHE=0` is the kill switch.
#
# ASSEMBLY. The derive block is EXTRACTED from the runner by content anchor — column-0
# `_AC_CLASS=""` through the closing brace of `_affected_derive`, plus the `_affected_classify`
# body — and eval'd in a subshell whose cwd is a synthesized git-init'd fixture tree (the derive's
# probes resolve against cwd; `git hash-object` inside the fixture is the read-hasher). The cache
# lib is sourced verbatim. The floor asserts `declare -F _affected_classify_cached` after the
# eval+source: a missed anchor or an absent lib must not pass vacuously.
#
# AUTHORING (work/SKILL.md): never `producer | grep -q` under pipefail; capture rc on its own
# line; `cases` is incremented at the call site. Fixture git needs only
# `git init` + `hash-object` — no commits, no config.

# shellcheck disable=SC2016,SC2086 # fixture text and eval'd snippets are single-quoted on purpose (their $ must not expand here); form strings split into argv words on purpose
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUNNER="$REPO_ROOT/scripts/test-all.sh"
CACHELIB="$REPO_ROOT/scripts/lib/test-affected-derive-cache.sh"
export TMPDIR="${TMPDIR:-/var/tmp}"
TESTROOT="$(mktemp -d -t affected-derive-cache.XXXXXXXX)" || exit 2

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
assert_fixture_dir "$TESTROOT"
cleanup() { rm -rf "$TESTROOT"; }
trap cleanup EXIT INT TERM HUP

PASS=0; FAIL=0; cases=0; SKIPPED=0
pass() { PASS=$((PASS + 1)); echo "  [ok] $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  [FAIL] $1" >&2; }

# Instrument self-test: both verdict helpers must move their counters.
_sp=$PASS; _sf=$FAIL
pass "instrument self-test" >/dev/null 2>&1
fail "instrument self-test" >/dev/null 2>&1
if (( PASS != _sp + 1 )) || (( FAIL != _sf + 1 )); then
  echo "[FATAL] instrument self-test failed" >&2; exit 1
fi
PASS=$_sp; FAIL=$_sf

# ---- extraction floor -------------------------------------------------------------------------------
# Same anchors as test-affected-derive.test.sh: the block opens on the column-0 `_AC_CLASS=""`
# declaration and ends at the first column-0 `}` after `_affected_derive() {`; the classifier body is
# appended separately. The probe/read RECORDING wrappers (_affected_probe, _affected_rec_read) live
# INSIDE that span, so the extraction carries them.
DERIVE_SRC="$TESTROOT/derive-block.sh"
awk '/^_AC_CLASS=""$/ && !s {s=1} s {print} s && /^_affected_derive\(\) \{/ {d=1} d && /^\}$/ {exit}' "$RUNNER" > "$DERIVE_SRC"
awk '/^_affected_classify\(\) \{/ {s=1} s {print} s && /^\}$/ {exit}' "$RUNNER" >> "$DERIVE_SRC"

# Run a snippet in a fixture tree: cache_run <fixture-dir> <snippet>. The subshell gets the derive
# block, the classifier and the cache lib; TEST_GROUP=all + _PRINT_AFFECTED=0 reproduce the walk's
# call context (the wrapper declines every other one).
cache_run() {
  ( cd "$1" && set -uo pipefail &&
    TEST_GROUP=all && _PRINT_AFFECTED=0 &&
    _wt_missing_die() { :; } &&
    eval "$(cat "$DERIVE_SRC")" &&
    source "$REPO_ROOT/scripts/lib/affected-glob.sh" &&
    source "$CACHELIB" &&
    eval "$2" )
}

cases=$((cases + 1))
_floor_out="$(cache_run "$TESTROOT" 'declare -F _affected_classify_cached >/dev/null && declare -F _affected_probe >/dev/null && declare -F _affected_rec_read >/dev/null && declare -F _adc_store >/dev/null && echo FOUND' 2>&1)"
if [[ "$_floor_out" == "FOUND" ]] && (( $(wc -c < "$DERIVE_SRC") > 4000 )); then
  pass "floor: derive block extracts by content anchor and the cache lib defines the wrapper ($(wc -c < "$DERIVE_SRC")B block)"
else
  fail "floor: extraction+source produced '${_floor_out}' (${#_floor_out}B), block $(wc -c < "$DERIVE_SRC") bytes"
fi

# ---- fixture tree ------------------------------------------------------------------------------------
# A git repo (hash-object needs one), the five code-hash marker files the lib hashes, and one suite
# with a two-file closure. `git init` output is silenced; no commit is needed — hash-object reads the
# worktree bytes.
FX="$TESTROOT/fx"
assert_fixture_dir "$FX"
mkdir -p "$FX/scripts/lib" "$FX/lib" "$FX/app"
git -C "$FX" init -q
for _cf in scripts/test-all.sh scripts/lib/test-affected-paths.sh scripts/lib/test-relevance-paths.sh scripts/lib/test-affected-derive-cache.sh scripts/lib/affected-glob.sh; do
  printf 'marker v1\n' > "$FX/$_cf"
done
printf 'source "lib/helper.sh"\nbash lib/tool.sh\n' > "$FX/suite.test.sh"
printf 'source lib/dep.sh\n'                        > "$FX/lib/helper.sh"
: > "$FX/lib/dep.sh"
: > "$FX/lib/tool.sh"
: > "$FX/unrelated.txt"

# Emit a canonical record of the classify result + cache counters for a run.
_SNAP='printf "CLASS=%s\nEDGES=%s\nESET=%s\nSF=%s\nH=%s M=%s D=%s\n" \
  "${_AC_CLASS-}" "${_AC_EDGES[*]-}" "${_AC_ESET-}" "${_AC_SUITE_FILE-}" \
  "${_ADC_HITS-0}" "${_ADC_MISSES-0}" "${_ADC_DERIVED-0}"'

# T1 — byte-identical replay: a fresh-process classify on an unchanged tree hits the record written
# by the cold run and returns the identical class/edges/shadow/suite_file.
cases=$((cases + 1))
_a="$(cache_run "$FX" "_affected_classify_cached mysuite bash suite.test.sh; $_SNAP" 2>/dev/null)"
_b="$(cache_run "$FX" "_affected_classify_cached mysuite bash suite.test.sh; $_SNAP" 2>/dev/null)"
_a_state="$(printf '%s\n' "$_a" | grep -v '^[HMD]=')"; _b_state="$(printf '%s\n' "$_b" | grep -v '^[HMD]=')"
_b_ctr="$(printf '%s\n' "$_b" | grep '^H=')"
if [[ -n "$_a_state" && "$_a_state" == "$_b_state" && "$_b_ctr" == "H=1 M=0 D=0" ]]; then
  pass "T1: warm-process classify replays byte-identical state (hit, 0 misses, 0 re-derives)"
else
  fail "T1: cold=[${_a//$'\n'/|}] warm=[${_b//$'\n'/|}]"
fi

# T2 — in-closure edit re-derives only that record: edit a file the derive READ (lib/helper.sh),
# leaving argv and other records untouched.
cases=$((cases + 1))
printf 'source lib/dep.sh\nsource lib/tool2.sh\n' > "$FX/lib/helper.sh"
: > "$FX/lib/tool2.sh"
_c="$(cache_run "$FX" "_affected_classify_cached mysuite bash suite.test.sh; $_SNAP" 2>/dev/null)"
if grep -q 'tool2' <<<"$_c" && grep -q '^H=0 M=0 D=1$' <<<"$_c"; then
  pass "T2: editing a recorded read re-derives the record (new edge visible, D=1)"
else
  fail "T2: warm=[${_c//$'\n'/|}]"
fi

# T3 — a file created at a recorded-MISS probe path invalidates the record.
cases=$((cases + 1))
: > "$FX/lib/suite.sh"   # a stem-candidate probe path (lib/ + suite stem) that missed at record time
_d="$(cache_run "$FX" "_affected_classify_cached mysuite bash suite.test.sh; $_SNAP" 2>/dev/null)"
if grep -q 'suite\.sh' <<<"$_d" && grep -q '^H=0 M=0 D=1$' <<<"$_d"; then
  pass "T3: creating a file at a recorded-miss probe path re-derives (D=1)"
else
  fail "T3: warm=[${_d//$'\n'/|}]"
fi

# T4 — unrelated edit still hits: a file the derive never read or probed.
cases=$((cases + 1))
printf 'changed\n' >> "$FX/unrelated.txt"
_e="$(cache_run "$FX" "_affected_classify_cached mysuite bash suite.test.sh; $_SNAP" 2>/dev/null)"
if grep -q '^H=1 M=0 D=0$' <<<"$_e"; then
  pass "T4: an edit to an unread/unprobed file serves the cache (H=1)"
else
  fail "T4: warm=[${_e//$'\n'/|}]"
fi

# Reference state for the degrade rows: the last-good derive is _d's (post-T3, i.e. lib/suite.sh
# exists and helper.sh pulls dep+tool2). Every fallback below must reproduce it byte-identically.
_gold_state="$(printf '%s\n' "$_d" | grep -v '^[HMD]=')"

# T5 — corrupt record falls back to a fresh derive with identical output, in two legs: (a) payload
# appended AFTER the `end` trailer — the post-trailer guard must reject it, and (b) a truncated
# record — the missing `end`/`sum` trailer must reject it. Each re-derives and re-stores a clean
# record for the next leg.
cases=$((cases + 1))
_recdir="$FX/.soleur/cache/affected-derive"
_corrupt_rc=0
_rfile="$(find "$_recdir" -name '*.rec' -type f -print -quit 2>/dev/null)" || _corrupt_rc=$?
if [[ -z "$_rfile" ]]; then _corrupt_rc=9; fi
if (( _corrupt_rc == 0 )); then
  printf 'edge\tCORTEX-MARKER-NEVER-A-REAL-EDGE\n' >> "$_rfile"   # leg a: post-trailer garbage
  _f1="$(cache_run "$FX" "_affected_classify_cached mysuite bash suite.test.sh; $_SNAP" 2>/dev/null)"
  _f1_state="$(printf '%s\n' "$_f1" | grep -v '^[HMD]=')"
  _rfile="$(find "$_recdir" -name '*.rec' -type f -print -quit 2>/dev/null)"
  head -c 200 "$_rfile" > "$_rfile.trunc" && mv "$_rfile.trunc" "$_rfile"   # leg b: truncation
  _f2="$(cache_run "$FX" "_affected_classify_cached mysuite bash suite.test.sh; $_SNAP" 2>/dev/null)"
  _f2_state="$(printf '%s\n' "$_f2" | grep -v '^[HMD]=')"
  if [[ "$_f1_state" == "$_gold_state" && "$_f2_state" == "$_gold_state" ]] \
    && grep -q '^H=0 M=1 D=0$' <<<"$_f1" \
    && grep -q '^H=0 M=1 D=0$' <<<"$_f2"; then
    pass "T5: post-trailer garbage and truncated records both miss and re-derive the identical state"
  else
    fail "T5: post-trailer=[${_f1//$'\n'/|}] truncated=[${_f2//$'\n'/|}]"
  fi
else
  fail "T5: no record file found under $_recdir to corrupt (find rc=$_corrupt_rc)"
fi

# T6 — wrong schema field falls back: a record claiming another schema refuses at parse.
cases=$((cases + 1))
_rfile2="$(find "$_recdir" -name '*.rec' -type f -print -quit 2>/dev/null)"
if [[ -n "$_rfile2" ]]; then
  # sed -i.bak + rm: the only prior in-place convention in scripts/ — works on BSD and GNU alike.
  sed -i.bak 's/^schema	.*/schema	vWRONG/' "$_rfile2" && rm -f "$_rfile2.bak"
  _g="$(cache_run "$FX" "_affected_classify_cached mysuite bash suite.test.sh; $_SNAP" 2>/dev/null)"
  if grep -q '^H=0 M=1 D=0$' <<<"$_g"; then
    pass "T6: a wrong-schema record misses and re-derives"
  else
    fail "T6: warm=[${_g//$'\n'/|}]"
  fi
else
  fail "T6: no record file to corrupt"
fi

# T7 — kill switch: SOLEUR_AFFECTED_DERIVE_CACHE=0 derives fresh, writes nothing (the record count
# must not move — a switch that wrote would poison anyway).
cases=$((cases + 1))
_recs_before="$(find "$_recdir" -name '*.rec' -type f | wc -l | tr -d ' ')"
_h="$(cache_run "$FX" "SOLEUR_AFFECTED_DERIVE_CACHE=0; export SOLEUR_AFFECTED_DERIVE_CACHE; _affected_classify_cached mysuite bash suite.test.sh; $_SNAP" 2>/dev/null)"
_recs_after="$(find "$_recdir" -name '*.rec' -type f | wc -l | tr -d ' ')"
_h_state="$(printf '%s\n' "$_h" | grep -v '^[HMD]=')"
if [[ "$_h_state" == "$_gold_state" && "$_recs_before" == "$_recs_after" ]] \
  && grep -q '^H=0 M=0 D=0$' <<<"$_h"; then
  pass "T7: kill switch derives fresh, serves identical state, touches no counter, writes no record"
else
  fail "T7: warm=[${_h//$'\n'/|}]"
fi

# T8 — argv change is a key change: same label, different argv misses and re-derives.
cases=$((cases + 1))
_i="$(cache_run "$FX" "_affected_classify_cached mysuite bash suite.test.sh --verbose; $_SNAP" 2>/dev/null)"
if grep -q '^H=0 M=1 D=0$' <<<"$_i"; then
  pass "T8: changed argv misses (key includes the verbatim argv)"
else
  fail "T8: warm=[${_i//$'\n'/|}]"
fi

# T9 — unreadable cache dir degrades to plain derive: identical state, no nonzero exit, at most one
# stderr note. chmod 000 on the cache root blocks traversal, so BOTH the record read and the store's
# mkdir/mv fail — the two failure legs in one row. (As root the chmod is a no-op and the row still
# verifies via the state/rc/notes assertions.)
cases=$((cases + 1))
chmod 000 "$_recdir" 2>/dev/null || true
_j="$(cache_run "$FX" "_affected_classify_cached mysuite bash suite.test.sh; $_SNAP" 2>"$TESTROOT/t9.err")"
_j_rc=$?
_j_state="$(printf '%s\n' "$_j" | grep -v '^[HMD]=')"
_j_notes=$(wc -l < "$TESTROOT/t9.err" | tr -d ' ')
chmod 700 "$_recdir" 2>/dev/null || true
if [[ "$_j_state" == "$_gold_state" && $_j_rc -eq 0 && "$_j_notes" -le 1 ]]; then
  pass "T9: unwritable cache dir degrades (identical state, rc=0, ${_j_notes} stderr note(s))"
else
  fail "T9: rc=$_j_rc notes=$_j_notes state=[${_j//$'\n'/|}]"
fi

# T10 — input-site census: every filesystem input the extracted derive span can consult is either
# routed through `_affected_probe`/`_affected_rec_read`, inside the recorder's own body (`$_pp`), or
# the named `_wt_missing_die` liveness exemption — and every `_[a-z_]+` callee the span reaches is
# defined INSIDE the span (so the code hash covers it) or on the pinned boundary list. A site added
# later WITHOUT recording must fail here — the guard against silent invalidation weakening.
cases=$((cases + 1))
# Probe census: a site is a file-test predicate in [ / [[ / test syntax — in ANY position including
# after && / || / ! inside a compound test (`[[ -n "$p" && -e "$p" ]]` must be caught). The
# predicate class is the full file-test set plus -nt/-ot/-ef, not just e/f/d — a future -x or -s
# site is an unrecorded input the same way. `sed -e` flags and grep `-e` patterns never sit behind
# a test-opener token, so they stay unflagged.
_census_bad="$(grep -nE '(\[\[?|&&|\|\||!|(^|[^_[:alnum:]])test[[:space:]])[[:space:]]*(-[abcdefghkprstuwxGLNOS]|-nt|-ot|-ef)[[:space:]]' "$DERIVE_SRC" \
  | grep -vE '^[0-9]+:[[:space:]]*#|\$_pp|_wt_missing_die|_affected_(probe|rec_read)')"
# Read census: every file-content read must be the funnel read — "$_f" inside
# _affected_file_edges_uncached, recorded via _affected_rec_read at the _affected_file_edges entry.
# Outside the funnel flag mapfile/readarray/$(<f)/source/dot-source, cat and kin with a path
# operand, grep/sed/awk taking a $-variable operand, and `< FILE` redirect reads; inside the funnel
# a primitive on any variable OTHER than $_f reads unrecorded bytes. (Residual: exotic primitives
# — git show, backtick-cat, eval-indirection — are outside this window; the probe census plus the
# bench are the deeper net.)
_reads_bad="$(awk '
  /^[[:space:]]*#/ {next}
  /^_affected_file_edges_uncached\(\)/ {inf=1}
  inf && /^\}$/ {inf=0}
  !inf && (/mapfile|readarray|\$\([<]/ ||
           /(^|[^_[:alnum:]])(source|\.)[[:space:]]+["'"'"'$\/A-Za-z_.]/ ||
           /(^|[[:space:]])(cat|head|tail|wc|sort|uniq|cmp|diff|comm|perl|python|python3|jq|dd|iconv|xargs)[[:space:]]+["'"'"'$\/.A-Za-z_]/ ||
           /(grep|sed|awk)[[:space:]][^|;><]*\$\{?[A-Za-z_]/ ||
           /done[[:space:]]*<[^<(]|(^|[^_])read[[:space:]][^;|]*<[^<(]/) {print NR": "$0; next}
  inf && /(grep|sed|awk|cat|head|tail|wc|mapfile|readarray)[[:space:]][^|;><]*\$\{?[A-Za-z_]/ && !/\$_f/ {print NR": funnel-read-not-on-$_f: "$0}
' "$DERIVE_SRC")"
if [[ -n "$_reads_bad" ]]; then
  _census_bad="${_census_bad:+${_census_bad} || }read-sites: ${_reads_bad}"
fi
# Boundary census: the derive-family functions (_affected_*, _wt_*) defined OUTSIDE the extracted
# span must be exactly the pinned boundary set — a NEW out-of-span helper would escape both the
# code hash and every census above.
_defs_all="$(grep -oE '^_[a-z_]+\(' "$RUNNER" | tr -d '(' | sort -u)"
_defs_span="$(grep -oE '^_[a-z_]+\(' "$DERIVE_SRC" | tr -d '(' | sort -u)"
_affected_out="$(comm -23 <(printf '%s\n' "$_defs_all") <(printf '%s\n' "$_defs_span") | grep -E '^(_affected|_wt_)')"
if [[ "$_affected_out" != $'_affected_emit_receipt\n_affected_feed_advice\n_wt_missing_die' ]]; then
  _census_bad="${_census_bad:+${_census_bad} || }out-of-span derive-family defs drifted: ${_affected_out//$'\n'/,}"
fi
# The lib's own span-extraction must not go silently partial — both awk legs must produce output
# on the real runner or the code hash quietly drops half the derive.
_s1="$(awk '/^_AC_CLASS=""$/ && !s {s=1} s {print} s && /^_affected_derive\(\) \{/ {d=1} d && /^\}$/ {exit}' "$RUNNER")"
_s2="$(awk '/^_affected_classify\(\) \{/ {s=1} s {print} s && /^\}$/ {exit}' "$RUNNER")"
if [[ ${#_s1} -lt 4096 || -z "$_s2" ]]; then
  _census_bad="${_census_bad:+${_census_bad} || }lib extraction anchors drifted (s1=${#_s1}B s2=${#_s2}B)"
fi
if [[ -z "$_census_bad" ]]; then
  _probe_calls=$(grep -c '_affected_probe [efd] ' "$DERIVE_SRC")
  if (( _probe_calls >= 7 )); then
    pass "T10: census — every probe/read/callee in the derive span is recorded, exempt, or boundary-pinned (${_probe_calls} recorded sites)"
  else
    fail "T10: census clean but only ${_probe_calls} recorded probe sites (<7 — instrumentation dropped?)"
  fi
else
  fail "T10: unrecorded input site(s) in the derive span: ${_census_bad//$'\n'/ || }"
fi

# T11 — the runner emits the AFFECTED_DERIVE_CACHE counters line at walk end (AC8's observability
# leg) and the walk's SUITE_COMMAND arm routes through the wrapper. Anchored on the call shapes, not
# bare names, so comments can't satisfy them.
cases=$((cases + 1))
if grep -qF 'AFFECTED_DERIVE_CACHE\tstate=%s\thits=%d' "$RUNNER" \
  && grep -qF '_affected_classify_cached "${_aff_fields[1]}"' "$RUNNER"; then
  pass "T11: runner emits AFFECTED_DERIVE_CACHE state=/hits=/misses=/derived= and routes the walk through the wrapper"
else
  fail "T11: runner lacks the emit line or the wrapper call site"
fi

# T12 — the runner actually sources the lib through $_ADC_LIB (the degrade-never-block arm): a
# missing/absent lib must leave plain classify reachable. Anchored on the source call.
cases=$((cases + 1))
if grep -qF 'source "$_ADC_LIB"' "$RUNNER"; then
  pass "T12: runner sources scripts/lib/test-affected-derive-cache.sh"
else
  fail "T12: runner never sources the cache lib"
fi

# T13 — memo-consumer invalidation (review P1): two registrations sharing one helper, classified in
# ONE process so the second consumes the first's _FE_FILES memo. The helper names a path that does
# not exist at extraction — the probe-miss must land in BOTH records, so creating the file later
# re-derives the memo-consumer too, not just the extractor. Without the _FE_PROBESETS slice the
# consumer's record would validate forever and serve an edge set missing the created file.
cases=$((cases + 1))
FX2="$TESTROOT/fx2"
assert_fixture_dir "$FX2"
mkdir -p "$FX2/scripts/lib" "$FX2/lib"
git -C "$FX2" init -q
for _cf in scripts/test-all.sh scripts/lib/test-affected-paths.sh scripts/lib/test-relevance-paths.sh scripts/lib/test-affected-derive-cache.sh scripts/lib/affected-glob.sh; do
  printf 'marker v1\n' > "$FX2/$_cf"
done
printf 'source "lib/helper.sh"\n' > "$FX2/suite.test.sh"
printf 'source "lib/helper.sh"\n' > "$FX2/suite2.test.sh"
printf 'source lib/dep.sh\nsource lib/maybe.sh\n' > "$FX2/lib/helper.sh"
: > "$FX2/lib/dep.sh"   # dep.sh exists; maybe.sh deliberately does NOT
# Cold-run both registrations in one process — s2 consumes s1's helper.sh memo.
cache_run "$FX2" "_affected_classify_cached s1 bash suite.test.sh; _affected_classify_cached s2 bash suite2.test.sh" >/dev/null 2>&1
: > "$FX2/lib/maybe.sh"   # the recorded-miss probe path now exists
_k="$(cache_run "$FX2" "_affected_classify_cached s2 bash suite2.test.sh; $_SNAP" 2>/dev/null)"
if grep -q 'maybe' <<<"$_k" && grep -q '^H=0 M=0 D=1$' <<<"$_k"; then
  pass "T13: memo-consumer's record carries the extractor's probe slice (created file re-derives it)"
else
  fail "T13: memo-consumer warm=[${_k//$'\n'/|}]"
fi

# T13b to T13e (#13221): a record lists EVERY probe its result depended on, however the probe reached it.
mk_cache_fx() { # mk_cache_fx <dir>: an empty fixture repo with the five code-hash marker files
  assert_fixture_dir "$1"
  mkdir -p "$1/scripts/lib" "$1/lib"
  git -C "$1" init -q
  local _m
  for _m in scripts/test-all.sh scripts/lib/test-affected-paths.sh scripts/lib/test-relevance-paths.sh scripts/lib/test-affected-derive-cache.sh scripts/lib/affected-glob.sh; do
    printf 'marker v1\n' > "$1/$_m"
  done
}
# Records written so far in the fixture the snippet runs in.
_RECN='recn() { find .soleur/cache/affected-derive -name "*.rec" -type f 2>/dev/null | wc -l | tr -d " "; }'

# T13b: lib/a.sh and lib/b.sh name the SAME missing file. `suite` reaches a then b, so the probe is already in its
# record when b is extracted; `other` reaches only b and replays b's saved slice. That slice must still carry the
# probe, or `other` keeps serving its cached, narrower edge set after the file is created. The warm hit before the
# file exists is the control: without it a record that never validates would pass the re-derive assertion.
cases=$((cases + 1))
FX13B="$TESTROOT/fx13b"
mk_cache_fx "$FX13B"
printf 'source lib/a.sh\nsource lib/b.sh\n' > "$FX13B/suite.test.sh"
printf 'source lib/b.sh\n'                  > "$FX13B/other.test.sh"
printf 'source lib/missing.sh\n' > "$FX13B/lib/a.sh"
printf 'source lib/missing.sh\n' > "$FX13B/lib/b.sh"
cache_run "$FX13B" "_affected_classify_cached suite bash suite.test.sh; _affected_classify_cached other bash other.test.sh" >/dev/null 2>&1
_t13b1="$(cache_run "$FX13B" "_affected_classify_cached other bash other.test.sh; $_SNAP" 2>/dev/null)"
: > "$FX13B/lib/missing.sh"
_t13b2="$(cache_run "$FX13B" "_affected_classify_cached other bash other.test.sh; $_SNAP" 2>/dev/null)"
if grep -q '^H=1 M=0 D=0$' <<<"$_t13b1" && grep -q '^H=0 M=0 D=1$' <<<"$_t13b2" && grep -q 'lib/missing\.sh' <<<"$_t13b2"; then
  pass "T13b: a helper's saved slice keeps a probe an earlier helper already made (created file re-derives the consumer)"
else
  fail "T13b: control=[${_t13b1//$'\n'/|}] after=[${_t13b2//$'\n'/|}]"
fi

# T13c: a tab operand cannot be written into a record, so every registration that reaches lib/bad.sh must refuse to
# store, including the second one, which only REPLAYS it from the memo. The last count is the other direction: a
# poisoned file must not stop a clean one, extracted in the same registration, from being cached later.
cases=$((cases + 1))
FX13C="$TESTROOT/fx13c"
mk_cache_fx "$FX13C"
printf "load 'lib/x\ty.sh'\n"       > "$FX13C/lib/bad.sh"
printf 'source lib/leaf.sh\n'       > "$FX13C/lib/good.sh"
: > "$FX13C/lib/leaf.sh"
printf 'source lib/bad.sh\nsource lib/good.sh\n' > "$FX13C/both.test.sh"
printf 'source lib/bad.sh\n'                     > "$FX13C/badonly.test.sh"
printf 'source lib/good.sh\n'                    > "$FX13C/goodonly.test.sh"
_t13c="$(cache_run "$FX13C" "$_RECN"'
  _affected_classify_cached both bash both.test.sh;         printf "%s," "$(recn)"
  _affected_classify_cached badonly bash badonly.test.sh;   printf "%s," "$(recn)"
  _affected_classify_cached goodonly bash goodonly.test.sh; printf "%s" "$(recn)"' 2>/dev/null)"
if [[ "$_t13c" == "0,0,1" ]]; then
  pass "T13c: a poisoned helper blocks its extractor AND its memo consumer, and nothing else (records 0,0,1)"
else
  fail "T13c: records after each classify '$_t13c' (want 0,0,1)"
fi

# T13d: the store itself, driven directly. store_one <pre-command> <entry...> prints STORED:<probe lines>|<distinct
# probe lines> or REFUSED. An entry is kind<TAB>rc<TAB>path; one array element may hold several, newline-separated.
FX13D="$TESTROOT/fx13d"
mk_cache_fx "$FX13D"
store_one() {
  local _pre="$1"; shift
  assert_fixture_dir "$FX13D"
  rm -rf "$FX13D/.soleur"
  T13D_PRE="$_pre" cache_run "$FX13D" '
    _adc_init || { echo NOINIT; exit 0; }
    _AC_CLASS=edge:derived; _AC_EDGES=(^lib/x.sh); _AC_SUITE_FILE=x.sh
    _ADC_REC_BAD=0; _ADC_REC_READS=(); _ADC_REC_PROBES=('"$(printf '%q ' "$@")"')
    eval "$T13D_PRE"
    _adc_store lbl abc123
    unset -f awk
    r="$_ADC_DIR/abc123.rec"
    if [[ -f "$r" ]]; then echo "STORED:$(grep -c "^probe" "$r")|$(grep "^probe" "$r" | sort -u | wc -l | tr -d " ")"; else echo REFUSED; fi' 2>/dev/null
}
_T=$'\t' _N=$'\n'
t13d() { # t13d <id> <want> <what> <pre-command> <entry...>
  local _id="$1" _want="$2" _what="$3" _got; shift 3
  _got="$(store_one "$@")"
  if [[ "$_got" == "$_want" ]]; then pass "$_id: $_what ($_got)"; else fail "$_id: $_what: got '$_got' (want '$_want')"; fi
}
cases=$((cases + 1)); t13d T13d-1 'STORED:1|1' "one valid entry is stored" : "e${_T}0${_T}lib/a.sh"
cases=$((cases + 1)); t13d T13d-2 'STORED:2|2' "a two-line slice is stored as two probes" : "e${_T}0${_T}lib/a.sh${_N}e${_T}1${_T}lib/b.sh"
cases=$((cases + 1)); t13d T13d-3 REFUSED "a two-field entry after a valid one refuses the record" : "e${_T}0${_T}lib/a.sh" "e${_T}1"
cases=$((cases + 1)); t13d T13d-4 REFUSED "a slice whose second line is short refuses the record" : "e${_T}0${_T}lib/a.sh${_N}e${_T}1"
cases=$((cases + 1)); t13d T13d-5 REFUSED "one path with two results refuses the record" : "e${_T}0${_T}lib/a.sh" "e${_T}1${_T}lib/a.sh"
cases=$((cases + 1)); t13d T13d-6 REFUSED "a failing awk refuses the record even when it printed everything" 'awk() { command awk "$@"; return 2; }' "e${_T}0${_T}lib/a.sh"
cases=$((cases + 1)); t13d T13d-7 'STORED:2|2' "a repeated entry is written once, and another kind on that path is not a conflict" : "e${_T}0${_T}lib/a.sh" "f${_T}1${_T}lib/a.sh" "e${_T}0${_T}lib/a.sh"

cases=$((cases + 1)); t13d T13d-8 REFUSED "a record already marked bad is refused before its probes are read" '_ADC_REC_BAD=1' "e${_T}0${_T}lib/a.sh"
cases=$((cases + 1)); t13d T13d-9 REFUSED "one hash for two reads refuses the record" '_ADC_REC_READS=(lib/a.sh lib/b.sh); _adc_git() { cat >/dev/null; echo 0123abcd; }' "e${_T}0${_T}lib/a.sh"
cases=$((cases + 1)); t13d T13d-10 REFUSED "a path holding a tab (four fields) refuses the record" : "e${_T}0${_T}lib/a.sh" "e${_T}0${_T}lib/b${_T}c.sh"

# T13e: an always_on registration makes no probe at all. An empty probe list is a complete list, so it must be stored.
cases=$((cases + 1))
_t13e1="$(cache_run "$FX13D" "$_RECN"'; ALWAYS_ON_SUITES=(ratchet); a="$(recn)"; _affected_classify_cached ratchet bash x.sh; printf "%s>%s %s" "$a" "$(recn)" "${#_ADC_REC_PROBES[@]}"' 2>/dev/null)"
_t13e2="$(cache_run "$FX13D" "ALWAYS_ON_SUITES=(ratchet); _affected_classify_cached ratchet bash x.sh; $_SNAP" 2>/dev/null)"
if [[ "$_t13e1" =~ ^([0-9]+)\>([0-9]+)\ 0$ ]] && (( BASH_REMATCH[2] == BASH_REMATCH[1] + 1 )) \
  && grep -q '^CLASS=always_on$' <<<"$_t13e2" && grep -q '^H=1 M=0 D=0$' <<<"$_t13e2"; then
  pass "T13e: a registration with no probe stores a record and hits when warm"
else
  fail "T13e: records/probes '$_t13e1', warm=[${_t13e2//$'\n'/|}]"
fi

# T14 — dispatch guards: the wrapper must bypass the cache (and write nothing) outside the
# all-group selection-walk context — TEST_GROUP≠all, and receipt mode (_PRINT_AFFECTED=1), whose
# edge set is deliberately partial and must never be minted into a record.
cases=$((cases + 1))
_recs_t14="$(find "$_recdir" -name '*.rec' -type f | wc -l | tr -d ' ')"
_t14a="$(cache_run "$FX" "TEST_GROUP=webplat; _affected_classify_cached mysuite bash suite.test.sh; $_SNAP" 2>/dev/null)"
_t14b="$(cache_run "$FX" "_affected_emit_receipt() { :; }; _PRINT_AFFECTED=1; _affected_classify_cached mysuite bash suite.test.sh; $_SNAP" 2>/dev/null)"
_recs_t14b="$(find "$_recdir" -name '*.rec' -type f | wc -l | tr -d ' ')"
if grep -q '^H=0 M=0 D=0$' <<<"$_t14a" \
  && grep -q '^H=0 M=0 D=0$' <<<"$_t14b" \
  && [[ "$_recs_t14" == "$_recs_t14b" ]]; then
  pass "T14: dispatch guards — TEST_GROUP/receipt contexts skip the cache and write nothing"
else
  fail "T14: group=[${_t14a//$'\n'/|}] receipt=[${_t14b//$'\n'/|}] recs $_recs_t14->$_recs_t14b"
fi

# T15 — cross-worktree refusal: a record minted in FX must never validate under FX2 even with
# identical code markers, label, and argv — the worktree field refuses it (AC6 leg).
cases=$((cases + 1))
# The record's FILENAME is its key — pick the canonical argv's record by computing the key in-fixture
# (a same-label record under different argv shares the label but lands at a different key).
_canon_key="$(cache_run "$FX" "_adc_init; _adc_key mysuite bash suite.test.sh" 2>/dev/null)"
_rec_src="$_recdir/v1/$_canon_key.rec"
_fx2dir="$FX2/.soleur/cache/affected-derive/v1"
if [[ -f "$_rec_src" && -d "$_fx2dir" ]]; then
  cp "$_rec_src" "$_fx2dir/"
  _m="$(cache_run "$FX2" "_affected_classify_cached mysuite bash suite.test.sh; $_SNAP" 2>/dev/null)"
  if grep -q '^H=0 M=1 D=0$' <<<"$_m"; then
    pass "T15: a record copied across worktrees misses (worktree field refuses foreign records)"
  else
    fail "T15: warm=[${_m//$'\n'/|}]"
  fi
else
  fail "T15: no FX record to copy or FX2 cache dir missing"
fi

# T16 — in-body corruption: flip a byte inside the class field (record still parses, all field
# checks pass) — the `sum` trailer must catch what structure checks cannot. Re-derives and heals.
cases=$((cases + 1))
_rfile3="$_recdir/v1/$_canon_key.rec"
if [[ -f "$_rfile3" ]]; then
  sed -i.bak 's/^class	.*/class	edge:forged-never-a-class/' "$_rfile3" && rm -f "$_rfile3.bak"
  _n="$(cache_run "$FX" "_affected_classify_cached mysuite bash suite.test.sh; $_SNAP" 2>/dev/null)"
  _n_state="$(printf '%s\n' "$_n" | grep -v '^[HMD]=')"
  if [[ "$_n_state" == "$_gold_state" ]] && grep -q '^H=0 M=1 D=0$' <<<"$_n"; then
    pass "T16: a checksum-mismatched record misses and re-derives the identical state"
  else
    fail "T16: warm=[${_n//$'\n'/|}]"
  fi
else
  fail "T16: no record file to corrupt"
fi

# T17 — argv key collision shape: ('a|b','c') and ('a','b|c') join to the identical string under a
# delimiter scheme — length-prefixing keeps them distinct, and the record count discriminates.
cases=$((cases + 1))
_recs_t17="$(find "$_recdir" -name '*.rec' -type f | wc -l | tr -d ' ')"
cache_run "$FX" "_affected_classify_cached argvshape bash suite.test.sh 'a|b' 'c'" >/dev/null 2>&1
cache_run "$FX" "_affected_classify_cached argvshape bash suite.test.sh 'a' 'b|c'" >/dev/null 2>&1
_recs_t17b="$(find "$_recdir" -name '*.rec' -type f | wc -l | tr -d ' ')"
if (( _recs_t17b == _recs_t17 + 2 )); then
  pass "T17: ('a b') vs ('a','b') mint two distinct records (length-prefixed argv)"
else
  fail "T17: record count $_recs_t17 -> $_recs_t17b (expected +2)"
fi

# T18 — recorded-HIT probe flips to missing: remove a file the derive probed-and-read at record
# time. Both the probe outcome and the read hash drift — the record must re-derive, and the edge
# must leave the replayed set. (Last FX row: this mutates the fixture's gold state.)
cases=$((cases + 1))
rm -f "$FX/lib/tool.sh"
_o="$(cache_run "$FX" "_affected_classify_cached mysuite bash suite.test.sh; $_SNAP" 2>/dev/null)"
if grep -q '^H=0 M=0 D=1$' <<<"$_o" && ! grep -q 'tool\.sh' <<<"$_o"; then
  pass "T18: deleting a recorded-hit file re-derives (D=1, edge leaves the set)"
else
  fail "T18: warm=[${_o//$'\n'/|}]"
fi

# T19 — tab-separated invocation line (#14159): Pass 2 splits on both spaces and tabs
# (`IFS=$' \t' read -ra`), so a tab-separated invocation (`bash<TAB>lib/dep.sh`) derives
# `lib/dep.sh` AND a tab-bearing quoted regex on an invocation line does not arrive as a
# single tab-contaminated probe operand that poisons _ADC_REC_BAD=1.
cases=$((cases + 1))
FX3="$TESTROOT/fx3"
assert_fixture_dir "$FX3"
mkdir -p "$FX3/scripts/lib" "$FX3/lib"
git -C "$FX3" init -q
for _cf in scripts/test-all.sh scripts/lib/test-affected-paths.sh scripts/lib/test-relevance-paths.sh scripts/lib/test-affected-derive-cache.sh scripts/lib/affected-glob.sh; do
  printf 'marker v1\n' > "$FX3/$_cf"
done
printf 'bash\tlib/dep.sh\nbash -c '\''grep -q "^find\t/proc\t.*\t-lname\t/dev/dm-3\t" /dev/null'\''\n' > "$FX3/tab-suite.test.sh"
: > "$FX3/lib/dep.sh"
_t19a="$(cache_run "$FX3" "_affected_classify_cached tabsuite bash tab-suite.test.sh; printf 'BAD=%d\n' \"\${_ADC_REC_BAD:-0}\"; $_SNAP" 2>/dev/null)"
_t19b="$(cache_run "$FX3" "_affected_classify_cached tabsuite bash tab-suite.test.sh; $_SNAP" 2>/dev/null)"
if grep -q '^BAD=0$' <<<"$_t19a" && grep -q 'lib/dep\.sh' <<<"$_t19a" \
   && grep -q '^H=1 M=0 D=0$' <<<"$_t19b" && grep -q 'lib/dep\.sh' <<<"$_t19b"; then
  pass "T19: tab-separated invocation derives edge without poisoning _ADC_REC_BAD and hits cache on 2nd call"
else
  fail "T19: cold=[${_t19a//$'\n'/|}] warm=[${_t19b//$'\n'/|}]"
fi

# T20: every file the derive's answer comes from is part of the key. Editing any one of them must miss, then hit again.
# The list is written out: read from the lib, it could not show that a file is absent from it.
cases=$((cases + 1))
FX20="$TESTROOT/fx20"
mk_cache_fx "$FX20"
printf 'source lib/dep.sh\n' > "$FX20/suite.test.sh"
: > "$FX20/lib/dep.sh"
t20_run() { cache_run "$FX20" "_affected_classify_cached s bash suite.test.sh; $_SNAP" 2>/dev/null | grep '^H='; }
_t20_bad=""
[[ "$(t20_run)" == "H=0 M=1 D=0" && "$(t20_run)" == "H=1 M=0 D=0" ]] || _t20_bad=" (control: cold miss, then warm hit)"
for _cf in scripts/test-all.sh scripts/lib/test-affected-paths.sh scripts/lib/test-relevance-paths.sh scripts/lib/test-affected-derive-cache.sh scripts/lib/affected-glob.sh; do
  printf 'marker v2\n' >> "$FX20/$_cf"
  _t20a="$(t20_run)"; _t20b="$(t20_run)"
  [[ "$_t20a" == "H=0 M=1 D=0" && "$_t20b" == "H=1 M=0 D=0" ]] || _t20_bad="$_t20_bad $_cf=[$_t20a|$_t20b]"
done
if [[ -z "$_t20_bad" ]]; then pass "T20: an edit to any of the five derive-code files misses once, then hits"; else fail "T20:$_t20_bad"; fi

# T10b: the other half of T10's boundary census. T10 compares the functions the RUNNER defines; a function the span
# calls can also come from a lib the runner sources, and then that lib must be in the key. The glob classifier is the
# one known case, so finding none means the census is broken, not that the span is clean. It sees a lib whose path is
# assigned to a `_*LIB=` or `_*lib=` variable and a function defined as `name()` at the start of a line, no other shape.
cases=$((cases + 1))
_span_code="$(grep -vE '^[[:space:]]*#' "$DERIVE_SRC")"
_t10b_keyed="$(cache_run "$TESTROOT" 'printf "%s\n" "${_ADC_CODEFILES[@]}"')"
_t10b_bad=""; _t10b_seen=""; _t10b_libs=0
while IFS= read -r _lib; do
  _t10b_libs=$((_t10b_libs + 1))
  while IFS= read -r _fn; do
    [[ -n "$_fn" ]] || continue
    grep -qE "(^|[^A-Za-z0-9_])${_fn}([^A-Za-z0-9_]|\$)" <<<"$_span_code" || continue
    _t10b_seen="$_t10b_seen $_fn"
    grep -qxF "scripts/lib/$_lib" <<<"$_t10b_keyed" || _t10b_bad="$_t10b_bad $_fn($_lib)"
  done < <(grep -oE '^[A-Za-z_][A-Za-z0-9_]*\(\)' "$REPO_ROOT/scripts/lib/$_lib" | tr -d '()')
done < <(grep -vE '^[[:space:]]*#' "$RUNNER" | grep -E '^[[:space:]]*_[A-Za-z_]*(LIB|lib)=' | grep -oE '/lib/[A-Za-z0-9._-]+\.sh' | sed 's|^/lib/||' | sort -u)
if [[ -z "$_t10b_bad" && " $_t10b_seen " == *" _affected_glob_split "* ]] && (( _t10b_libs >= 11 )); then
  pass "T10b: every function the derive span calls from a lib behind a _*LIB= variable is in the key (${_t10b_seen# }; $_t10b_libs libs)"
else
  fail "T10b: called from a lib outside the key:${_t10b_bad:- none}; seen:${_t10b_seen:- none}; libs=$_t10b_libs"
fi

# T21/T22: the runner's lib-loading block, run as it stands in a copy of scripts/lib. `declare -p` answers for an
# exported string as it does for a declared list, so a variable left in the caller's shell could stand in for a
# suite's declaration and be stored under a key that does not name it.
LOADFX="$TESTROOT/load"
assert_fixture_dir "$LOADFX"
mkdir -p "$LOADFX/lib"
cp "$REPO_ROOT"/scripts/lib/*.sh "$LOADFX/lib/"
awk '/^_REL_LIB=/ {s=1} /^# --- Whole-selection cache/ {exit} s {print}' "$RUNNER" > "$LOADFX/load.sh"
printf '%s\n' 'case "$1" in lists) for _n in $(compgen -v | grep -E "^(AFFECTED_[A-Z0-9_]*|ALWAYS_ON_SUITES|CLOSURE_LEAF_FILES)$"); do declare -p "$_n"; done ;; flags) echo "$_AFF_LIB_OK $_ADC_LIB_OK ${_ADC_REC-unset}" ;; esac' >> "$LOADFX/load.sh"
load_run() { ( cd "$LOADFX" && env "${@:2}" bash -euo pipefail load.sh "$1" 2>/dev/null ); }
_stray=(AFFECTED_STRAY_SUITE_PATHS=lib/x.sh AFFECTED_CONSUMED_EDGES=stray ALWAYS_ON_SUITES=stray CLOSURE_LEAF_FILES=stray)
cases=$((cases + 1))
_t21a="$(load_run lists _NOOP=1)"; _t21b="$(load_run lists "${_stray[@]}")"
_t21c="$(load_run lists AFFECTED_TESTS_SUT=keep | grep -c '^declare -x AFFECTED_TESTS_SUT=' || true)"
if [[ "$(grep -c '_PATHS=' <<<"$_t21a")" -ge 100 && "$_t21a" == "$_t21b" && "$_t21c" == "1" ]]; then
  pass "T21: declaration lists exported by the caller are ignored, and other AFFECTED_ variables are left alone"
else
  fail "T21: lists=$(grep -c '_PATHS=' <<<"$_t21a") sut-kept=$_t21c differing=[$(comm -13 <(sort <<<"$_t21a") <(sort <<<"$_t21b") | cut -c1-90 | tr '\n' ';')]"
fi
# T23: bash 3.2 lists environment names that are no identifiers, and `unset -v` fails on one: the block must go on. It can only fail on bash 3.2; bash 5 imports no such name.
cases=$((cases + 1))
_t23="$(load_run lists 'AFFECTED_foo-bar_PATHS=x' 'AFFECTED_foo.bar_PATHS=x' "${_stray[@]}" | grep -vE 'AFFECTED_foo[-.]bar')"
if [[ -n "$_t21a" && "$_t23" == "$_t21a" ]]; then pass "T23: an exported name that is no identifier does not stop the lib loading"; else fail "T23: ${#_t23} bytes of lists (want ${#_t21a})"; fi
# T22: with the libs gone, an exported list must not read as "index present", nor an exported flag as "recording on".
cases=$((cases + 1))
_t22a="$(load_run flags _NOOP=1)"
rm -f "$LOADFX/lib/test-affected-paths.sh" "$LOADFX/lib/test-affected-derive-cache.sh"
_t22b="$(load_run flags "${_stray[@]}" _ADC_REC=1)"
if [[ "$_t22a" == "1 1 0" && "$_t22b" == "0 0 0" ]]; then
  pass "T22: with the libs absent, exported variables cannot fake the index or switch recording on"
else
  fail "T22: index/cache/recording with libs '$_t22a' (want '1 1 0'), without '$_t22b' (want '0 0 0')"
fi
# T24: nor may an exported FUNCTION: the two checks ask only whether a name is defined. One lib at a time is absent.
cases=$((cases + 1))
cp "$REPO_ROOT"/scripts/lib/*.sh "$LOADFX/lib/"
fake_run() { # fake_run <absent lib>: the flags when the caller exported a function named like the lib's entry point
  assert_fixture_dir "$LOADFX"
  rm -f "$LOADFX/lib/$1"
  # shellcheck disable=SC2317,SC2329 # exported for the child, never called here
  ( _affected_glob_split() { :; }; _affected_split() { :; }; _affected_classify_cached() { :; }
    export -f _affected_glob_split _affected_split _affected_classify_cached; load_run flags _NOOP=1 )
  cp "$REPO_ROOT/scripts/lib/$1" "$LOADFX/lib/"
}
_t24a="$(fake_run affected-glob.sh)"; _t24b="$(fake_run test-affected-derive-cache.sh)"; _t24c="$(load_run flags _NOOP=1)"
if [[ "$_t24a" == "0 1 0" && "$_t24b" == "1 0 0" && "$_t24c" == "1 1 0" ]]; then
  pass "T24: an exported function cannot stand in for the absent glob lib or the absent cache lib"
else
  fail "T24: index/cache/recording without the glob lib '$_t24a' (want '0 1 0'), without the cache lib '$_t24b' (want '1 0 0'), with both '$_t24c' (want '1 1 0')"
fi

# T25: bash's compatibility level changes what the extraction patterns match, so a record made under one level must miss
# under another.
cases=$((cases + 1))
_t25a="$(t20_run)"
_t25b="$(cache_run "$FX20" "BASH_COMPAT=4.2; _affected_classify_cached s bash suite.test.sh; $_SNAP" 2>/dev/null | grep '^H=')"
if [[ "$_t25a" == "H=1 M=0 D=0" && "$_t25b" == "H=0 M=1 D=0" ]]; then pass "T25: a record is not served to a run with another BASH_COMPAT"; else fail "T25: same level '$_t25a' (want a hit), another level '$_t25b' (want a miss)"; fi

# T26 (#14651): a glob lib that defines only one of its two functions is no index, and an exported function cannot fill the gap.
cases=$((cases + 1))
half_run() { # half_run <function the lib lacks>: the flags while the caller exports a function of that name
  assert_fixture_dir "$LOADFX"
  printf 'unset -f %s\n' "$1" >> "$LOADFX/lib/affected-glob.sh"
  # shellcheck disable=SC2317,SC2329 # exported for the child, never called here
  ( _affected_glob_split() { :; }; _affected_split() { :; }
    # The appended line removes the exported one too, so these two arms show only that both names are asked for; _t26c holds the unset.
    export -f _affected_glob_split _affected_split; load_run flags _NOOP=1 )
  cp "$REPO_ROOT/scripts/lib/affected-glob.sh" "$LOADFX/lib/"
}
_t26a="$(half_run _affected_glob_split)"; _t26b="$(half_run _affected_split)"
# An old lib does not unset the name, it just never defines it: cut the function out of the copy.
awk '/^_affected_split\(\) \{/ {s=1} !s {print} s && /^\}$/ {s=0}' "$REPO_ROOT/scripts/lib/affected-glob.sh" > "$LOADFX/lib/affected-glob.sh"
_t26n="$(grep -c '^_affected_split()' "$REPO_ROOT/scripts/lib/affected-glob.sh" || true)/$(grep -c '^_affected_split()' "$LOADFX/lib/affected-glob.sh" || true)"
# shellcheck disable=SC2317,SC2329 # exported for the child, never called here
_t26c="$( _affected_split() { :; }; export -f _affected_split; load_run flags _NOOP=1 )"
cp "$REPO_ROOT/scripts/lib/affected-glob.sh" "$LOADFX/lib/"
if [[ "$_t26n" == "1/0" && "$_t26a" == "0 1 0" && "$_t26b" == "0 1 0" && "$_t26c" == "0 1 0" ]]; then
  pass "T26: a glob lib without either function reads as index missing, whatever the caller exported"
else
  fail "T26: anchors $_t26n, without the classifier '$_t26a', without the split helper '$_t26b', old lib and an exported split helper '$_t26c' (want '0 1 0' each)"
fi

# T27 (#14651): two suites in one process reach a file whose read was broken. The first extraction leaves its partial edges in the
# per-file memo; the second replays them without touching the tool, so it must refuse to store as well. Suite `three` is classified
# before them and stores: without it a run that never stores anything would pass.
cases=$((cases + 1))
FX27="$TESTROOT/fx27"
mk_cache_fx "$FX27"
assert_fixture_dir "$FX27"
mkdir -p "$FX27/bin"
printf 'source lib/shared.sh\n' > "$FX27/one.test.sh"
printf 'source lib/shared.sh\n' > "$FX27/two.test.sh"
printf 'source lib/leaf.sh\n' > "$FX27/three.test.sh"
printf 'source lib/leaf.sh\n' > "$FX27/lib/shared.sh"
: > "$FX27/lib/leaf.sh"
{ printf '#!/usr/bin/env bash\ncase "$*" in *"load[[:space:]]+"*" lib/shared.sh") echo hit >> bin/log; kill -KILL $$ ;; esac\n'
  printf 'exec %q "$@"\n' "$(command -v grep)"; } > "$FX27/bin/grep"
chmod +x "$FX27/bin/grep"
_t27="$(PATH="$FX27/bin:$PATH" cache_run "$FX27" "$_RECN"'; for s in three one two; do _affected_classify_cached $s bash $s.test.sh; printf "%s;" "$(recn)"; done' 2>/dev/null)"
if [[ "$_t27" == "1;1;1;" && "$(wc -l < "$FX27/bin/log" | tr -d ' ')" == 1 ]]; then
  pass "T27: a suite that replays a broken read stores no record, as the suite that read it"
else
  fail "T27: records after each suite '$_t27' (want '1;1;1;'), stand-in hits $(cat "$FX27/bin/log" 2>/dev/null | wc -l)"
fi

# T28 (#14651): a write that fails while the record is written. The stand-in printf loses the line of one edge when its output is a
# regular file (the record); a pipe gets every byte, so the checksum sees what was meant. <status> is what it returns then: a full
# disk says 1, a lost write 0. The sum refuses both, so this row does not hold the check of the status. The next run must miss and
# derive both edges again. Expected edges are written out here.
FX28="$TESTROOT/fx28"
mk_cache_fx "$FX28"
assert_fixture_dir "$FX28"
printf 'source lib/one.sh\nsource lib/two.sh\n' > "$FX28/s.test.sh"
: > "$FX28/lib/one.sh"; : > "$FX28/lib/two.sh"
t28() { # t28 <status of the lossy write>: <losses> <edges of the next run> <its counters>
  rm -rf "$FX28/.soleur" "$FX28/lost.log"
  cache_run "$FX28" 'printf() {
      local _o="" _l=$'"'edge\\t^lib/one.sh\\n'"'
      if [[ "$1" == -v || ! -f /dev/fd/1 ]]; then builtin printf "$@"; return; fi
      builtin printf -v _o "$@"
      case "$_o" in
        *"$_l"*) builtin printf "%s" "${_o/"$_l"/}"; echo lost >> lost.log; return '"$1"' ;;
      esac
      builtin printf "%s" "$_o"
    }
    _affected_classify_cached s bash s.test.sh' >/dev/null 2>&1
  builtin printf '%s|' "$(wc -l < "$FX28/lost.log" 2>/dev/null | tr -d ' ')"
  cache_run "$FX28" '_affected_classify_cached s bash s.test.sh; printf "%s|H=%s" "${_AC_EDGES[*]-}" "${_ADC_HITS-0}"' 2>/dev/null
}
for _t28s in 0 1; do
  cases=$((cases + 1))
  _t28="$(t28 "$_t28s")"
  if [[ "$_t28" == "1|^s.test.sh ^lib/one.sh ^lib/two.sh|H=0" ]]; then
    pass "T28: a record that lost a line while it was written (status $_t28s) is not served"
  else
    fail "T28: lossy write with status $_t28s: '$_t28' (want '1|^s.test.sh ^lib/one.sh ^lib/two.sh|H=0')"
  fi
done

# T29 (#14651): the key covers the derive code, so a tool that dies while that code is read must not give a key made of a part of it.
# code_hash <pre-command> prints the hash of the derive code, or OFF. pipefail is off, as in a caller that does not set it.
FX29="$TESTROOT/fx29"
mk_cache_fx "$FX29"
assert_fixture_dir "$FX29"
printf '%s\n' '# head' '_AC_CLASS=""' '_affected_derive() {' '}' '_affected_classify() {' '}' '# tail' > "$FX29/scripts/test-all.sh"
code_hash() { cache_run "$FX29" 'set +o pipefail; '"$1"'; if _adc_init; then echo "$_ADC_CODEHASH"; else echo OFF; fi' 2>/dev/null; }
_t29ok="$(code_hash :)"
_t29whole="$(code_hash 'awk() { return 0; }')"          # no anchor found: the whole file is the key
cases=$((cases + 1))
_t29a="$(code_hash 'awk() { command awk "$@" | head -n 1; case "$1" in *_AC_CLASS=*) return 137 ;; esac; }')"
_t29b="$(code_hash 'awk() { command awk "$@" | head -n 1; case "$1" in *_affected_derive*) ;; *) return 137 ;; esac; }')"
if [[ "$_t29ok" != "$_t29whole" && "$_t29whole" != OFF && -n "$_t29whole" && "$_t29a" == "$_t29whole" && "$_t29b" == "$_t29whole" ]]; then
  pass "T29a: an awk that dies half way gives the key of the whole file, for either extraction"
else
  fail "T29a: healthy '$_t29ok', whole file '$_t29whole', first awk dead '$_t29a', second awk dead '$_t29b' (want the last two equal to the whole-file key)"
fi
cases=$((cases + 1))
_t29c="$(code_hash 'awk() { return 0; }; cat() { case "$*" in *test-all.sh) echo part; return 137 ;; esac; command cat "$@"; }')"
_t29d="$(code_hash 'cat() { case "$*" in *affected-glob.sh*) echo part; return 137 ;; esac; command cat "$@"; }')"
if [[ "$_t29ok" != OFF && -n "$_t29ok" && "$_t29c" == OFF && "$_t29d" == OFF ]]; then
  pass "T29b: a cat that dies while the runner or the libs are read turns the cache off"
else
  fail "T29b: healthy '$_t29ok', runner cat dead '$_t29c', libs cat dead '$_t29d' (want OFF twice)"
fi
# The shell options are part of the key. Lost ones must not leave a key without them: no text turns the cache off.
cases=$((cases + 1))
_t29e="$(code_hash 'shopt() { case "$1" in -p) return 0 ;; esac; builtin shopt "$@"; }')"
_t29f="$(cache_run "$FX29" 'tr() { return 137; }; _adc_init; printf "%s" "$_ADC_ENVFP"' 2>/dev/null)"
if [[ "$_t29e" == OFF && "$_t29f" == *"shopt -u nullglob,"* ]]; then
  pass "T29c: the shell options are in the key, need no second tool, and turn the cache off when they cannot be read"
else
  fail "T29c: options unreadable '$_t29e' (want OFF), key '$(printf '%q' "${_t29f:0:200}")' (want the options in it)"
fi

# T30 (#14651): the capture of the probe list comes back empty with status 0, as bash does when no descriptor is free. A record without
# its probes would still be served after the missing file appeared. The healthy run before it stores one record, with the probe in it.
# The stand-in reads its input first: else the `printf` in front of it can die of SIGPIPE and the status is not 0.
cases=$((cases + 1))
FX30="$TESTROOT/fx30"
mk_cache_fx "$FX30"
assert_fixture_dir "$FX30"
printf 'source lib/later.sh\n' > "$FX30/s.test.sh"
_t30p="$(cache_run "$FX30" "$_RECN"'; _affected_classify_cached s bash s.test.sh; printf "%s " "$(recn)"; find .soleur -name "*.rec" -exec grep -c "^probe.*lib/later.sh" {} +' 2>/dev/null)"
rm -rf "$FX30/.soleur"
_t30="$(cache_run "$FX30" "$_RECN"'; awk() { case "$*" in *"print \"probe"*) cat > /dev/null; echo lost >> lost.log; return 0 ;; esac; command awk "$@"; }
  _affected_classify_cached s bash s.test.sh; recn' 2>/dev/null)"
: > "$FX30/lib/later.sh"
_t30n="$(cache_run "$FX30" '_affected_classify_cached s bash s.test.sh; printf "%s" "${_AC_EDGES[*]-}"' 2>/dev/null)"
if [[ "$_t30p" == "1 "[1-9]* && -s "$FX30/lost.log" && "$_t30" == 0 && "$_t30n" == "^s.test.sh ^lib/later.sh" ]]; then
  pass "T30: a record whose probe list was lost with status 0 is not stored"
else
  fail "T30: healthy records and probes '$_t30p' (want '1 1' or more), records after the loss '$_t30' (want 0), edges once the file exists '$_t30n'"
fi

echo
if (( PASS + FAIL != cases )); then
  echo "[FATAL] verdict mismatch: PASS($PASS)+FAIL($FAIL) != cases($cases) — a row was skipped" >&2
  exit 2
fi
MIN_CASES=48
if (( cases < MIN_CASES )); then
  echo "[FATAL] only $cases cases ran — below the $MIN_CASES floor" >&2
  exit 2
fi
echo "test-affected-derive-cache: $PASS/$cases rows passed, $FAIL failed, $SKIPPED skipped"
if (( FAIL > 0 )); then
  exit 1
fi
exit 0
