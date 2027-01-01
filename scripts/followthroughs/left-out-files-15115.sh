#!/usr/bin/env bash
# Daily check for #15115: does a user have new knowledge-base files that no automatic save takes?
#
# The automatic commit leaves out new files below a folder that has a `.git` of its own (Y12 of PR #15091), and nobody tells the
# user. Each time it does, the server sends the warning op:kb-sync.other-repository-left-out. This check counts those warnings
# from the commit that added this file, which is the squash merge. An alert tells us first. This check is a reminder: it never
# closes the issue, because only the notice to the user does.
# It does not see a repository of its own in knowledge-base/ with no file of this project in it: that gives no warning (see #15115).
#
# EXIT CODES (sweeper contract):
#   2 = NOT YET           no such warning so far
#   3 = CANNOT ESTABLISH  a count could not be read
#   5 = ACTION REQUIRED   at least one warning: write to the user at once; or 14 days are over and the issue is still open
#   78 = refused to run under xtrace
# Never 0, see above. Never 1: a warning is work to do and no failed check.
#
# It also prints how often a session start brought a copy up to the saved work, per host, and how often it could not, per
# reason (#15006). These counts change no verdict.
#
# LIMITS. It counts warnings, not users: the user is a hash in the event's extra data, which this endpoint cannot group by.
# The browser code holds this project's address, so anyone can send such an event: read it before you write to anybody.
# That the new code ran on both hosts is checked after the merge of PR #15091 and not here.
#
# CREDENTIAL: SENTRY_ACTIONS_RO_TOKEN, read-only. RETIREMENT: this file, its .test.sh, the run_suite line in scripts/test-all.sh,
# the rows in scripts/suite-shard-legs.tsv, scripts/suite-durations.tsv, scripts/sentry-events-dataset-pins.test.sh and
# scripts/lib/test-affected-paths.sh.
set -uo pipefail

case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this probe handles a live credential and -x would print it (see #7797)\n' >&2; exit 78 ;;
esac

# soleur:followthrough-stub v1

export LC_ALL=C
# (#7873) Clear TLS, CA and proxy overrides before any credentialed curl.
unset SSLKEYLOGFILE CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME \
      HOSTALIASES LOCALDOMAIN RES_OPTIONS \
      OPENSSL_CONF OPENSSL_MODULES OPENSSL_ENGINES LD_PRELOAD LD_LIBRARY_PATH LD_AUDIT

readonly DAYS=14

cannot() { printf 'CANNOT ESTABLISH: %s\n' "$1"; exit 3; }

# (#9597) A quote or a newline in the token would inject into curl's stdin config.
bearer_ok() { case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac; }
bearer_ok "${SENTRY_ACTIONS_RO_TOKEN:-}" || cannot "SENTRY_ACTIONS_RO_TOKEN is missing or malformed"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || cannot "no script folder"
start_s="${FT_LEFT_OUT_START_EPOCH:-$(git -C "$HERE" log --diff-filter=A --format=%ct -- "$(basename "${BASH_SOURCE[0]}")" 2>/dev/null | tail -n 1)}"
[[ "$start_s" =~ ^[0-9]+$ ]] || cannot "the commit that added this check is not in the checkout"
now_s="$(date -u +%s)"
((now_s > start_s)) || cannot "the commit that added this check is in the future"
days=$(((now_s - start_s) / 86400))

utc() { date -u -d "@$1" '+%Y-%m-%dT%H:%M:%SZ'; }
START_ISO="$(utc "$start_s")"
END_ISO="$(utc "$now_s")"

# counts <field> <query>: one line "<value> <count>" per value of the field. NODE_ENV is the environment.
counts() {
  local query_enc resp status body
  query_enc="$(jq -rn --arg q "$2 project:web-platform environment:production" '$q | @uri')" || return 1
  resp="$(curl --disable --noproxy '*' --proto '=https' -g -sS --max-time 20 -w '\nHTTP_STATUS:%{http_code}' -H "Accept: application/json" --config - "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/events/?dataset=errors&query=${query_enc}&start=${START_ISO}&end=${END_ISO}&per_page=100&field=${1}&field=count()" < <(printf 'header = "Authorization: Bearer %s"\n' "$SENTRY_ACTIONS_RO_TOKEN") 2>/dev/null)" || return 1
  status="${resp##*HTTP_STATUS:}"
  body="${resp%$'\n'HTTP_STATUS:*}"
  [[ "$status" == 200 ]] || return 1
  # The output becomes an issue comment, so a value is cut down to plain characters.
  jq -r 'if (.data | type) != "array" then error("shape") else .data[]
    | (.["count()"] | if type == "number" and . >= 0 and . == floor then . else error("count") end) as $n
    | (del(.["count()"]) | [.[]] | if length == 1 then .[0] // "unknown" else error("field") end | tostring | gsub("[^A-Za-z0-9_.:-]"; "?") | .[0:60])
      + " \($n)" end' <<<"$body" 2>/dev/null
}
total() { awk '{ n += $NF } END { print n + 0 }' <<<"$1"; }
list() { awk 'NF { printf "%s%s %s", sep, $1, $2; sep = ", " } END { if (!sep) printf "none" }' <<<"$1"; }

left_out="$(counts 'tags%5Bop%5D' 'feature:session-sync op:kb-sync.other-repository-left-out')" || cannot "the Sentry query for the warning failed"
any="$(counts 'environment' '')" || cannot "the Sentry query for all events failed"
forwarded="$(counts 'tags%5Bhost%5D' 'feature:store-catch-up op:forwarded')" || cannot "the Sentry query for copies brought up to the saved work failed"
stopped="$(counts 'tags%5Breason%5D' 'op:git-data-unavailable reason:[copy_behind,copy_diverged,copy_update_failed]')" || cannot "the Sentry query for copies not brought up to the saved work failed"

n="$(total "$left_out")"
printf 'since=%s day=%s/%s left-out warnings=%s; copies brought up to the saved work, per host: %s; not brought up, per reason: %s\n' \
  "$START_ISO" "$days" "$DAYS" "$n" "$(list "$forwarded")" "$(list "$stopped")"

if ((n > 0)); then
  echo "ACTION REQUIRED: $n warning(s) that new knowledge-base files are in no automatic save. Read the events, then write to the user today: knowledge-base/engineering/operations/runbooks/unsaved-copies-at-a-redeploy.md, \"The warning kb-sync.other-repository-left-out\". The notice of #15115 is now the next thing to merge."
  exit 5
fi
if ((days >= DAYS)); then
  echo "ACTION REQUIRED: the notice of #15115 was due by 2027-01-15 and this issue is still open. Without it, a user with such a folder is told nothing."
  exit 5
fi
if (("$(total "$any")" == 0)); then cannot "Sentry has no event of this app at all in this time, so no warning proves nothing"; fi
echo "NOT YET: no such warning so far"
exit 2
