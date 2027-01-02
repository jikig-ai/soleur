#!/usr/bin/env bash
# Companion suite for git-data-refused-saves-recovered-15060.sh (#15060, Guard 3 of its plan). Its exit 0 says that every
# workspace whose save the store refused is safe again, so a false 0 is the costly error.
#
# OFFLINE BY CONSTRUCTION. The probe is copied into a synthesized tree beside a STRICT stub of scripts/betterstack-query.sh and the
# real scripts/lib/{betterstack-sources,betterstack-read-classify}.sh. No network, no Doppler, no real credential or hash.
#
# THE ROWS are what the query returns: one object per line with dt, host, container and text. `text` has the stored shape of each
# line: the refused report is NOT valid JSON, because Vector's scrubber leaves `"message":[redacted]` in it; the confirmed line is.
# The classification, the grouping by pair and the comparison run in the probe, on these rows. Only the fetch is SQL, and a stub
# cannot see a changed query, so its clauses are pinned as literals.
#
# G3.1 to G3.8 in the titles are the rows of the plan's mutation matrix. The last section applies each mutation to a copy
# (control first, edit-landed check) and requires another answer.
set -uo pipefail
export TMPDIR="${TMPDIR:-/var/tmp}"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
NAME="git-data-refused-saves-recovered-15060.sh"
SUT="$HERE/$NAME"

[[ -x "$SUT" ]] || { echo "FATAL: SUT missing or not executable at $SUT" >&2; exit 1; }
for _lib in betterstack-sources.sh betterstack-read-classify.sh; do
  [[ -f "$ROOT/scripts/lib/$_lib" ]] || { echo "FATAL: scripts/lib/$_lib missing" >&2; exit 1; }
done
command -v jq >/dev/null 2>&1 || { echo "FATAL: jq is required" >&2; exit 1; }

# Refuses an empty, relative, root or synthetic-fs fixture dir (byte-identical copy; the
# fixture-dir-operand-assert suite pins every tracked copy).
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

# --- verdict machinery (ADR-193): `cases` moves at the CALL SITE only, the helpers move only the verdict counters ------------
cases=0
passes=0
fails=0
pass() { passes=$((passes + 1)); printf '  PASS: %s\n' "$1"; }
fail() { fails=$((fails + 1)); printf '  FAIL: %s\n' "$1" >&2; }
eq() { # <name> <want> <got>
  if [[ "$3" == "$2" ]]; then pass "$1"; else fail "$1 (want '$2' got '$3')"; fi
}
has() { # <name> <haystack> <needle>
  if [[ "$2" == *"$3"* ]]; then pass "$1"; else fail "$1 (missing '$3')"; fi
}
lacks() { # <name> <haystack> <needle>
  if [[ "$2" != *"$3"* ]]; then pass "$1"; else fail "$1 (found '$3')"; fi
}
# Instrument self-test: every helper must move the counters the right way on a match and on a mismatch, and the probe itself must
# flag a deliberately wrong expectation. Reported with printf + exit, never through the helpers under test.
_inst_bad=""
probe() { # <name> <want passes delta> <want fails delta> <helper> args...
  local name="$1" wp="$2" wf="$3" p f; shift 3
  p=$passes; f=$fails
  "$@" >/dev/null 2>&1
  (( passes - p == wp && fails - f == wf )) || _inst_bad="$_inst_bad $name"
}
probe pass 1 0 pass i
probe fail 0 1 fail i
probe eq-match 1 0 eq i a a
probe eq-mismatch 0 1 eq i a b
probe has-match 1 0 has i abc b
probe has-mismatch 0 1 has i abc x
probe lacks-match 1 0 lacks i abc x
probe lacks-mismatch 0 1 lacks i abc b
if [[ -n "$_inst_bad" ]]; then
  printf 'FATAL: instrument self-test -- helper(s) did not move the verdict counters as required:%s\n' "$_inst_bad" >&2; exit 1
fi
probe deliberately-wrong 0 1 pass i
if [[ -z "$_inst_bad" ]]; then
  printf 'FATAL: instrument self-test -- probe accepted a deliberately wrong expectation (probe is disarmed)\n' >&2; exit 1
fi
passes=0; fails=0

WORK="$(mktemp -d -t gd-refused-saves-test.XXXXXXXX)" || { echo "FATAL: mktemp failed" >&2; exit 2; }
assert_fixture_dir "$WORK"
trap 'rm -rf "$WORK" 2>/dev/null' EXIT INT TERM HUP
FX="$WORK/fx"
TREE="$WORK/tree"
assert_fixture_dir "$FX"
assert_fixture_dir "$TREE"
mkdir -p "$FX" "$TREE/scripts/followthroughs" "$TREE/scripts/lib"
MUT="$TREE/scripts/followthroughs/$NAME"
restore() { cp "$SUT" "$MUT"; chmod +x "$MUT"; }
restore
for _lib in betterstack-sources.sh betterstack-read-classify.sh; do cp "$ROOT/scripts/lib/$_lib" "$TREE/scripts/lib/$_lib"; done

cat > "$TREE/scripts/betterstack-query.sh" <<'STUB'
#!/usr/bin/env bash
# Strict stub reader: records the single SQL argument, refuses any other request, then answers from $FX.
printf 'call\n' >> "$FX/bs.calls"
printf '%s' "${1-}" > "$FX/bs.sql"
[[ $# -eq 1 ]] || exit 64
case "$1" in SELECT\ *'remote($BS_TABLE)'*'FORMAT JSONEachRow') : ;; *) exit 64 ;; esac
[[ "${BS_TABLE:-}" == "t520508_soleur_inngest_vector_prd_3_logs" && "${BS_TABLE_S3:-}" == "t520508_soleur_inngest_vector_prd_3_s3" ]] || exit 64
cat "$FX/bs.jsonl"
exit "${BS_STUB_RC:-0}"
STUB
chmod +x "$TREE/scripts/betterstack-query.sh"

# --- fixtures, all synthesized ------------------------------------------------------------------------------------------------
BS_PASS_SYN="synbspassword0123456789abcdef"
hash64() { printf '%064d' "$1"; }       # 64 digits, so a valid hash shape that no real HMAC has
WS1="$(hash64 1)"; WS2="$(hash64 2)"; TREE1="$(hash64 11)"; TREE2="$(hash64 12)"
SHA40="$(printf '%040d' 7)"
WEB1=soleur-web-platform
WEB2=soleur-web-2
DELTA='remote: fatal: pack has 4 unresolved deltas'
MISSING='remote: error: refs/heads/x: missing necessary objects'
NOREAD="remote: error: Could not read $SHA40"
OUTAGE='ssh: connect to host 10.0.1.20 port 22: Connection refused\nfatal: Could not read from remote repository.'

row() { # <YYYY-MM-DD HH:MM:SS> <host> <text> [container]
  jq -cn --arg dt "$1.000000" --arg h "$2" --arg t "$3" --arg c "${4-soleur-web-platform}" '{dt: $dt, host: $h, container: $c, text: $t}' >> "$FX/bs.jsonl"
}
refused_text() { # <workspace hash> <worktree hash> <git text> [op]
  printf '{"err":{"code":1,"message":[redacted],"name":"Error","stack":"Error: Command failed: git push ssh://x/<redacted-id>.git %s:refs/soleur/worktrees/<redacted-id>/heads/main\\n%s\\n","stderr":"%s\\n","type":"Error"},"feature":"worktree_lease","leaseGeneration":11,"level":50,"msg":"git-data replication push failed — a fence reject (stale lease-gen) or transport error; the workspace'"'"'s objects were NOT replicated to the shared store","op":"%s","pid":7,"userIdHash":"%s","workspaceIdHash":"%s","worktreeIdHash":"%s"}' \
    "$SHA40" "$3" "$3" "${4-git_data_replication_push}" "$(hash64 99)" "$1" "$2"
}
confirmed_text() { # <workspace hash> <worktree hash> [msg]
  printf '{"hostname":"syn","level":40,"msg":"%s","pid":7,"time":1,"workspaceIdHash":"%s","worktreeIdHash":"%s"}' "${3-git-data store save confirmed}" "$1" "$2"
}
none() { assert_fixture_dir "$FX"; : > "$FX/bs.jsonl"; }
refused() { row "$1" "$2" "$(refused_text "$3" "$4" "${5-$DELTA}")"; }     # <dt> <host> <workspace> <worktree> [git text]
confirmed() { row "$1" "$2" "$(confirmed_text "$3" "$4")"; }               # <dt> <host> <workspace> <worktree>

epoch() { date -u -d "$1" +%s; }
JAN="$(epoch 2027-01-10T00:00:00Z)"
CLOCK="$JAN"
ENVV=()
OUT="" ERR="" RC=0
run() { # [extra env assignment...] -> OUT ERR RC
  assert_fixture_dir "$FX"
  rm -f "$FX/bs.calls" "$FX/bs.sql"
  ENVV=("FX=$FX" "BETTERSTACK_QUERY_HOST=syn.betterstackdata.com" "BETTERSTACK_QUERY_USERNAME=synuser" "BETTERSTACK_QUERY_PASSWORD=$BS_PASS_SYN")
  [[ -z "$CLOCK" ]] || ENVV+=("REFUSED_SAVES_15060_NOW_EPOCH=$CLOCK")
  RC=0
  OUT="$(timeout 60 env -u REFUSED_SAVES_15060_NOW_EPOCH "${ENVV[@]}" "$@" bash "$MUT" 2>"$WORK/err.txt")" || RC=$?
  ERR="$(cat "$WORK/err.txt")"
}
answer() { printf '%s|%s' "$RC" "$(grep -m1 '^refused=' <<<"$OUT")"; }   # <rc>|<counts line, or nothing>
counts() { printf 'refused=%s recovered=%s hosts_refused=%s hosts_confirmed=%s' "$1" "$2" "$3" "$4"; }

# the fixtures that more than one section uses
fx_live() { none; refused "2026-12-29 16:19:34" $WEB2 "$WS1" "$TREE1"; refused "2026-12-29 16:29:20" $WEB1 "$WS1" "$TREE1"; }
fx_recovered() { none; refused "2026-12-29 16:19:34" $WEB2 "$WS1" "$TREE1"; confirmed "2027-01-05 10:00:00" $WEB2 "$WS1" "$TREE1"; }
fx_refused_again() { none; refused "2026-12-29 16:00:00" $WEB1 "$WS1" "$TREE1"; confirmed "2027-01-03 10:00:00" $WEB1 "$WS1" "$TREE1"; refused "2027-01-04 10:00:00" $WEB1 "$WS1" "$TREE1"; }
fx_other_member() { none; refused "2026-12-29 16:00:00" $WEB1 "$WS1" "$TREE1"; confirmed "2027-01-03 10:00:00" $WEB1 "$WS1" "$TREE2"; }
fx_outage_only() { none; refused "2027-01-02 10:00:00" $WEB1 "$WS1" "$TREE1" "$OUTAGE"; }
fx_one_text() { none; refused "2026-12-29 16:00:00" $WEB1 "$WS1" "$TREE1" "$1"; }
fx_two_recovered() { # both recovered, rows out of order
  none
  confirmed "2027-01-07 10:00:00" $WEB2 "$WS2" "$TREE2"
  refused "2026-12-29 16:29:20" $WEB1 "$WS1" "$TREE1" "$MISSING"
  confirmed "2027-01-06 10:00:00" $WEB1 "$WS1" "$TREE1"
  refused "2027-01-02 09:00:00" $WEB2 "$WS2" "$TREE2" "$NOREAD"
  confirmed "2026-12-30 10:00:00" $WEB2 "$WS2" "$TREE2"
  refused "2026-12-29 16:19:34" $WEB1 "$WS1" "$TREE1"
}

# ===== the property ========================================================================================================
echo "-- the property"
fx_live; run
cases=$((cases + 1)); eq "two refusals of one pair on two hosts, nothing confirmed: one pair, exit 2" "2|$(counts 1 0 2 0)" "$(answer)"
cases=$((cases + 1)); eq "the reader ran exactly once (a probe that never reads cannot pass)" "1" "$(wc -l < "$FX/bs.calls" | tr -d ' ')"
fx_recovered; run
cases=$((cases + 1)); eq "a refused pair with a newer confirmed save: exit 0" "0|$(counts 1 1 1 1)" "$(answer)"
none; confirmed "2027-01-05 10:00:00" $WEB2 "$WS1" "$TREE1"; run
cases=$((cases + 1)); eq "G3.1: confirmed saves but no refused row is not a pass: exit 3" "3|$(counts 0 0 0 0)" "$(answer)"
none; run
cases=$((cases + 1)); eq "G3.1: no row at all is not a pass: exit 3" "3|$(counts 0 0 0 0)" "$(answer)"
fx_refused_again; run
cases=$((cases + 1)); eq "G3.2: a save confirmed between two refusals is not a recovery: exit 2" "2|$(counts 1 0 1 0)" "$(answer)"
none; refused "2026-12-29 16:00:00" $WEB1 "$WS1" "$TREE1"; confirmed "2026-12-29 16:00:00" $WEB1 "$WS1" "$TREE1"; run
cases=$((cases + 1)); eq "G3.2: a confirmed save at the same instant is not newer: exit 2" "2|$(counts 1 0 1 0)" "$(answer)"
fx_other_member; run
cases=$((cases + 1)); eq "G3.3: another member's confirmed save in the same workspace does not count: exit 2" "2|$(counts 1 0 1 0)" "$(answer)"
none; refused "2026-12-29 16:00:00" $WEB1 "$WS1" "$TREE1"; confirmed "2027-01-03 10:00:00" $WEB1 "$WS2" "$TREE1"; run
cases=$((cases + 1)); eq "G3.3: the same worktree hash in another workspace does not count: exit 2" "2|$(counts 1 0 1 0)" "$(answer)"
for t in "$DELTA" 'remote: fatal: pack has 1 unresolved delta' "$MISSING" "$NOREAD"; do
  fx_one_text "$t"; run
  cases=$((cases + 1)); eq "G3.5: '${t:0:48}' is a refusal" "2|$(counts 1 0 1 0)" "$(answer)"
done
# Post-fix structured refusal field (`"refusal":"missing_objects"` in companion extra) also counts even when git stderr is truncated
none; row "2026-12-29 16:00:00" $WEB1 "$(printf '{"feature":"worktree_lease","level":50,"msg":"git-data replication push failed — test","op":"git_data_replication_push","refusal":"missing_objects","workspaceIdHash":"%s","worktreeIdHash":"%s"}' "$WS1" "$TREE1")"; run
cases=$((cases + 1)); eq "G3.5: structured refusal=missing_objects is a refusal" "2|$(counts 1 0 1 0)" "$(answer)"
fx_outage_only; run
cases=$((cases + 1)); eq "G3.6: an ssh outage is not a refusal: no refused row, exit 3" "3|$(counts 0 0 0 0)" "$(answer)"
fx_recovered; refused "2027-01-08 10:00:00" $WEB2 "$WS1" "$TREE1" "$OUTAGE"; run
cases=$((cases + 1)); eq "G3.6: an ssh outage after the recovery does not undo it: exit 0" "0|$(counts 1 1 1 1)" "$(answer)"
fx_two_recovered; run
cases=$((cases + 1)); eq "G3.8: two pairs, both recovered, rows out of order: exit 0" "0|$(counts 2 2 2 2)" "$(answer)"
fx_recovered; refused "2026-12-31 10:00:00" $WEB2 "$WS2" "$TREE2"; run
cases=$((cases + 1)); eq "one of two pairs recovered: exit 2" "2|$(counts 2 1 1 0)" "$(answer)"

echo "-- hosts_confirmed equals hosts_refused only when each host's own copy is proven"
fx_live; confirmed "2027-01-05 10:00:00" $WEB2 "$WS1" "$TREE1"; run
cases=$((cases + 1)); eq "refused on two hosts, confirmed on one: exit 0 with hosts 2 and 1" "0|$(counts 1 1 2 1)" "$(answer)"
cases=$((cases + 1)); has "refused on two hosts, confirmed on one: PASS warns to keep the hold on the remaining host" "$OUT" "only 1 of 2 refused host(s) are confirmed"
fx_live; confirmed "2027-01-05 10:00:00" $WEB2 "$WS1" "$TREE1"; confirmed "2027-01-06 10:00:00" $WEB1 "$WS1" "$TREE1"; run
cases=$((cases + 1)); eq "refused and confirmed on both hosts: 2 and 2" "0|$(counts 1 1 2 2)" "$(answer)"
none; refused "2026-12-29 16:00:00" $WEB1 "$WS1" "$TREE1"; confirmed "2027-01-05 10:00:00" $WEB2 "$WS1" "$TREE1"; run
cases=$((cases + 1)); eq "confirmed only on a host that never refused: 1 and 0, never 1 and 1" "0|$(counts 1 1 1 0)" "$(answer)"
fx_live; refused "2026-12-29 17:00:00" $WEB2 "$WS2" "$TREE2"; confirmed "2027-01-05 10:00:00" $WEB1 "$WS1" "$TREE1"; confirmed "2027-01-05 11:00:00" $WEB2 "$WS2" "$TREE2"; run
cases=$((cases + 1)); eq "the other pair's save on a host does not prove this pair's copy there" "0|$(counts 2 2 2 1)" "$(answer)"
none; refused "2026-12-29 16:00:00" soleur-inngest-prd "$WS1" "$TREE1"; refused "2026-12-29 16:10:00" $WEB1 "$WS1" "$TREE1"; run
cases=$((cases + 1)); eq "web-1 counts once under both names it ships" "2|$(counts 1 0 1 0)" "$(answer)"

# ===== which rows count ====================================================================================================
echo "-- rows that count, rows that do not, and rows that must stop the verdict"
fx_recovered; row "2027-01-06 10:00:00" $WEB1 "$(refused_text "$WS2" "$TREE2" "$DELTA")" ""; row "2027-01-06 10:00:00" $WEB1 "webhook body: $(refused_text "$WS2" "$TREE2" "$DELTA")" webhook; run
cases=$((cases + 1)); eq "the same text from another emitter is not a refusal" "0|$(counts 1 1 1 1)" "$(answer)"
none; refused "2026-12-29 16:00:00" $WEB1 "$WS1" "$TREE1"; row "2027-01-05 10:00:00" $WEB1 "$(confirmed_text "$WS1" "$TREE1")" webhook; run
cases=$((cases + 1)); eq "the same text from another emitter is not a confirmation" "2|$(counts 1 0 1 0)" "$(answer)"
none; refused "2026-12-29 16:00:00" $WEB1 "$WS1" "$TREE1"; row "2027-01-05 10:00:00" $WEB1 "$(confirmed_text "$WS1" "$TREE1" 'git-data store save confirmed later')"; run
cases=$((cases + 1)); eq "a line that only starts like the confirmed line is not one" "2|$(counts 1 0 1 0)" "$(answer)"
fx_recovered; row "2027-01-06 10:00:00" $WEB1 '{"level":40,"msg":"agent said: git-data replication push failed, unresolved delta","pid":7}'; run
cases=$((cases + 1)); eq "another complete app line that quotes the words is ignored" "0|$(counts 1 1 1 1)" "$(answer)"
none; row "2026-12-29 16:00:00" $WEB1 "ctx {$(refused_text "$WS1" "$TREE1" "$DELTA")"; run
cases=$((cases + 1)); eq "a refused report glued behind a dump line still counts" "2|$(counts 1 0 1 0)" "$(answer)"
stop() { # <name> <expected part of the sentence> -- the row under test was added to a fixture that reads 0 without it
  run
  cases=$((cases + 1)); eq "$1: exit 3" "3" "$RC"
  cases=$((cases + 1)); has "$1: says why" "$OUT" "$2"
}
fx_recovered; refused "2027-01-02 10:00:00" $WEB1 pepper_unset pepper_unset; stop "a refused row with pepper_unset" "pepper_unset"
fx_recovered; refused "2027-01-02 10:00:00" $WEB1 "$WS2" pepper_unset; stop "a refused row with one hash pepper_unset" "pepper_unset"
fx_recovered; confirmed "2027-01-06 10:00:00" $WEB1 pepper_unset pepper_unset; stop "a confirmed row with pepper_unset" "pepper_unset"
fx_recovered; refused "2027-01-02 10:00:00" $WEB1 "" "$TREE2"; stop "a refused row without a workspace hash" "1 row(s)"
fx_recovered; refused "2027-01-02 10:00:00" $WEB1 "$WS2" "0123abcd"; stop "a refused row with a short hash" "1 row(s)"
fx_recovered; refused "2027-01-02 10:00:00" soleur-web-9 "$WS2" "$TREE2"; stop "a refused row from an unknown host" "1 row(s)"
fx_recovered; row "2027-01-02 10:00:00" $WEB1 "$(refused_text "$WS2" "$TREE2" "$DELTA" other_op)"; stop "a refused row with another op" "1 row(s)"
fx_recovered; refused "2027-01-02T10:00:00Z" $WEB1 "$WS2" "$TREE2"; stop "a refused row with another time format" "1 row(s)"
CUT="$(refused_text "$WS2" "$TREE2" "$DELTA")"
fx_recovered; row "2027-01-02 10:00:00" $WEB1 "${CUT%%\"msg\"*}"; stop "a push report cut off before its message" "1 row(s)"

# ===== the exit table over time ============================================================================================
echo "-- the two dates"
at() { # <ISO time> <name> <want rc> -- runs on the fixture already on disk
  CLOCK="$(epoch "$1")"; run; CLOCK="$JAN"
  cases=$((cases + 1)); eq "$2 at $1" "$3" "$RC"
}
fx_live
at 2027-03-14T23:59:59Z "not recovered" 2
at 2027-03-15T00:00:00Z "not recovered" 5
cases=$((cases + 1)); has "exit 5 still prints the counts" "$OUT" "$(counts 1 0 2 0)"
cases=$((cases + 1)); has "exit 5 says what to do" "$OUT" "remove the follow-through label"
none
at 2027-03-14T23:59:59Z "no refused row" 3
at 2027-03-15T00:00:00Z "no refused row" 5
fx_recovered
at 2027-03-15T00:00:00Z "recovered" 0
at 2027-03-26T23:59:59Z "recovered" 0
at 2027-03-27T00:00:00Z "G3.7: the unrecovered pair has expired and only the recovered one is left," 5
at 2027-06-01T00:00:00Z "G3.7: recovered, long after the rows expired," 5
CLOCK="$(epoch 2027-03-15T00:00:00Z)"; run BS_STUB_RC=6; CLOCK="$JAN"
cases=$((cases + 1)); eq "a failed read from 2027-03-15 is exit 5" "5" "$RC"
CLOCK="soon"; run; CLOCK="$JAN"
cases=$((cases + 1)); eq "an unusable clock is exit 3, before any read" "3|no" "$RC|$([[ -f "$FX/bs.calls" ]] && echo yes || echo no)"
CLOCK="0800000000"; run; CLOCK="$JAN"
cases=$((cases + 1)); eq "a leading-zero clock is rejected (no octal parse), exit 3 before any read" "3|no" "$RC|$([[ -f "$FX/bs.calls" ]] && echo yes || echo no)"
# Deterministic shim for the real-clock branch (no REFUSED_SAVES_15060_NOW_EPOCH): fake `date -u +%s` via PATH.
REAL_DATE="$(command -v date)"
SHIMBIN="$WORK/date-shim"
mkdir -p "$SHIMBIN"
cat > "$SHIMBIN/date" <<SHIM
#!/usr/bin/env bash
if [[ "\$*" == "-u +%s" ]]; then printf '%s\n' "\$FAKE_DATE_NOW"; exit 0; fi
exec "${REAL_DATE}" "\$@"
SHIM
chmod +x "$SHIMBIN/date"
CLOCK=""; run "PATH=$SHIMBIN:$PATH" "FAKE_DATE_NOW=$(epoch 2027-01-10T00:00:00Z)"; CLOCK="$JAN"
cases=$((cases + 1)); eq "without the seam a pre-expiry date yields exit 0" "0" "$RC"
CLOCK=""; run "PATH=$SHIMBIN:$PATH" "FAKE_DATE_NOW=$(epoch 2027-03-27T00:00:00Z)"; CLOCK="$JAN"
cases=$((cases + 1)); eq "without the seam a post-expiry date yields exit 5" "5" "$RC"

# ===== reads that fail =====================================================================================================
echo "-- a failed read is never a result"
fx_recovered
for pair in "1:reader-exit-1" "3:credentials-absent" "6:transport" "22:other" "78:reader-refusal" "124:transport"; do
  run "BS_STUB_RC=${pair%%:*}"
  cases=$((cases + 1)); eq "G3.4: reader exit ${pair%%:*} with good rows before it: exit 3 and no counts" "3|" "$(answer)"
  cases=$((cases + 1)); has "G3.4: reader exit ${pair%%:*} is named" "$OUT" "read_class=bs-${pair#*:}"
done
bad() { # <name> <line that is added to a fixture that reads 0 without it>
  fx_recovered; printf '%s\n' "$2" >> "$FX/bs.jsonl"; run
  cases=$((cases + 1)); eq "G3.4: $1: exit 3 and no counts" "3|" "$(answer)"
}
bad "a page instead of a row" '<html>maintenance</html>'
bad "an exception after the rows" 'Code: 241. DB::Exception: Memory limit exceeded'
bad "a row without text" '{"dt":"2027-01-01 00:00:00.000000","host":"soleur-web-2","container":"soleur-web-platform"}'
bad "a row that is no object" '[1,2]'
fx_recovered; line="$(tail -1 "$FX/bs.jsonl")"
LINE="$line" awk 'BEGIN { for (i = 0; i < 4998; i++) print ENVIRON["LINE"] }' >> "$FX/bs.jsonl"; run
cases=$((cases + 1)); eq "5000 rows are a complete answer" "0" "$RC"
printf '%s\n' "$line" >> "$FX/bs.jsonl"; run
cases=$((cases + 1)); eq "G3.4: more rows than the limit is a cut answer: exit 3 and no counts" "3|" "$(answer)"

# ===== the query, the constant, the output =================================================================================
echo "-- the query"
fx_recovered; run; SQL="$(cat "$FX/bs.sql")"
pins=("JSONExtractString(raw,'host_name') AS host," "JSONExtractString(raw,'CONTAINER_NAME') AS container,"
  "if(toString(JSONType(raw,'message')) = 'String', JSONExtractString(raw,'message'), JSONExtractRaw(raw,'message')) AS text"
  "FROM (SELECT dt, raw FROM remote(\$BS_TABLE) WHERE dt >= toDateTime('2026-12-29 00:00:00', 'UTC') AND JSONExtractString(raw,'CONTAINER_NAME') = 'soleur-web-platform'"
  "UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1 AND dt >= toDateTime('2026-12-29 00:00:00', 'UTC') AND JSONExtractString(raw,'CONTAINER_NAME') = 'soleur-web-platform'"
  "(raw LIKE '%git-data store save confirmed%' OR raw LIKE '%git-data replication push failed%' OR (raw LIKE '%Command failed: git%' AND raw LIKE '%refs/soleur/worktrees/%'))"
  "LIMIT 5001 FORMAT JSONEachRow")
for pin in "${pins[@]}"; do
  cases=$((cases + 1)); has "the query holds: ${pin:0:70}" "$SQL" "$pin"
done
cases=$((cases + 1)); eq "the query has no write verb" "0" "$(grep -ciE '\b(insert|alter|drop|delete|truncate|create|update|grant)\b' "$FX/bs.sql")"
cases=$((cases + 1)); eq "CONFIRMED_MSG is one plain literal that the vitest row can read" "readonly CONFIRMED_MSG='git-data store save confirmed'" "$(grep -E '^(readonly )?CONFIRMED_MSG=' "$SUT")"

echo "-- the output"
fx_live; refused "2026-12-30 16:29:20" $WEB1 "$WS2" "$TREE2"; run; ALL="$OUT$ERR"
fx_recovered; run; ALL="$ALL$OUT$ERR"
fx_recovered; refused "2027-01-02 10:00:00" soleur-web-9 "$WS2" "$TREE2"; run; ALL="$ALL$OUT$ERR"
for forbidden in "$WS1" "$WS2" "$TREE1" "$TREE2" "$(hash64 99)" "$SHA40" soleur-web "$BS_PASS_SYN" synuser syn.betterstackdata.com refs/soleur 'unresolved delta'; do
  cases=$((cases + 1)); lacks "the output never holds '${forbidden:0:24}${forbidden:62}'" "$ALL" "$forbidden"
done
fx_recovered; rm -f "$FX/bs.calls"; RC=0
OUT="$(timeout 60 env "${ENVV[@]}" bash -x "$MUT" 2>"$WORK/err.txt")" || RC=$?
cases=$((cases + 1)); eq "xtrace with a live credential: exit 78 and no read" "78|no" "$RC|$([[ -f "$FX/bs.calls" ]] && echo yes || echo no)"
cases=$((cases + 1)); lacks "the xtrace refusal does not print the credential" "$OUT$(cat "$WORK/err.txt")" "$BS_PASS_SYN"

# ===== Guard 3, each mutation applied to a copy =============================================================================
echo "-- Guard 3 mutations"
mutant() { # <name> <control answer> <old text> <new text> [extra env...] -- on the fixture already on disk; restores the copy
  local name="$1" want="$2" old="$3" new="$4" body; shift 4
  restore; run "$@"
  cases=$((cases + 1)); eq "mutant $name: CONTROL" "$want" "$(answer)"
  body="$(cat "$SUT")"
  printf '%s\n' "${body/"$old"/"$new"}" > "$MUT"
  cases=$((cases + 1)); if cmp -s "$SUT" "$MUT"; then fail "mutant $name: the edit did not land"; else pass "mutant $name: the edit landed"; fi
  run "$@"
  cases=$((cases + 1)); if [[ "$(answer)" != "$want" && "$RC" =~ ^[0235]$ ]]; then pass "mutant $name: goes RED ($want -> $(answer))"; else fail "mutant $name: NOT detected, or it only crashed (rc $RC)"; fi
  restore
}
none
mutant "1 no refused row passes" "3|$(counts 0 0 0 0)" '(( refused > 0 )) ||' '(( 1 )) ||'
fx_refused_again
mutant "2 compare with the first refusal" "2|$(counts 1 0 1 0)" '(map(.t) | max)' '(map(.t) | min)'
fx_other_member
mutant "3 workspace hash only" "2|$(counts 1 0 1 0)" '.pair = [.w, .tree]' '.pair = [.w]'
fx_recovered
mutant "4 a failed read counts as its rows" "3|" 'if (( rc != 0 )); then' 'if (( 0 )); then' BS_STUB_RC=124
fx_one_text "$DELTA"
mutant "5 'unresolved delta' dropped" "2|$(counts 1 0 1 0)" 'unresolved delta|missing' 'missing'
fx_one_text "$MISSING"
mutant "5 'missing necessary objects' dropped" "2|$(counts 1 0 1 0)" '|missing necessary objects|' '|'
fx_one_text "$NOREAD"
mutant "5 'Could not read <id>' dropped" "2|$(counts 1 0 1 0)" '|Could not read [0-9a-f]{40}([^0-9a-f]|$)' ''
none; row "2026-12-29 16:00:00" $WEB1 "$(printf '{"feature":"worktree_lease","level":50,"msg":"git-data replication push failed — test","op":"git_data_replication_push","refusal":"missing_objects","workspaceIdHash":"%s","worktreeIdHash":"%s"}' "$WS1" "$TREE1")"
mutant "5 structured refusal=missing_objects dropped" "2|$(counts 1 0 1 0)" '|"refusal":"missing_objects"' ''
fx_outage_only
mutant "6 the bare words 'Could not read'" "3|$(counts 0 0 0 0)" 'Could not read [0-9a-f]{40}([^0-9a-f]|$)' 'Could not read'
fx_recovered
CLOCK="$(epoch 2027-03-27T00:00:00Z)"
mutant "7 no end date" "5|$(counts 1 1 1 1)" 'if (( NOW >= EXPIRED_EPOCH )); then' 'if (( 0 )); then'
CLOCK="$JAN"
fx_two_recovered
# shellcheck disable=SC2016  # jq text, kept unexpanded on purpose
mutant "8 the last confirmed row in file order instead of any newer one" "0|$(counts 2 2 2 2)" '[$ok[] | select(.pair == $p.pair and .t > $p.last) | .leg]' \
  '[[$ok[] | select(.pair == $p.pair)][-1:][] | select(.t > $p.last) | .leg]'
cases=$((cases + 1)); if cmp -s "$SUT" "$MUT"; then pass "the copy is the pristine probe again"; else fail "the copy was left mutated"; fi

# ===== accounting and the assertion floor (ADR-193): printf + exit, never through fail() ====================================
if (( passes + fails != cases )); then
  printf 'FATAL: accounting -- %d passes + %d fails != %d cases (a verdict was discarded or a call site lacks its increment)\n' "$passes" "$fails" "$cases" >&2
  exit 1
fi
FLOOR=125
if [[ "$cases" -lt "$FLOOR" ]]; then
  printf 'FATAL: assertion floor -- only %d assertions ran, want >= %d\n' "$cases" "$FLOOR" >&2
  exit 1
fi
printf '\n%d assertions, %d passed, %d failed\n' "$cases" "$passes" "$fails"
[[ "$fails" -eq 0 ]]
