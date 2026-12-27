#!/usr/bin/env bash
# watch-wallclock-p90-11774.sh — weekly required-check wall-clock p50/p90 probe
# and regression ratchet (#11774, epic #11556 Lever E item 1).
#
# Samples the last SAMPLE (default 30) completed, conclusion=success ci.yml runs
# per surface — pull_request and merge_group. ONE
# repos/{r}/actions/workflows/ci.yml/runs list call per surface returns run id,
# check_suite_id, head_sha, and created_at inline (no per-run actions/runs/$id
# fetch); then per run, ONE
# repos/{r}/commits/{head_sha}/check-runs call covers every required context
# across all workflows (ci.yml, secret-scan, pr-quality-guards, cla*, tenant,
# vendor-pin, sentry-destroy). For each required name — the population is every
# non-comment row of scripts/required-checks.txt, DERIVED, never enumerated — it
# keeps the check run belonging to the sampled run (own check_suite.id match
# first, else nearest started_at to the run's created_at, but never a check run
# that completed BEFORE the run was created — that belongs to an earlier trigger
# batch on the same sha), and records:
#   latency_s  = completed_at - run.created_at   (queue + runner + every
#                serialized predecessor + execution — the wall clock a PR or
#                merge-queue entry actually experiences; the runbook's cohort
#                model, the metric the epic's 20/15-min goals are about)
#   duration_s = completed_at - started_at       (execution-only diagnostic)
# Skipped/failed/missing-timestamp check runs are excluded and the row's n shows
# the surviving sample size. Success-only sampling keeps the p50/p90 an honest
# green-path figure (fast failures would skew it low; a timeout-cancelled check
# is censored data, never counted at the cap — learning 2026-10-14).
#
# Aggregation: nearest-rank p50/p90 of latency_s per (check, surface) plus p90
# duration_s as a diagnostic column. Bounds come from the committed
# scripts/required-check-wallclock-bounds.tsv — breach iff p90 > bound x
# (1+margin). A required context with NO bound row is itself a finding (the
# untracked-member class: adding a required check forces a bound row in the same
# change). A required context with zero qualifying samples on a surface that
# otherwise measured is an unmeasured finding, never a silent drop. A surface
# that LISTED green runs but produced zero qualifying samples is a
# surface-level `unsampled` finding — a dead surface never reads green.
#
# Report home: ONE watch-owned standing tracker issue
#   `ci-wallclock-p90: required-check wall-clock report`
# find-or-file by exact title + bot author. The tracker carries the
# `ci/wallclock-p90` label — created idempotently, set at create time, and
# re-added on every weekly body rewrite — because the operator digest's §6
# read finds the tracker by that label (a raw recent-issues list would lose a
# standing tracker below its --limit window within days on this repo). The
# body is rewritten in place every run with the full table — the standing
# report the weekly operator digest's checks-pipeline section reads — and the
# tracker NEVER auto-closes (the deliberate divergence from shard-balance-watch,
# whose tracker resolves: this one is a standing report, not an episode
# tracker). Drift comments post
# only when the flagged-set identity changes — sentinel
# `<!-- wallclock-p90-watch:v1 drift=<sha1> -->` hashed over (type, check,
# surface) triples, magnitude-free, so a persistent episode does not repost.
#
# Aggregate-only (ADR-057): every emitted number is an aggregate percentile or
# count — no per-PR, per-run, or per-actor field anywhere in the report or
# comments.
#
# SELF-DISABLE: deleting .github/workflows/wallclock-p90-watch.yml retires the
# task; the standing tracker stays as the last report. Residual risk, shared
# with the sibling watches: a silently dropped scheduled run has no dead-man
# alarm — check `gh run list --workflow wallclock-p90-watch.yml --event
# schedule`.
#
# Modes:
#   (default)      measure, verdict, manage the standing tracker
#   --dry-run      measure + print the report/would-be comment; post nothing
#                  (exit code still carries the verdict)
#   --print-report print the derived population + sanitized aggregated rows +
#                  flagged set; no tracker reads or writes at all
# Env: GH_REPO (workflow-injected). WATCH_SAMPLE / WATCH_REQUIRED /
# WATCH_BOUNDS are the fixture seams (synthetic population/bounds/sample-size
# inputs; defaults are the committed population table and bounds TSV).
# Exit: 0 ok / missing-data (zero qualifying samples is a reported state, never
#       a ratchet failure — issue-required semantics);
#       1 bound breach, unbound/unmeasured/unsampled required context, or tracker write
#       failure — the workflow goes red and offenders are named;
#       2 usage;
#       3 cannot-establish (gh API failure, empty derived population, missing or
#         malformed bounds TSV — distinct from missing data: the probe itself is
#         broken and must not read as green);
#       78 refusing to run under xtrace (#7797 — the workflow binds a token).
set -uo pipefail

case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this script holds a live GitHub token and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

# Population/measurement keys must use the same byte-oriented whitespace grammar
# as the pre-merge parity comparator, independent of the caller's locale.
export LC_ALL=C

TRACKER_TITLE='ci-wallclock-p90: required-check wall-clock report'
SENTINEL_PREFIX='<!-- wallclock-p90-watch:v1 '
SAMPLE="${WATCH_SAMPLE:-30}"
[[ "$SAMPLE" =~ ^[0-9]+$ && "$SAMPLE" -gt 0 ]] || {
  echo "::error::invalid WATCH_SAMPLE='$SAMPLE' (positive integer required)" >&2; exit 2; }
SAMPLE=$((10#$SAMPLE))  # normalize leading zeros — bash arithmetic reads 0-prefixed as octal
REQ_FILE="${WATCH_REQUIRED:-scripts/required-checks.txt}"
BOUNDS="${WATCH_BOUNDS:-scripts/required-check-wallclock-bounds.tsv}"
GOAL_PR_S=1200   # epic #11556: pull_request p90 <= 20 min
GOAL_MQ_S=900    # epic #11556: merge_group  p90 <= 15 min
GH_REPO="${GH_REPO:-jikig-ai/soleur}"
DRY_RUN=0; PRINT_REPORT=0
case "${1:-}" in
  "") ;;
  --dry-run) DRY_RUN=1 ;;
  --print-report) PRINT_REPORT=1 ;;
  *) echo "usage: ${0##*/} [--dry-run|--print-report]" >&2; exit 2 ;;
esac

for t in gh jq python3 sha1sum awk; do
  command -v "$t" >/dev/null 2>&1 || { echo "::error::required tool '$t' is not on PATH" >&2; exit 3; }
done

WORK="$(mktemp -d "${TMPDIR:-/var/tmp}/watch-wallclock-p90.XXXXXXXX")" || { echo "::error::cannot create scratch dir" >&2; exit 3; }
trap 'rm -rf "$WORK"' EXIT

# Display/output sanitization for committer-controlled check names. Raw names
# remain the internal comparison keys; these helpers only touch copies bound
# for logs, stdout, issue bodies, or comments. Unicode categories Cc/Cf/Zl/Zp
# become spaces (deletion can weld adjacent tokens). Stream mode preserves the
# intentional newline/tab structure of reports and TSV rows; input validation
# below rejects tabs inside check names so those structural tabs cannot be
# confused with name content. Workflow-command mode is single-line display: CR
# and LF flatten with the other control bytes, while `%` is percent-encoded
# because `%0A`/`%0D` are newline digraphs to the runner even when the input
# contains no raw control byte.
cat > "$WORK/sanitize.py" <<'PY'
import re
import sys
import unicodedata

mode = sys.argv[1]
raw = sys.stdin.buffer.read()
text = raw.decode("utf-8", errors="replace")
if mode == "stream":
    preserve = {chr(10), chr(9)}
elif mode == "wfc":
    preserve = set()
elif mode == "md-inline":
    # Batch mode for one check name per line. Newlines are structural input,
    # not name content; every other control/format byte flattens.
    preserve = {chr(10)}
else:
    sys.exit(2)
out = []
for ch in text:
    if ch in preserve:
        out.append(ch)
    elif unicodedata.category(ch) in {"Cc", "Cf", "Zl", "Zp"}:
        out.append(" ")
    else:
        out.append(ch)
result = "".join(out)
# Display copies are not machine contracts. Break both runner command
# introducers wherever they appear: the modern `::` form is still parsed after
# the runner trims leading whitespace, and the legacy `##[` form is parsed even
# mid-line. Reinserting whitespace inside the introducer itself (rather than
# merely denting the line) keeps leading Unicode whitespace from exposing it.
result = re.sub(r":(?=:)", ": ", result)
result = re.sub(r"#(?=#\[)", "# ", result)
if mode == "wfc":
    result = result.replace("%", "%25")
elif mode == "md-inline":
    # Every Markdown use of this display copy is inside an inline-code span,
    # including report-table cells. Inside that span links, mentions, HTML and
    # emphasis are inert; the remaining structural bytes are the table pipe and
    # the code-span backtick. GFM's table preprocessor honors `\|` even inside
    # code spans. Input backslashes are doubled first so the inserted pipe
    # escape always leaves an odd backslash run. A backtick cannot be escaped
    # inside a code span, so render it as the visually distinct modifier grave.
    result = result.replace("\\", "\\\\")
    result = result.replace("|", "\\|")
    result = result.replace("`", "ˋ")
sys.stdout.buffer.write(result.encode("utf-8"))
PY

sanitize_wfc() { printf '%s' "$1" | python3 "$WORK/sanitize.py" wfc; }
sanitize_to_file() {
  local src="$1" dst="$2"
  if ! python3 "$WORK/sanitize.py" stream <"$src" >"$dst"; then
    echo "::error::output sanitization failed — refusing to emit unsanitized report content" >&2
    exit 3
  fi
}
sanitize_file() {
  local f="$1"
  sanitize_to_file "$f" "$f.sanitized"
  if ! mv "$f.sanitized" "$f"; then
    echo "::error::could not replace report content with its sanitized form" >&2
    exit 3
  fi
}

# Bounds and margins are decimal input data, not floating-point approximations.
# `awk` binary arithmetic both misjudges exact boundaries (45 x 1.4) and rounds
# high-precision margins to 1; compare the integer-scaled decimal exact form.
exact_bound_exceeded() { # <p90-seconds> <integer-bound> <decimal-margin>; stdout 1=breach, 0=no breach
  python3 - "$1" "$2" "$3" <<'PY'
import sys
try:
    if hasattr(sys, "set_int_max_str_digits"):
        sys.set_int_max_str_digits(0)
    p90 = int(sys.argv[1])
    bound = int(sys.argv[2])
    whole, dot, frac = sys.argv[3].partition(".")
    scale = 10 ** len(frac)
    margin_units = int(whole or "0") * scale + (int(frac) if frac else 0)
    factor_units = scale + margin_units
    exceeded = p90 * scale > bound * factor_units
except Exception:
    sys.exit(2)
print("1" if exceeded else "0")
PY
}

# ---- (0) population: every non-comment row of the required-checks table ------
[[ -f "$REQ_FILE" ]] || { echo "::error::required-checks population missing: $REQ_FILE" >&2; exit 3; }
input_rc=0
python3 - "$REQ_FILE" 2>/dev/null <<'PY' || input_rc=$?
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
  echo "::error::required-checks population contains a NUL byte — shell measurement keys cannot represent it" >&2; exit 3
fi
if [[ "$input_rc" -eq 2 ]]; then
  echo "::error::required-checks population has an unterminated final line — newline-terminate the SSOT row explicitly" >&2; exit 3
fi
if [[ "$input_rc" -eq 4 ]]; then
  echo "::error::required-checks population is not valid UTF-8 — measurement keys must have one canonical byte form" >&2; exit 3
fi
if [[ "$input_rc" -ne 0 ]]; then
  echo "::error::could not validate the required-checks population byte input" >&2; exit 3
fi
mapfile -t REQNAMES < <(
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
  done < "$REQ_FILE"
)
unsupported_names=()
for n in "${REQNAMES[@]}"; do
  retrimmed="${n#"${n%%[![:space:]]*}"}"
  retrimmed="${retrimmed%"${retrimmed##*[![:space:]]}"}"
  if [[ "$n" == \#* || "$n" != "$retrimmed" ]]; then
    unsupported_names+=("$n")
  fi
done
if [[ "${#unsupported_names[@]}" -gt 0 ]]; then
  unsupported_joined=""
  printf -v unsupported_joined '%s, ' "${unsupported_names[@]}"
  unsupported_joined="${unsupported_joined%, }"
  echo "::error::required-checks population contains check name(s) the bounds TSV cannot represent (leading '#' or ASCII edge whitespace): $(sanitize_wfc "$unsupported_joined")" >&2
  exit 3
fi
declare -A REQSEEN=() REQDUPSEEN=()
duplicate_names=()
for n in "${REQNAMES[@]}"; do
  if [[ -n "${REQSEEN[$n]+x}" ]]; then
    if [[ -z "${REQDUPSEEN[$n]+x}" ]]; then
      duplicate_names+=("$n")
      REQDUPSEEN["$n"]=1
    fi
  else
    REQSEEN["$n"]=1
  fi
done
if [[ "${#duplicate_names[@]}" -gt 0 ]]; then
  duplicate_joined=""
  printf -v duplicate_joined '%s, ' "${duplicate_names[@]}"
  duplicate_joined="${duplicate_joined%, }"
  echo "::error::required-checks population contains duplicate check name(s): $(sanitize_wfc "$duplicate_joined")" >&2
  exit 3
fi
[[ "${#REQNAMES[@]}" -gt 0 ]] || {
  echo "::error::$REQ_FILE derived an EMPTY required-check population — cannot establish the measured set; never a verdict" >&2; exit 3; }
tabbed_names=()
for n in "${REQNAMES[@]}"; do
  [[ "$n" == *$'\t'* ]] && tabbed_names+=("$n")
done
if [[ "${#tabbed_names[@]}" -gt 0 ]]; then
  tabbed_joined=""
  printf -v tabbed_joined '%s, ' "${tabbed_names[@]}"
  tabbed_joined="${tabbed_joined%, }"
  echo "::error::required-checks population contains a TAB in check name(s): $(sanitize_wfc "$tabbed_joined") — tab-separated measurement state cannot represent it" >&2
  exit 3
fi
declare -A REQSET; for n in "${REQNAMES[@]}"; do REQSET["$n"]=1; done
printf '%s\n' "${REQNAMES[@]}" | jq -Rn '[inputs]' > "$WORK/reqnames.json" || {
  echo "::error::could not build the required-name array" >&2; exit 3; }
if ! printf '%s\n' "${REQNAMES[@]}" | python3 "$WORK/sanitize.py" md-inline > "$WORK/mdnames.txt"; then
  echo "::error::could not markdown-escape the required-name display copies" >&2; exit 3
fi
mapfile -t md_names < "$WORK/mdnames.txt"
if [[ "${#md_names[@]}" -ne "${#REQNAMES[@]}" ]]; then
  echo "::error::markdown-escaped required-name display population drifted from its source population" >&2; exit 3
fi
declare -A MDNAME=()
for idx in "${!REQNAMES[@]}"; do MDNAME["${REQNAMES[$idx]}"]="${md_names[$idx]}"; done
for n in "${REQNAMES[@]}"; do
  if [[ -z "${MDNAME[$n]+x}" || -z "${MDNAME[$n]}" ]]; then
    echo "::error::markdown display copy missing for a validated required-check name" >&2
    exit 3
  fi
done
echo "required-check population: ${#REQNAMES[@]} names (derived from $REQ_FILE)"

# ---- (0b) bounds table -------------------------------------------------------
[[ -f "$BOUNDS" ]] || { echo "::error::bounds TSV missing: $BOUNDS" >&2; exit 3; }
bounds_input_rc=0
python3 - "$BOUNDS" 2>/dev/null <<'PY' || bounds_input_rc=$?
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
if [[ "$bounds_input_rc" -eq 1 ]]; then
  echo "::error::bounds TSV contains a NUL byte — shell measurement keys cannot represent it" >&2; exit 3
fi
if [[ "$bounds_input_rc" -eq 2 ]]; then
  echo "::error::bounds TSV has an unterminated final line — newline-terminate the row explicitly" >&2; exit 3
fi
if [[ "$bounds_input_rc" -eq 4 ]]; then
  echo "::error::bounds TSV is not valid UTF-8 — measurement keys must have one canonical byte form" >&2; exit 3
fi
if [[ "$bounds_input_rc" -ne 0 ]]; then
  echo "::error::could not validate the bounds TSV byte input" >&2; exit 3
fi
# Initialized-empty so ${#BPR[@]} / "${!BPR[@]}" stay set-u-safe on the
# zero-row path (a declared-but-never-assigned assoc is still unbound).
declare -A BPR=() BMQ=() BM=()
while IFS= read -r line || [[ -n "$line" ]]; do
  # Column count is counted on the RAW line: read collapses trailing
  # delimiters, so a 5th EMPTY column is invisible to the split itself
  # (NF includes it; a "test 600 600 0.30 <TAB>" row must fail, not pass).
  nf="$(awk -F'\t' '{print NF}' <<<"$line")"
  # Only 4 fields are bound. Split by parameter expansion rather than
  # `IFS=$'\t' read`: tab is IFS whitespace, so read collapses leading empty
  # fields and would mistake `<TAB>#junk...` for a comment row instead of the
  # structural empty-key row the canonical comparator rejects. On a >4-column
  # row f3 catches the remainder and the NF check below rejects the row before
  # any field is consumed.
  bn="${line%%$'\t'*}"
  rest="${line#*$'\t'}"
  f1="${rest%%$'\t'*}"
  rest="${rest#*$'\t'}"
  f2="${rest%%$'\t'*}"
  f3="${rest#*$'\t'}"
  # Trim leading/trailing whitespace off the key before the blank/comment
  # tests — mirrors the required-checks population parser above.
  bn="${bn#"${bn%%[![:space:]]*}"}"; bn="${bn%"${bn##*[![:space:]]}"}"
  if [[ "$bn" == \#* || "$line" =~ ^[[:space:]]*$ ]]; then continue; fi
  if [[ -z "$bn" ]]; then
    echo "::error::malformed bounds row (empty check_name): $(sanitize_wfc "$line")" >&2; exit 3; fi
  if [[ "$nf" -ne 4 || -z "${f1:-}" || -z "${f2:-}" || -z "${f3:-}" ]]; then
    echo "::error::malformed bounds row (needs exactly 4 columns): $(sanitize_wfc "$bn")" >&2; exit 3; fi
  if [[ -n "${BPR[$bn]+x}" ]]; then
    echo "::error::duplicate bounds row for '$(sanitize_wfc "$bn")'" >&2; exit 3; fi
  if [[ ! "$f1" =~ ^[0-9]+$ || ! "$f2" =~ ^[0-9]+$ || ! "$f3" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
    echo "::error::malformed bounds row (unparsable number): $(sanitize_wfc "$bn")" >&2; exit 3; fi
  if [[ "$f1" =~ ^0+$ || "$f2" =~ ^0+$ ]]; then
    echo "::error::malformed bounds row (bound must be > 0): $(sanitize_wfc "$bn")" >&2; exit 3; fi
  # margin must be < 2: a margin >= 2 makes bound x (1+margin) vacuously
  # permissive — the breach arm can never fire on it. Compare exact decimal
  # input rather than awk's binary float: 1.99999999999999999999 is below 2
  # even though it rounds upward as a double. The grammar is nonnegative
  # decimal, so the normalized integer part alone decides the predicate.
  margin_whole="${f3%%.*}"
  while [[ "$margin_whole" == 0* && "${#margin_whole}" -gt 1 ]]; do
    margin_whole="${margin_whole#0}"
  done
  if [[ "${#margin_whole}" -gt 1 || ! "$margin_whole" =~ ^[01]$ ]]; then
    echo "::error::malformed bounds row (margin $(sanitize_wfc "$f3") >= 2 — a vacuous bound): $(sanitize_wfc "$bn")" >&2; exit 3; fi
  BPR["$bn"]=$f1; BMQ["$bn"]=$f2; BM["$bn"]=$f3
done < "$BOUNDS"
for bn in "${!BPR[@]}"; do
  [[ -n "${REQSET[$bn]:-}" ]] || echo "::warning::bounds row for '$(sanitize_wfc "$bn")' has no required-checks.txt row — stale bound" >&2
done
echo "bound rows: ${#BPR[@]}"

# ---- (1) sample + extract per-run check timings ------------------------------
: > "$WORK/samples.tsv"
# SURF_RUNS counts green runs LISTED per surface; SURF_TOTAL counts qualifying
# sample rows per surface. Runs-listed > 0 with samples == 0 is a dead surface
# (see the `unsampled` finding) — distinct from a surface that listed nothing.
declare -A SURF_TOTAL SURF_RUNS
SURF_TOTAL[pull_request]=0; SURF_TOTAL[merge_group]=0
SURF_RUNS[pull_request]=0; SURF_RUNS[merge_group]=0
runs_seen=0; fetch_fail=0
for ev in pull_request merge_group; do
  # ONE list call per surface: the workflow-runs endpoint returns id,
  # check_suite_id, head_sha, and created_at inline — no per-run
  # actions/runs/$id fetch. per_page caps at 100; --paginate only when the
  # sample window needs more than one page (the 30-run default does not).
  page_size="$SAMPLE"; [[ "$page_size" -gt 100 ]] && page_size=100
  paginate=(); [[ "$SAMPLE" -gt 100 ]] && paginate=(--paginate)
  runs="$(gh api ${paginate[@]+"${paginate[@]}"} \
      "repos/$GH_REPO/actions/workflows/ci.yml/runs?event=$ev&status=success&per_page=$page_size" \
      --jq '.workflow_runs[] | [.id, (.check_suite_id // 0), .head_sha, .created_at] | @tsv' \
      2>"$WORK/err")" || {
    echo "::error::workflow-runs list ($ev) failed: $(sanitize_wfc "$(tail -1 "$WORK/err")")" >&2; exit 3; }
  runs="$(head -n "$SAMPLE" <<<"$runs")"
  if [[ -z "$runs" ]]; then
    echo "::warning::no green $ev ci.yml runs in the window — surface contributes no samples" >&2
    continue
  fi
  while IFS=$'\t' read -r rid csid sha created; do
    [[ -n "$rid" ]] || continue
    runs_seen=$((runs_seen + 1))
    SURF_RUNS[$ev]=$(( ${SURF_RUNS[$ev]:-0} + 1 ))
    checks="$(gh api --paginate "repos/$GH_REPO/commits/$sha/check-runs?per_page=100" 2>"$WORK/err")" || {
      echo "::warning::check-runs for run $rid unreadable — skipped ($(sanitize_wfc "$(tail -1 "$WORK/err")"))" >&2
      fetch_fail=$((fetch_fail + 1)); continue; }
    # Per required name: prefer the check run in the sampled run's OWN check
    # suite; else the resolvable candidate nearest to the run's creation.
    # Resolvable = completed AFTER the run was created (an earlier completion
    # belongs to a stale suite on the same sha — drop, never misattribute).
    # The projection writes a per-run file and appends ONLY on jq success — a
    # jq that dies mid-stream would otherwise count its partial rows as
    # samples. And a listed run whose projection produced ZERO rows counts as
    # a failed read, not a clean fetch: a 200 response with a missing/renamed
    # check_runs key (or an all-unresolvable payload) must not pass as
    # "fetched fine, sampled nothing".
    if printf '%s' "$checks" | jq -sr \
        --argjson req "$(cat "$WORK/reqnames.json")" \
        --argjson suite "${csid:-0}" --arg ev "$ev" --arg c0 "$created" '
      ([.[].check_runs[]?]) as $all
      | ($c0 | fromdateiso8601) as $t0
      | $req[] as $name
      | ([ $all[] | select(.name == $name and .conclusion == "success"
                           and .started_at != null and .completed_at != null
                           and ((.completed_at | fromdateiso8601) > $t0)) ]) as $cand
      | ([ $cand[] | select(.check_suite.id == $suite) ]) as $own
      # Inside the own suite pick the LATEST completed candidate — a retried
      # run reuses the same check_suite.id, and API order is not chronological
      # (the stale attempt can sort first and misattribute the wall clock).
      | (if ($own | length) > 0 then ($own | max_by(.completed_at | fromdateiso8601))
         elif ($cand | length) > 0
           then ($cand | min_by(((.started_at | fromdateiso8601) - $t0) | fabs))
         else null end) as $p
      | select($p != null)
      | "\($name)\t\($ev)\t\((($p.completed_at | fromdateiso8601) - $t0) | floor)\t\((($p.completed_at | fromdateiso8601) - ($p.started_at | fromdateiso8601)) | floor)"
    ' > "$WORK/run-samples.tsv"; then
      if [[ -s "$WORK/run-samples.tsv" ]]; then
        cat "$WORK/run-samples.tsv" >> "$WORK/samples.tsv"
      else
        echo "::warning::check-runs fetch for run $rid produced zero qualifying samples — counted as a failed read" >&2
        fetch_fail=$((fetch_fail + 1))
      fi
    else
      echo "::warning::check-runs payload for run $rid unparseable — skipped" >&2
      fetch_fail=$((fetch_fail + 1))
    fi
  done <<<"$runs"
done
total_samples="$(awk 'END{print NR}' "$WORK/samples.tsv")"
while IFS=$'\t' read -r _ sv _lat _dur; do
  SURF_TOTAL[$sv]=$(( ${SURF_TOTAL[$sv]:-0} + 1 ))
done < "$WORK/samples.tsv"
echo "sampled runs: $runs_seen (failed/empty check-runs reads: $fetch_fail); qualifying samples: $total_samples"
if [[ "$runs_seen" -gt 0 && "$fetch_fail" -eq "$runs_seen" ]]; then
  echo "::error::every per-run check-runs read failed or produced zero qualifying samples — cannot establish a measurement" >&2; exit 3
fi

# ---- (2) aggregate: nearest-rank p50/p90 per (check, surface) ----------------
if ! python3 - "$WORK/samples.tsv" "$WORK/rows.tsv" <<'PY'; then
import sys, math
samples = {}
for line in open(sys.argv[1], encoding="utf-8", newline="\n"):
    p = line.rstrip("\n").split("\t")
    if len(p) != 4:
        continue
    samples.setdefault((p[0], p[1]), []).append((int(float(p[2])), int(float(p[3]))))
def pct(vals, q):
    v = sorted(vals)
    return v[max(0, math.ceil(q * len(v)) - 1)]
with open(sys.argv[2], "w", encoding="utf-8", newline="\n") as out:
    for (name, surf), pairs in samples.items():
        lat = [a for a, _ in pairs]; dur = [b for _, b in pairs]
        out.write(f"{name}\t{surf}\t{len(lat)}\t{pct(lat,.5)}\t{pct(lat,.9)}\t{pct(dur,.9)}\n")
PY
  echo "::error::aggregation failed" >&2; exit 3
fi

declare -A ROW
while IFS=$'\t' read -r rn rs rc rp50 rp90 rd90; do
  ROW["$rn|$rs"]="$rc	$rp50	$rp90	$rd90"
done < "$WORK/rows.tsv"

# ---- (3) threshold ------------------------------------------------------------
# One stable line per finding: type<TAB>check<TAB>surface<TAB>magnitude-text.
# The sentinel hashes the FIRST THREE fields only — magnitudes slide with the
# sample window and would defeat dedupe during a persistent episode.
findings=()
for n in "${REQNAMES[@]}"; do
  unbound=0
  if [[ -z "${BPR[$n]+x}" ]]; then
    unbound=1
    findings+=("unbound	$n	-	no row in scripts/required-check-wallclock-bounds.tsv")
  fi
  for ev in pull_request merge_group; do
    row="${ROW[$n|$ev]:-}"
    n_samp=0; [[ -n "$row" ]] && n_samp="${row%%	*}"
    if [[ "${SURF_TOTAL[$ev]:-0}" -gt 0 && "$n_samp" -eq 0 ]]; then
      findings+=("unmeasured	$n	$ev	no qualifying sample in the sampled window")
    fi
    [[ "$n_samp" -gt 0 && "$unbound" -eq 0 ]] || continue
    p90=""; IFS=$'\t' read -r _rc _p50 p90 _d90 <<<"$row"
    if [[ "$ev" == pull_request ]]; then b="${BPR[$n]}"; else b="${BMQ[$n]}"; fi
    exact_rc=0
    exact_verdict="$(exact_bound_exceeded "$p90" "$b" "${BM[$n]}")" || exact_rc=$?
    if [[ "$exact_rc" -ne 0 || ( "$exact_verdict" != "0" && "$exact_verdict" != "1" ) ]]; then
      echo "::error::could not evaluate the exact decimal wallclock threshold" >&2
      exit 3
    fi
    if [[ "$exact_verdict" == "1" ]]; then
      findings+=("breach	$n	$ev	p90=${p90}s bound=${b}s margin=${BM[$n]}")
      echo "::error::wallclock p90 breach: '$(sanitize_wfc "$n")' ($ev) p90=${p90}s > bound ${b}s x (1+${BM[$n]})" >&2
    fi
  done
done
# A surface that LISTED green runs but resolved zero qualifying samples is a
# dead surface — one surface-level `unsampled` finding, loud never green. A
# surface that listed NO runs stays the reported no-data case (exit 0).
for ev in pull_request merge_group; do
  if [[ "${SURF_RUNS[$ev]:-0}" -gt 0 && "${SURF_TOTAL[$ev]:-0}" -eq 0 ]]; then
    findings+=("unsampled	-	$ev	listed ${SURF_RUNS[$ev]} green run(s) but produced zero qualifying samples — the whole surface is unmeasurable")
    echo "::error::surface $ev listed ${SURF_RUNS[$ev]} green run(s) but produced zero qualifying samples — dead surface, not a quiet week" >&2
  fi
done
echo "flagged findings: ${#findings[@]}"

# ---- (4) compose the standing report body ------------------------------------
sentinel_id() { printf '%s\n' "${findings[@]:+${findings[@]}}" | sed '/^$/d' \
  | cut -f1-3 | LC_ALL=C sort | sha1sum | cut -d' ' -f1; }
set_sha=""; [[ "${#findings[@]}" -gt 0 ]] && set_sha="$(sentinel_id)"
sentinel="${SENTINEL_PREFIX}drift=${set_sha} -->"

fline() {
  local t n s mag; IFS=$'\t' read -r t n s mag <<<"$1"
  local dn="${MDNAME[$n]:-missing-check-name}"
  case "$t" in
    breach)     printf -- "- breach: \`%s\` (\`%s\`) — %s\n" "$dn" "$s" "$mag" ;;
    unbound)    printf -- "- unbound: \`%s\` — %s\n" "$dn" "$mag" ;;
    unmeasured) printf -- "- unmeasured: \`%s\` (\`%s\`) — %s\n" "$dn" "$s" "$mag" ;;
    unsampled)  printf -- "- unsampled: \`%s\` surface — %s\n" "$s" "$mag" ;;
    # An unknown finding type renders VISIBLY — never silently dropped from
    # the report/comment it was flagged into.
    *)          printf -- "- %s: \`%s\` (\`%s\`) — %s\n" "$t" "$dn" "$s" "$mag" ;;
  esac
}

{
  printf '### wallclock-p90-watch: required-check wall-clock report\n\n'
  # Staleness signal for the digest's §6 read: a dead watch leaves this line
  # (and the issue's updatedAt) a full week+ stale.
  printf 'Report refreshed: %s\n\n' "$(date -u +%FT%TZ)"
  printf 'Standing report for #11774 (epic #11556, Lever E). The weekly workflow\n'
  printf 'rewrites this body in place; a drift comment posts only when the\n'
  printf 'flagged-set sentinel hash changes. This tracker never auto-closes.\n\n'
  printf 'Sample: last %s green `pull_request` + %s green `merge_group` `ci.yml` runs\n' \
    "$SAMPLE" "$SAMPLE"
  printf '(conclusion=success only; %s qualifying samples this window).\n' "$total_samples"
  if [[ "$total_samples" -eq 0 && "${#findings[@]}" -eq 0 ]]; then
    printf '**No qualifying samples in the sampled window — no measurement this\n'
    printf 'week. This is reported, not a ratchet failure.**\n'
  fi
  printf 'Metric: `p50`/`p90` of latency (check.completed_at − run.created_at = queue\n'
  printf '+ runner + execution); `p90 dur` is the execution-only diagnostic.\n'
  printf 'Bounds: `scripts/required-check-wallclock-bounds.tsv`; breach iff\n'
  printf 'p90 > bound × (1 + margin). Epic goal: PR p90 ≤ %ss / merge-queue p90 ≤ %ss.\n\n' \
    "$GOAL_PR_S" "$GOAL_MQ_S"
  printf '| required check | surface | n | p50 (s) | p90 (s) | p90 dur (s) | bound (s) | goal (s) |\n'
  printf '|---|---|---|---|---|---|---|---|\n'
  for n in "${REQNAMES[@]}"; do
    for ev in pull_request merge_group; do
      row="${ROW[$n|$ev]:-}"
      if [[ "$ev" == pull_request ]]; then goal=$GOAL_PR_S; else goal=$GOAL_MQ_S; fi
      bound="—"; [[ -n "${BPR[$n]+x}" ]] && { [[ "$ev" == pull_request ]] && bound="${BPR[$n]}" || bound="${BMQ[$n]}"; }
      dn="${MDNAME[$n]:-missing-check-name}"
      if [[ -n "$row" ]]; then
        IFS=$'\t' read -r rc rp50 rp90 rd90 <<<"$row"
        printf '| `%s` | %s | %s | %s | %s | %s | %s | %s |\n' "$dn" "$ev" "$rc" "$rp50" "$rp90" "$rd90" "$bound" "$goal"
      else
        printf '| `%s` | %s | 0 | — | — | — | %s | %s |\n' "$dn" "$ev" "$bound" "$goal"
      fi
    done
  done
  printf '\n**Findings**\n\n'
  if [[ "${#findings[@]}" -gt 0 ]]; then
    for f in "${findings[@]}"; do fline "$f"; done
  else
    printf '_None._\n'
  fi
  printf '\n%s\n' "$sentinel"
} > "$WORK/body.md"
sanitize_file "$WORK/body.md"
cat "$WORK/body.md"

if [[ "$PRINT_REPORT" -eq 1 ]]; then
  printf '\nderived required-check population (%s names):\n' "${#REQNAMES[@]}"
  printf '%s\n' "${REQNAMES[@]}" > "$WORK/population.raw"
  sanitize_to_file "$WORK/population.raw" "$WORK/population.clean"
  cat "$WORK/population.clean"
  printf '\naggregated rows (check / surface / n / p50 / p90 / p90dur):\n'
  sanitize_to_file "$WORK/rows.tsv" "$WORK/rows.clean"
  cat "$WORK/rows.clean"
  printf '\nflagged set:\n'
  printf '%s\n' "${findings[@]:+${findings[@]}}" > "$WORK/flagged.raw"
  sanitize_to_file "$WORK/flagged.raw" "$WORK/flagged.clean"
  cat "$WORK/flagged.clean"
  exit 0
fi

# ---- (5) compose the would-be drift comment ------------------------------------
{
  if [[ "${#findings[@]}" -gt 0 ]]; then
    printf '### wallclock-p90-watch: drift findings\n\n'
    printf 'The flagged-set identity changed — the standing table lives in the issue\n'
    printf 'body (rewritten every run). Offenders:\n\n'
    for f in "${findings[@]}"; do fline "$f"; done
  else
    printf '### wallclock-p90-watch: all clear\n\n'
    printf 'The flagged set emptied — no breaches, unbound, unmeasured, or\n'
    printf 'unsampled required contexts in the sampled window.\n'
  fi
  printf '\n%s\n' "$sentinel"
} > "$WORK/comment.md"
sanitize_file "$WORK/comment.md"

verdict=0; [[ "${#findings[@]}" -gt 0 ]] && verdict=1

if [[ "$DRY_RUN" -eq 1 ]]; then
  printf '\n--- would-be comment ---\n'
  cat "$WORK/comment.md"
  echo "dry-run: nothing posted, no sentinel spent (verdict exit $verdict)"
  exit "$verdict"
fi

# ---- (6) tracker lifecycle ------------------------------------------------------
# Find-or-file the ONE open watch-owned tracker by exact title. Client-side
# title+author filtering, same as the sibling watches: a same-title issue filed
# by anyone else on this public repo is never adopted.
ilist="$(gh issue list -R "$GH_REPO" --state open \
    --search "in:title \"$TRACKER_TITLE\"" --limit 20 --json number,title,author 2>"$WORK/err")" || {
  echo "::error::tracker find failed: $(sanitize_wfc "$(tail -1 "$WORK/err")")" >&2; exit 3; }
mapfile -t tracker_ids < <(printf '%s' "$ilist" | jq -r --arg t "$TRACKER_TITLE" '
    def bot: . == "github-actions" or . == "app/github-actions" or . == "github-actions[bot]";
    [.[] | select(.title == $t and ((.author.login // "") | bot)) | .number]
    | sort | .[]' 2>/dev/null)
tracker="${tracker_ids[0]:-}"
if [[ "${#tracker_ids[@]}" -gt 1 ]]; then
  echo "::warning::${#tracker_ids[@]} open watch-authored issues titled '$TRACKER_TITLE' (${tracker_ids[*]}) — acting on #${tracker}; the watch owns exactly one tracker, close the duplicates manually" >&2
fi
[[ "$tracker" =~ ^[0-9]+$ ]] || tracker=""

last_sha=""
if [[ -n "$tracker" ]]; then
  ijson="$(gh issue view "$tracker" -R "$GH_REPO" --json body,author,comments 2>"$WORK/err")" || {
    echo "::error::could not read tracker #${tracker}" >&2; exit 3; }
  last_sha="$(printf '%s' "$ijson" | jq -r --arg p "${SENTINEL_PREFIX}drift=" '
      def bot: . == "github-actions" or . == "app/github-actions" or . == "github-actions[bot]";
      . as $i
      | ([(if (($i.author.login // "") | bot) then ($i.body // "") else "" end)]
         + [$i.comments[] | select(((.author.login // "") | bot)
             and ((.body // "") | contains($p))) | .body])
      | map(select(contains($p))) | last // ""
      | (capture("(?m)^" + $p + "(?<h>[0-9a-f]{40}) -->\r?$") | .h) // ""' 2>/dev/null)" || {
    echo "::error::could not evaluate the sentinel state of #${tracker}" >&2; exit 3; }
fi

# The `ci/wallclock-p90` label is the digest §6 read's selector — create it
# idempotently before the upsert so both the create and the re-add paths can
# attach it (a repo-level label deletion self-heals on the next run).
gh label create ci/wallclock-p90 -R "$GH_REPO" --color 0e8a16 \
    --description "standing tracker for the wallclock-p90 weekly watch" >/dev/null 2>"$WORK/err" || true

if [[ -z "$tracker" ]]; then
  gh issue create -R "$GH_REPO" --title "$TRACKER_TITLE" --label ci/wallclock-p90 \
      --body-file - <"$WORK/body.md" >"$WORK/created" 2>"$WORK/err" || {
    echo "::error::tracker create failed" >&2; exit 1; }
  echo "filed standing tracker: $(tail -1 "$WORK/created")"
  exit "$verdict"
fi

# Post the drift comment BEFORE the body rewrite. The comment is what carries
# the new sentinel into the issue's comment history; if the body were
# rewritten first and the comment post then failed, the new sentinel would sit
# in the body with no comment behind it — the next run would read "already
# posted" and suppress the repost forever. Ordering it this way is
# duplicate-on-failure (loud), never drop-on-failure. (The create path is
# already atomic: body + label land in one call.)
if [[ "$last_sha" != "$set_sha" ]]; then
  gh issue comment "$tracker" -R "$GH_REPO" --body-file - <"$WORK/comment.md" >/dev/null 2>"$WORK/err" || {
    echo "::error::posting the drift comment on #${tracker} failed" >&2; exit 1; }
  echo "posted drift comment on #${tracker} (drift=${set_sha:-<empty>})"
else
  echo "unchanged flagged set on tracker #${tracker} (drift=${set_sha:-<empty>}) — no repost"
fi

# The standing report: rewrite the body every run, whatever the verdict. The
# --add-label re-attaches the selector if a human stripped it (self-heal).
gh issue edit "$tracker" -R "$GH_REPO" --add-label ci/wallclock-p90 \
    --body-file - <"$WORK/body.md" >/dev/null 2>"$WORK/err" || {
  echo "::error::report-body rewrite on #${tracker} failed" >&2; exit 1; }
echo "rewrote report body on tracker #${tracker}"
exit "$verdict"
