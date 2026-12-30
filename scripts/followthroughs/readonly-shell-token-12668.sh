#!/usr/bin/env bash
# Follow-through for #12668: how the read-only GitHub token of web conversations did in the last 24 hours. Read-only, one
# request to Sentry, no SSH.
#
#   bash scripts/followthroughs/readonly-shell-token-12668.sh
#   bash scripts/followthroughs/readonly-shell-token-12668.sh --self-test
#
# It prints one line per kind of event, with the number of events and the tags:
#   op=installation-token-scope-mismatch  GitHub returned a token with another scope than requested; no conversation got it
#   op=mint-gh-token                      a conversation got no token
#   op=bash-github-refused                GitHub refused a push or a `gh` write from the shell. Normal use, never part of the verdict
#   feature=cc-push-registration          a conversation started with the push tool: proof that conversations ran, not that a mint worked
#
# Exit contract (scripts/sweep-followthroughs.sh):
#   0 = PASS              no mismatch, no mint failure, and at least one conversation
#   1 = FAIL              at least one mismatch
#   5 = ACTION REQUIRED   mint failures: explain each line in the tracker
#   2 = NOT YET           no conversation with the push tool in the last 24 hours
#   3 = CANNOT ESTABLISH  the read failed
# A usage error exits 64 and a refusal to run under tracing 78.
# --self-test makes the same request and prints READONLY_TOKEN_STATUS_OK (exit 0) when the answer can be read, whatever the
# counts are; otherwise READONLY_TOKEN_STATUS_FAILED reason=<word> (exit 3).
#
# LIMIT: only the 24 hours before the run. The alerts installation-token-scope-mismatch and mint-gh-token-refused cover the
# time before (apps/web-platform/infra/sentry/README.md, which has the triage steps too).
#
# Credential: SENTRY_ACTIONS_RO_TOKEN (event:read). On a workstation, the token SENTRY_ISSUE_RO_TOKEN of Doppler soleur/prd,
# bound to that name, reads the same events.
#   <!-- soleur:followthrough script=scripts/followthroughs/readonly-shell-token-12668.sh earliest=<deploy + 24h> secrets=SENTRY_ACTIONS_RO_TOKEN -->
set -uo pipefail

case "$-" in
  *x*) printf '[FATAL] refusing to run under xtrace: this probe handles live credentials and -x would print them (see #7797)\n' >&2; exit 78 ;;
esac

export LC_ALL=C
# (#7873) Clear TLS, CA and proxy overrides before any credentialed curl.
unset SSLKEYLOGFILE CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME \
      HOSTALIASES LOCALDOMAIN RES_OPTIONS \
      OPENSSL_CONF OPENSSL_MODULES OPENSSL_ENGINES LD_PRELOAD LD_LIBRARY_PATH LD_AUDIT

SELF_TEST=0
case "$#:${1:-}" in
  0:) ;;
  1:--self-test) SELF_TEST=1 ;;
  *) echo "usage: readonly-shell-token-12668.sh [--self-test]" >&2; exit 64 ;;
esac

cannot() {
  if ((SELF_TEST)); then echo "READONLY_TOKEN_STATUS_FAILED reason=$1"; else echo "CANNOT ESTABLISH: reason=$1"; fi
  exit 3
}

# (#9597) A quote or a newline in the token would inject into curl's stdin config.
bearer_ok() { case "${1:-}" in ''|*[!A-Za-z0-9._~+/=-]*) return 1 ;; esac; }
bearer_ok "${SENTRY_ACTIONS_RO_TOKEN:-}" || cannot token_missing_or_malformed

# The op names are held to the source by apps/web-platform/test/sentry-installation-token-alert-op-contract.test.ts.
readonly QUERY='project:web-platform environment:production (op:installation-token-scope-mismatch OR op:mint-gh-token OR op:bash-github-refused OR (feature:cc-push-registration reason:registered))'
query_enc="$(jq -rn --arg q "$QUERY" '$q | @uri')" || cannot jq_failed

# count() next to tags: Sentry groups the events by the tags, so one page holds one row per kind and no event list. The tags are
# asked for as tags[<name>]: a bare `status` is an attribute of the Sentry issue, and Sentry refuses it here (measured
# 2026-12-30: 400, "Validation failed for entity group_attributes").
rc=0
resp="$(curl --disable --noproxy '*' --proto '=https' -g -sS --max-time 10 -w '\nHTTP_STATUS:%{http_code}' -H "Accept: application/json" --config - "https://jikigai-eu.sentry.io/api/0/organizations/jikigai-eu/events/?dataset=errors&query=${query_enc}&statsPeriod=24h&per_page=100&field=tags%5Bfeature%5D&field=tags%5Bop%5D&field=tags%5Bstatus%5D&field=tags%5Breason%5D&field=tags%5Bcause%5D&field=tags%5Bcode%5D&field=count()" < <(printf 'header = "Authorization: Bearer %s"\n' "$SENTRY_ACTIONS_RO_TOKEN"))" || rc=$?
((rc == 0)) || cannot "request_failed_$rc"
status="${resp##*HTTP_STATUS:}"
body="${resp%$'\n'HTTP_STATUS:*}"
if [[ "$status" != 200 ]]; then
  # Sentry names the part of the query it refuses.
  jq -r '.detail | strings | "Sentry: " + (gsub("[^A-Za-z0-9 _.,:()-]"; "?") | .[:200])' <<<"$body" >&2 2>/dev/null
  cannot "http_${status//[!0-9]/}"
fi

# First line: rows, mismatches, mint failures, conversations. Then one line per row. A row of another kind, a
# count that is no number, or a missing column is an error: the answer is then not what this probe asked for. Sentry lists the
# columns in meta.fields, also when there is no row. The output becomes an issue comment, so a tag
# value is cut down to plain characters.
report="$(jq -r '
  def tag($t): .["tags[\($t)]"] // "" | tostring;
  def kind:
    if tag("op") | IN("installation-token-scope-mismatch", "mint-gh-token", "bash-github-refused") then tag("op")
    elif tag("feature") == "cc-push-registration" then "conversation"
    else error("unknown row") end;
  def line:
    (if kind == "conversation" then "feature" else "op" end) as $name
    | [$name, "status", "reason", "cause", "code"] as $tags
    | . as $row
    | [$tags[] | . as $t | $row | tag($t) | select(. != "") | "\($t)=\(gsub("[^A-Za-z0-9_-]"; "?"))"]
    | "  \($row["count()"])  \(join(" "))";
  if (.data | type) != "array" then error("no data")
  elif .meta.fields | [has("count()", "tags[feature]", "tags[op]", "tags[status]", "tags[reason]", "tags[cause]", "tags[code]")] | all | not then error("no column")
  else .data end
  | if all(.[]; .["count()"] | type == "number") then . else error("no count") end
  | . as $rows
  | def total($k): [$rows[] | select(kind == $k) | .["count()"]] | add // 0;
    "\(length) \(total("installation-token-scope-mismatch")) \(total("mint-gh-token")) \(total("conversation"))",
    (.[] | line)
' <<<"$body" 2>/dev/null)" || cannot unexpected_answer
[[ "${report%%$'\n'*}" =~ ^([0-9]+)\ ([0-9]+)\ ([0-9]+)\ ([0-9]+)$ ]] || cannot unexpected_answer
rows="${BASH_REMATCH[1]}" mismatches="${BASH_REMATCH[2]}" mints="${BASH_REMATCH[3]}" conversations="${BASH_REMATCH[4]}"
((rows < 100)) || cannot too_many_rows

if ((SELF_TEST)); then echo READONLY_TOKEN_STATUS_OK; exit 0; fi

echo "Events of the last 24 hours:"
if ((rows > 0)); then printf '%s\n' "${report#*$'\n'}"; else echo "  none"; fi

if ((mismatches > 0)); then
  echo "FAIL: $mismatches scope mismatch(es). GitHub returned a token that was not asked for; triage in apps/web-platform/infra/sentry/README.md"
  exit 1
fi
if ((mints > 0)); then
  echo "ACTION REQUIRED: $mints mint failure(s). Write the cause of each mint-gh-token line above into the tracker"
  exit 5
fi
if ((conversations == 0)); then
  echo "NOT YET: no conversation started with the push tool in the last 24 hours, so the absence of failures proves nothing"
  exit 2
fi
echo "PASS: $conversations conversation(s) started with the push tool, no scope mismatch and no mint failure"
exit 0
