#!/usr/bin/env bash
#
# Follow-through for #15060: has every workspace whose save the git-data store refused saved again since the fix?
#
# PROPERTY. Exit 0 only when every workspace and worktree PAIR with a refused save has a confirmed save NEWER than its last
# refusal. A false 0 is the costly error (the kept working copies would be released), so what cannot be read is never a pass.
#
# WHAT IT READS. One query over the hot table and the archive, from 2026-12-29 (the day of the refusals), for two lines that
# apps/web-platform/server/git-data-replication.ts writes:
#   refused    the report with op git_data_replication_push and message `git-data replication push failed ...`, when git's own
#              text in it says the store lacks an object (`unresolved delta`, `missing necessary objects`,
#              `Could not read <40 hex characters>`) or the structured `"refusal":"missing_objects"` field is present.
#              Never the bare `Could not read`: git prints `Could not read from remote repository` for any ssh outage.
#   confirmed  the WARN line with exactly the text CONFIRMED_MSG below.
# Both carry workspaceIdHash and worktreeIdHash. A newer confirmed line of ANOTHER worktree proves nothing.
#
# WHERE THE DECISION LIVES. The SQL only fetches the candidate rows (decoded host, container and message text). Which row counts,
# the grouping by pair and the comparison are one jq program, so the offline suite can run them on rows; no ClickHouse is needed.
# The message is read by key and not parsed as JSON: Vector's scrubber leaves `"message":[redacted]` in the stored error report,
# so the refused rows are NOT valid JSON, while the confirmed line is. An unescaped `"op":"` can only be a real key, because a
# quote inside a JSON value is written `\"`.
#
# A ROW COUNTS only when its CONTAINER_NAME is the app container. The log source is shared with webhook logs, which quote issue
# text. An app row whose host, time or hashes are not usable is never skipped (exit 3), and neither is a push report that the
# shipper cut off at 10,000 characters before its message: it may be a refusal, and it names no workspace.
#
# WHAT IT PRINTS. `refused=<n> recovered=<m> hosts_refused=<n> hosts_confirmed=<m>` and one sentence. Counts only: no hash, no row
# and no host name, because the sweeper posts the output as a public issue comment. refused and recovered count pairs.
# hosts_confirmed counts the hosts on which EVERY pair refused there has also been confirmed there, so it equals hosts_refused only
# when each host's own copy is proven.
#
# EXIT (sweep-followthroughs.sh contract; never 1, which would read as FAIL; enroll #15060 with autoclose=never so a
# partial-host exit 0 reports without closing #15060 before the remaining host's working copy is confirmed):
#   0   at least one refused pair, and every one has recovered
#   2   at least one pair has not recovered yet. It does not prove that the workspace is still refused: a save that needs no cut
#       writes no confirmed line
#   3   a read failed, no refused row was found, or a hash is `pepper_unset` (or a row is unusable, see above)
#   5   from 2027-03-15: any result that would be 2 or 3; from 2027-03-27: always, because the refused rows may have expired
#       (90 days), and a pair that is gone from the log cannot be told from a recovered one
#   78  refused to run under xtrace with a live credential (#7797)
#
# READ-ONLY. One SELECT through scripts/betterstack-query.sh. Credentials: BETTERSTACK_QUERY_{HOST,USERNAME,PASSWORD}.
#   doppler run -p soleur -c prd_terraform -- bash scripts/followthroughs/git-data-refused-saves-recovered-15060.sh
# Test seam: REFUSED_SAVES_15060_NOW_EPOCH (the clock). The sweeper's scrubbed environment does not forward it.
#
# RETIREMENT, when #15060 is closed: this file, its .test.sh, its run_suite line in scripts/test-all.sh, its rows in
# scripts/suite-shard-legs.tsv and scripts/suite-durations.tsv, its entries in scripts/lint-betterstack-emitter-read.sh and
# scripts/lib/test-affected-paths.sh, the confirmed line in git-data-replication.ts, both #15060 parity tests
# (CONFIRMED_MSG and REFUSED_*) in apps/web-platform/test/git-data-replication.test.ts, the confirmed-line assertions in
# apps/web-platform/test/git-data-replication-old-fork-real-git.test.ts, and the two `SINCE #15060` clauses in
# knowledge-base/engineering/architecture/diagrams/model.c4 (regenerating model.likec4.json). Keep the archived plan's
# baseline entry in plugins/soleur/test/preflight-discoverability-test.test.ts (G1 walks plans/archive/ permanently).
set -uo pipefail

# (#7797) Shell tracing would echo the credentials once expanded. `${VAR:+x}` tests non-emptiness without expanding the value.
case "$-" in
  *x*)
    if [ -n "${BETTERSTACK_QUERY_PASSWORD:+x}" ]; then
      printf '[FATAL] refusing to run under xtrace with a live credential set (see #7797). Unset it to trace safely.\n' >&2
      exit 78
    fi
    ;;
esac
export LC_ALL=C
unset SSLKEYLOGFILE CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME HOSTALIASES LOCALDOMAIN RES_OPTIONS

# git-data-replication.test.ts reads this constant and matches it against the line the code really writes. Keep it a plain literal.
readonly CONFIRMED_MSG='git-data store save confirmed'
readonly REFUSED_MSG='git-data replication push failed'
readonly REFUSED_OP='git_data_replication_push'
readonly REFUSAL_RE='unresolved delta|missing necessary objects|Could not read [0-9a-f]{40}([^0-9a-f]|$)|"refusal":"missing_objects"'
readonly APP_CONTAINER='soleur-web-platform'
readonly SINCE='2026-12-29 00:00:00'
readonly ROW_LIMIT=5000
readonly ACTION_FROM='2027-03-15T00:00:00Z'
readonly EXPIRED_FROM='2027-03-27T00:00:00Z'

NOW="${REFUSED_SAVES_15060_NOW_EPOCH:-$(date -u +%s 2>/dev/null)}"
ACTION_EPOCH="$(date -u -d "$ACTION_FROM" +%s 2>/dev/null)"
EXPIRED_EPOCH="$(date -u -d "$EXPIRED_FROM" +%s 2>/dev/null)"
if ! [[ "$NOW" =~ ^[1-9][0-9]{9}$ && "$ACTION_EPOCH" =~ ^[1-9][0-9]{9}$ && "$EXPIRED_EPOCH" =~ ^[1-9][0-9]{9}$ ]]; then
  echo "CANNOT ESTABLISH: the clock or a deadline did not resolve to a time."
  exit 3
fi

finish() { # <0|2|3> <sentence> -- the only way out after this point; applies the two dates of the exit table
  if (( NOW >= EXPIRED_EPOCH )); then
    printf 'ACTION REQUIRED: since %s the refused rows may have expired, so no result is a proof any more (it would have been exit %s). %s Record the last result on #15060 and remove the follow-through label.\n' "${EXPIRED_FROM%%T*}" "$1" "$2"
    exit 5
  fi
  if (( $1 != 0 && NOW >= ACTION_EPOCH )); then
    printf 'ACTION REQUIRED: not proven by %s (it would have been exit %s). %s Record the last result on #15060 and remove the follow-through label.\n' "${ACTION_FROM%%T*}" "$1" "$2"
    exit 5
  fi
  case "$1" in
    0) printf 'PASS: %s\n' "$2" ;;
    2) printf 'NOT YET: %s\n' "$2" ;;
    *) printf 'CANNOT ESTABLISH: %s\n' "$2" ;;
  esac
  exit "$1"
}

for _tool in jq timeout mktemp; do
  command -v "$_tool" >/dev/null 2>&1 || finish 3 "the tool ${_tool} is missing."
done
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BSQ="${ROOT}/scripts/betterstack-query.sh"
# shellcheck source=../lib/betterstack-sources.sh
source "${ROOT}/scripts/lib/betterstack-sources.sh" || finish 3 "betterstack-sources.sh could not be loaded."
# shellcheck source=../lib/betterstack-read-classify.sh
source "${ROOT}/scripts/lib/betterstack-read-classify.sh" || finish 3 "betterstack-read-classify.sh could not be loaded."

WORK="$(mktemp -d -t gd-refused-saves.XXXXXXXX)" || finish 3 "no scratch directory."
case "$WORK" in /?*) : ;; *) finish 3 "the scratch directory is not absolute." ;; esac
trap 'rm -rf "$WORK" 2>/dev/null' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM HUP

# --- the single read: candidate rows only. `text` is the message as JSON text, whether it is stored as a string or as an object.
# Predicates are pushed into both UNION ALL arms and scoped to APP_CONTAINER + git-data worktree refs so unrelated git failures
# cannot exhaust ROW_LIMIT over the 90-day window.
readonly SQL_PRED="JSONExtractString(raw,'CONTAINER_NAME') = '${APP_CONTAINER}' AND (raw LIKE '%${CONFIRMED_MSG}%' OR raw LIKE '%${REFUSED_MSG}%' OR (raw LIKE '%Command failed: git%' AND raw LIKE '%refs/soleur/worktrees/%'))"
sql="SELECT dt,
  JSONExtractString(raw,'host_name') AS host,
  JSONExtractString(raw,'CONTAINER_NAME') AS container,
  if(toString(JSONType(raw,'message')) = 'String', JSONExtractString(raw,'message'), JSONExtractRaw(raw,'message')) AS text
FROM (SELECT dt, raw FROM remote(\$BS_TABLE) WHERE dt >= toDateTime('${SINCE}', 'UTC') AND ${SQL_PRED}
      UNION ALL SELECT dt, raw FROM s3Cluster(primary, \$BS_TABLE_S3) WHERE _row_type = 1 AND dt >= toDateTime('${SINCE}', 'UTC') AND ${SQL_PRED})
LIMIT $((ROW_LIMIT + 1)) FORMAT JSONEachRow"

rc=0
BS_TABLE="$BS_CONTROL_TABLE" BS_TABLE_S3="$BS_CONTROL_TABLE_S3" timeout -k 5 150 bash "$BSQ" "$sql" >"${WORK}/bs.out" 2>"${WORK}/bs.err" || rc=$?
if (( rc != 0 )); then
  # The reader's credential-refusal marker is value-free and is the only stderr line surfaced.
  grep -m1 '^SOLEUR_CREDENTIAL_REFUSED' "${WORK}/bs.err" >&2 || true
  finish 3 "the log could not be read (read_class=bs-$(bs_read_classify "$rc" "${WORK}/bs.out"))."
fi

# --- classify, group by pair, compare -------------------------------------------------------------------------------------
# One line of counts: rows unusable no_pepper refused recovered hosts_refused hosts_confirmed. A line that is not the expected
# object makes jq fail, and a failed jq is a failed read, never a zero.
facts="$(jq -n -r --arg app "$APP_CONTAINER" --arg confirmed "$CONFIRMED_MSG" --arg refused "$REFUSED_MSG" --arg op "$REFUSED_OP" --arg refusal "$REFUSAL_RE" '
  def value($k): (capture("\"" + $k + "\":\"(?<v>[^\"\\\\]*)\"") | .v) // "";
  def leg: {"soleur-web-platform": "primary", "soleur-inngest-prd": "primary", "soleur-web-2": "secondary"}[.];
  [inputs
    | if type == "object" and ([.dt, .host, .container, .text] | all(type == "string")) then . else error("unclean") end] as $rows
  | [$rows[] | select(.container == $app) | . as $r | .text
      | (if contains("\"msg\":\"" + $refused) then (if test($refusal) then "refused" else "other" end)
         elif contains("\"msg\":\"" + $confirmed + "\"") then "confirmed"
         elif contains("\"msg\":\"") then "other"
         elif contains($refused) or contains($confirmed) or (contains("Command failed: git") and contains("refs/soleur/worktrees/")) then "cut"
         else "other" end) as $kind
      | select($kind != "other")
      | {kind: $kind, t: $r.dt, leg: ($r.host | leg), w: value("workspaceIdHash"), tree: value("worktreeIdHash"), op: value("op")}
      | .pair = [.w, .tree]
      | .no_pepper = (.w == "pepper_unset" or .tree == "pepper_unset")
      | .usable = (.kind != "cut" and .leg != null and (.kind == "confirmed" or .op == $op)
          and (.pair | all(test("^[0-9a-f]{64}$"))) and (.t | test("^[0-9]{4}-[0-9]{2}-[0-9]{2} [0-9]{2}:[0-9]{2}:[0-9]{2}[.][0-9]{6}$")))] as $e
  | [$e[] | select(.usable and .kind == "confirmed")] as $ok
  | ([$e[] | select(.usable and .kind == "refused")] | group_by(.pair)
      | map({pair: .[0].pair, last: (map(.t) | max), legs: (map(.leg) | unique)}
          | . as $p | .proven_on = ([$ok[] | select(.pair == $p.pair and .t > $p.last) | .leg] | unique))) as $pairs
  | ([$pairs[].legs[]] | unique) as $hosts
  | [ ($rows | length),
      ([$e[] | select(.usable | not)] | length),
      ([$e[] | select(.no_pepper)] | length),
      ($pairs | length),
      ([$pairs[] | select(.proven_on != [])] | length),
      ($hosts | length),
      ([$hosts[] | . as $h | select(all($pairs[] | select(.legs | index([$h]) != null); .proven_on | index([$h]) != null))] | length) ]
  | map(tostring) | join(" ")' "${WORK}/bs.out" 2>/dev/null)" || facts=""
[[ "$facts" =~ ^[0-9]+(\ [0-9]+){6}$ ]] || finish 3 "the answer could not be read (read_class=bs-response-shape)."
read -r rows unusable no_pepper refused recovered hosts_refused hosts_confirmed <<<"$facts"

(( rows <= ROW_LIMIT )) || finish 3 "the answer reached its ${ROW_LIMIT}-row limit, so it is cut off."
printf 'refused=%s recovered=%s hosts_refused=%s hosts_confirmed=%s\n' "$refused" "$recovered" "$hosts_refused" "$hosts_confirmed"
(( no_pepper == 0 )) || finish 3 "a row carries the hash pepper_unset, so it names no workspace."
(( unusable == 0 )) || finish 3 "${unusable} row(s) of a refused or confirmed save could not be used (host, time or hash missing, or the report was cut off)."
(( refused > 0 )) || finish 3 "no refused save was found, so there is nothing to compare with."
(( recovered == refused )) || finish 2 "$((refused - recovered)) of ${refused} refused workspace pair(s) have no confirmed save after their last refusal."
if (( hosts_confirmed < hosts_refused )); then
  finish 0 "every refused workspace pair has a confirmed save after its last refusal, but only ${hosts_confirmed} of ${hosts_refused} refused host(s) are confirmed — keep the hold on the remaining host's working copy until confirmed (#15060 enrolled with autoclose=never)."
fi
finish 0 "every refused workspace pair has a confirmed save after its last refusal on every refused host."
